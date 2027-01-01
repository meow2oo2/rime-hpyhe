-- @nullmeow 开心小鹤 https://github.com/nullmeow/rime-hpyhe
--[[
eng_comment.lua —— 拆分「单词|中文释义」候选文本，并按 eng_comment 开关显示释义

挂载方式（注意：本文件直接 return 函数，schema 里不要加 *filter）：
  filters:
    - lua_filter@*eng_comment
    - lua_filter@*word_autocaps*filter
    - uniquifier

码表 ecdict.dict.yaml 每词单行：
  text   = 单词|中文释义
  code   = 单词
  weight = 原单词权重

行为：
  * 把「单词|释义」拆成候选文本 = 单词，comment = 释义；
  * eng_comment 关闭时 comment 置空；
  * 不含 | 的候选（echo、日期、计算器、金额大写等）原样放行。
]]

return function(input, env)
  local show = env.engine.context:get_option("eng_comment")
  for cand in input:iter() do
    local text = cand.text
    local pos = text:find("|", 1, true)
    if pos and pos > 1 and pos < #text then
      local word = text:sub(1, pos - 1)
      local gloss = text:sub(pos + 1)
      yield(ShadowCandidate(cand, cand.type, word, show and gloss or ""))
    else
      yield(cand)
    end
  end
end