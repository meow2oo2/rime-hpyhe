-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_ext.lua —— 开心小鹤 · 字词典扩展开关（4 个独立布尔开关）翻译器

每个开关彼此独立，可同时开启（默认全部关闭）：
  ext_shortcode_sec_l2 → flypy_dicts/flypy.shortcode.sec.l2.dict.yaml   二简次选
  ext_full_code_chars  → flypy_dicts/flypy.full.code.chars.dict.yaml    全码字
  ext_rare_chars       → flypy_dicts/flypy.rare.chars.dict.yaml         生僻字
  ext_rare_ext         → flypy_dicts/flypy.rare.ext.chars.dict.yaml     生僻字扩展

实现说明：
  * 全部关闭时只做几个 option 检查就退出，不读文件、不建表；
  * 只处理纯小写字母输入，其他输入直接返回；
  * 某开关开启后按固定码长（2 或 4）懒加载对应表，建立 code → {字词,...} 哈希；
  * 后续查询 O(1)，不重复扫描 YAML；多开关同时开启时按固定顺序合并并去重；
  * 只响应输入码完全相等的条目（与原 table_translator 精确查码一致）；
  * 候选质量低于主码表：二简次选 1.8，全码字 0.5，生僻字 -1，生僻字扩展 -2。
]]

local DIR = "flypy_dicts/"
local ORDER = {
  { option = "ext_shortcode_sec_l2", file = DIR .. "flypy.shortcode.sec.l2.dict.yaml", quality = 1.8,  type = "ext_shortcode_sec_l2", len = 2 },
  { option = "ext_full_code_chars",  file = DIR .. "flypy.full.code.chars.dict.yaml",  quality = 0.5,  type = "ext_full_code_chars",  len = 4 },
  { option = "ext_rare_chars",       file = DIR .. "flypy.rare.chars.dict.yaml",       quality = -1.0, type = "ext_rare_chars",       len = 4 },
  { option = "ext_rare_ext",         file = DIR .. "flypy.rare.ext.chars.dict.yaml",   quality = -2.0, type = "ext_rare_ext",         len = 4 },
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

local function find_file(rel)
  for _, d in ipairs(candidate_dirs()) do
    local path = d .. "/" .. rel
    local f = io.open(path, "r")
    if f then f:close(); return path end
  end
  return nil
end

local function build_map(rel)
  local map = {}
  local path = find_file(rel)
  if not path then return map end
  local f = io.open(path, "r")
  if not f then return map end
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
        if text ~= "" and code ~= "" then
          local bucket = map[code]
          if not bucket then
            bucket = { text }
            map[code] = bucket
          else
            local dup = false
            for i = 1, #bucket do
              if bucket[i] == text then dup = true; break end
            end
            if not dup then bucket[#bucket + 1] = text end
          end
        end
      end
    end
  end
  f:close()
  return map
end

local function get_map(cfg)
  local m = maps[cfg.option]
  if m == nil then
    m = build_map(cfg.file)
    maps[cfg.option] = m
  end
  return m
end

local function translator(input, seg, env)
  if not input or #input < 2 or #input > 4 or not input:match("^[a-z]+$") then return end
  local ctx = env.engine.context
  local len = #input
  local enabled = nil
  for i = 1, #ORDER do
    local cfg = ORDER[i]
    if cfg.len == len and ctx:get_option(cfg.option) then
      if not enabled then enabled = {} end
      enabled[#enabled + 1] = cfg
    end
  end
  if not enabled then return end

  local seen = nil
  for i = 1, #enabled do
    local cfg = enabled[i]
    local bucket = get_map(cfg)[input]
    if bucket then
      if not seen then seen = {} end
      for j = 1, #bucket do
        local text = bucket[j]
        if not seen[text] then
          seen[text] = true
          local cand = Candidate(cfg.type, seg.start, seg._end, text, "")
          cand.quality = cfg.quality
          yield(cand)
        end
      end
    end
  end
end

return translator
