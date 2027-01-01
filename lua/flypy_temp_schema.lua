-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_temp_schema.lua —— 以常驻 flypy 为根的临时中英文切换（/en、/cn）

规则（与原逻辑一致）：
  * 常驻 flypy：
      /en → 临时 english
      /cn → 临时 pinyin
  * 临时 english（由 flypy 进入）：
      /en → 恢复 flypy
      /cn → 切临时 pinyin
  * 临时 pinyin（由 flypy 进入）：
      /cn → 恢复 flypy
      /en → 切临时 english
  * 通过 RimeSwitcher 选单手动选的常驻 english / pinyin：本功能不启用，
    /en、/cn 完全按普通输入放行
  * 临时态下关闭键盘再打开：恢复 flypy

输入处理（本次改动）：
  * /、/e、/c 以及其他输入：不消费、不拦截、不 commit_text 回吐，
    全部交给正常 punct / speller 处理
  * 只有完整输入串已经形成 /en 或 /cn，再按下最后一个 n 时，
    才消费该 n 并触发方案切换

判定：
  previously_selected_schema 始终指向“键盘重开时要恢复的方案”：
    * 常驻 flypy：current=flypy，prev=flypy
    * 临时 english / pinyin：current=目标，prev=flypy（临时态）
    * 选单常驻 english / pinyin：current=prev=相应方案（不启用）
  因此无需额外标记变量：current 在 english/pinyin 且 prev==flypy 即临时态，
  prev 不是 flypy 即手动常驻，直接放行。

性能：
  * 无模块级状态，无表分配，不碰 context 直到按到 n
  * 非 n 按键只做一次 keycode 整型比较后立即 kNoop
  * 命中才读 user.yaml、切换、写 persisted 恢复点
  * 跨方案只复用 user.yaml 的 var/previously_selected_schema 单字符串：
    覆盖式写入、值相同跳过 save_to_file，反复切换不叠加任何状态

挂载：
  flypy.schema.yaml    processors 首位：lua_processor@*flypy_temp_schema*P
  english.schema.yaml  processors 首位：lua_processor@*flypy_temp_schema*G
  pinyin.schema.yaml   processors 首位：lua_processor@*flypy_temp_schema*G
]]

local M = {}

local EN = "english"
local FPY = "flypy"
local PY = "pinyin"

local PREV_KEY = "var/previously_selected_schema"

local function read_prev()
  local ok, dir = pcall(rime_api.get_user_data_dir)
  if not ok or not dir or dir == "" then return nil end
  local path = dir .. "/user.yaml"
  local prev
  pcall(function()
    local cfg = Config(path)
    if cfg then
      local ok2, v = pcall(function() return cfg:get_string(PREV_KEY) end)
      if ok2 then prev = v end
    end
  end)
  return prev
end

local function persist(origin)
  local ok, dir = pcall(rime_api.get_user_data_dir)
  if not ok or not dir or dir == "" then return end
  local path = dir .. "/user.yaml"
  local ok2, err = pcall(function()
    local cfg = Config(path)
    if not cfg then return end
    local ok3, cur = pcall(function() return cfg:get_string(PREV_KEY) end)
    if ok3 and cur == origin then return end
    cfg:set_string(PREV_KEY, origin)
    cfg:save_to_file(path)
  end)
  if not ok2 and log and log.warning then
    log.warning("flypy_temp_schema: persist origin failed: " .. tostring(err))
  end
end

local function resolve(current, c, prev)
  if current == FPY then
    -- 常驻 flypy 为根
    if c == "en" then return EN end
    return PY
  end
  -- 只有 prev==flypy 才是由 flypy 临时进入；手动常驻 english/pinyin 不启用
  if prev ~= FPY then return nil end
  if current == EN then
    if c == "en" then return FPY end
    return PY
  end
  if current == PY then
    if c == "cn" then return FPY end
    return EN
  end
  return nil
end

local function fire(env, target)
  local engine = env.engine
  local current = engine.schema.schema_id
  if not target or target == current then return end

  local ok, err = pcall(function() engine:apply_schema(Schema(target)) end)
  if not ok then
    if log and log.warning then
      log.warning("flypy_temp_schema: switch to " .. tostring(target) .. " failed: " .. tostring(err))
    end
    return
  end
  -- 任何切换都以 flypy 为恢复点：临时态键盘重开回 flypy
  persist(FPY)
end

local function make_processor()
  local t = {}

  function t.func(key, env)
    local kc = key.keycode
    if kc ~= 0x006e and kc ~= 0x004e then return 2 end   -- n 或 CapsLock 下的 N
    if key:release() or key:shift() or key:ctrl() or key:alt() or key:super() then
      return 2
    end

    local context = env.engine.context
    if not context:is_composing() then return 2 end

    -- 只有输入串恰好是 /e 或 /c，再按 n 才命中 /en、/cn
    local input = context.input
    if input ~= "/e" and input ~= "/c" then return 2 end

    local cmd = (input == "/e") and "en" or "cn"
    local current = env.engine.schema.schema_id
    local target = resolve(current, cmd, read_prev())
    if not target or target == current then
      return 2
    end

    context:clear()
    fire(env, target)
    return 1
  end

  return t
end

M.P = make_processor()
M.G = make_processor()
return M