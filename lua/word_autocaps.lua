--[[
word_autocaps.lua —— 英文大写自动大小写转换（processor + filter）

原理（为什么原版没生效）：
  原版只靠 filter 把「词典给出的全小写候选」改写成大写/首字母大写。
  但 table_translator 是按 context.input 原样查小写码表的：输入大写字母时
  查不到任何小写词条，filter 拿到的只有 echo/translator 的原样大写输入，
  全部不满足 ^%l%l / ^%l+$，于是全部原样放行 → 看起来“没生效”。
  这里加一个 processor：把大写字母以小写形式 push_input 进输入串（让词典能命中），
  同时在 context property 里记录大写模式，filter 再按模式改写候选文本。

挂载：
  engine:
    processors:
      - lua_processor@*word_autocaps*processor   # 必须在 ascii_composer / speller 之前
      ...
    filters:
      - lua_filter@*word_autocaps*filter
]]

local M = {}

local PROP = "word_autocaps"   -- "" 无 / "1" 首字母大写 / "2" 前两位大写转全大写

local function upper_letter(key)
  local kc = key.keycode
  local mod = key.modifier
  if kc >= 0x41 and kc <= 0x5a then
    if mod == 0 or mod == 1 then return string.char(kc) end
  elseif kc >= 0x61 and kc <= 0x7a then
    if mod == 1 then return string.char(kc - 32) end
  end
  return nil
end

-- processor：拦截大写字母，转小写送入拼写输入，并记录大写模式
function M.processor(key, env)
  if key:release() then return 2 end
  local upper = upper_letter(key)
  local ctx = env._ctx
  if not ctx then
    ctx = env.engine.context
    env._ctx = ctx
  end

  if not upper then
    -- 小写/其它键：仅当是词首且属性非空时清理上一个大写状态
    if not ctx:is_composing() and ctx:get_property(PROP) ~= "" then
      ctx:set_property(PROP, "")
    end
    return 2
  end

  if ctx:get_option("ascii_mode") then return 2 end

  if not ctx:is_composing() then
    ctx:set_property(PROP, "1")
    ctx:push_input(upper:lower())
    return 1
  end

  if ctx:get_property(PROP) == "1" and #ctx.input == 1 then
    ctx:set_property(PROP, "2")
  end
  ctx:push_input(upper:lower())
  return 1
end

-- filter：按记录的大写模式改写候选文本，保留原候选其它属性
function M.filter(input, env)
  local ctx = env.engine.context
  local mode = ctx:get_property(PROP)
  if not mode or mode == "" then
    for cand in input:iter() do yield(cand) end
    return
  end

  local typed = ctx.input
  local tlen = #typed
  local all_upper = (mode == "2")

  for cand in input:iter() do
    local text = cand.text
    if tlen > 0 and #text >= tlen and text:sub(1, tlen):lower() == typed then
      local new
      if all_upper then
        new = text:upper()
      else
        new = text:sub(1, 1):upper() .. text:sub(2)
      end
      if new ~= text then
        -- 保留候选原有 comment（例如 ecdict 的中文释义），不写入 ~AU/~AT 内部标记
        yield(ShadowCandidate(cand, cand.type, new, cand.comment or ""))
      else
        yield(cand)
      end
    else
      yield(cand)
    end
  end
end

-- 兼容原 translator 挂载（processor 已接管大写输入，这里只是兜底原样候选）
function M.translator(input, seg, env)
  if rime_api.regex_match(input, "^[a-z][a-zA-Z'_-]{1,19}") then
    yield(Candidate("Word", seg.start, seg._end, input, ""))
  end
end

return M