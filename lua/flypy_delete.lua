-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_delete.lua —— 开心小鹤 · 删除/屏蔽字词表（flypy_dicts/flypy.delete）

文件：用户目录下 flypy_dicts/flypy.delete.dict.yaml（UTF-8，Tab 分隔，一行一条）
格式（[删]Tab字词Tab编码）：
  [删]	字词	编码
规则：
  * 字词 写具体字词 → 只屏蔽该候选；写 * → 屏蔽该编码下全部候选
  * 编码 写完整编码（如 de、vif'uie）→ 只有当前输入等于该码时屏蔽；
    写 * 或留空 → 该字词任何码下都屏蔽；编码末尾可写 * 作前缀通配（如 vi*）
  * 行首 # 为注释；--- 与 ... 是文件 YAML 头，只解析 ... 之后的正文规则

写入（同一个热键 Control+Delete，按状态分流）：
  1) 组词中（有高亮候选）→ 上屏前删除：追加「[删]\t字词\t当前编码」
  2) 非组词 → 上屏后追加删除：取 commit_notifier 记录的最近上屏文本，
     追加「[删]\t上屏文本\t*」，任何码下都屏蔽最近上屏的词
  3) 手动编辑 flypy_dicts/flypy.delete.dict.yaml 也可

为什么用 commit_notifier 而不是 commit_history:latest_text()：
  commit_history 主要记录 editor 正常提交的候选，对 Shift 引导符号、
  回车提交原始编码、脚本上屏等路径可能返回空；commit_notifier 在每次
  文本上屏时都会触发，回调里 ctx:get_commit_text() 拿到实际提交文本，
  不挑上屏方式。回调只做一次内存赋值，上屏热路径开销可忽略。

性能：
  * reload 后按 text 建索引 text_index，text == "*" 的规则单独存 wildcard_rules
  * blocked / rule_exists 从 O(规则) 降到 O(该字规则数 + 通配规则数)
  * 热路径（filter）只在 reload 后重建索引一次，日常候选过滤 O(1) 级

挂载：
  lua_processor@*flypy_delete*P
  lua_filter@*flypy_delete*F
]]

local M = { P = {}, F = nil }

local rules = {}
local text_index = {}      -- text -> { rule... }
local wildcard_rules = {}  -- r.text == "*" 的规则
local loaded = false
local DEFAULT_HOTKEY = "Control+Delete" -- 不做兼容 Ctrl+Delete
local REL_PATH = "flypy_dicts/flypy.delete.dict.yaml"

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function strip_bom(s)
  if s:sub(1, 3) == "\239\187\191" then return s:sub(4) end
  return s
end

local function data_file()
  local dir = rime_api.get_user_data_dir()
  if dir and dir ~= "" then
    return dir .. "/" .. REL_PATH
  end
  return REL_PATH
end

-- 按 rules 重建索引：具体字词进 text_index，通配规则进 wildcard_rules
local function rebuild_index()
  text_index = {}
  wildcard_rules = {}
  for i = 1, #rules do
    local r = rules[i]
    if r.text == "*" then
      wildcard_rules[#wildcard_rules + 1] = r
    else
      local bucket = text_index[r.text]
      if not bucket then
        bucket = {}
        text_index[r.text] = bucket
      end
      bucket[#bucket + 1] = r
    end
  end
end

local function reload()
  rules = {}
  loaded = true
  local f = io.open(data_file(), "r")
  if not f then
    rebuild_index()
    return
  end
  local body = false
  local first = true
  for line in f:lines() do
    line = line:gsub("\r$", "")
    if first then line = strip_bom(line); first = false end
    if not body then
      if line == "..." then body = true end
    else
      local t = trim(line)
      if t ~= "" and t:sub(1, 1) ~= "#" then
        local op, text, code = line:match("^([^\t]*)\t([^\t]*)\t?([^\t]*)$")
        if op == "[删]" then
          text = trim(text or "")
          code = trim(code or "")
          if text ~= "" or code ~= "" then
            rules[#rules + 1] = { text = text, code = code }
          end
        end
      end
    end
  end
  f:close()
  rebuild_index()
end

local function code_match(rule_code, input)
  if rule_code == "" or rule_code == "*" then return true end
  if rule_code:sub(-1) == "*" then
    local prefix = rule_code:sub(1, -2)
    return input:sub(1, #prefix) == prefix
  end
  return input == rule_code
end

-- 优化：先查该字词的规则桶，再查通配规则；不再遍历全部 rules
local function blocked(text, input)
  if not loaded then reload() end
  local bucket = text_index[text]
  if bucket then
    for i = 1, #bucket do
      if code_match(bucket[i].code, input) then return true end
    end
  end
  for i = 1, #wildcard_rules do
    if code_match(wildcard_rules[i].code, input) then return true end
  end
  return false
end

M.F = function(input, env)
  if not loaded then reload() end
  if #rules == 0 then
    for cand in input:iter() do yield(cand) end
    return
  end
  local input_code = env.engine.context.input or ""
  for cand in input:iter() do
    if not blocked(cand.text, input_code) then
      yield(cand)
    end
  end
end

local function hotkey_of(env)
  local ok, v = pcall(function() return env.engine.schema.config:get_string("flypy_delete/hotkey") end)
  if not ok or v == nil or v == "" then
    ok, v = pcall(function() return env.engine.schema.config:get_string("kaixin_delete/hotkey") end)
  end
  if ok and v ~= nil and v ~= "" then return v end
  return DEFAULT_HOTKEY
end

local function parse_hotkey(spec)
  local ok, ke = pcall(function() return KeyEvent(spec) end)
  if not ok or not ke then return nil end
  return {
    keycode = ke.keycode,
    shift = ke:shift(),
    ctrl = ke:ctrl(),
    alt = ke:alt(),
    super = ke:super(),
  }
end

local function ensure_newline(path)
  local f = io.open(path, "r")
  if not f then return end
  local content = f:read("*a")
  f:close()
  if content ~= "" and content:sub(-1) ~= "\n" then
    local a = io.open(path, "a")
    if a then a:write("\n"); a:close() end
  end
end

-- 优化：用索引检查是否已存在同 text+code 的规则
local function rule_exists(text, code)
  if not loaded then reload() end
  if text == "*" then
    for i = 1, #wildcard_rules do
      if wildcard_rules[i].code == code then return true end
    end
    return false
  end
  local bucket = text_index[text]
  if bucket then
    for i = 1, #bucket do
      if bucket[i].code == code then return true end
    end
  end
  return false
end

local function append_rule(text, code)
  text = text:gsub("[\t\r\n]", " ")
  code = code:gsub("[\t\r\n]", " ")
  if rule_exists(text, code) then return true end
  local path = data_file()
  ensure_newline(path)
  local f = io.open(path, "a")
  if not f then return false end
  f:write("[删]\t" .. text .. "\t" .. code .. "\n")
  f:close()
  return true
end

function M.P.init(env)
  env._hotkey = parse_hotkey(hotkey_of(env)) or parse_hotkey(DEFAULT_HOTKEY)
  env._hotkey_kc = env._hotkey and env._hotkey.keycode
  env.last_commit_text = nil
  reload()

  -- commit_notifier：每次文本上屏时触发，把实际提交的文本存到 env
  -- 注意：connection 必须持有引用（env._commit_conn），否则 GC 后回调断开
  env._commit_conn = env.engine.context.commit_notifier:connect(function(ctx)
    local t = ctx:get_commit_text()
    if t and t ~= "" then
      env.last_commit_text = t
    end
  end)
end

function M.P.fini(env)
  if env._commit_conn then
    pcall(function() env._commit_conn:disconnect() end)
    env._commit_conn = nil
  end
end

function M.P.func(key, env)
  if key.keycode ~= env._hotkey_kc then return 2 end
  local hk = env._hotkey
  if not hk then return 2 end
  if key:release() or key:shift() ~= hk.shift or key:ctrl() ~= hk.ctrl or
     key:alt() ~= hk.alt or key:super() ~= hk.super then
    return 2
  end
  local ctx = env.engine.context

  -- 分流一：组词中 → 上屏前删除高亮候选
  if ctx:is_composing() then
    local cand = nil
    local ok, c = pcall(function() return ctx:get_selected_candidate() end)
    if ok then cand = c end
    if cand ~= nil and cand.text ~= nil and cand.text ~= "" then
      local input = ctx.input or ""
      if append_rule(cand.text, input) then
        reload()
        return 1 -- kAccepted
      end
    end
    return 2 -- kNoop
  end

  -- 分流二：非组词 → 上屏后追加删除最近上屏文本
  local latest = env.last_commit_text
  if latest and latest ~= "" then
    if append_rule(latest, "*") then
      reload()
      env.last_commit_text = nil   -- 消费掉，避免重复删除同一个词
      return 1 -- kAccepted
    end
  end
  return 2 -- kNoop
end

M.reload = reload
M.rules = function() if not loaded then reload() end return rules end

return M