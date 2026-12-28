# r40 本地 AI 模型管理、桌面图标排序与 Live 锁屏修复

日期：2026-12-28　基线：`v1.0.0-trixie-plasma6-r39`（提交 `a36e676`）

本轮处理三项用户反馈：

1. 本地 AI 大模型管理模块的启动慢、下载不可靠、分类不准与运行逻辑缺陷；
2. 桌面“自动对齐图标”后系统图标应始终位于最上方；
3. Live 版本锁屏后界面提示的默认密码无法可靠登录。

---

## 1. 本地 AI 模型管理

审计覆盖 `overlay/includes.chroot/usr/local/bin/ezhou-ai`（Python，约 5600 行）与
`desktop/ezhou-ai/src/main.rs`（Rust/egui，约 4500 行）。

### 1.1 模型列表启动慢

**根因**

- 每次 CLI 调用都是新 Python 进程；`_bootstrap_catalog` 只读 `~/.cache/ezhou-ai/models-catalog.json`。
  Live 首次启动没有该缓存，`_cmd_models` 因此同步抓远程目录（3 个 URL × 8 s = 最坏 24 s），
  紧接着执行在线发现（6 个榜单 × 15 s，再逐个请求 repo 文件树，最坏约 290 s），
  全部完成前不会输出任何 JSON。
- `detect_hardware` 的 `_HARDWARE_CACHE` 只存在于进程内；每个新进程都重跑
  `_pci_gpu_devices`（`lspci`，10 s 超时）和 `_vulkan_probe`
  （`llama-server --list-devices`，15 s 超时），启动时的 `gui-bridge` 与 `models`
  两个进程各跑一遍。
- `model_management` 窗口打开期间，即使没有任何下载，桌面端也每 600 ms 拉起一次
  `ezhou-ai download-status --json`。
- “检查更新”没有进行中状态，连点会并发多个同步进程，旧响应可能覆盖新响应。

**修复**

- 在 `configure.sh` 把 `models/catalog.json` 安装到
  `config/includes.chroot/usr/share/ezhou-ai/catalog.json`；backend 的
  `_load_seed_catalog()` 在无用户缓存时读取它（`/usr/share/ezhou-ai/catalog.json` 或
  `/usr/local/share/ezhou-ai/catalog.json`，可用 `EZHOU_AI_SEED_CATALOG` 覆盖）。
- `_cmd_models` 改为缓存优先：只有显式 `--refresh` 或 `MODEL_CATALOG` 为空时才同步；
  镜像内有种子目录，因此首次打开即可立即列出模型。
- 桌面端 `fetch_models(false)` 调用 `models --json --offline`，只有“检查更新”
  （`fetch_models(true)`）走 `--refresh`。新增 `models_refreshing` 状态与防重入，
  更新期间按钮禁用并显示“正在更新…”转圈；状态行提示更新中。
- `detect_hardware` 增加跨进程硬件缓存 `~/.cache/ezhou-ai/hardware.json`
  （schema 1，TTL 24 h，`HARDWARE_TTL_SECONDS`），`refresh=True` 时强制重新探测并写回。
- `poll_download_progress` 只在有下载/校验活动时轮询，模型窗口空闲打开时不再反复起进程。
- 验证标准：新用户无缓存离线启动应 <1 s 返回列表；镜像内离线默认可用；
  `--refresh` 是唯一的联网路径；`ezhou-ai hardware` 可强制刷新硬件缓存。

### 1.2 模型分类规则

**根因**

- 分类由 `_classify_model_category` 对 repo/label/description/file 做**子串**关键词匹配，
  且同一 Qwen2.5-Instruct 家族被按描述拆成三种类别：0.5B=chat、1.5B=office、3B=reasoning；
  默认模型 1.5B 因此不在“对话”分类。
- 子串误判：`Swan-7B` 含 `wan-` 被判视频；`influx` 含 `flux` 被判图像；`aftermath` 含 `math`。
- 缺词：Codestral/CodeLlama、CogView4、HunyuanImage、PixArt、DreamShaper、Mochi、Wan1.3
  等落到 chat 或被当作文本模型。
- 图像分类标签写的是“修图”，实际模型是文生图（text-to-image）。
- 发现流程在 `_set_catalog` 之前用空的 `MODEL_CATALOG` 做 repo 去重，首次同步会把已收录的
  Qwen2.5-1.5B 以 `qwen2-5-1-5b-instruct` 再收一次；第二次同步又因 repo 去重把它删掉并
  报告“发现新版本”。发现失败时旧 live 条目也会被清空。

**修复**

- `MODEL_CATEGORIES["image"]` 改为“图像生成”（Python 与 Rust 标签同步）。
- 分类词表改为“长词子串 + 短/歧义词边界正则”：视频补齐 `mochi`、`wan[0-9._-]`、`ltx…`；
  图像补齐 `cogview`、`hunyuanimage`、`pixart`、`dreamshaper`、`playground`、`janus`、
  `omnigen` 等；推理/办公改用边界匹配，办公补 `codestral`/`codellama`/`codeqwen`；
  移除 `agent`/`tool`/`function`/`math`/`logic`/`summary` 等宽泛子串误伤。
- `models/catalog.json` 版本 `2026.12.28-r40`：Qwen2.5-0.5b/1.5b/3b 统一 `chat`。
- `_sync_catalog` 在发现前先把新抓取的目录写入 `MODEL_CATALOG`，发现结果再按
  `(repo, file)` 去重；上游版本号与 `+liveN` 分开比较，只有上游版本变化才算
  `updated=True`；发现失败/为空时保留上一次的 live 条目。
- 验证标准：分类用例表（Wan1.3=video、Swan-7B=chat、Codestral=office、CogView=image 等）
  全部通过；连续两次同步不出现重复条目、不虚报新版本；分类测试已改为 Qwen 全部 chat。

### 1.3 模型下载

**根因（已确认）**

- 下载器对已存在的目标文件只比较大小就认“已完成”；`model_download_status`、
  `installed`、`_resolve_model` 同样不校验哈希。损坏文件会被当成已下载并交给推理服务。
- 打开续传时只解析 `Content-Range` 的总长度，不检查起点是否等于请求的 offset；
  远程文件大小变化时旧分片会让所有镜像都报“大小不符”，不会自动丢弃。
- 任一镜像 SHA-256 校验失败就删除整份分片并立即退出，不尝试后续镜像。
- 暂停/取消时 `_cmd_download` 也返回退出码 0；Rust 对所有退出码 0 一律提示
  “模型下载完成，已设为当前模型”。
- 视频模型下载完成后会被写入 `config["model"]` 当作对话模型；只有 `image` 与文本分支有区分。
- 强制重新下载时，状态查询仍被旧目标文件的“size==total”短路成 completed，进度/取消不可见。
- 校验中进程被杀后，`model_download_status` 只修复 `downloading` 状态，`verifying` 永久卡住。
- 无下载锁，同一模型可被两个进程同时写同一 `.part`；过期的 `.control.json` 会让后续下载立刻暂停/取消。

**本轮已修复**

- `_download_worker` 对 206 响应校验 `Content-Range` 的 `bytes start-` 必须等于请求的 offset，
  否则报错并（在重试内）重新请求；若远程总大小与目录不符且 offset>0，删除旧分片以便该镜像从头重下。
- 大小达到 total 后先做 SHA-256；校验失败删除分片并继续下一个镜像；成功才
  `os.replace` 并标记完成，不再重复哈希。
- `_cmd_download` 结束时输出明确状态行：`STATUS:completed|paused|cancelled` 与
  `SELECTED:text|image|none`；只有文本类别才切换对话模型，视频/未知类别仅保存文件、不切换。
- Rust `start_download` 解析这些状态行，分别提示“已暂停”“已取消”“已设为绘图模型”
  “已下载（该类别暂不支持作为对话模型运行）”或“已设为当前模型”。

**尚未纳入本轮（后续工作）**

- 下载锁与并发写保护、强制重下载期间的状态优先级、校验中取消/暂停、
  `verifying` 死进程恢复、ETag/If-Range 远程变更检测、磁盘余量提示统一（64 vs 128 MiB）、
  404 不重试与退避策略、镜像 URL 对 repo/file 的 URL 编码。
- 运行路径：仍有 `_stop_service` 失败被忽略、`ensure_server` 信任已有健康实例、
  Vulkan 层数不按显存、服务启动失败可能等满 180 s、配置数值未校验、`image generate`
  未校验所选模型类别、生成输出同秒重名等问题；详见审计结论，留待下一轮（r41）。

### 1.4 运行与对话

- `_bridge_turn` 原来从不更新活跃时间；`ezhou-ai-idle.timer` 每 10 分钟检查，GUI 对话
  持续超过 `idle_timeout_minutes`（默认 30）就会被停服务。现已在每轮开始及流式输出
  中（每 60 s 节流）调用 `_touch_activity()`，避免对话中途被停。
- 其余运行链路（模型解析、llama-server 启动参数、SSE 流、工具调用、图像引擎）本轮只做
  审计与记录，未改行为；后续修复项见上。

---

## 2. 桌面图标排序

**根因**

- 桌面使用手动排序（`sortMode=-1`），FolderView 的 `Folder.Positioner` 图标顺序取决于
  目录模型返回顺序；“自动对齐图标”原实现只是 `positioner.reset()`，只是按任意顺序重新
  铺满网格，没有优先级。拖拽时 Plasma 只把图标移动到空格，不交换，用户可以把文件拖到
  系统图标上方，系统图标会下行。

**修复**（`ezhou-patch-plasma-desktop` 生成的 FolderView.qml 补丁 v1）

- `ezhouSystemIconUrls` 固定优先级：
  `my-computer.desktop` > `trash.desktop` > `ezhou-app-center.desktop` >
  `ezhou-browser.desktop` > `ezhou-ai.desktop` > `install-ezhou.desktop`。
- `ezhouRestoreSystemIconPriority()`：因为 `Positioner.move` 只能移到空格，算法先把全部
  图标按“系统图标 + 其余保持现有顺序”暂存到末尾空格，再按目标顺序从第 0 行填回顶部。
- `ezhouAlignIconsToGrid()` 在 `reset()` 后调用优先级恢复；拖拽处理块在
  `positioner.move(moves)` 之后也调用它，保证拖拽后系统图标仍位于最上。
- 验证：
  - Node 测试（31 项 desktop 配置测试）断言补丁标记、系统 URL 表、move 调用和拖拽后恢复；
  - 额外用 200 组随机目录顺序 + 拖拽场景模拟 Positioner 语义，全部满足系统图标在顶部且
    其余顺序保持，脚本未纳入仓库（`.tmp/test_align_sim.mjs`）；
  - 实机行为待 r40 ISO 验证（对齐菜单、拖拽、新增/删除文件、重启）。

---

## 3. Live 锁屏

**复现与环境**

- 在 r38 的 Live VM（`r38boot`）内，锁屏界面预填了 5 个密码点（`ezhou`），但直接按 Enter
  并不总能提交；锁屏层 `LockScreenUi.qml` 维护 `uiVisible`，MainBlock 的
  `onAccepted` 只在 `lockScreenUiVisible` 为真时才调用 `startLogin()`；预填后首次 Enter
  在界面淡出/焦点未回密码框时会被吞掉。
- 点击“切换用户”在 Live 单用户镜像上会再启动一个 SDDM greeter；日志显示
  `Failed to open VT master` / `Failed to create xauth file`，该会话只能看到壁纸，没有
  登录表单，用户被困住。
- `/journal` 中 `pam_kwallet5.so`、`pam_sss.so`、`pam_fprintd.so` 的 `unable to dlopen`
  来自可选 PAM 模块未安装，`common-auth` 的 `pam_unix` 正常；不是解锁失败原因。
- 错误密码时系统已显示“解锁失败”（`LockScreenUi.qml` 的 “Unlocking failed”）；空密码
  原来会直接提交给 PAM，没有明确提示。

**修复**（仅 Live；安装后系统保持 stock QML）

- `0185-ezhou-live-lockscreen.hook.chroot` 生成 `MainBlock-prefilled.qml` 时：
  - 去掉 `onAccepted` 的 `if (lockScreenUiVisible)` 守卫，预填密码时按 Enter 直接
    `startLogin()`；
  - `startLogin()` 遇到空密码时设置 `root.notification = "请输入密码"` 并聚焦密码框，
    不再提交空密码；
  - 在密码框下方显示提示 `Live 默认密码：ezhou（按 Enter 或点击右侧箭头解锁）`。
- 同时生成 `LockScreenUi-live.qml`（标记 `ezhou-live-single-user`）：隐藏
  “切换用户”操作（`visible: false`），因为 Live 上没有第二会话可切换。
- `ezhou-live-lockscreen` 启动服务把两个文件复制到 RAM overlay；只在
  `/run/live/overlay` + `/run/live/medium` 存在时执行。Calamares 安装时删除
  `/etc/ezhou/live-lock-password`、`/usr/share/ezhou/live` 与 live 服务。
- 注意：**不要**在 MainBlock 的布局里加入 `Timer` 等非可视子对象，会触发
  `Cannot assign object to list property "_children"`，导致锁屏回退到内置 polkit 弹窗；
  当前实现不含 Timer。

**VM 实测（r38 VM 手工应用同一补丁后）**

| 场景 | 结果 |
| --- | --- |
| 锁定后显示 | 品牌锁屏 + 预填 5 个密码点 + “Live 默认密码：ezhou…”提示 |
| 直接按 Enter | 解锁成功进入桌面（修复前该 Enter 不一定提交） |
| 清空密码按 Enter | 显示“请输入密码”，不解锁 |
| 输入错误密码 | 显示“解锁失败”，不解锁 |
| 错误后再输入正确密码 | 解锁成功 |
| 空/错密码期间 | 密码框保持可用，可再次输入 |

“切换用户”隐藏后的效果与最终 r40 ISO 的实机验证见第 4 节（待补）。

---

## 4. 构建与验证

- CI：run `52214462967`（tag `v1.0.0-trixie-plasma6-r40`，commit `acb0e76`）成功；
  `verify.sh` 全部通过（含 Plymouth、SDDM 根窗口壁纸、“自动对齐图标”、AI 种子目录与
  Live 锁屏检查）。首个 r40 run `52213902642` 仅因 `tests/test_local_ai.mjs` 里残留的
  r37 版本断言失败（Linux CI 会执行、Windows 主机跳过），已改为 r40 后重跑成功。
- 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r40-20261228.iso`，
  2,218,295,296 字节，SHA-256
  `cbe8909320e83cb61ed079f52cfa1915ae2b4492bf0b6dd4cffd6c44913f5d0a`（与
  `SHA256SUMS` 一致）。
- 实测 VM：VirtualBox `r38boot`（4 GB / 2 CPU / VMSVGA），把光驱换成 r40 ISO 冷启动。

### 4.1 AI 模型列表（实机，1280×800，VM 内 VT3 执行）

```
首启（用户缓存与硬件缓存都为空）: ezhou-ai models --json --offline  → 1601 ms
二次（硬件缓存已写入）:            ezhou-ai models --json --offline  →  284 ms
普通调用（无 --refresh）:          ezhou-ai models --json           →  280 ms
catalog.version = 2026.12.28-r40，source = seed:/usr/share/ezhou-ai/catalog.json
models = 6，qwen2.5-0.5b/1.5b/3b 全部为 chat
~/.cache/ezhou-ai/hardware.json 已生成（287 字节，schema 1，TTL 24h）
```

说明：首次调用仍包含一次硬件探测（VM 中为本机 CPU/VMSWGA，约 1.3 秒），所以
首次为 1.6 秒而非毫秒级；第二次起硬件缓存生效，约 0.28 秒。原先无种子目录时首次需要
同步抓目录（最坏 24 秒）并叠加发现（最坏约 5 分钟），现已消除该网络阻塞。

### 4.2 锁屏（r40 ISO 实机）

| 场景 | 结果 |
| --- | --- |
| 锁定后界面 | 预填 5 个密码点，显示“Live 默认密码：ezhou（按 Enter 或点击右侧箭头解锁）”；不再显示“切换用户” |
| 直接按 Enter | 解锁成功进入桌面 |
| 清空密码后 Enter | 显示“请输入密码”，不解锁 |
| 输入错误密码 | 显示“解锁失败”，不解锁（密码框保留） |
| 错误密码后再输入正确密码 | 解锁成功 |

实机发现一处提示残留：先提交空密码（显示“请输入密码”），随后输入错误密码时，系统
“解锁失败”与该旧通知会同时显示。已在 `0185` hook 的 `startLogin()` 非空分支清除
`root.notification`，该小修进入 r41 构建；r40 ISO 本身不含这最后一行。

### 4.3 r41（最终锁屏提示清理）

- CI：run `52218408782`（tag `v1.0.0-trixie-plasma6-r41`，commit `a28a553`）成功；
  `verify.sh` 通过（新增检查预填 QML 含 `root.notification = ""`）。
- 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r41-20261228.iso`，
  2,218,295,296 字节，SHA-256
  `958dc7e794dd1b03bb694c6c438c89c2c1b4ff3d3aa103d2ca88990c0d41fb07`（与
  `SHA256SUMS` 一致）。
- r41 与 r40 的唯一代码差异是锁屏 `startLogin()` 非空分支清空旧通知；AI 模型管理、
  图标优先级、Plymouth、任务栏、“此电脑”修复均与 r40 相同。
- r41 实机（同一 `r38boot` VM，1280×800，4 GB）复测：
  - 锁定后预填密码与“Live 默认密码：ezhou…”提示正常显示，“切换用户”已隐藏；
  - 清空密码提交显示“请输入密码”（截图 `r40-lock-empty-message.png`）；
  - 之后提交错误密码**只显示“解锁失败”**，不再叠加“请输入密码”
    （截图 `r41-lock-wrong-message.png`）；
  - 再输入 `ezhou` 后解锁成功回到桌面（截图 `r41-lock-unlocked-after-correct.png`）。
- 证据文件：`docs/test-evidence/r40-lock-prefilled-hint.png`、
  `r40-lock-empty-message.png`、`r41-lock-wrong-message.png`、
  `r41-lock-unlocked-after-correct.png`、`r40-ai-cli-timing.txt`。

未在实机上完成的验证：右侧“自动对齐图标”菜单的点击与拖拽实机操作（仅做了补丁静态
断言和 200 组 Positioner 语义模拟）；AI 下载在真实镜像上的断点续传/校验回退（仅做了
现有 Node 测试与代码路径审计）。

---

## 5. 证据与测试

- 完整 Node 测试（Windows 主机，PortableGit bash/perl/python 环境）：见第 4 节 r40 结果。
- 分类/缓存/版本关键单元测试位于 `tests/test_ai_advanced.mjs`（catalog、discovery、
  classification、image）与 `tests/test_ai_desktop.mjs`（静态接线与标签）；
  本轮已把旧断言改为 r40 版本号、`ref=r40`、Qwen 统一 chat、“图像生成”标签。
- 锁屏测试在 `tests/test_ai_desktop.mjs` 的 live lock screen 测试中断言新的
  `LockScreenUi-live.qml` 与 `ezhou-live-single-user` 接线；`verify.sh` 检查预填 QML 的
  空密码/默认密码提示、无 `lockScreenUiVisible` 守卫，以及 live 单用户 UI 变体。
- 启动画面/任务栏/此电脑修复的证据见 `docs/r38-boot-splash.md`、
  `docs/r39-this-pc-fix.md` 与 `docs/test-evidence/`。
