-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_tab_comment.lua —— 开心小鹤 · Tab 上屏当前候选注释

行为：
  * 正在组词且有高亮候选、且该候选有 comment（由 flypy_comment.lua 按注释开关生成）时，
    按纯 Tab 直接把 comment 文本上屏，并清空当前组词；
  * 其它情况返回 kNoop，交给后续 key_binder / 编辑器按原有逻辑处理
    （例如没有注释时仍保持 Rime 默认 Tab 行为）。
]]

local M = { P = {} }

-- 常量提升到模块级：避免每次比较时构造/查找
local TAB_KEYSYM = 0xff09   -- X11 keysym: XK_Tab（纯 Tab；Shift+Tab 是 0xfe20，天然排除）
local K_NOOP     = 2        -- kNoop
local K_ACCEPTED = 1        -- kAccepted

function M.P.init(env)
  -- 缓存 context 引用：避免热路径每次走 C++ 绑定构造 userdata
  env.ctx = env.engine.context
end

function M.P.func(key, env)
  -- 热路径：绝大多数按键在这里被整型比较快速排除
  if key.keycode ~= TAB_KEYSYM then
    return K_NOOP
  end

  -- 只处理纯 Tab，排除抬起事件和带修饰键的 Tab
  if key:release() or key:shift() or key:ctrl() or key:alt() or key:super() then
    return K_NOOP
  end

  local ctx = env.ctx
  if not ctx:is_composing() then
    return K_NOOP
  end

  local cand = ctx:get_selected_candidate()
  if not cand then
    return K_NOOP
  end

  local comment = cand.comment
  if not comment or comment == "" then
    -- 不消费事件，放行给后面的 key_binder
    return K_NOOP
  end

  -- 有注释：上屏并消费事件
  env.engine:commit_text(comment)
  ctx:clear()
  return K_ACCEPTED
end

return M
