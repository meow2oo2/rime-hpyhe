# 开心小鹤 · Rime 方案

以官方小鹤音形（清风 v1.26.9c）为基础的 Rime 音形方案：四码定长、顶屏上屏、多模式注释、拼音叠字与字根反查、可独立开关的扩展词库、简繁转换，并附带拼音与英文两套辅助方案。

## 方案组成

| 方案 | schema | 说明 |
|---|---|---|
| 小鹤音形 | `flypy.schema.yaml` | 主方案，音形码四码输入 |
| 袖珍拼音 | `pinyin.schema.yaml` | 全拼兜底方案，`cn_dicts/pinyin_simp` 极简词库 |
| 双解英文 | `english.schema.yaml` | 英文单词、中文释义、大小写自动转换 |

## 一、输入规则

### 编码与顶屏

- 单字：双拼 + 首形 + 末形，四码定长。
- 词组：二字词取首字声韵 + 末字声韵；三字词取前两字首码 + 末字声韵；四字词取四字首码；五字及以上取前三字首码 + 末字首码。
- 第 4 码落下且该码候选唯一时自动上屏；非唯一时第 5 码顶首选并输入下轮编码。

完整的编码规律、二字词三简与随心码说明、词库分层及同码顺序见 [docs/flypy-rules.md](docs/flypy-rules.md)。

```yaml
max_code_length: 4
auto_select: true
auto_select_pattern: ^;.$|^[a-z]{4}$
auto_clear: max_length
```

### 引导键

| 输入 | 功能 | 实现 |
|---|---|---|
| `ok` + 部件拼音 | 拼音叠字反查 | 原生 `reverse_lookup_translator`（`aux` 字典） |
| `ob` + 键位 | 部件部首表 | `lua/flypy_lookup.lua` |
| `oz` + 键位 | 小字字根表 | `lua/flypy_lookup.lua` |
| `oa` + 键位 | 两表合查（去重） | `lua/flypy_lookup.lua` |
| `` ` `` | 万能键，四码通配 | `lua/flypy_wildcard.lua` |
| `;f` | 重复上屏上一候选 | `history_translator` |
| `/` 或 `o` 引导 | 日期、时间、农历、节气、节日 | `lua/shijian.lua` |
| `R` + 数字 | 金额数字大写 | `lua/number_conversion.lua` |
| `V` | 表达式计算器 | `lua/super_calculator.lua` |

## 二、开关

| 开关 | 状态 | 说明 |
|---|---|---|
| `ascii_mode` | 中文 / 英文 | 中英切换 |
| `ascii_punct` | 中标 / 英标 | 标点形态 |
| `full_shape` | 半角 / 全角 | 全半角形态 |
| `s2s` `s2t` `s2hk` `s2tw` | 简体 / 通繁 / 港繁 / 臺繁 | 简繁单选组 |
| `comment_*` | 注释关 / 拼音 / 注音 / 全码 / 短码 / 简拆 / 细拆 | 注释单选组 |
| `ext_full_code_words` | 关 / 开 | 全码词 |
| `ext_full_code_chars` | 关 / 开 | 全码字 |
| `ext_rare_chars` | 关 / 开 | 生僻字 |
| `ext_rare_ext` | 关 / 开 | 生僻字扩展 |
| `eng_comment` | 无释义 / 释义 | 英文中文释义 |

- 上述 `comment_*` 注释组为单选组。
- 四个 `ext_*` 可同时开启，对应词库首次开启时加载，之后常驻；开启 `ext_rare_ext` 会自动包含 `ext_rare_chars` 的基础生僻字，两者同开不重复加载。
- `Tab` 有注释时上屏当前候选注释，无注释时保持原有按键行为。

## 三、注释开关

`lua/flypy_comment.lua` 按注释单选组为单字候选生成注释：

| 模式 | 内容 | 数据源 |
|---|---|---|
| 拼音 | 带调拼音 | 候选对应单字读音 |
| 注音 | 台湾官方注音 | `flypy.reverse.zhuyin` |
| 全码 | 完整音形码 | `flypy.reverse.code` |
| 短码 | 全码后两位鹤形码 | `flypy.reverse.code` |
| 简拆 | 首末字根 | `flypy.reverse.chaifen` |
| 细拆 | 拆分串 | `flypy.reverse.chaifen` |

首次使用任一注释模式时一次加载三张反查表并常驻，模式切换或切到“注释关”不重读文件；字根反查与 `ok` 拼字候选不加注释。

## 四、扩展词库

`lua/flypy_ext.lua` 按开关首次开启时加载对应 `code → 字词` 表，加载后常驻，只响应完全匹配的四码编码：

| 开关 | 词库文件 |
|---|---|
| `ext_full_code_words` | `flypy_dicts/flypy.fullcode.words.dict.yaml` |
| `ext_full_code_chars` | `flypy_dicts/flypy.fullcode.chars.dict.yaml` |
| `ext_rare_chars` | `flypy_dicts/flypy.rare.dict.yaml` |
| `ext_rare_ext` | `flypy_dicts/flypy.rare.ext.dict.yaml`，同时包含 `rare` 基础表 |

候选质量：全码词 0.8、全码字 0.5、生僻字 -1、生僻字扩展 -2；仅开启 `ext_rare_ext` 时基础生僻字仍按 -1 计。

## 五、删除 / 屏蔽表

- 文件：`flypy_dicts/flypy.delete.dict.yaml`。
- 规则：`[删]` + `字词` + `编码`；编码写具体码仅该码下屏蔽，写 `*` 或留空则任意码屏蔽，码尾 `*` 可作前缀通配；`字词` 写 `*` 屏蔽整码。
- 操作：`Control+Delete` 在组词时删除高亮候选，非组词时屏蔽最近上屏文本。
- 由 `lua/flypy_delete.lua`（processor + filter）实现。

### iOS 元书中的保存与同步

iOS 元书把 Rime 文件分为「应用」和「键盘」两个镜像目录，键盘运行时 `get_user_data_dir()` 指向「键盘」目录（App Group 共享容器）。执行「重新部署」或「同步」时，元书会先按 `include_keyboard_rime_files.txt` 将命中的键盘文件复制回「应用」目录，再用「应用」目录整体回写「键盘」目录。删除表需按以下方式配置才能在 iOS 上正常保存：

1. 在系统设置中为元书键盘开启“完全访问”，否则键盘无法写入 App Group 目录。
2. 在元书「RIME」页面关闭「禁止复制键盘文件」（默认关闭）。
3. 在 `应用文件/RimeSharedSupport/include_keyboard_rime_files.txt` 添加一行正则，匹配 `/flypy_dicts/flypy.delete.dict.yaml`：

```regex
^/(?:.*/)?flypy_dicts/flypy\.delete\.dict\.yaml$
```

4. 修改后执行一次「重新部署」或「同步」。
5. 键盘中按 `Ctrl+Delete` 会立即写入键盘目录下的 `flypy_dicts/flypy.delete.dict.yaml`；重新「部署」或「同步」时，该文件按包含规则复制回「应用」目录并重新编译生效。若关闭「禁止复制键盘文件」开关或正则未命中，重新部署会用「应用」目录覆盖「键盘」目录，键盘中新增的删除记录会丢失。

官方说明：[元书 · 文件管理](https://ihsiao.com/apps/hamster/v3/docs/guides/file-manager/)。

## 六、其他组件

| 文件 | 作用 |
|---|---|
| `lua/shijian.lua` | 日期、时间、农历、节气、节日 |
| `lua/number_conversion.lua` | 数字 / 金额大写（`R` 引导） |
| `lua/super_calculator.lua` | 表达式计算（`V` 引导） |
| `lua/word_autocaps.lua` | 英文大写自动转换（processor + filter） |
| `lua/eng_comment.lua` | 英文候选拆分与释义显示 |

## 七、辅助方案

### 袖珍拼音

`pinyin.schema.yaml` 使用 `cn_dicts/pinyin_simp.dict.yaml`（袖珍简体极简词库，单字 17047、词 48078），作为不熟悉音形码时的兜底输入。

### 双解英文

`english.schema.yaml` 使用 `en_dicts/ecdict.dict.yaml`（ECDICT，约 7.4 万个词条）。

## 八、目录结构

```
.
├── flypy.schema.yaml          小鹤音形主方案
├── flypy.dict.yaml            主码表索引
├── pinyin.schema.yaml         袖珍拼音方案
├── pinyin.dict.yaml           拼音词典索引
├── english.schema.yaml        双解英文方案
├── english.dict.yaml          英文词典索引
├── shared.yaml                公共配置
├── default.custom.yaml        方案列表、菜单、开关记忆
├── flypy_dicts/               主码表、反查、扩展、删除表
├── cn_dicts/                  中文词典
├── en_dicts/                  英文词典
├── lua/                       过滤器、处理器、翻译器
├── opencc/                    简繁转换配置与词典
└── CHANGELOG.md               更新记录
```

完整更新记录见 [CHANGELOG.md](CHANGELOG.md)。

## 九、本地构建与打包

发布包从仓库源码生成，不修改仓库文件：

```bash
make build   # 生成 dist/rime-hpyhe.zip
make clean   # 清理 dist/
```

打包时会排除 `installation.yaml`、`user.yaml`、`*.userdb` / `*.userdb.*`、`sync/`、`build/`、`snapshots/`、除 `README.md` 和 `CHANGELOG.md` 外的 `*.md`、脚本与 CI 文件。GitHub Actions 会在推送 `main` 或手动触发时执行 `make build`，并替换 Release `rime-hpyhe` 的 `rime-hpyhe.zip` 附件。

## 鸣谢

- [小鹤音形](https://flypy.cc) — 方案与码表来源
- 小鹤音形_清风便携版 v1.26.9c（官方发行版）— `flypy.dict.yaml` 主体词库
- [kchen0x/rime-crane](https://github.com/kchen0x/rime-crane) — 整合包整理与参考配置
- [ryan00zou/rime-xhup](https://github.com/ryan00zou/rime-xhup) — 生僻字扩展码表
- [rime-pinyin-simp](https://github.com/rime/rime-pinyin-simp) — 袖珍简体极简拼音词库
- [ECDICT](https://github.com/skywind3000/ECDICT) — 英文释义数据
- [万象拼音](https://github.com/amzxyz/rime_wanxiang) — 日期、金额大写、计算器等 Lua 模块来源
- [Rime 输入法引擎](https://github.com/rime/librime) — 跨平台的输入法算法框架，四码定长、自动上屏、原生反查等配置支撑
- [OpenCC](https://github.com/BYVoid/OpenCC) — 简繁转换（Apache-2.0；`opencc/*.ocd2` 为官方发布词典）
