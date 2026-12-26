# r34 本地 AI 能力升级：GPU 加速、界面重构、模型下载管理、MCP、附件与长期记忆

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r33`（commit `b9d6640`）

本轮在 r32/r33 已完成的流式回复、CPU 线程固定、低内存提示与 Live 修复之上，按用户四项需求
（性能 / UI / 功能扩展 / 智能能力）完成实现与自动化验证。下文的“已验证”均指真实执行过
测试命令或有测试产物；未执行的场景会明确标注。

---

## 1. 性能：硬件自动识别 + Vulkan GPU 加速

### 实现

- `ezhou-ai` 新增 `detect_hardware()`：
  - CPU：`/proc/cpuinfo` 的型号 + 逻辑核心数（线程数 = min(核心数, 8)，可由配置 `threads` 覆盖）；
  - 内存：`/proc/meminfo`；
  - 显卡：`lspci -nn`（缺失时退回 `/sys/bus/pci/devices`，读取 class 0x03 的显示控制器）；
  - 显存：`/sys/class/drm/card*/device/mem_info_vram_total`（NVIDIA 可退回 `nvidia-smi`）；
  - Vulkan：对镜像内置的 Vulkan 版 `llama-server --list-devices` 做探测，过滤
    `llvmpipe / lavapipe / swiftshader / softpipe` 等软件光栅器，也不把 VirtualBox / VMware /
    QEMU 等虚拟显卡当作可用 GPU；
  - 自动选择：有真实 GPU 且 Vulkan 探测成功 → **Vulkan llama-server + 全部层卸载到 GPU**
    (`--n-gpu-layers 99`，可用配置 `gpu_layers` 调低)；否则 → CPU llama-server（不传 GPU 参数）。
  - 可用 `config.json` 的 `"backend": "cpu" | "vulkan" | "auto"` 或环境变量
    `EZHOU_AI_BACKEND=cpu` 强制指定；`vulkan` 不可用时明确给出原因并回退 CPU。
- `_run_server_foreground()` 按检测结果切换二进制、`LD_LIBRARY_PATH` 与参数；日志明确打印
  `加速=...（原因）`。
- 新增镜像组件（`0001-ezhou-packages.hook.chroot`）：`libvulkan1`、`mesa-vulkan-drivers`、
  `vulkan-tools`、`tesseract-ocr`、`tesseract-ocr-chi-sim`。
- `0170-ezhou-local-ai.hook.chroot` 同时安装 **llama.cpp b13368 的 CPU 版与 Vulkan 版**
  （后者来自官方 `llama-b13368-bin-ubuntu-vulkan-x64.tar.gz`，SHA-256
  `cf3808175fe69d93f2b5283a9585638603cb61a7b4e6bb7e03fc2f8994ebddd5`，与 API 返回的 digest 一致）；
  Vulkan 包下载失败时只告警并保留 CPU 版（不会破坏 ISO）。
- 新命令：
  - `ezhou-ai hardware [--json]`：CPU 型号/核心、内存、显卡、Vulkan 设备、所选后端与原因；
  - `ezhou-ai benchmark [--max-tokens N] [--json]`：对当前模型实测首字延迟、总耗时、
    生成 token 数、tokens/s（读取服务器返回的 `usage`，没有 usage 时标注为估算）。

### 验证

- `tests/test_ai_advanced.mjs`（8 项全部通过）：
  - 仅虚拟显卡 → `backend=cpu`、`accelerated=false`、不传 `--n-gpu-layers`；
  - 注入 RX 6500 XT + Vulkan 设备 → `backend=vulkan`、`gpu_layers=99`、选择
    `llama-vulkan/llama-server` 并带 `--n-gpu-layers 77`（测试里用 77 覆盖）、`--threads-batch 8`；
  - `backend=cpu` 配置强制 CPU；`EZHOU_AI_BACKEND=vulkan` 但无设备 → 回退 CPU 并给出原因；
  - `models --json` 的推荐会随内存/显存/磁盘变化（4 GB CPU VM：0.5B “可用”、1.5B/3B “不推荐”；
    16 GB + 8 GB 显存：三者均 “推荐（GPU 加速）”）；
  - 所有模型即使“不推荐/磁盘不足”仍可自由下载（只影响提示，不阻止下载）。
- 基准测试工具用本机合成 SSE 服务校验了计量逻辑，输出见
  `docs/test-evidence/r34-benchmark-instrumentation.json`（`completion_tokens=11`,
  `tokens_per_second=19.54`, `first_token_ms`, `total_ms=563`）。**这是计量自检，不代表 GPU 性能**。
- 未完成项（如实说明）：本轮没有在带真实独立显卡的 Linux 机器上跑 Vulkan 端到端推理对比
  （当前 VirtualBox 测试机只有 VMSVGA 虚拟显卡，按设计走 CPU 回退）。GPU 分支通过硬件覆盖
  文件做了参数与选路测试；真实 Vulkan 驱动加载需要在目标机器上执行
  `ezhou-ai hardware` 与 `ezhou-ai benchmark` 复核。

---

## 2. UI：窗口重构 + 4 套主题

- 新增 4 套可切换主题：**深空黑**（默认）、**暖阳白**（浅色）、**海盐蓝**、**松林绿**，
  每套有完整 `Palette`（背景/面板/卡片/文字/强调/成功/警告/危险/输入框/选区等）。
  `apply_theme()` 同时设置 egui 主题（明/暗）、`Visuals`、圆角、内边距与控件状态色。
- 主题选择器放在顶栏右侧（ComboBox：主题 · 深空黑）；切换立即生效并写入
  `$XDG_CONFIG_HOME/ezhou-ai/ui.json`（`{"theme":"ocean"}` 等），下次启动恢复；
  也可用 `EZHOU_AI_THEME=dawn|ocean|forest|midnight` 强制指定。
- 布局重构：
  - 顶栏：logo + 标题 + 右侧「模型管理 / 记忆与学习 / 清空对话 / 主题」；
  - 第二行状态芯片：**硬件加速状态**（`GPU 加速 · Vulkan · 设备（99 层）` 或 `CPU 推理 · N 线程`）、
    当前模型、本地学习开关状态；连接错误与“未选模型”提示保留并可按主题着色；
  - 欢迎页：4 个可点击的办公任务快捷示例（点击后填入输入框并聚焦，可编辑再发送）、
    “还没有本地模型，去下载一个”入口；
  - 对话区：用户气泡/助手回复/工具卡片/提示/错误全部改用主题色（不再写死灰色）；
    流式生成时头像旁显示转圈 + “鄂州品牌网 AI · 正在生成…”并持续追加正文，最终消息只显示一次；
  - 输入区：状态行（转圈在提示语同一行）+ 附件按钮 + 编辑框 + 强调色发送按钮；附件解析中/
    就绪/失败以芯片显示在输入框上方，可点“移除”；支持把文件直接**拖进窗口**。
- 可访问性/可用性：`theme_self_test()` 用 WCAG 相对亮度检查每套主题的对比度
  （正文/背景 ≥ 7:1，卡片正文 ≥ 7:1，次要文字 ≥ 3:1，强调色上的文字 ≥ 3:1），并验证
  4 套主题真的写入了 egui 上下文（panel_fill 与调色板一致）；`--self-test` 会运行它。
  键盘/输入法回归（r31 的 IME、长文本、Ctrl+Enter）保持并通过。

### 验证

- `cargo test --locked --manifest-path desktop/ezhou-ai/Cargo.toml`：**3 passed**
  （输入法/输入适配、四主题对比度+应用、模型/下载/硬件 JSON 解析为 UI 结构）。
- 本机（Windows，release 构建）运行 `ezhou-ai-desktop.exe --self-test`：
  `logo=286x512 pixels=585728 cjk_font=ok` / `composer_input=ok ime_sequence=ok` /
  `themes=4 contrast=ok`，退出码 0。
- `tests/test_ai_desktop.mjs` 12 项通过，覆盖主题持久化、布局部件、推荐字段、进度条、
  暂停/继续/取消按钮、MCP/附件/记忆接线与构建 hook。
- 未完成项：本轮没有在新的 r34 ISO 上再截取一次真实桌面主题切换的截图（本轮期间原先的
  测试 VirtualBox 虚拟机已被移除，虚拟机列表为空）；界面结构由 egui 单元测试与无头自检覆盖，
  真实 X11 渲染仍建议用 r34 ISO 复核。

---

## 3. 模型下载管理系统（新增）

用户额外提出的需求已一并实现：

### 硬件自适应推荐

- `models --json` 现在返回：`params`、`version`、`description`、`min_ram_mb`、
  `recommended_ram_mb`、`min_vram_mb`、`recommendation {level,label,reason}`、`download` 状态、
  `hardware` 摘要、`free_disk_bytes`。
- `model_recommendation()` 依据 **CPU/RAM/显存/磁盘可用空间** 给出四档：
  `recommended`（推荐，GPU 且显存足够时标“推荐（GPU 加速）”）/`usable`（可用）/
  `not_recommended`（不推荐）/`insufficient_disk`（磁盘不足）/`unknown`（读不到内存时）。
- 当前目录：Qwen2.5-0.5B（0.49 GB，≥2.8 GB 内存，推荐 4 GB；显存 ≥1 GB）；
  Qwen2.5-1.5B（1.12 GB，≥5 GB / 推荐 8 GB；显存 ≥2 GB）；
  Qwen2.5-3B（2.10 GB，≥7.5 GB / 推荐 12 GB；显存 ≥3 GB）。
- UI 每个模型卡片展示：名称、推荐徽章、参数量/版本（Qwen2.5-Instruct · GGUF · Q4_K_M）、
  一句话说明、硬件要求（内存最低/推荐、显存、文件大小）、本机适配结论与原因、
  下载状态与操作按钮；**任何模型都可点“下载”**。

### 国内下载源

- `_download_mirrors()` 优先级：`hf-mirror.com`（默认国内镜像）→ `huggingface.co`（兜底）；
  可用 `config.json` 的 `download_mirrors` 数组或 `EZHOU_AI_HUBS="url1,url2"` 覆盖。
- 每个镜像最多重试 3 次；连接中断/提前结束/读取超时会自动切换到下一个镜像并**带着已下载
  字节数继续**。

### 下载控制与持久化

- 新 CLI：`ezhou-ai download <model>`（已存在则完成，可加 `--force`）；`download-pause`、
  `download-cancel`、`download-status [model] [--json]`；桌面端用这些命令驱动。
- 每个下载有独立工作进程；进度持久化到
  `$XDG_DATA_HOME/ezhou-ai/downloads/<name>.state.json`（状态、downloaded/total/percent、
  speed_bps、eta_seconds、mirror、error、pid、更新时间），未完成文件为
  `models/.<name>.part`，每约 0.4 s 写一次。
- **暂停**：写控制文件 `downloads/<name>.control.json {"action":"pause"}`，工作进程在下一个
  数据块边界（≤256 KB）停下，保存进度后退出；**恢复**：再次执行 `download`，对 `.part`
  发 `Range: bytes=<offset>-`，服务器返回 206 则续写（`ab`），服务器不支持 Range 则从 0 重下；
  **取消**：删除 `.part` 并置 `cancelled`。
- 状态机：`not_downloaded → downloading → (paused | completed | error | interrupted) → …`；
  若状态是 downloading 但 pid 已不存在，`model_download_status()` 会报告 `interrupted` 并提示
  “可点击继续下载恢复进度”；`.part` 文件大小是恢复时的权威进度来源。
- 下载完成：大小必须等于目录 `size`，再校验 SHA-256；不符则删除文件并置 `error`（不安装）；
  通过后 `os.replace` 到正式模型文件并置 `completed`；若此前尚无可用模型才自动设为当前模型。
  `verifying` 状态在 UI 显示“正在校验 SHA-256…”。
- UI：每 600 ms 轮询 `download-status --json`（只在模型窗口打开或有活动下载时）；模型卡片
  显示进度条、百分比、`已下载 / 总大小`、`当前速度 B/s`、`预计剩余 mm 分 ss 秒`，
  下载中按钮为「暂停 / 取消」，暂停/中断/出错时显示「继续下载 / 取消」，完成后显示「使用」。
  支持同时管理多个模型（`downloading: HashSet<String>`，按模型各自状态显示）。

### 验证（`tests/test_ai_advanced.mjs`，真实本机 HTTP Range 服务 + 合成小文件）

| 测试 | 结果 |
| --- | --- |
| `models --json` 含说明/版本/参数/硬件要求/推荐/下载状态；低配与高配两套推荐 | 通过 |
| 慢速镜像（每 64 KB 延迟 120 ms）中观察 `downloading`：downloaded / total / percent / speed_bps>0 / eta_seconds 非空 | 通过 |
| 下载中点“暂停”→ 进程退出码 0、status=paused、downloaded 在 (0,total)、speed=0、百分比正确、无正式模型文件 | 通过 |
| “应用重启”（全新进程）读状态仍为 paused，downloaded 相同 | 通过 |
| “继续下载” → 新进程发出 `Range: bytes=<afterPause.downloaded>-` → 内容逐字节一致 → completed/100% | 通过 |
| 默认镜像列表前两项为 hf-mirror.com、huggingface.co | 通过 |
| 第一镜像连接被拒 → 自动回退第二镜像并成功 | 通过 |
| 错误 SHA-256 → 非 0 退出、状态 error、含 “SHA-256”、正式模型不存在 | 通过 |
| 模拟进程被杀（只有 .part）→ `interrupted` + 从磁盘计算 downloaded/percent | 通过 |
| `download-cancel` → .part 删除、状态 cancelled | 通过 |
| 服务器忽略 Range → 从 0 重下、内容正确 | 通过 |
| 全量 Node 套件 | **64 tests：56 passed，8 skipped（Windows 上 POSIX-only 的既有跳过），0 failed** |

未测试项：多 GB 的真实模型长期下载、真实网络抖动/限速/断网恢复（用本机慢速/连接拒绝模拟），
以及暂停后跨小时恢复；这些建议在真实网络里复测。

---

## 4. 功能扩展：MCP 客户端 + 多格式附件

### MCP（Model Context Protocol，stdio）

- `ezhou-ai` 新增 JSON-RPC 2.0 over stdio 的 `_McpServer` 客户端：启动配置的服务 →
  `initialize` → `notifications/initialized` → `tools/list` → 把工具以
  `mcp__<server>__<tool>` 暴露给模型（追加到既有内置工具之后）→ 模型调用时走 `tools/call`
  → 结果（text/resource/image 内容）回填为 tool 消息。
- 配置文件：`$XDG_CONFIG_HOME/ezhou-ai/mcp.json`（可用 `EZHOU_AI_MCP_CONFIG` 指定），格式为
  `{"mcpServers": {"名字": {"command": "...", "args": [...], "env": {...}, "enabled": true}}}`。
  单个服务启动失败只记入 `mcp_errors` 不影响其它工具；`ezhou-ai mcp list [--json]` 可查看。
- 权限：桌面 bridge 与终端 Agent 循环里，所有 `mcp__*` 工具调用都走用户确认（与写文件/执行
  命令同级的确认弹窗/终端确认）；`--auto-approve` 才会自动允许。`gui-bridge` 的 `ready`
  事件带 `mcp_tools` 数量，`memory`/`hardware` 等事件继续工作；退出时关闭子进程。
- 限制：只支持 stdio MCP 服务（未实现 HTTP/SSE 传输与 sampling/roots 等可选协议能力）。

### 附件（图片/文档）

- `ezhou-ai extract <file> [--json] [--max-chars 12000]`：
  - PDF：`pdftotext -layout`；
  - Word `.docx`：`python-docx`（段落 + 表格行，表格用 ` | ` 连接）；
  - Excel `.xlsx/.xlsm`：`openpyxl`（每个工作表前加 `## 工作表：<名>`，最多 300 行并标注截断）；
  - 文本/代码/CSV/JSON/Markdown/日志/HTML 等：按 UTF-8 解码（不可解码字符替换）；
  - 图片 PNG/JPEG/GIF/BMP/WEBP/TIFF：读取像素尺寸（内置轻量解析，不依赖 PIL），并调用
    `tesseract` 做 OCR（先 `chi_sim+eng`，失败退回 `eng`）；安装包已在镜像中加入
    `tesseract-ocr` 与 `tesseract-ocr-chi-sim`。未安装或有错误时返回 `note`，不崩溃。
  - 未知的二进制文件返回明确错误；解析内容截断到 `max_chars` 并标 `truncated`。
- 桌面端：输入框旁「附件」按钮打开“添加附件”窗口（路径输入，可每行一个）或直接把文件拖进
  主窗口；后台线程调用 `extract --json` 解析，芯片显示名称/类型/字符数（图片显示尺寸），
  悬停显示备注与文本预览，可“移除”；一次最多 4 个，每轮回答前最多附加 4 个文件。
  发送时把 `attachments:[{"path":...}]` 与文字一并发给 bridge；bridge 再次提取最新文本（每文件
  8000 字符）拼入本轮 user 消息：`[附件：name · kind · WxH · 共 N 字符]\n<正文>`；
  文件内容只在本机处理，不额外上传。当前对话清空/新一轮不保留旧附件内容在上下文之外。

### 验证

- `attachments` 测试用 python-docx/openpyxl 生成真实的 `.docx/.xlsx`，并写入 txt、csv、
  最小 PNG（1×1）、未知二进制、手写的最小 PDF：验证 docx 段落与表格、xlsx 工作表与单元格、
  PDF 文本、图片尺寸、二进制拒绝；**6 类格式全部通过**。
- MCP 测试起了一个真实的 stdio 假 MCP 服务（`initialize`/`tools/list`/`tools/call`），
  配置中同时放入一个不存在的服务：确认 `mcp list --json` 报告工具并容错启动失败；
  确认模型请求的 `tools` 里含 `mcp__demo__echo-note` 和 `save_memory`，工具结果
  `MCP_ECHO:hello-mcp` 回填后模型给出最终答复。通过。
- 未测试项：图片 OCR 的真实中文识别准确率（CI 环境没有 tesseract；流程与 graceful note
  已验证）、加密/损坏的 PDF 或超大文档、HTTP MCP 服务。 

---

## 5. 智能能力：长期记忆、习惯分析与隐私合规

### 长期记忆

- `profile.json` 新增 `memories[]`（id/kind/text/source/created/updated/hits，去重、上限 200）
  与 `analysis` 自动摘要。
- 自动提取（`_derive_memories()`，保守规则）：仅当完成一轮任务后，从用户原话匹配
  显式长期表达（“以后/今后/每次/往后…”、“我喜欢/我习惯/我偏好/请记住/记住…”、
  “我的…是/叫/在…”）；一次性任务细节不进长期记忆。`learn_habits=false` 时完全不记录。
- Agent 工具：`save_memory`（`content`/`kind`/`forget`）与 `recall_memories`（按关键词或 id），
  系统提示第 9 条说明何时使用并明确禁止记录密码/密钥/身份证号/银行卡号等敏感信息。
- 检索注入：每轮系统提示中最多注入 4 条相关记忆（以字/二元组重合度排序，无匹配时取最近 4 条），
  外加原有偏好、常用应用/路径/网址、最近 3 个任务。
- CLI：`ezhou-ai memory show|list|add|search|forget|analyze|export`（`--json`、`forget --all`），
  以及桌面「记忆与学习」窗口：查看分析摘要与每条记忆（按“自动记住/手动添加/偏好/事实/习惯/
  个人资料”标注）、逐条“忘记”、“重新分析”。

### 自动分析与后台行为记录

- `_analyze_profile()` 每次任务后自动运行并写入 `analysis`：常用应用、常用路径、常用 AI 工具、
  常访问网址、活跃时段、长期偏好数量、长期记忆数量、最近任务成功率，并生成一句话 `summary`；
  桌面窗口与 `ezhou-ai habits` 都会显示该自动分析。窗口提供“重新分析”按钮。
- 软件使用行为：**默认不读取**。只有用户在「记忆与学习」中勾选“可选：统计 KDE 应用使用次数”
  （`config.json` 的 `usage_insights: true`）后才聚合读取 KDE kactivitymanagerd 数据库的
  `applications:*` 资源**次数**，用于“常用应用”；不读取窗口标题、键盘输入、剪贴板、文件内容；
  `ezhou-ai habits` 的常用应用列表同样受该开关约束。未勾选时 KDE 使用数据完全不被读取。
- 隐私：
  - 所有数据保存在本机 `~/.local/share/ezhou-ai/profile.json`，写入时 `chmod 0600` +
    临时文件 `os.replace` 原子替换；不上传任何云端（`memory --json` 的 `privacy.upload=false`）。
  - 开关：`learn_habits`（默认开，关掉后停止记录与注入）、`usage_insights`（默认关）、
    `incognito`（跳过自动记忆提取）；可逐条忘记、`memory forget --all`、`habits --clear`、
    `memory export` 导出全量查看。
  - 敏感信息：系统提示明确禁止记录密码/密钥/证件/银行卡等；自动提取只匹配第 9 条列出的
    显式习惯句式，不会抓取普通任务正文。
- “大模型后台智能分析自动迭代”：当前实现为本地统计分析（频率/衰减权重/活跃时段/成功率）
  生成摘要并注入后续提示，**不是**让大模型自己周期性重写系统提示；没有后台常驻学习进程，
  分析只在任务结束或用户点击“重新分析”时本地计算。继续迭代可评估把摘要交给本地模型
  生成改进建议并人工审核，但会引入更多资源消耗。

### 验证（`tests/test_ai_advanced.mjs` 的 long-term memory 测试，通过）

1. 说“以后每周五下午四点提醒我提交周报”完成一轮 → `memory show --json` 出现 `kind=auto`
   记忆；`privacy.upload=false`。下一轮请求的系统提示包含该“长期记忆”； 
2. 模型调用 `save_memory`（工具调用）→ 出现 `kind=preference` 记忆；`memory search 周报格式`
   能检索到；`recall_memories` 路径可读。
3. `memory analyze --json` → `summary` 含“长期记忆 N 条”等自动分析字段，`runs≥2`；
4. 手动 `memory add` → 存在；`memory forget 深色主题` → “已删除 1 条”并消失；
5. `learn_habits=false` → 系统提示不再含习惯段落，不再自动记录；“usage_insights” 在默认/新
   配置中为 false（opt-in）。
- 未测试项：真实 KDE 会话中 kactivitymanagerd 数据库的读取（这台测试机已无 VirtualBox 虚拟机；
  读取逻辑沿用 r32 已存在的 SQLite 查询，只增加了开关）；多用户并发写 profile.json
  （单用户桌面场景，仅做了原子替换）。

---

## 文件清单（主要）

- `overlay/includes.chroot/usr/local/bin/ezhou-ai`：硬件检测、Vulkan 选路、`hardware`/`benchmark`、
  模型目录扩字段、推荐算法、下载管理、MCP 客户端、`extract`、长期记忆与 `memory` 命令。
- `desktop/ezhou-ai/src/main.rs`：四主题与持久化、布局/卡片/欢迎页/附件芯片/记忆窗口、
  下载管理与进度轮询、硬件芯片、解析函数与 3 个单元测试。
- `overlay/hooks/normal/0170-ezhou-local-ai.hook.chroot`：CPU + Vulkan 两套 llama.cpp。
- `overlay/hooks/normal/0001-ezhou-packages.hook.chroot`：Vulkan/Tesseract 软件包。
- `verify.sh`：抽取新文件、Vulkan 运行时检查（缺失时 WARN 回退 CPU）、tesseract、硬件检测。
- `tests/test_ai_advanced.mjs`（新增 8 项）、`tests/test_ai_desktop.mjs`（新增 4 项）、`tests/run.sh`。
- 证据：`docs/test-evidence/r34-benchmark-instrumentation.json`。


---

## 构建产物

- GitHub Actions：run `51897636101`（workflow “Build Ezhou Linux ISO”）— **success**；
  快速回归与 AI 桌面无头回归步骤均通过，`verify.sh` 通过，随后生成草稿 Release。
- 分支 `r34`，标签 `v1.0.0-trixie-plasma6-r34`，提交 `5647072`。
- ISO：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r34-20261226.iso`
  - 大小：2,168,258,560 字节（part01 1,992,294,400 + part02 175,964,160）
  - SHA-256：`305326f97e8315fc9908f99deef25c0fbcf082052e08596f783b906449394e6f`
    （与 workflow 上传的 `SHA256SUMS` 逐字一致，已在开发机合并后复算确认）
  - 本机保存位置：`C:\Users\newuser\Desktop\ezhou-linux-amd64-1.0.0-trixie-plasma6-r34-20261226.iso`
- 说明：本轮开发机到 `release-assets.githubusercontent.com` 的 DNS 被解析到 127.0.0.1，
  草稿 Release 的资产直链下载失败；改用同一 workflow 的 Actions 产物（`ezhou-linux-iso`，
  含相同分片与 SHA256SUMS）下载、合并成功。因此 GitHub Release 中仍是草稿状态（与此前
  r32/r33 一致），功能不受影响。
