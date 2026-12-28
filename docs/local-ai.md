# 本地 AI 助手（llama.cpp）

鄂州品牌网桌面系统提供一个可选的本地 AI 助手：**llama.cpp 的 `llama-server` 作为普通用户 systemd 服务运行，`ezhou-ai` 在它的 OpenAI 兼容接口上加了一层工具调用 Agent，`ezhou-ai-desktop` 提供原生图形界面**。模型权重不放进 ISO，首次使用时按需下载。

## 已安装组件

| 组件 | 路径 |
| --- | --- |
| llama.cpp CPU 运行时 | `/usr/local/lib/ezhou-ai/llama/` |
| 助手/下载器/服务包装 | `/usr/local/bin/ezhou-ai` |
| Rust 桌面界面 | `/usr/local/bin/ezhou-ai-desktop` |
| 普通用户服务 | `/etc/systemd/user/ezhou-ai-server.service` |
| 空闲回收定时器 | `/etc/systemd/user/ezhou-ai-idle.timer`、`ezhou-ai-idle.service` |
| 开始菜单入口 | `/usr/share/applications/ezhou-ai.desktop` |
| 桌面快捷方式（新装用户自动出现） | `/etc/skel/Desktop/ezhou-ai.desktop` |
| 模型目录 | `~/.local/share/ezhou-ai/models/` |
| 本地行为画像 | `~/.local/share/ezhou-ai/profile.json` |
| 配置 | `~/.config/ezhou-ai/config.json` |

服务默认监听 `127.0.0.1:8080`，不会暴露到局域网。它不会在登录时自动加载模型；第一次打开桌面助手或执行 `ezhou-ai ask` 时由程序按需启动。

## 第一次使用

从开始菜单点击 **鄂州品牌网 AI 助手** 即可打开原生窗口，不需要使用终端。窗口顶部、欢迎页、助手回复头像和窗口/菜单图标都使用鄂州品牌网 logo。

1. 打开 **模型管理**；
2. 选择模型并点击 **下载**；
3. 下载完成后点击 **使用**；
4. 回到对话输入框开始提问。

模型下载和切换都在图形界面中完成。需要排查环境时，也可以使用终端命令：

```sh
ezhou-ai models
ezhou-ai download qwen2.5-1.5b
ezhou-ai chat
```

模型文件保存到用户目录，不写入只读的 Live 镜像。常用命令：

```sh
ezhou-ai ask "帮我打开浏览器并搜索今天天气"
ezhou-ai status
ezhou-ai doctor
ezhou-ai habits
ezhou-ai stop
```

也可以手动把 GGUF 文件放到任意位置后选择：

```sh
ezhou-ai use /path/to/model.gguf
```

## 模型列表

| 名称 | 文件大小 | 适用场景 |
| --- | --- | --- |
| `qwen2.5-0.5b` | 约 0.49 GB | 低内存机器、快速试用 |
| `qwen2.5-1.5b` | 约 1.12 GB | 4 GB 内存以上的默认选择 |
| `qwen2.5-3b` | 约 2.10 GB | 8 GB 内存以上，工具调用更稳 |

默认从 `https://hf-mirror.com` 下载并校验 SHA-256。海外环境可以切换源：

```sh
EZHOU_AI_HUB=https://huggingface.co ezhou-ai download qwen2.5-1.5b
```

模型文件很大，Live 系统的根目录覆盖层是内存(tmpfs)，在 Live 模式下下载 1 GB 以上模型前请确认内存充足，或先安装到硬盘。模型权重不随 Lite ISO 分发，需遵守各自模型许可证。

## 桌面应用

`ezhou-ai-desktop` 使用 Rust（eframe/egui）编写，界面包含：

- 鄂州品牌网 logo、标题和欢迎页；
- 对话记录、工具执行状态和错误提示；
- 模型管理窗口（下载、切换、当前模型标识）；模型目录会在线同步并自动发现最新 GGUF，
  按「对话 / 推理 / 办公 / 修图 / 视频」分类；每类按本机内存、显存给出适配度并优先展示推荐项。
  对话/推理/办公模型由 llama.cpp 直接运行；修图/视频模型目前只做分类和硬件建议，需另装图像/视频引擎后才能运行；
- 文件写入、表格写入和命令执行前的图形确认窗口；
- 清空对话、重新连接后端；
- 本地服务启动/停止状态；空闲回收仍由 systemd timer 负责。

### 输入、输入法与状态区

- 输入框是可多行、最多 16000 字符的完整文本编辑器，可以输入整段办公任务或粘贴长文；
  追问时仍保留输入草稿，不会因为等待模型回复而清空或锁死输入框。
- 输入框使用 eframe/egui 0.38.1 重写后的 IME 流程。仓库内 `desktop/ezhou-ai/vendor/winit`
  是 winit 0.30.13 的本地补丁副本：X11 下在已聚焦的窗口里切换 IME 允许状态时，winit 会重建
  XIM 输入上下文并补发 `XSetICFocus`（上游 rust-windowing/winit#4727 的 0.30 适配）。
  因此 fcitx5 的 `Ctrl+Space` / `Win+Space` / `Shift` 切换、拼音预编辑与连续提交在 AI
  输入框内与系统其他应用一致，不会在提交第一段文字后就收不到输入法按键。
- 模型思考状态（以及连接/错误/完成等状态）显示在输入框上方独立的状态行里，带进度指示；
  不再挤在“发送”按钮下面，也不会被窗口下边缘裁切。

桌面界面通过 JSON 行协议与 `/usr/local/bin/ezhou-ai gui-bridge` 通信；模型调用、工具执行、办公文件和用户习惯记录继续由现有 Python 后端完成，GUI 进程本身是 Rust 程序。

源代码位于仓库 `desktop/ezhou-ai/`。构建时需要较新的 Rust 工具链（通过 rustup 安装 stable）和 X11/Wayland/OpenGL 开发库；`build.sh` 会在生成 live-build 配置后调用 `scripts/build-ai-desktop.sh`，把编译出的 `ezhou-ai-desktop` 安装到镜像的 `/usr/local/bin/`。

## Agent 能做什么

`ezhou-ai` 通过 OpenAI 兼容的 `tools` 接口调用模型，提供以下工具：

- `open_url`：用 Chromium 打开网页；
- `open_app`：打开 Dolphin、Konsole、系统设置、Discover、Kate 等；
- `open_file`：用默认应用打开文件；
- `list_dir` / `read_file`：查看目录、读取文本文件；
- `write_file`：创建或覆盖文本文件；
- `spreadsheet_create/read/append/set`：创建、读取、追加和修改 `.xlsx`/`.csv` 电子表格；
- `docx_read/write`：读取和生成 `.docx` Word 文档；
- `pdf_read`：提取 PDF 文本；
- `run_shell`：以当前用户身份执行 bash 命令；
- `notify`：显示桌面通知；
- `save_preference`：在用户明确要求时记住长期偏好。

`write_file`、`run_shell`、表格写入和 Word 写入默认逐次询问确认。可以使用 `--auto-approve` 跳过确认，但只建议在可信任务中使用；这个模式不会自动获得 root 权限。浏览器自动化（点击/输入网页、登录态处理）不在此版本的范围内，需要后续接入 Playwright/Chrome DevTools Protocol。

### 办公文件依赖

电子表格工具使用镜像内的 `python3-openpyxl`，Word 工具使用 `python3-docx`，PDF 文本提取使用 `poppler-utils` 的 `pdftotext`。缺失时工具会返回明确错误，不会影响其他 AI 功能。

## 用户习惯学习

`ezhou-ai` 会在本地 `~/.local/share/ezhou-ai/profile.json` 记录：

- 常用应用、目录/文件、网址和工具；
- 最近 20 条任务摘要（截断到 200 字符）；
- 每次运行的完成状态和工具调用。

每次启动聊天/提问时，这些本地记录会按最近 30 天半衰期加权后放入系统提示词，使模型逐步适应用户的办公习惯。`kactivitymanagerd` 里真实的应用启动次数属于**可选**数据：只有配置 `"usage_insights": true`（或桌面「记忆与学习」窗口里勾选）才会合并读取，默认关闭。数据只保存在本机，不上传云端；可用 `ezhou-ai habits --clear` 清空，或在配置里设置 `"learn_habits": false` 关闭。

r34 起另有长期记忆（`memories`）、`save_memory`/`recall_memories` 工具和自动办公习惯分析：`ezhou-ai memory show|add|search|forget|analyze|export`，桌面「记忆与学习」窗口可逐条忘记、开关学习与可选使用统计。详见 `docs/r34-ai-upgrade.md`。

用户明确说“以后都……”时，模型可以调用 `save_preference` 保存长期偏好；这些偏好也会出现在系统提示词和 `ezhou-ai habits` 中。

这是**本地上下文学习**：让模型在提示词中参考用户习惯，并不会修改 GGUF 模型权重。

## 系统资源优化

- `llama-server` 以 `Nice=5`、`OOMScoreAdjust=500` 运行，交互桌面优先，内存紧张时内核优先回收模型进程；
- 每 10 分钟运行一次 `ezhou-ai-idle.service`，如果模型超过 `idle_timeout_minutes`（默认 30 分钟）未被使用就停止服务；
- 模型只在第一次使用时下载和启动，不占用登录时间；
- 与 KWin 软件渲染保护、DiscoverNotifier 停用、登录文件关联只执行一次共同构成系统优化模块。

## 防复读采样（r45）

`ezhou-ai` 在流式（GUI）和非流式（CLI）chat completions 中使用同一组
`_sampling_payload()` 参数：`temperature=0.6`、`top_p=0.9`、`top_k=40`、
`min_p=0.05`、`repeat_penalty=1.12`、`repeat_last_n=256`、
`presence_penalty=0.2`、`frequency_penalty=0.2`，并启用 llama.cpp DRY
（`dry_multiplier=0.8`、`dry_allowed_length=2`、`dry_penalty_last_n=256`）。
镜像固定的 llama.cpp `b13368` 默认 `repeat_penalty=1.0`（关闭），r44 之前请求只设
`temperature=0.2`，小参数模型容易在中文长回答中复读同一句；r45 起显式启用重复惩罚和
DRY。根因、测试与实机验证记录见 `docs/r45-boot-tray-ai-sampling.md`。

## 长对话上下文压缩与长期记忆（r47）

`ezhou-ai` 在每次请求模型前按保守的 token 估算检查上下文预算（默认
`context_size=4096`，可用 `config.json` 调整；`max_tokens` 会按剩余上下文动态收敛）。
超出预算时，按“一轮对话”为组移出最旧内容，并调用本地模型把旧轮次压缩为 300 字以内的
滚动摘要；摘要调用失败时使用本地拼接回退，不会再次触发 HTTP 400。GUI 保存的完整历史不会被删，
只是模型侧上下文被压缩。每次生成的新摘要同时写入本地长期记忆
（`conversation_summary`/`compaction`），后续会话会在系统提示词中注入最近两条“此前对话摘要”，
并继续按当前问题匹配 `save_memory` 记录的其他长期记忆。实现与测试见
`docs/r47-store-context-memory-desktop-icons.md`。

## 故障排查

```sh
systemctl --user status ezhou-ai-server.service
journalctl --user -u ezhou-ai-server.service -n 80
ezhou-ai status
ezhou-ai doctor
```

- 下载失败：`ezhou-ai download-status <model>` 查看状态/速度/剩余时间（下载管理支持暂停、继续、断点续传，失败会自动切换 `hf-mirror.com`/`huggingface.co` 镜像）；也可手动下载 GGUF 后 `ezhou-ai use <文件>`；
- 想看 GPU 是否被使用：`ezhou-ai hardware`；强制 CPU：`EZHOU_AI_BACKEND=cpu` 或配置 `"backend": "cpu"`；跑一次基准：`ezhou-ai benchmark`；
- 模型太慢或内存不足：换用 `qwen2.5-0.5b` 或 `qwen2.5-1.5b`，并关闭其他占用内存的应用；
- 模型不调用工具：确认 llama-server 启动参数包含 `--jinja`，并换用支持 function calling 的模型；小参数量模型可能无法稳定完成多步工具任务。

## 构建与验证

`overlay/hooks/normal/0170-ezhou-local-ai.hook.chroot` 在构建时下载固定版本的 llama.cpp 发布包并校验 SHA-256。`verify.sh` 检查运行时、用户服务、桌面入口和助手脚本；`tests/run.sh` 中的 `test_local_ai.mjs` 用假的服务接口验证 Agent 工具调用循环与 SSE 流式输出。桌面程序用 `cargo test --manifest-path desktop/ezhou-ai/Cargo.toml` 跑无显示器的输入/IME 回归，CI 也把这一步加入 ISO 构建流程。r31 四项修复的根因、实测截图与限制见 `docs/r32-fix-verification.md`；r32 的流式回复/线程固定/模型选型提示与 Live 内存、锁屏修复见 `docs/r33-fix-verification.md`；r34 的 Vulkan GPU 自动加速、四主题界面、模型下载管理、MCP 客户端、附件解析与长期记忆见 `docs/r34-ai-upgrade.md`。 r35 的白色极简界面、隐藏式长期记忆、对话历史、消息复制剪切粘贴与远程模型目录见 `docs/r35-ai-ui-refresh.md`。

## 回退

如果本功能不满足预期，删除以下文件并从 `verify.sh`、`0130-ezhou-favorite-apps.hook.chroot`、README 中移除对应项即可回到不含本地 AI 助手的版本：

- `overlay/hooks/normal/0170-ezhou-local-ai.hook.chroot`
- `overlay/includes.chroot/usr/local/bin/ezhou-ai`
- `overlay/includes.chroot/etc/systemd/user/ezhou-ai-server.service`
- `overlay/includes.chroot/usr/share/applications/ezhou-ai.desktop`
- `tests/test_local_ai.mjs`

也可以直接 `git revert` 本次提交。
