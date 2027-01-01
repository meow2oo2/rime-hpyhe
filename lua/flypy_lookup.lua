-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_lookup.lua —— 开心小鹤 · 反查 / 拼音叠字数源（不新增 schema、不生成额外词典）

提供三个 lua_translator 入口（ok 拼音叠字已改用原生 reverse_lookup，不在此处）：
  * parts   ← tag roots_parts，输入 ob + 键位
  * small   ← tag roots_small，输入 oz + 键位
  * both    ← tag roots_both， 输入 oa + 键位（部件部首在前，小字字根在后，去重）

数据源（只读 YAML）：
  flypy_dicts/flypy.roots.parts.dict.yaml
  flypy_dicts/flypy.roots.small.dict.yaml

按需懒加载：未触发对应前缀前不读文件；首次触发建 code → 候选哈希，之后 O(1)。
不保留临时读取结构，不参与主码表编译，不要求 schema/dependencies。

性能说明：
  * 单候选 code 存字符串，多候选才升级为 table，省掉大量 {text} 骨架
  * emit 对 string 类型 bucket 走单候选快路径，省一次 table 哈希查找
  * both 闭包缓存两张表，避免每次 oa 按键两次 load_map 调用
  * open_file 只做一次 io.open，省掉 find_file + read_rows 两次打开
  * seg:has_tag 直接调用，省掉 seg.has_tag 方法存在性检查
]]

local FILES = {
  parts   = "flypy_dicts/flypy.roots.parts.dict.yaml",
  small   = "flypy_dicts/flypy.roots.small.dict.yaml",
}
local maps = {}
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

local function load_map(name)
  local m = maps[name]
  if m ~= nil then return m end
  m = {}
  local f = open_file(FILES[name])
  if not f then maps[name] = m; return m end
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
        if text ~= "" and code ~= "" then
          local b = m[code]
          if not b then
            m[code] = text
          elseif type(b) == "string" then
            m[code] = { b, text }
          else
            b[#b + 1] = text
          end
        end
      end
    end
  end
  f:close()
  maps[name] = m
  return m
end

-- bucket 可能是 string（单候选）或 table（多候选）
local function emit(bucket, seg, quality, seen)
  if not bucket then return end
  if type(bucket) == "string" then
    if not seen or not seen[bucket] then
      if seen then seen[bucket] = true end
      local cand = Candidate("flypy_lookup", seg.start, seg._end, bucket, "")
      cand.quality = quality
      yield(cand)
    end
    return
  end
  for i = 1, #bucket do
    local text = bucket[i]
    if not seen or not seen[text] then
      if seen then seen[text] = true end
      local cand = Candidate("flypy_lookup", seg.start, seg._end, text, "")
      cand.quality = quality
      yield(cand)
    end
  end
end

local function lookup_one(name, tag, quality)
  local cached = nil
  return function(input, seg, env)
    if not (seg and seg:has_tag(tag)) then return end
    if not input or input == "" then return end
    if cached == nil then cached = load_map(name) end
    emit(cached[input], seg, quality, nil)
  end
end

local function both_factory()
  local parts_map, small_map = nil, nil
  return function(input, seg, env)
    if not (seg and seg:has_tag("roots_both")) then return end
    if not input or input == "" then return end
    if parts_map == nil then parts_map = load_map("parts") end
    if small_map == nil then small_map = load_map("small") end
    local seen = {}
    emit(parts_map[input], seg, 2, seen)
    emit(small_map[input], seg, 2, seen)
  end
end

return {
  parts = lookup_one("parts", "roots_parts", 2),
  small = lookup_one("small", "roots_small", 2),
  both  = both_factory(),
}