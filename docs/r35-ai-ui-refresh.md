# r35 本地 AI：白色极简界面 · 隐藏式长期记忆 · 对话历史 · 远程模型目录

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r34`（commit `0f9d63b`）

本轮按用户反馈继续打磨本地 AI 桌面应用：界面改为默认白色极简风，长期记忆/学习全部转入后台，
主窗口不再提供任何设置入口；新增完整的对话历史保存与切换；消息支持复制/剪切/粘贴并给 AI
回复加了清晰边框；模型目录不再写死在程序里，改为联网自动同步并带离线缓存。

---

## 1. 界面与交互

### 默认白色极简

- 默认主题改为 **暖阳白**：窗口背景 `rgb(244,246,249)`，面板/卡片/输入框纯白 `#FFFFFF`，
  文字深灰，边框浅灰，强调色为品牌红。`load_saved_theme()` 现在固定返回 `AppTheme::Dawn`
  （仅保留 `EZHOU_AI_THEME` 环境变量作为排查/截图用的隐藏开关）。
- **删除主题选择器**和主题持久化（`ui.json`、`save_theme` 均移除），不再有用户可见的设置项。
- 顶栏压缩为一行：logo + 应用名 + 右侧「历史」「模型管理」「新建对话」三个按钮；
  去掉了第二行的硬件/模型/学习状态芯片、副标题，以及输入框上方的“CPU 推理/GPU 加速”角标。
  诊断信息仍在 `ezhou-ai hardware` / `ezhou-ai doctor` 和模型管理窗口里可查。
- 欢迎页只保留 logo、标题、一句副标题和 4 个办公示例按钮；删除了大段说明文字和
  “当前模型 / 主题”信息行。没有可用模型时只显示一个「选择模型」按钮。
- 模型管理窗口：保留按硬件推荐的卡片、进度条、暂停/继续等必要控件；标题行显示
  “模型目录 <版本> · 已同步/离线缓存”，右侧「检查更新」；硬件芯片+内存/显存一行可查。

### 记忆/设置入口全部隐藏

- 主窗口删除「记忆与学习」按钮、记忆窗口（`memory_window`）、“本地学习已开启”芯片；
  `show_memory / memory_items / memory_analysis / learn_enabled / usage_insights` 等状态字段一并删除，
  `handle_bridge_event` 中对应的 `memory` / `learning` / `usage_insights` 消息处理也移除。
- 后台仍然自动运行：长期记忆提取、`save_memory`/`recall_memories` 工具、习惯与办公分析。
  后台默认值改为 `"learn_habits": true` 且 `"usage_insights": true`，**无任何用户可见开关**；
  KDE 使用记录仍然只读取聚合后的**应用启动次数**（不读窗口标题、输入内容、剪贴板或文件内容），
  且只保存在本机 `~/.local/share/ezhou-ai/profile.json`。管理员仍可通过隐藏配置项关闭，
  但界面不再提供设置。命令行 `ezhou-ai memory ...` / `habits` 保留为管理员/排查工具。
- 附件窗口（选择本地文件）与模型管理窗口是操作对话框，不属于“设置项”。

### 对话内容复制 / 剪切 / 粘贴 + AI 回复边框

- 用户消息和 AI 回复正文都从只读 Label 改为 **可编辑的多行 `TextEdit`**（无边框、主题文字色）：
  - 可用鼠标拖选文本，`Ctrl+C` 复制、`Ctrl+X` 剪切、`Ctrl+V` 粘贴，编辑后改动会立即写回
    当前会话并保存到历史文件；
  - 每条用户消息与 AI 回复旁都有「复制」小按钮（`ctx.copy_text`）；
  - 全局 `style.interaction.selectable_labels = true`，临时提示/工具卡片等 Label 也能选中复制。
- **AI 回复有清晰边框**：AI 最终回复和流式生成中气泡均为 `Frame::new().fill(card).stroke(1px, border)`
  的圆角卡片；用户消息保持淡品牌色底 + 1px 边框，二者层次清晰。
- 正在流式生成的文本用 Label（可选中但不可编辑，避免与流式追加冲突）；完成后自动变成可编辑 TextEdit。

## 2. 对话历史

- 新增 `Conversation { id, title, created_at, updated_at, messages }`，全部会话保存在
  `$XDG_DATA_HOME/ezhou-ai/conversations.json`（默认 `~/.local/share/ezhou-ai/conversations.json`）。
- 消息序列化保留 user / assistant / tool（含调用参数与结果）/ notice / error；流式 partial 在写入时
  存为 assistant。用户消息、AI 最终回复、工具结果、消息编辑都会触发保存；发送首条消息时用
  前 24 个字符生成会话标题。
- 顶栏「历史」打开「对话历史」窗口：列出每个会话的标题、消息条数、距上次更新的时间
  （刚刚 / N 分钟前 / N 小时前 / N 天前）；可「打开」「删除」或「新建对话」。
- 启动时自动恢复最近更新的会话并展示；bridge `ready` 后把该会话的 user/assistant 上下文发给
  后端（新增 `{"type":"load","messages":[...]}`，后端重建 system prompt + 最近 60 条历史）。
- 「新建对话」：保存当前会话 → 新 id/空消息 → 向后端发送 `reset` 清空模型上下文；
  「打开」历史会话：保存当前 → 加载该会话消息并发送 `load` 恢复上下文，继续发送时保持连续。
- 忙时禁止切换/新建并给出提示，避免流式回复串到别的会话；所有线程/切换操作都在会话锁内。

## 3. 远程模型目录（取代硬编码列表）

- **删除** `ezhou-ai` 中的固定 `MODEL_CATALOG` 大字面量；目录以 JSON 文档形式维护在本仓库
  `models/catalog.json`（schema 1、version、updated、models）。当前版本 `2026.12.26-r35`，
  含 Qwen2.5 0.5B / 1.5B / 3B 三个条目（含 size、sha256、内存/显存要求、版本说明等）。
- 自动获取（`_sync_catalog`）：依次尝试
  1. `https://api.github.com/repos/cnwd2004/ezhou-linux/contents/models/catalog.json?ref=r35`
     （GitHub contents API，Accept raw；国内网络可用；也兼容被代理转成 base64 的响应）；
  2. `https://cdn.jsdelivr.net/gh/cnwd2004/ezhou-linux@r35/models/catalog.json`；
  3. `https://raw.githubusercontent.com/cnwd2004/ezhou-linux/r35/models/catalog.json`。
  可用 `EZHOU_AI_CATALOG_URL`（逗号分隔多个）或隐藏配置 `catalog_url` 覆盖。
- 缓存与离线：成功结果缓存到 `$XDG_CACHE_HOME/ezhou-ai/models-catalog.json`（带 fetched_at/source/
  version）。TTL 6 小时；缓存未过期不再联网。联网失败、超时或返回损坏 JSON 时保留上一个良好缓存，
  在 `catalog.error` / 模型窗口的一行小字里说明；`models --json --offline` 完全不联网。
- 校验：`_normalize_catalog` 检查 schema、`models` 是否存在、每条必须有 label/repo/file/
  sha256(64 位十六进制)/size>0；缺字段/格式错误的条目进入 `rejected` 列表被丢弃；全部无效视为失败。
- 版本检测：`catalog.version` 与当前缓存比较，变化时 `catalog.updated=true`，UI 显示「发现新版本」。
  硬件兼容性仍由 `model_recommendation()` 按本机 CPU/RAM/显存/磁盘给出推荐/可用/不推荐/磁盘不足，
  **不阻止**用户下载任何模型。
- `ezhou-ai models [--json] [--refresh] [--offline]`：`--json` 现在带 `"catalog"` 元数据
  （version/source/fetched_at/from_cache/updated/error/rejected/available）；`--refresh` 强制联网；
  `--offline` 只用缓存。`_bootstrap_catalog()` 在 main 启动时仅读本地缓存/测试覆盖文件，不联网。
- 测试用 `EZHOU_AI_MODEL_CATALOG_FILE` 仍然可注入小模型目录（用于下载/命令构造测试）。

## 4. 自动化验证（开发机）

| 命令 | 结果 |
| --- | --- |
| `node --test tests/test_desktop_config.mjs tests/test_software_center.mjs tests/test_local_ai.mjs tests/test_ai_desktop.mjs tests/test_ai_advanced.mjs` | **67 tests / 59 passed / 8 skipped（Windows 上既有 POSIX-only 跳过）/ 0 failed** |
| `cargo test --locked --manifest-path desktop/ezhou-ai/Cargo.toml` | **4 passed**（原有 3 项 + 会话序列化/标题回归） |
| Windows release `ezhou-ai-desktop.exe --self-test` | `composer_input=ok ime_sequence=ok`、`themes=4 contrast=ok`，退出码 0 |
| 真实远程目录同步（api.github.com contents 接口，ref=r35） | `models --json --refresh` 约 0.9 s 获取 `version=2026.12.26-r35`，3 个模型，`from_cache=false` |

新增/更新测试覆盖：

- `tests/test_ai_advanced.mjs` 新增 **remote model catalog** 测试（本机可切换内容的 HTTP 服务）：
  首次 HTTP 拉取 + 版本上报；TTL 内第二次调用不再发请求；远端升版并删除一个模型 + 加入一个缺字段的
  坏条目 → `version` 更新、`updated=true`、`rejected=["broken-entry"]`、坏条目与删除的模型都不在列表；
  停掉服务器后 `--refresh` 失败但缓存里的 2 个模型仍可用且 `from_cache=true`、`error` 有说明；
  `--offline` 不联网、版本仍为缓存版本；服务端返回损坏 JSON 不破坏缓存（仍是 2026.02.test）。
- `tests/test_ai_desktop.mjs` 新增/改写：默认白色主题、没有主题选择器/保存主题代码、没有
  `show_memory`/「记忆与学习」/`memory_window`/`set_usage_insights`/`set_learning` 等 UI 入口和字段；
  用户与 AI 正文均为可编辑 `TextEdit`，有「复制」按钮与 `copy_text`；AI 卡片有边框；
  会话持久化函数、`load`/`reset` 协议、`turn_end` 保存、标题生成、历史窗口字段；
  模型目录远端函数与 CLI 参数、目录 JSON 校验（3 条、sha256 格式、size>0）。
- 原 r34 的硬件检测、下载暂停/续传、MCP、附件、长期记忆自动提取等测试全部保持通过。

## 5. 真实虚拟机验证

（构建完成后补入：r35 ISO 在 VirtualBox 中的启动、界面截图、分辨率切换等结果。）
