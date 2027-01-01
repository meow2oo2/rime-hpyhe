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
  * 按注释模式懒加载；未选中的表不读、不建索引；
  * 首次加载后三表均为 text → 已拼好 comment 的哈希表，候选过滤仅 O(1)；
  * 加载时丢掉临时 list/seen，不保留中间结构；不为每个候选临时建表；
  * 全码/短码共用 reverse.code 一张表；拼音/注音共用 reverse.zhuyin 一张表；
  * active_mode 缓存上次命中的 option，常见情况只做 1 次 get_option；
  * 模式到加载函数的映射用查表，避免每次 filter 走 if 链比较字符串。
]]

local SEP = "｜"
local DIR = "flypy_dicts/"

local cache = {
  code = nil, code_loaded = false,
  zhuyin = nil, zhuyin_loaded = false,
  chaifen = nil, chaifen_loaded = false,
}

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

local function ensure_code()
  if cache.code_loaded then return cache.code end
  cache.code_loaded = true
  local raw = {}
  read_rows(DIR .. "flypy.reverse.code.dict.yaml", function(text, code)
    local r = raw[text]
    if not r then r = { list = {}, seen = {} }; raw[text] = r end
    local start = 1
    while true do
      local i = code:find("|", start, true)
      local c = i and code:sub(start, i - 1) or code:sub(start)
      if c ~= "" and not r.seen[c] then
        r.seen[c] = true
        r.list[#r.list + 1] = c
      end
      if not i then break end
      start = i + 1
    end
  end)
  local map = {}
  for text, r in pairs(raw) do
    local list = r.list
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
    map[text] = {
      full = (#list > 0) and table.concat(list, SEP) or nil,
      short = (sn > 0) and table.concat(short_list, SEP, 1, sn) or nil,
    }
  end
  cache.code = map
  return map
end

local function ensure_zhuyin()
  if cache.zhuyin_loaded then return cache.zhuyin end
  cache.zhuyin_loaded = true
  local map = {}
  read_rows(DIR .. "flypy.reverse.zhuyin.dict.yaml", function(text, code)
    local semi = code:find(";", 1, true)
    local py, zy = code, ""
    if semi then
      py = code:sub(1, semi - 1)
      zy = code:sub(semi + 1)
    end
    map[text] = {
      pinyin = py ~= "" and py:gsub("|", SEP) or nil,
      zhuyin = zy ~= "" and zy:gsub("|", SEP) or nil,
    }
  end)
  cache.zhuyin = map
  return map
end

local function ensure_chaifen()
  if cache.chaifen_loaded then return cache.chaifen end
  cache.chaifen_loaded = true
  local map = {}
  read_rows(DIR .. "flypy.reverse.chaifen.dict.yaml", function(text, code)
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
    map[text] = { brief = join_list(brief), detail = join_list(detail) }
  end)
  cache.chaifen = map
  return map
end

local MODE_OPTIONS = {
  { opt = "comment_pinyin", mode = "pinyin" },
  { opt = "comment_zhuyin", mode = "zhuyin" },
  { opt = "comment_full",   mode = "full" },
  { opt = "comment_short",  mode = "short" },
  { opt = "comment_brief",  mode = "brief" },
  { opt = "comment_detail", mode = "detail" },
}

-- 优化：上次命中的模式缓存。
-- 前提：MODE_OPTIONS 对应的 option 必须是「单选组」（Rime switches 里同一个 - options: 列表），
--       同一时刻最多一个为 true。在此前提下，缓存版与「每次从头扫返回第一个 true」严格等价，
--       只是把常态下的最多 6 次 get_option 降到 1 次。
-- ⚠️ 如果日后把这些 option 拆成独立 - name: 开关（可同时为 true），
--    本缓存会返回「上次的模式」而非「MODE_OPTIONS 里最前的模式」，与原逻辑不等价。
--    届时请删除缓存分支，退回纯遍历版（见下方注释掉的原逻辑）。
local cached_mode, cached_opt = nil, nil

local function active_mode(ctx)
  -- 缓存命中：上次命中的 option 仍为 true，在单选组前提下它就是唯一 true，直接返回
  if cached_opt and ctx:get_option(cached_opt) then
    return cached_mode
  end
  -- 缓存未命中（首次、刚切换、或全关后复开）：按 MODE_OPTIONS 顺序遍历，返回第一个 true
  for i = 1, #MODE_OPTIONS do
    local item = MODE_OPTIONS[i]
    if ctx:get_option(item.opt) then
      cached_mode, cached_opt = item.mode, item.opt
      return item.mode
    end
  end
  -- 全关：清缓存并返回 nil
  cached_mode, cached_opt = nil, nil
  return nil
end

-- 原逻辑（非缓存版），仅在开关改为非互斥时用于回退：
-- local function active_mode(ctx)
--   for i = 1, #MODE_OPTIONS do
--     local item = MODE_OPTIONS[i]
--     if ctx:get_option(item.opt) then return item.mode end
--   end
--   return nil
-- end

-- 优化：模式到加载函数的查表映射，避免每次 filter 走 if 链比较字符串
local ENSURE = {
  full   = ensure_code,
  short  = ensure_code,
  pinyin = ensure_zhuyin,
  zhuyin = ensure_zhuyin,
  brief  = ensure_chaifen,
  detail = ensure_chaifen,
}

local function filter(input, env)
  local ctx = env.engine.context
  -- 先探测开关：全关是常见情况，直接放行，省掉 seg 代理调用
  local mode = active_mode(ctx)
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
  local map = ENSURE[mode]()
  for cand in input:iter() do
    local text = cand.text
    if text and is_single_char(text) then
      local r = map[text]
      if r then
        local value = r[mode]
        if value and value ~= "" then cand.comment = value end
      end
    end
    yield(cand)
  end
end

return filter