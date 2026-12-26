# r38 桌面修复记录：通知图标、本地模型启动与预加载、EXE/MSI 自动安装、deb 安装体验

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r37`

本轮针对用户反馈的四类问题做了全链路排查与修复，并补充自动化回归检查
（`tests/test_r38_fixes.mjs`）。

## 1. 桌面底部消息通知图标

- **根因**：Fluent 图标主题里 `symbolic/status/notification-symbolic.svg` 只有固定
  `16×16` 尺寸（缺少 `viewBox`），且图标颜色硬编码为 `#363636`，在深色/浅色面板与
  22–24px 托盘尺寸下不会随配色方案重着色；同时通知图标在 `22x22/panel`、状态等
  多个 Plasma 会查询的目录/别名下缺失，导致托盘回退到其他图标主题或显示异常。
- **修复**：
  - 重写 `notification-symbolic`、`notification-new-symbolic`、
    `notification-disabled(-new)-symbolic`：增加 `viewBox="0 0 16 16"`，主体使用
    `currentColor` + `ColorScheme-Text`，新消息圆点使用 `ColorScheme-Highlight`
    （保留蓝色强调并在主题切换时同步）；补齐 `<style id="current-color-scheme">`。
  - `ezhou-fluent-icon-aliases` 新增通知图标别名安装：把上述主题感知 SVG 安装到
    `16x16/panel`、`16x16/status`、`22x22/panel`、`24x24/panel`、`32x32/status`，
    并补齐 `preferences-desktop-notification-symbolic` / `preferences-system-notifications-symbolic`
    等名称；同时保留旧版 Plasma 使用的非 symbolic 名称。
  - 首启布局脚本在托盘项中保留/固定 `org.kde.plasma.notifications`（仅在检测到该
    applet 被隐藏或禁用时修正，避免向无此 applet 的配置写入幽灵项），并在存在
    applet 时显式写入图标名。
  - 提供纯 SVG 回退副本 `/usr/share/plasma/desktoptheme/Fluent-light/icons/notification.svg`，
    同时保留有效的 gzip `notification.svgz`，兼容不支持 SVGZ 的渲染路径。

## 2. 本地 AI 大模型启动与模型列表预加载

### 2.1 已下载模型无法启动

- **根因**：
  - `_resolve_model()` 只检查 `is_file()`，不校验文件大小/SHA-256/GGUF 文件头；
    下载完成标记与列表“已下载”也只比较大小，损坏或截断的同尺寸文件会被当成可用，
    llama-server 随即退出且用户只看到“启动失败”。
  - 配置里的 `model` 未保存（旧版本下载、手动放文件）时，即使模型已下载也不会
    被自动选中。
  - 启动前没有检查 llama-server 的执行权限、共享库环境（`LD_LIBRARY_PATH`）和
    Vulkan 运行时能否真正执行；Vulkan 不可用时服务反复失败，没有自动回退 CPU。
- **修复**：
  - 新增 `_verify_model_file()`：校验存在性、目录声明大小、SHA-256（结果按
    path+size+mtime 缓存在 `~/.cache/ezhou-ai/model-verification.json`，避免每次
    重算 GB 级权重）与 GGUF 头；`model_download_status()`、`_cmd_models()`、
    `_download_worker()` 全部改用该校验，同尺寸损坏文件会报错并在重新下载时删除。
  - `_resolve_model()` 校验失败时自动回退到任意已通过校验的已下载文本模型并写回
    配置；`use` 命令同样做完整校验；图像/视频类模型不会被误交给 llama-server。
  - 新增 `_ensure_server_executable()`（缺少执行位时自愈 0755，失败给出明确错误）、
    `_server_runtime_check()`（用与服务相同的环境执行 `--version`）、
    `_effective_server()` 以及 Vulkan 失败标记：GPU 运行时启动依赖检查失败时自动
    回退 CPU 并记录 `vulkan-unusable`，避免 systemd 重启风暴；启动超时时附带
    `journalctl` 诊断。

### 2.2 模型管理列表开机预加载

- 新增 `ezhou-ai preload`：登录阶段由 `ezhou-ai-preload.service`（systemd 用户
  服务，`/etc/systemd/user/default.target.wants` 启用）和
  `ezhou-ai-preload.desktop` 自启动运行；刷新模型目录、持久化硬件缓存
  `~/.cache/ezhou-ai/hardware.json`、预校验已下载模型并写入模型列表快照
  `~/.cache/ezhou-ai/models-preload.json`。不加载模型、不启动 llama-server。
- `ezhou-ai models --json --fast`：签名一致时直接返回快照（无网络同步、无
  PCI/Vulkan 探测、无模型重复哈希）；没有快照时用本地缓存离线构建并写回，
  桌面端 `fetch_models(false)` 使用 `--fast`，打开模型管理窗口即无延迟展示；
  “检查更新”仍走 `--refresh` 并刷新快照。
- 硬件探测结果（PCI 显卡列表与 Vulkan 探测）持久化 24 小时，后续进程读取缓存，
  登录预加载与每次打开模型管理不再重复执行昂贵探测。

## 3. Linux 下 EXE/MSI 自动识别与无感安装

- **识别**：`ezhou-windows-open` 与登录监视器 `ezhou-windows-autostart` 同时按
  扩展名与文件头识别（EXE 的 `MZ`、MSI 的 OLE `d0 cf 11 e0 a1 b1 1a e1`）；
  新增 `ezhou-windows.xml` 共享 MIME 定义并更新 MIME 数据库；桌面项、系统
  `mimeapps.list` 与 `file-associations.json` 补齐
  `application/x-msdownload`、`application/x-dosexec`、
  `application/vnd.microsoft.portable-executable`、`application/vnd.ms-msi`、
  `application/x-msi-package` 等别名，避免不同来源的 EXE/MSI 无法触发关联。
- **自动准备运行环境**：`ezhou-windows-init` 在 Lite 版检测到缺少 Flatpak 运行
  环境时自动执行非交互安装（用户级优先，系统级兜底）；缺少 Wine Runner 时按
  固定 URL/大小/SHA-256 自动下载校验并解压，不再要求用户手动配置 Bottles。
- **自动触发安装流程**：`ezhou-windows-autostart` 监视下载目录、桌面与可移动
  介质（登录自启动 + 定时扫描，状态记录在
  `~/.config/ezhou-linux/windows-autoinstall.json`），发现新 EXE/MSI 后自动调用
  `ezhou-windows-open --install --auto`；MSI 通过 `msiexec /i ... /qn /norestart`
  触发安装，安装类 EXE 自动以 `/S /NORESTART` 启动并支持 `--command`/`-e`
  两级兜底；普通 EXE 直接运行。诊断只写日志，用户仍只看到品牌化提示。

## 4. deb 包安装体验

- **屏幕闪烁根因**：安装 deb 后 `/usr/share/applications` 变化触发
  `ezhou-app-favorites.path` → `ezhou-sync-favorites --restart`，旧实现执行
  `systemctl --user try-restart plasma-plasmashell.service`，整条面板/桌面被销毁
  重建，安装过程中出现明显闪烁。现在 `_refresh_launcher_after_install()` 只刷新
  KDE 菜单缓存（`kbuildsycoca6/5 --noincremental`），不再重启桌面进程。
- **桌面图标**：`ezhou-package-finalize` 新增 `_create_desktop_icons()`：根据刚
  安装软件包的 `.desktop` 条目在用户桌面目录（`xdg-user-dir DESKTOP` 或
  `~/Desktop`/`~/桌面`）创建可执行启动器（0755），支持 `/opt` 等其他位置的
  `.desktop`，跳过 `NoDisplay/Hidden` 与失效 Exec，保留已手工修改的桌面项；
  best-effort 写入 `metadata::trusted`，并 `utime` 桌面目录让 Plasma Folder View
  无重启刷新。用户级 finalizer 在 `ezhou-deb-install` 安装成功后自动调用。
- **移除完成后的日志弹窗**：`ezhou-deb-install` 成功时不再弹出“安装完成/日志路径”
  模态框，改为可选的 `notify-send` 非阻塞通知；错误时仍保留日志路径提示。

## 验证

### 开发机自动化

| 命令 | 结果 |
| --- | --- |
| `PYTHON=<python> node --test tests/test_desktop_config.mjs tests/test_software_center.mjs tests/test_local_ai.mjs tests/test_ai_desktop.mjs tests/test_ai_advanced.mjs tests/test_r38_fixes.mjs` | **86 tests / 77 passed / 9 skipped（Windows 上 POSIX-only 用例）/ 0 failed** |
| Python `py_compile`（ezhou-ai、ezhou-deb-install、ezhou-package-finalize、ezhou-sync-favorites、ezhou-windows-autostart 等） | 全部通过 |
| 手工场景：`preload` → `models --json --fast` 返回 `preloaded=true`；同尺寸损坏模型 `installed=false`、`use` 拒绝启动并报 SHA-256 错误 | 通过 |
| 手工场景：`ezhou-windows-autostart --once` 识别新 EXE/MSI 并 dry-run 触发 `--install --auto`，第二次扫描不重复 | 通过 |
| 手工场景：`ezhou-package-finalize._create_desktop_icons()` 生成带 `X-Ezhou-Desktop-Icon` 的 0755 桌面启动器 | 通过（Windows 无法验证 POSIX 权限位） |

### 环境边界

- 当前工作机为 Windows，未在真实 Linux/Plasma 会话与 ISO 中执行整盘验证；
  需在 Debian 13 Live/安装系统上按 `build.sh` → `verify.sh` → 桌面实机逐项复验
  通知图标显示、模型下载后启动、登录预加载耗时、EXE/MSI 自动安装与 deb 安装无
  闪烁/桌面图标显示。
