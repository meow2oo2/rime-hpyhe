-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
flypy_tab_comment.lua —— 开心小鹤 · Tab 上屏当前候选注释

行为：
  * 正在组词且有高亮候选、且该候选有 comment（由 flypy_comment.lua 按注释开关生成）时，
    按 Tab 直接把 comment 文本上屏，并清空当前组词；
  * 其它情况返回 kNoop，交给后续 key_binder / 编辑器按原有逻辑处理
    （例如没有注释时仍保持 Rime 默认 Tab 行为）。
]]

local M = { P = {} }

function M.P.init(env)
  env.tab_enabled = true
end

function M.P.func(key, env)
  if key:release() or key:repr() ~= "Tab" then return 2 end -- kNoop
  local ctx = env.engine.context
  if not ctx:is_composing() then return 2 end
  local cand = ctx:get_selected_candidate()
  if not cand then return 2 end
  local comment = cand.comment
  if not comment or comment == "" then return 2 end
  env.engine:commit_text(comment)
  ctx:clear()
  return 1 -- kAccepted
end

return M
