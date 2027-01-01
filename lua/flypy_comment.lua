-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_comment.lua —— 开心小鹤 · 单字候选注释（comment）开关控制

数据源（只读，不改源表）：
  flypy_dicts/flypy.reverse.code.dict.yaml     字<TAB>全码（同字多码多行）
  flypy_dicts/flypy.reverse.zhuyin.dict.yaml   字<TAB>带调拼音|...;带调注音|...
  flypy_dicts/flypy.reverse.chaifen.dict.yaml  字<TAB>首末字根|拆分串;首末字根|拆分串

开关（flypy.schema.yaml 的 switches 单选组，options 对应 option 名）：
  comment_off     注释关
  comment_pinyin  带调拼音     （多音用全角 ｜）
  comment_zhuyin  带调注音     （官方台湾注音，多音用全角 ｜）
  comment_full    全码         （reverse.code 原码，多码用全角 ｜）
  comment_short   短码         （reverse.code 全码 abcd 的鹤形码 cd，即后两位）
  comment_brief   简拆         （首末字根，多写法用全角 ｜）
  comment_detail  细拆         （拆分串，多写法用全角 ｜）

分隔约定（严格区分）：
  数据表结构分隔：; 分组，| 组内多值
  候选注释展示分隔：全角 ｜（U+FF5C），不会与 | ; 混淆

性能要点：
  * 首次启用任一注释模式时一次加载三张表，合并为单份紧凑数据池；
  * 每个字只存一个整数下标，注释串放在同一份字符串池里，按需截取；
  * 常驻 Lua 堆约 1.4 MB（旧版三张哈希表约 6.2 MB）；
  * 模式切换、开关关闭均不重建、不重载；缓存挂在 env 上，随引擎环境销毁释放；
  * active_mode 缓存上次命中的 option，常见情况只做 1 次 get_option。
]]

local SEP = "｜"
local DIR = "flypy_dicts/"
local FIELD = { full = 1, short = 2, pinyin = 3, zhuyin = 4, brief = 5, detail = 6 }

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

local function find_file(rel)
  for _, d in ipairs(candidate_dirs()) do
    local path = d .. "/" .. rel
    local f = io.open(path, "r")
    if f then f:close(); return path end
  end
  return nil
end

-- 读标准 Rime dict.yaml 正文（... 之后），按 Tab 取前两列 text/code
local function read_rows(rel, on_row)
  local path = find_file(rel)
  if not path then return end
  local f = io.open(path, "r")
  if not f then return end
  local body = false
  local first = true
  for line in f:lines() do
    if first then
      if line:byte(1) == 239 then line = line:sub(4) end
      first = false
    end
    if not body then
      if line == "..." then body = true end
    elseif line ~= "" and line:byte(1) ~= 35 then -- '#'
      local tab = line:find("\t", 1, true)
      if tab then
        local text = line:sub(1, tab - 1)
        local code = line:sub(tab + 1)
        local tab2 = code:find("\t", 1, true)
        if tab2 then code = code:sub(1, tab2 - 1) end
        if text ~= "" and code ~= "" then on_row(text, code) end
      end
    end
  end
  f:close()
end

-- 快速判断是否单个 Unicode 码点（单字），避免 utf8.len pcall 开销
local function is_single_char(s)
  local n = #s
  if n == 1 then return true end
  if n < 2 or n > 4 then return false end
  local b1 = s:byte(1)
  local need
  if b1 >= 0xC2 and b1 <= 0xDF then need = 2
  elseif b1 >= 0xE0 and b1 <= 0xEF then need = 3
  elseif b1 >= 0xF0 and b1 <= 0xF4 then need = 4
  else return false end
  if n ~= need then return false end
  for i = 2, n do
    local b = s:byte(i)
    if b < 0x80 or b > 0xBF then return false end
  end
  return true
end

local function join_list(list)
  local n = #list
  if n == 0 then return nil end
  if n == 1 then return list[1] end
  local out, seen = {}, {}
  local k = 0
  for i = 1, n do
    local v = list[i]
    if v and v ~= "" and not seen[v] then
      seen[v] = true
      k = k + 1
      out[k] = v
    end
  end
  if k == 0 then return nil end
  return table.concat(out, SEP, 1, k)
end

local function load_all()
  local raw = {}

  read_rows(DIR .. "flypy.reverse.code.dict.yaml", function(text, code)
    local r = raw[text]
    if not r then r = {}; raw[text] = r end
    local list = r._codes
    if not list then
      list = {}
      r._codes = list
      r._code_seen = {}
    end
    local seen = r._code_seen
    local start = 1
    while true do
      local i = code:find("|", start, true)
      local c = i and code:sub(start, i - 1) or code:sub(start)
      if c ~= "" and not seen[c] then
        seen[c] = true
        list[#list + 1] = c
      end
      if not i then break end
      start = i + 1
    end
  end)

  for _, r in pairs(raw) do
    local list = r._codes
    if list then
      local short_list, short_seen = {}, {}
      local sn = 0
      for i = 1, #list do
        local c = list[i]
        local sc = (#c >= 2) and c:sub(-2) or c -- 全码 abcd → 鹤形码 cd
        if not short_seen[sc] then
          short_seen[sc] = true
          sn = sn + 1
          short_list[sn] = sc
        end
      end
      r[1] = (#list > 0) and table.concat(list, SEP) or nil
      r[2] = (sn > 0) and table.concat(short_list, SEP, 1, sn) or nil
      r._codes = nil
      r._code_seen = nil
    end
  end

  read_rows(DIR .. "flypy.reverse.zhuyin.dict.yaml", function(text, code)
    local r = raw[text]
    if not r then r = {}; raw[text] = r end
    local semi = code:find(";", 1, true)
    local py, zy = code, ""
    if semi then
      py = code:sub(1, semi - 1)
      zy = code:sub(semi + 1)
    end
    r[3] = py ~= "" and py:gsub("|", SEP) or nil
    r[4] = zy ~= "" and zy:gsub("|", SEP) or nil
  end)

  read_rows(DIR .. "flypy.reverse.chaifen.dict.yaml", function(text, code)
    local r = raw[text]
    if not r then r = {}; raw[text] = r end
    local brief, detail = {}, {}
    local start = 1
    while true do
      local semi = code:find(";", start, true)
      local group = semi and code:sub(start, semi - 1) or code:sub(start)
      if group ~= "" then
        local p = group:find("|", 1, true)
        local a, b
        if p then
          a, b = group:sub(1, p - 1), group:sub(p + 1)
        else
          a, b = group, ""
        end
        if a ~= "" then brief[#brief + 1] = a end
        if b ~= "" then detail[#detail + 1] = b end
      end
      if not semi then break end
      start = semi + 1
    end
    r[5] = join_list(brief)
    r[6] = join_list(detail)
  end)

  local map = {}
  local pieces = {}
  local pos = 0
  local n = 0
  for text, r in pairs(raw) do
    map[text] = pos
    local rec = (r[1] or "") .. "\0" .. (r[2] or "") .. "\0" ..
                (r[3] or "") .. "\0" .. (r[4] or "") .. "\0" ..
                (r[5] or "") .. "\0" .. (r[6] or "") .. "\0"
    n = n + 1
    pieces[n] = rec
    pos = pos + #rec
  end
  return { map = map, data = table.concat(pieces) }
end

local MODE_OPTIONS = {
  { opt = "comment_pinyin", mode = "pinyin" },
  { opt = "comment_zhuyin", mode = "zhuyin" },
  { opt = "comment_full",   mode = "full" },
  { opt = "comment_short",  mode = "short" },
  { opt = "comment_brief",  mode = "brief" },
  { opt = "comment_detail", mode = "detail" },
}

local function get_comment_state(env)
  local state = env._flypy_comment_cache
  if not state then
    state = { cached_mode = nil, cached_opt = nil, store = nil }
    env._flypy_comment_cache = state
  end
  return state
end

local function active_mode(ctx, state)
  -- 缓存命中：上次命中的 option 仍为 true，在单选组前提下它就是唯一 true，直接返回
  if state.cached_opt and ctx:get_option(state.cached_opt) then
    return state.cached_mode
  end
  -- 缓存未命中（首次、刚切换、或全关后复开）：按 MODE_OPTIONS 顺序遍历，返回第一个 true
  for i = 1, #MODE_OPTIONS do
    local item = MODE_OPTIONS[i]
    if ctx:get_option(item.opt) then
      state.cached_mode, state.cached_opt = item.mode, item.opt
      return item.mode
    end
  end
  -- 全关：清模式缓存并返回 nil
  state.cached_mode, state.cached_opt = nil, nil
  return nil
end

local sfind = string.find
local ssub = string.sub

local function get_comment_value(data, off, field)
  local p = off + 1
  for _ = 2, field do
    local z = sfind(data, "\0", p, true)
    if not z then return nil end
    p = z + 1
  end
  local z = sfind(data, "\0", p, true)
  if z and z > p then return ssub(data, p, z - 1) end
  return nil
end

local function filter(input, env)
  local ctx = env.engine.context
  local state = get_comment_state(env)
  -- 先探测开关：全关是常见情况，直接放行，省掉 seg 代理调用
  local mode = active_mode(ctx, state)
  if not mode then
    for cand in input:iter() do yield(cand) end
    return
  end
  -- 字根表 / ok 叠字查询不做注释装饰（保持字根候选干净）
  local seg = ctx.composition and ctx.composition:back()
  if seg and seg.has_tag and
     (seg:has_tag("roots_parts") or seg:has_tag("roots_small") or
      seg:has_tag("roots_both") or seg:has_tag("flypy_radical")) then
    for cand in input:iter() do yield(cand) end
    return
  end
  if not state.store then
    state.store = load_all()
  end
  local store = state.store
  local map, data = store.map, store.data
  local field = FIELD[mode]
  for cand in input:iter() do
    local text = cand.text
    if text and is_single_char(text) then
      local off = map[text]
      if off then
        local value = get_comment_value(data, off, field)
        if value then cand.comment = value end
      end
    end
    yield(cand)
  end
end

return filter
