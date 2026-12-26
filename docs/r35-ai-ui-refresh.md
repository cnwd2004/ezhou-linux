# r35 本地 AI：原型化界面 · 隐藏式长期记忆 · 对话历史 · 远程模型目录 · 本地知识库

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r34`（commit `0f9d63b`）

本轮按用户需求与多轮原型反馈改造本地 AI 桌面应用：界面按用户提供的原型图重排（左历史侧栏 +
顶部标题栏 + 居中对话区 + 列内底部输入卡片），新增可保存/切换/续聊的对话历史、长期记忆全部转入
后台不再出现在界面、消息可复制剪切粘贴、模型目录改为联网自动同步并带离线缓存，并新增
「知识库」让本地模型通过用户积累的资料越用越懂用户的业务。最终提交 `d60ab2d`。

---

## 1. 界面（对照原型图）

### 整体布局

- **左侧边栏**（236 px，浅灰白底）：
  - 顶部：印章 logo（按原始宽高比缩放）+「本地 AI」；
  - 圆角描边「＋ 新建对话」按钮；「搜索对话」输入框（按标题实时过滤）；
  - 对话历史按「今天 / 更早」分组，当前对话高亮（浅红底 + 红字），每条右侧有「×」删除；
  - 底部固定导航：「知识库」「模型管理」「设置」。
- **顶部栏**（当前聊天列上方）：左侧当前对话标题；右侧模型胶囊（未选时显示「选择模型 ⌄」，
  红色描边/浅红底）和「···」更多（打开设置）。**顶部不再有“图片”按钮**（见下）。
- **对话区**（中央，白底）：
  - 欢迎页：印章 logo、标题、副标题、4 个办公示例按钮、未选模型时的「选择模型」；
  - **用户消息**：右侧薰衣草色无边框圆角气泡 + 右侧头像图片（`branding/generated/user-avatar.png`，
    程序内嵌，128×128 圆角渐变底白色「我」字）；
  - **AI 回复**：左侧印章小图标 + 白色圆角卡片，**1 px 浅灰描边**、右下角无边框「复制」；
    去掉 r34 的整框灰色硬边与红色竖条，和原型一致但更轻；
  - 气泡高度贴合内容：正文 `TextEdit` 设 `desired_rows(1)`（egui 多行编辑框默认 2 行导致单行
    提问气泡过高——用户反馈后已修复）；长文本自动换行/滚动；
  - 流式生成中同样是 AI 卡片（转圈 +「正在生成…」+ 实时正文），完成后转为可编辑正文。
- **底部输入区**（**位于对话列内部**，与消息区同宽、同左右边距；不再横跨侧栏）：
  - 白色圆角 18 px 卡片，1 px 浅灰描边 + 柔和投影（`Shadow{offset:[0,3],blur:14,alpha:16}`）；
  - 上方附件芯片（文件名 · 类型 · 字符数 / 图片尺寸，悬停预览，× 移除），解析中/失败有状态；
  - 多行输入框占满整行，占位文字「输入问题，可上传 PDF、Word、Excel、图片或代码文件…」；
  - 底部一行左侧「＋ 附件」（打开添加附件窗口，支持拖放文件）、「× 清空输入和附件」；
    右侧「本地模型」「上下文 4K」两个只读小标签 + 圆形强调色「↑」发送按钮；
  - 状态/思考提示在卡片上方一行（转圈 + 文字）。
- **设置窗口**（用户反馈“设置个我也可以”后恢复）：侧栏「设置」或顶栏「···」打开，
  4 套配色可选：深空黑 / 暖阳白（默认）/ 海盐蓝 / 松林绿，点击立即应用并记住到
  `$XDG_CONFIG_HOME/ezhou-ai/ui.json`。**只有主题这一项**；对话历史、本地记忆、学习、知识库
  都是自动运行，没有其他可配置项。
- **模型管理窗口**：保留硬件推荐卡片、进度/速度/预计时间、暂停/继续/取消、检查更新。

### 两层配色

- `Palette` 每套主题增加 `user_bubble`：Dawn 为薰衣草色 `rgb(238,240,251)`，深色三套为各自的
  暗色蓝紫调；AI 卡片用 `panel`（Dawn 为纯白）+ `border`；`bg` 为浅灰 `rgb(244,246,249)`。

### 已按反馈修正的细节

| 反馈 | 处理 |
| --- | --- |
| Logo 图片大小不正常、被扭曲 | 印章原图 286×512（竖版），r35 早期把 logo 塞进 30×30/72×72/22×22 正方框 → 纵向拉伸。新增 `logo_size_for_height()` / `logo_texture()`，保持原始宽高比缩放（高度 22/30/64 等，宽度按比例）；加 Rust 单元测试与静态 UI 测试 |
| 提问气泡边框太高，不符合原图 | `egui::TextEdit::multiline` 默认 `desired_rows = 2`，单行提问被撑成两行高。用户与 AI 的正文 TextEdit 均设 `.desired_rows(1)`，长文本自动增高 |
| 底部输入框位置不对，没参考原型 | 之前 `Panel::bottom` 在根 Ui 上创建，输入卡片横跨整窗（压在侧栏下方）。改为在 `chat_panel` 的中央 Panel 内调用 `self.composer(ui)`（`Panel::bottom(...).show(ui, …)`），输入区与消息区同宽、底部对齐、与原型一致 |
| 附件的图片还跑上去了 | 顶栏的「图片」按钮删除；附件入口只保留在输入卡片底部一行「＋ 附件」，符合原图把附件动作放在输入框下方左侧的位置 |
| 想要“设置” | 新增「设置」窗口（侧栏底部 + 顶栏更多），可切换 4 套主题并持久化；默认仍为白色 |
| 原 r35 的主界面“记忆与学习”/主题按钮等被移除后又要求可配置 | 记忆/学习仍然**完全隐藏在后台上**（界面没有任何开关、按钮或窗口）；只有“主题”变成设置项 |

### 仍然保留的“无设置”原则

- 长期记忆（`memories`）、习惯/办公分析（`analysis`）、`save_memory` / `recall_memories` 工具、
  KDE 应用使用次数统计（仅聚合次数）全部**自动后台运行**，主界面无入口、无开关；
  管理员仍可用隐藏配置 `learn_habits`/`usage_insights`/`incognito` 或 CLI `ezhou-ai memory`、
  `habits` 管理，但普通用户看不到这些设置。
- 附件「添加附件」窗口与「模型管理」窗口是操作面板（选择文件、下载模型），不是设置项。

---

## 2. 对话历史（保存 / 新建 / 切换 / 上下文恢复）

- 桌面端 `Conversation { id, title, created_at, updated_at, messages }` 全部保存在
  `$XDG_DATA_HOME/ezhou-ai/conversations.json`（默认 `~/.local/share/ezhou-ai/conversations.json`）。
  user / assistant / tool（参数+结果）/ notice / error 都序列化；流式 partial 以 assistant 保存。
- 启动自动恢复最近更新的会话；首条用户消息前 24 字作为标题；每次发送、完成、编辑都保存。
- 侧栏按「今天 / 更早」分组列出，支持搜索标题、点击切换、× 删除；「新建对话」保存当前后新建空会话。
- **上下文恢复**：新增 bridge 消息 `{"type":"load","messages":[{"role":..,"content":..}]}`，后端用
  system prompt + 最近 60 条 user/assistant 历史重建模型对话；启动 `ready` 后、切换历史后都会发送；
  「新建对话」发送 `reset` 清空后端上下文。忙时禁止切换/新建并提示。
- 侧栏/顶栏在 r35 最终版本中取代了 r34 的「历史」按钮+弹出窗口（`history_window` 函数已不再被
  调用，代码保留但可清理）。

---

## 3. 消息复制 / 剪切 / 粘贴

- 用户与 AI 的正文都是可编辑多行 `TextEdit`（无边框、主题文字色）：可拖选、`Ctrl+C` 复制、
  `Ctrl+X` 剪切、`Ctrl+V` 粘贴；改动立即写回消息并保存到会话历史（`changed` → `persist_conversations`）。
- 每条 AI 回复右下角、用户气泡旁均有无边框「复制」按钮（`ctx.copy_text`）。
- 全局 `selectable_labels = true`，提示/工具/知识库文本等 Label 也可选中复制。

---

## 4. 远程模型目录（不再硬编码）

- 删除 `ezhou-ai` 里的固定 `MODEL_CATALOG` 字面量；目录维护为本仓库 `models/catalog.json`
  （schema 1、version `2026.12.26-r35`、updated、models[]，当前 Qwen2.5 0.5B/1.5B/3B，
  含 label/params/version/description/min_ram/recommended_ram/min_vram/repo/file/size/sha256）。
- `_sync_catalog()` 依次尝试：
  1. `https://api.github.com/repos/cnwd2004/ezhou-linux/contents/models/catalog.json?ref=r35`
     （GitHub contents API + `application/vnd.github.raw`，国内网络可达；兼容 base64 包装响应）；
  2. `https://cdn.jsdelivr.net/gh/cnwd2004/ezhou-linux@r35/models/catalog.json`；
  3. `https://raw.githubusercontent.com/cnwd2004/ezhou-linux/r35/models/catalog.json`。
  可用 `EZHOU_AI_CATALOG_URL`（逗号分隔）或隐藏配置 `catalog_url` 覆盖。
- 校验 `_normalize_catalog()`：schema、models 存在、每条必须 label/repo/file/sha256(64 hex)/size>0，
  不合格条目进入 `rejected`；全部无效视为失败。
- 缓存 `$XDG_CACHE_HOME/ezhou-ai/models-catalog.json`，TTL 6 小时；`version` 变化置
  `updated=true`（UI 显示「发现新版本」）；`models --refresh` 强制联网、`--offline` 只用缓存；
  联网失败/超时/JSON 损坏保留上一个良好缓存并在 `catalog.error` 说明。
- `models --json` 增加 `catalog` 元数据（available/source/version/fetched_at/from_cache/updated/
  error/rejected），模型兼容性仍由 `model_recommendation()` 按 CPU/RAM/显存/磁盘给出，不阻止下载。
- 模型管理窗口标题行显示「模型目录 <版本> · 已同步 / 离线缓存」，右上「检查更新」触达 `--refresh`。
- 实测：`models --json --refresh` 约 0.9 s 成功获取 `2026.12.26-r35`（api.github.com 源）。
- 测试：本机可切换内容的 HTTP 服务验证首次拉取、TTL 内不重复请求、升版/新增坏条目被拒、
  断网后 `--refresh` 失败但缓存可用、`--offline` 不联网、损坏 JSON 不破坏缓存。

---

## 5. 本地知识库（用户新增需求：“越用越聪明”）

- **CLI**：`ezhou-ai knowledge add <file...> [--json]` / `list` / `search <词>` / `remove <id|文件名>` /
  `clear`。
- **索引**：`knowledge add` 复用 `extract_file()`（PDF/Word/Excel/文本代码/图片 OCR），
  保存到 `$XDG_DATA_HOME/ezhou-ai/knowledge/index.json`（id=路径 sha1 前 12 位，name/kind/path/added/
  chars/chunks）。分块 `_knowledge_chunks()`：空白折叠后按 700 字符切块、100 字符重叠，
  单文件最多 300000 字符；同一路径重复添加会替换旧条目，不重复。
- **检索**：`knowledge_search(query, limit=4)` 用中文二元组 + 英文/数字词匹配所有块，
  按命中词比例与块长度打分排序；`knowledge_context(query, limit=3, max_total_chars=2400)` 生成
  「本地知识库摘录（来自用户之前添加到本机的资料，仅供回答时参考）：[1]《文件名》：…」。
- **自动注入**：`_system_prompt(config, query)` 在习惯/记忆之后拼接知识库摘录；GUI bridge 每轮
  用 `_system_prompt(config, user_text)` 重建 system、`ask`/`chat` 的 `run_agent` 也用
  `user_prompt` 重建 → 每次提问自动带上最相关的资料片段，**不需要用户手动选文件**。
  无关问题不会带入摘录（测试覆盖）。
- **桌面 UI**：侧栏「知识库」打开窗口：说明文字、「输入文件路径」+「加入知识库」按钮、
  已收录数量、每份资料的名称/类型/字符数/段数/「移除」；后台线程调用
  `ezhou-ai knowledge list --json` 与 `knowledge add <path> --json`，结束后刷新并在对话里提示
  “已加入知识库：xxx”。**只在本机解析保存，不上传**；对话里临时附加的文件只用于当次，加入知识库
  的资料会长期参与后续回答。
- 默认不带任何资料（知识库为空），不会预先塞入文档。

---

## 6. 测试

| 命令 | 结果 |
| --- | --- |
| `node --test tests/test_desktop_config.mjs tests/test_software_center.mjs tests/test_local_ai.mjs tests/test_ai_desktop.mjs tests/test_ai_advanced.mjs` | **70 tests / 62 passed / 8 skipped（Windows 既有 POSIX-only 跳过）/ 0 failed** |
| `cargo test --locked --manifest-path desktop/ezhou-ai/Cargo.toml` | **5 passed**（输入/主题对比度/JSON 解析/会话序列化/logo 宽高比） |
| Windows release `ezhou-ai-desktop.exe --self-test` | `logo=286x512 pixels=585728 cjk_font=ok` / `composer_input=ok ime_sequence=ok` / `themes=4 contrast=ok`，退出码 0 |

- `tests/test_ai_advanced.mjs`（10 项）新增 **local knowledge base** 测试：加入文本→检索→
  `ask` 的系统提示包含「本地知识库摘录」和相关句→无关问题不包含→重复添加不重复→remove/clear。
- `tests/test_ai_desktop.mjs`（18 项）新增/更新：默认白色主题、设置窗口+主题持久化、侧栏
  （品牌/新建/搜索/今天更早分组/底部导航）、顶栏、无「记忆与学习」等入口、用户头像图片、
  气泡 `desired_rows(1)`、输入卡片在 chat_panel 内创建、顶栏无「图片」按钮而输入区有「＋ 附件」、
  远程目录函数/元数据/校验、知识库窗口与事件、logo 宽高比等。
- 已有的硬件检测、Vulkan 选路、下载暂停/续传、MCP、附件提取、长期记忆自动提取等 r33/r34
  测试全部保持通过；`verify.sh` 增加 `_sync_catalog` 检查。

## 7. 真实虚拟机验证（VirtualBox，2 vCPU / 4 GB / VMSVGA，r34 ISO 上换装 r35 二进制）

说明：最终 r35 ISO 构建完成后另做一次整盘启动复核；以下为开发过程中在测试 VM（7454）里对最终
r35 二进制的实际界面验证。

| 场景 | 结果 / 证据 |
| --- | --- |
| 原型布局欢迎页（1280×800） | `docs/test-evidence/r35-vm-sidebar-welcome.png`：左侧栏 logo/新建/搜索/历史/底部三导航；顶栏标题+模型胶囊；输入卡片在聊天列内 |
| 对话界面 | `r35-vm-chat-prototype.png`：用户薰衣草气泡+头像、AI 白底描边卡片+复制、输入卡片同列底部 |
| 1024×768 | `r35-vm-1024x768-prototype.png`：侧栏/对话/输入区仍完整可用，气泡自适应宽度 |
| 气泡高度修复 | `r35-vm-compact-bubbles.png`（模型窗口打开时也可看到后方压缩后的单行气泡）、`r35-vm-chat-prototype.png`：单行提问气泡一行高 |
| 1600×900 | 原型化前的早期版本在 1600×900 / 1280×800 / 1024×768 做过布局截图（`r35-vm-1600x900-welcome.png` 等）；原型化后的布局在 1280×800 与 1024×768 实测（本表前两行），1600×900 未在原型布局上再截 |
| 模型管理自动网络拉取 | 首次 `models --json --refresh` 真实联网成功（api.github.com）；VM 中用缓存离线启动显示「模型目录 2026.12.26-r35 · 离线缓存」与「检查更新」 |
| 知识库窗口 | `r35-vm-knowledge-base.png`：加入 `/tmp/kb.txt` 后显示「已收录 1 份资料」、kb.txt · text · 112 字符 · 1 段 |
| 知识库自动注入 | 提问 “what is the quarterly sales target” 后测试桩日志 `messages=8 roles=system,user,assistant,user,assistant,user,assistant,user kb=yes`（`r35-vm-kb-injected-log.png`），此前未加入时为 `kb=no` |
| 历史会话 | 侧栏列出新对话/hello first chat/second chat topic；点选 hello first chat 恢复其 4 条消息并显示「已切换到历史对话」；fake 服务日志显示后续请求 `roles=system,user,assistant,user`（重启后加载上下文成功） |

未验证/限制：测试用的模型回复来自本机 OpenAI 兼容**测试桩**（回显问题），用于验证界面与
上下文/知识库注入链路，不代表真实模型质量；发布前需在带真实模型的环境确认回答效果。
知识库检索为轻量词频/二元组匹配（非向量嵌入检索），资料很多或语义相近时需要进一步评估。

## 8. 构建产物

（r35 ISO 构建完成 / 校验后填写。）


## 9. 真实联网发现最新模型（第二次反馈后新增）

用户反馈“还是没有实时更新匹配最新的大模型”后，模型目录加入**实时发现**：

- `_discover_remote_models()`：从 `https://hf-mirror.com/api/models?filter=gguf&sort=downloads&direction=-1&limit=100`
  拉取 hf-mirror 热门 GGUF 榜单（`EZHOU_AI_DISCOVERY_URL` 可覆盖或设为 `off` 关闭），对每个候选仓库调用
  `tree/main?recursive=true` 读取文件清单，只接受**单文件、顶层、Q4_K_M** 的 GGUF：排除分片
  (`-00002-of-00002`)、`mmproj`、`imatrix`、`MTP/`、LoRA 等辅助文件，校验 `lfs.oid` 为 64 位
  SHA-256，并读取真实字节数。
- **硬件适配**：先用参数估算大小（参数 × 0.72 GB）与 `min(本机内存 × 0.85, 默认 8 GB)` 对比，
  不适配本机的仓库不会去请求文件清单；取到文件后再次用真实大小 `≤ allowed_mb × 1.05` 过滤。
  过滤掉 "uncensored / abliterated / heretic / nsfw / encoder / transcribe / image / vision" 等
  非办公聊天或非安全内容仓库。
- 发现到的模型合并进目录并缓存：`discovered: true`，`version` 变为 `<curated>+liveN`，
  `catalog.discovered=N`；每个模型带 `label/params/version（最新发现 · GGUF · Q4_K_M · 日期）/
  description（来源、下载量、收藏数）/min_ram_mb/recommended_ram_mb/min_vram_mb/repo/file/size/sha256`；
  UI 在模型卡上显示「最新发现」徽章，窗口标题行显示「自动发现 N 个最新模型」。
- **稳健性**：榜单/单个 tree 请求失败不会破坏精选目录；遇到 HTTP 429（Too Many Requests）立即停止
  后续 tree 请求并把原因写入 `catalog.discovery_error`；离线时使用缓存（含已发现的模型）。
  实测：限流恢复后 `models --json --refresh` 19.5 s 返回 9 个模型（3 个精选 + 6 个最新发现：
  Ornith 1.5 9B、Qwen3.5 9B、Qwen3.5 4B、MiMo V2.6 Distill Qwen 9B、Qwen3 4B Instruct 2507、
  Ornith 1.0 9B），版本 `2026.12.26-r35+live6`、`discovery_error` 为空；此前限流时则在
  2.6 s 内回退到 3 个缓存的精选模型并在 `discovery_error` 说明 429。
- 测试：`tests/test_ai_advanced.mjs` 新增 “live discovery” 测试（本机 mock HF 榜单 + tree 服务）：
  4 GB 内存下接受 Qwen3-4B / Qwen3.5-2B / Qwen3.5-4B，跳过 35B（不请求它的 tree）、9B、
  Uncensored；校验文件名、SHA-256、`discovered`、`版本+live3`；离线缓存保留发现项；
  429 时回退到精选 3 个并在 `discovery_error` 中包含 “429”。总数 74 tests / 66 passed / 8 skipped。
- **界面去重**：模型窗口标题已是「模型管理」后，内容区顶部又重复了一个 18 号粗体「模型管理」标题；
  已删除窗口内重复标题（只保留标题栏的一个），测试断言不再出现该重复标签。
