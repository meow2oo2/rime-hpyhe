-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_wildcard.lua —— 开心小鹤 · ` 万能键（全码通配）

规则：在完整四码中，` 可替代任意一位编码（a-z）。
  例如：` 在首、中、末位置都可作通配；输入形如 "w`p`" / "`ao`"。
  码表来源：flypy_dicts/flypy.reverse.code.dict.yaml（与注释“全码”同源）。
  只匹配 4 码全码；少于 4 码时按前缀匹配，方便逐步筛选。
  最多返回 MAX_RESULTS 个候选，避免全通配时卡顿。

性能：
  * 首次加载时按首字母把记录打包进 26 个字符串桶，另存一份文件顺序副本
    供首字为 ` 时按原顺序扫描；每条记录为「编码(固定4B) + 字词 + NUL」，
    不再为每条词条建 table；常驻约 0.25 MB（旧版表结构约 2.2 MB）；
  * 缓存挂在 env 上，随引擎环境销毁释放；首次加载后不再重读文件；
  * 首字非 ` 时只扫描对应首字母桶；首字为 ` 时扫描全部 26 个桶；
  * 逐字节手写比较替代正则匹配；
  * MAX_RESULTS 上限 99：覆盖常见查询的完整结果，同时限制全通配的候选构造与 yield。
]]

local DIR = "flypy_dicts/"
local MAX_RESULTS = 99      -- 结果上限：覆盖 vi` 等常见查询的完整候选，同时限制全通配开销
local CODE_LEN = 4
local BACKTICK = 96         -- '`' 的 ASCII 码

local data_dirs = nil

local function candidate_dirs()
  if data_dirs then return data_dirs end
  local dirs = {}
  if rime_api then
    local ok, d = pcall(rime_api.get_user_data_dir)
    if ok and d and d ~= "" then dirs[#dirs + 1] = d end
    if rime_api.get_shared_data_dir then
      local ok2, d2 = pcall(rime_api.get_shared_data_dir)
      if ok2 and d2 and d2 ~= "" then dirs[#dirs + 1] = d2 end
    end
  end
  data_dirs = dirs
  return dirs
end

-- 一次 io.open，返回句柄；找不到返回 nil
local function open_file(rel)
  for _, d in ipairs(candidate_dirs()) do
    local f = io.open(d .. "/" .. rel, "r")
    if f then return f end
  end
  return nil
end

local function load_buckets()
  local parts = {}
  local all_parts = {}
  for i = 1, 26 do parts[i] = {} end
  local f = open_file(DIR .. "flypy.reverse.code.dict.yaml")
  if not f then
    local empty = {}
    for i = 1, 26 do empty[i] = "" end
    return { buckets = empty, all = "" }
  end
  local body = false
  local first = true
  for line in f:lines() do
    if first then
      if line:byte(1) == 239 then line = line:sub(4) end
      first = false
    end
    if not body then
      if line == "..." then body = true end
    elseif line ~= "" and line:byte(1) ~= 35 then
      local tab = line:find("\t", 1, true)
      if tab then
        local text = line:sub(1, tab - 1)
        local code = line:sub(tab + 1)
        local tab2 = code:find("\t", 1, true)
        if tab2 then code = code:sub(1, tab2 - 1) end
        if text ~= "" and #code == CODE_LEN and code:match("^[a-z]+$") then
          local b = code:byte(1) - 96
          local rec = code .. text .. "\0"
          local list = parts[b]
          list[#list + 1] = rec
          all_parts[#all_parts + 1] = rec
        end
      end
    end
  end
  f:close()
  local buckets = {}
  for i = 1, 26 do buckets[i] = table.concat(parts[i]) end
  return { buckets = buckets, all = table.concat(all_parts) }
end

local function get_state(env)
  local state = env._flypy_wildcard_buckets
  if not state then
    state = load_buckets()
    env._flypy_wildcard_buckets = state
  end
  return state
end

-- 手写逐字节比较替代正则匹配。
-- pattern 中的 ` （byte 96）匹配任意 a-z；其他字符精确匹配。
-- 记录格式：4 字节固定编码 + 字词 + NUL；均为 4 码全码。
local sbyte = string.byte
local sfind = string.find
local ssub = string.sub

local function scan_bucket(bucket, input, seg, seen, count)
  local pos = 1
  local n = #bucket
  local plen = #input
  local pb1, pb2, pb3, pb4 = sbyte(input, 1, 4)
  while pos <= n and count < MAX_RESULTS do
    local c1, c2, c3, c4 = sbyte(bucket, pos, pos + 3)
    local z = sfind(bucket, "\0", pos + 4, true)
    if not z then break end
    local match
    if plen == 4 then
      match = (pb1 == BACKTICK or pb1 == c1) and
              (pb2 == BACKTICK or pb2 == c2) and
              (pb3 == BACKTICK or pb3 == c3) and
              (pb4 == BACKTICK or pb4 == c4)
    elseif plen == 3 then
      match = (pb1 == BACKTICK or pb1 == c1) and
              (pb2 == BACKTICK or pb2 == c2) and
              (pb3 == BACKTICK or pb3 == c3)
    else
      match = (pb1 == BACKTICK or pb1 == c1) and
              (pb2 == BACKTICK or pb2 == c2)
    end
    if match then
      local text = ssub(bucket, pos + 4, z - 1)
      if not seen[text] then
        seen[text] = true
        count = count + 1
        yield(Candidate("flypy_wildcard", seg.start, seg._end, text, ""))
      end
    end
    pos = z + 1
  end
  return count
end

local function translator(input, seg, env)
  -- 快速拒绝：不含 ` 直接放行
  if not input:find("`", 1, true) then return end
  -- 长度 2-4（单 ` 不触发，避免一次命中整张表）
  local len = #input
  if len < 2 or len > 4 then return end
  -- 字符集：只允许 a-z 和 `，用 find 否定集比 match 锚定正则快
  if input:find("[^a-z`]") then return end

  local state = get_state(env)
  local seen = {}
  local count = 0
  local first = input:byte(1)
  if first == BACKTICK then
    scan_bucket(state.all, input, seg, seen, count)
  else
    scan_bucket(state.buckets[first - 96], input, seg, seen, count)
  end
end

return translator
