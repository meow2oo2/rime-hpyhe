-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_ext.lua —— 开心小鹤 · 字词典扩展开关（4 个布尔开关）翻译器

各开关可同时开启（默认全部关闭）：
  ext_full_code_chars  → flypy_dicts/flypy.fullcode.chars.dict.yaml 全码字
  ext_full_code_words  → flypy_dicts/flypy.fullcode.words.dict.yaml 全码词（已有简码）
  ext_rare_chars       → flypy_dicts/flypy.rare.dict.yaml            生僻字基础表
  ext_rare_ext         → flypy_dicts/flypy.rare.ext.dict.yaml        生僻字扩展，开启时自动包含基础表

实现说明：
  * 全部关闭时只做几个 option 检查就退出，不读文件、不建表；
  * 只处理纯小写字母输入，其他输入直接返回；
  * 按固定码长 4 懒加载对应表；
  * 开启 ext_rare_ext 时同时加载 ext_rare_chars 的基础表；两个开关同开只加载、查询一次；
  * 缓存为紧凑索引：code → 整数下标哈希 + 单份字符串数据池，
    不再为每个编码建候选数组/table，全部开启后的 Lua 堆约 1.4 MB；
  * 紧凑索引挂在 env 上，随引擎环境销毁而释放；开关关闭不释放、重开零重建；
  * 后续查询 O(1)，多开关同时开启时按固定顺序合并并去重；
  * 只响应输入码完全相等的条目（与原 table_translator 精确查码一致）；
  * 候选质量低于主码表：全码词 0.8 > 全码字 0.5 > 生僻字 -1 > 生僻字扩展 -2；仅开扩展时基础生僻字仍为 -1。
]]

local DIR = "flypy_dicts/"
local ORDER = {
  { option = "ext_full_code_words",  file = DIR .. "flypy.fullcode.words.dict.yaml",  quality = 0.8,  type = "ext_full_code_words",  len = 4 },
  { option = "ext_full_code_chars",  file = DIR .. "flypy.fullcode.chars.dict.yaml",  quality = 0.5,  type = "ext_full_code_chars",  len = 4 },
  { option = "ext_rare_chars",       file = DIR .. "flypy.rare.dict.yaml",            quality = -1.0, type = "ext_rare_chars",       len = 4 },
  { option = "ext_rare_ext",         file = DIR .. "flypy.rare.ext.dict.yaml",        quality = -2.0, type = "ext_rare_ext",         len = 4 },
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

local function is_lower_ascii(s)
  for i = 1, #s do
    local b = s:byte(i)
    if b < 97 or b > 122 then return false end
  end
  return true
end

local function code_index(code)
  local idx = 0
  for i = 1, #code do
    idx = idx * 26 + (code:byte(i) - 97)
  end
  return idx
end

-- 一次遍历完成：长度检查 + 全小写检查 + 下标计算
local function code_index_if_lower(code, code_len)
  if #code ~= code_len then return nil end
  local idx = 0
  for i = 1, code_len do
    local b = code:byte(i)
    if b < 97 or b > 122 then return nil end
    idx = idx * 26 + (b - 97)
  end
  return idx
end

local function build_map(rel, code_len)
  local buckets = {}
  local path = find_file(rel)
  if not path then return { map = {}, data = "" } end
  local f = io.open(path, "r")
  if not f then return { map = {}, data = "" } end

  local body = false
  for line in f:lines() do
    if not body then
      if line == "..." then body = true end
    elseif line ~= "" and line:byte(1) ~= 35 then -- '#'
      local tab = line:find("\t", 1, true)
      if tab then
        local text = line:sub(1, tab - 1)
        local code = line:sub(tab + 1)
        local tab2 = code:find("\t", 1, true)
        if tab2 then code = code:sub(1, tab2 - 1) end
        if text ~= "" then
          local idx = code_index_if_lower(code, code_len)
          if idx then
            local cur = buckets[idx]
            if not cur then
              buckets[idx] = text
            elseif type(cur) == "string" then
              if cur ~= text then buckets[idx] = { cur, text } end
            else
              local dup = false
              for i = 1, #cur do
                if cur[i] == text then dup = true; break end
              end
              if not dup then cur[#cur + 1] = text end
            end
          end
        end
      end
    end
  end
  f:close()

  local map = {}
  local pieces = {}
  local pos = 0
  local n = 0
  for idx, cur in pairs(buckets) do
    local list
    if type(cur) == "string" then
      list = { cur }
    else
      list = cur
    end
    local rec = string.char(#list) .. table.concat(list, "\0") .. "\0"
    map[idx] = pos
    n = n + 1
    pieces[n] = rec
    pos = pos + #rec
  end
  return { map = map, data = table.concat(pieces) }
end

local function get_map(cfg, maps)
  local m = maps[cfg.option]
  if m == nil then
    m = build_map(cfg.file, cfg.len)
    maps[cfg.option] = m
  end
  return m
end

local function emit_entry(entry, input, seg, cfg, seen)
  local off = entry.map[code_index(input)]
  if not off then return end
  local data = entry.data
  local count = data:byte(off + 1)
  local p = off + 2
  for i = 1, count do
    local z = data:find("\0", p, true)
    if not z then break end
    local text = data:sub(p, z - 1)
    if not seen[text] then
      seen[text] = true
      local cand = Candidate(cfg.type, seg.start, seg._end, text, "")
      cand.quality = cfg.quality
      yield(cand)
    end
    p = z + 1
  end
end

local function translator(input, seg, env)
  -- 当前四张扩展表均为四码，其他码长直接退出
  if not input or #input ~= 4 or not is_lower_ascii(input) then return end

  local ctx = env.engine.context
  local full_on = ctx:get_option("ext_full_code_chars")
  local words_on = ctx:get_option("ext_full_code_words")
  local rare_on = ctx:get_option("ext_rare_chars")
  local ext_on  = ctx:get_option("ext_rare_ext")
  if not (full_on or words_on or rare_on or ext_on) then return end

  local enabled = {}
  if words_on then enabled[#enabled + 1] = ORDER[1] end
  if full_on then enabled[#enabled + 1] = ORDER[2] end
  if rare_on or ext_on then enabled[#enabled + 1] = ORDER[3] end
  if ext_on then enabled[#enabled + 1] = ORDER[4] end

  local maps = env._flypy_ext_maps
  if not maps then
    maps = {}
    env._flypy_ext_maps = maps
  end
  local seen = nil
  for i = 1, #enabled do
    local cfg = enabled[i]
    local entry = get_map(cfg, maps)
    if not seen then seen = {} end
    emit_entry(entry, input, seg, cfg, seen)
  end
end

return translator
