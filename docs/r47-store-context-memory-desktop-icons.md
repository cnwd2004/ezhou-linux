# r47 应用中心精简、AI 上下文压缩与长期记忆、deb 安装桌面图标

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r46`（构建提交 `c0e16f9`）

> 后续修复：r48 修复了 r47 应用中心因 AppStream 缓存路径遗漏导致列表为空，以及
> deb 安装进度/成功日志弹窗问题，详见 `docs/r48-store-catalog-and-deb-progress.md`。

## 1. 用户反馈与本次范围

用户确认 r46 已解决开始菜单/浏览器/性能/时间同步问题，并补充三项：

1. r46 在应用市场里仍能看到 Discover 的“关于”等模块；应用市场只应显示软件分类、安装、进度条、卸载，
   系统更新应后台自动进行，不应让用户主动升级，其他功能都简化；
2. 本地 AI 对话到一定数量报 `HTTP 400 ... request (4111 tokens) exceeds the available context size (4096 tokens)`；
   需要支持长对话、压缩上下文和长期记忆；
3. 安装微信 `.deb` 后桌面没有图标；其他 deb 安装后是否也不会自动创建桌面图标。

同时补齐 r46 修复文档：r46 的最终构建结果、QEMU 诊断证据和未完成的自动化边界已写入
`docs/r46-startmenu-browser-performance-timesync.md`。

## 2. 根因

### 2.1 应用市场仍显示 Discover 的关于/设置/更新等页面

- `ezhou-app-center` 此前只是 `exec plasma-discover` 的 shell 包装；r46 隐藏的是软件包安装的系统
  `.desktop` 入口，不会影响 Discover 窗口自身。
- Discover 6.3 的 `DiscoverWindow.qml`/`DiscoverDrawer.qml` 把 Home、Installed、Updates、Settings、
  About 编译进 Qt 资源并固定生成在侧栏/抽屉里；Debian 包不提供可直接覆盖的独立 QML 文件。
  仅从启动器加参数无法去掉这些页面。
- 应用中心也没有删除前端的“关于”菜单项；桌面右键“关于鄂州品牌网”按用户之前的选择保留，不属于应用市场。

### 2.2 AI 长对话 HTTP 400

- 模型服务用 `context_size` 默认 4096 启动；GUI 桥接进程 `_cmd_gui_bridge` 的 `messages` 会随每轮
  user/assistant 持续追加。此前只在请求中设置 `max_tokens=1536`，没有 token 预算、滑窗或压缩，
  r45 只修了复读采样；所以当累计 prompt 到 4111 token 时服务端直接拒绝。
- 现有长期记忆只有显式 `save_memory`/偏好提取和最近 20 条任务摘要，没有把压缩后的对话摘要写回
  长期记忆；重启/切换会话时 `load` 只截取 60 条历史，同样可能超过 4096。

### 2.3 deb 安装后桌面没有图标

- `ezhou-deb-install` 安装后只做 `ezhou-package-finalize`（刷新桌面数据库、菜单、MIME 等），
  从未把新包的 `applications/*.desktop` 复制到用户 `Desktop` 目录；Discover/AppStream 同样只写入
  开始菜单/收藏，不会主动创建桌面图标。
- 桌面初始图标只来自 `/etc/skel/Desktop` 里预置的 6 个入口，所以微信等后来安装的应用不会出现。

## 3. 修改

### 3.1 新的简化应用中心（替换 Discover 前端）

- `overlay/includes.chroot/usr/local/bin/ezhou-app-center` 从 shell 启动器改为 PyQt6 桌面程序：
  - 左侧软件分类（影音/网络/办公/开发/图形/游戏/教育/科学/系统/工具/设置/其他 + 全部）；
  - 右侧应用列表、搜索、详情（名称、分类、来源、简介/描述）、安装/卸载按钮、进度条与状态行；
  - 没有 Home、Installed、Updates、Settings、About 页面，也没有菜单里的关于入口；
  - 小型 Live 会话保留低内存提示，拒绝时调用安装器；其他情况直接打开。
- 新增 `overlay/includes.chroot/usr/local/libexec/ezhou_store_catalog.py`：
  - 直接读取 Debian AppStream XML（`/var/lib/swcatalog/xml` 等）和 Flatpak 导出的
    `appstream.xml.gz`；解析本地化 zh_CN 名称/摘要、分类、包名、appstream ID、Flatpak bundle；
  - 通过 `dpkg-query`/`flatpak list` 判断已安装状态；跳过 addon/console 组件；
  - apt 安装/卸载使用 `pkcon -p -y install/remove <pkgname>`（缺包名时回退 `appstreamcli`），
    Flatpak 使用 `flatpak install/uninstall -y --system --noninteractive`；
  - 安装成功后把应用对应的 `.desktop` 入口镜像到用户桌面（见 3.3）。
- `0001` 新增 `python3-pyqt6`、`unattended-upgrades`。
- 应用中心仍用原 `ezhou-app-center.desktop` / 桌面入口；`plasma-discover` 包保留在镜像中，
  但开始菜单入口已被 r46 隐藏，不再作为用户可见的“应用市场”。

### 3.2 系统更新改为后台自动

- 新增 `0192-ezhou-auto-upgrade.hook.chroot`：
  - 写 `/etc/apt/apt.conf.d/20auto-upgrades`：
    `Update-Package-Lists=1`、`Download-Upgradeable-Packages=1`、`Unattended-Upgrade=1`、
    `AutocleanInterval=7`、`CleanInterval=14`；
  - 写 `/etc/apt/apt.conf.d/51ezhou-unattended-upgrades`，允许 Debian stable/security/updates，
    `Automatic-Reboot=false`、`MinimalSteps=true`、`Remove-Unused-Dependencies=false`；
  - 启用系统自带的 `apt-daily.timer`、`apt-daily-upgrade.timer`（dpkg 安装后 timers.target.wants 链接）；
- 新增 `ezhou-flatpak-update.service`、`ezhou-flatpak-update.timer` 和
  `/usr/local/libexec/ezhou-flatpak-update`：每周后台执行 `flatpak update -y --system --noninteractive`，
  `Nice=15`、`IOSchedulingClass=idle`；由 hook 启用 timer。
- 应用中心没有“更新”页/按钮；Discover notifier 仍隐藏，用户无需主动升级。

### 3.3 AI 上下文压缩与长期记忆

在 `ezhou-ai` 中新增（不改 Rust 桌面端协议）：

- `_estimate_tokens()` / `_message_tokens()` / `_messages_tokens()`：本地保守 token 估算
  （中文按 1 字≈1 token、ASCII 按 3 字符≈1 token，宁高不低），避免额外网络 tokenize 往返。
- `_context_size()`、`_prompt_budget()`、`_safe_max_tokens()`：
  - 默认 4096/自定义 `context_size`；prompt 预算 = context − min(max_tokens, context/4) − 160；
  - 每次请求的 `max_tokens` 按剩余上下文动态收敛，双路径（`_chat_request` / `_chat_request_stream`）都生效；
- `_summarize_dropped()`：会用同一个本地模型把“已有摘要 + 被移出上下文的早期对话”压缩成 300 字以内摘要；
  输入本身也按 token 预算截断；模型调用失败/空响应时使用 `_fallback_summary()` 本地拼接，
  不会因为压缩调用失败再次 400。
- `_compact_context()`：
  - 先保留 system prompt，再按“用户消息开始的一轮”为组从最旧轮开始移出，直到估算 prompt 回到预算内；
  - 只修改 `messages` 这份模型侧上下文，不清空 GUI 保存的完整对话历史；GUI 仍可浏览/切换历史；
  - 单条消息/附件本身过大时，最后才截断当前 user 内容和（必要时）system prompt；
  - 工具调用轮（assistant tool_calls + tool 结果）作为整组一起移出，不会留下孤立 tool 消息。
- `_apply_state_summary()`：把滚动摘要附加到 system prompt 的“此前对话摘要”段；`_cmd_gui_bridge`
  维护 `state={"summary": ..., "system_prompt": ...}`，在每轮 user 重置 system 后自动重新附加；
- `_remember_conversation_summary()`：每次生成新摘要写入现有本地长期记忆（kind=`conversation_summary`，
  source=`compaction`）；`_habit_context()` 在后续会话注入最近两条摘要，同时 `_memory_relevant()`
  仍按当前问题匹配长期记忆。这样跨重启/新会话也能记得此前要点（显式 `save_memory` 机制保留）。
- `run_agent` 与 `_bridge_turn` 都在每次请求模型前调用 `_compact_context`；`load`/`reset` 清空摘要状态，
  load 后的历史在下一轮请求前同样被压缩。GUI 收到 `status` 事件“上下文已满，正在压缩…”。
- 注意：不是把模型上下文无限扩大，而是“窗口内保留近期原文 + 旧内容滚动摘要 + 长期记忆”，
  因此可持续对话且不再触发 context 超限错误。

### 3.4 deb/商店安装后创建桌面图标

- `ezhou-deb-install` 新增 `_create_desktop_shortcuts()`：
  - 安装成功后用 `dpkg-query -L <package>` 找 `/usr/share/applications`、`/usr/local/share/applications`
    下的 `.desktop`；只复制 `Type=Application`、有 `Exec`、非 `NoDisplay`/`Hidden` 的条目；
  - 复制到 `xdg-user-dir DESKTOP`（回退 `~/Desktop`），权限 0755，已存在则不覆盖；日志记录；
  - 成功提示增加“已创建桌面图标 N 个”；可用 `EZHOU_SKIP_DESKTOP_SHORTCUTS=1` 关闭（测试/维护）。
- 简化应用中心安装成功（apt/Flatpak）后调用 `ezhou_store_catalog.create_shortcuts_for_app()`：
  - apt 用 `dpkg-query -L pkgname` 找入口；Flatpak 从
    `/var/lib/flatpak/exports/share/applications/<app-id>.desktop` 复制；同样跳过隐藏/无 Exec 条目。
- `ezhou-sync-favorites` 在每次扫描“非镜像基线”的新应用时调用 `_ensure_desktop_shortcut()`：
  - 用 `EZHOU_FAVORITE_DESKTOP_DIR` 或 `xdg-user-dir DESKTOP`；把新应用入口复制到桌面（0755）；
  - 因此安装前已存在的新应用（例如微信）在下一次登录/路径触发时也会补桌面图标；
  - 构建时基线的自带软件不会被补到桌面，避免桌面被系统应用图标淹没；
  - 测试环境通过 `EZHOU_FAVORITE_DESKTOP_DIR` 隔离。
- 图标来源仍是应用包自身的 `.desktop`（含 `Name[zh_CN]`、`Icon`、`Exec`），不改写软件包文件。

## 4. 测试

本机（Windows，PortableGit bash/perl、bundled Python）执行：

- 全量 Node 测试：**98 项，88 通过、10 跳过、0 失败**
  （新增 r47 静态/结构测试、AppStream 解析测试、deb 桌面图标测试在非 Windows CI 执行；
  Windows 上 Python/Linux 集成用例按既有规则跳过）。
- 新增测试覆盖：
  - 应用中心脚本不再包含 `plasma-discover`/AboutPage/UpdatesPage，包含 PyQt6、分类/安装/卸载/
    QProgressBar，以及自动更新包和后台定时器配置；
  - AppStream parser fixture：zh_CN 名称/分类、pkgname、Flatpak bundle/app_id、installed 状态、
    跳过 addon；
  - deb 安装测试（Linux）：fake dpkg-query/ pkcon 输出下创建可执行 `wechat.desktop`，
    `NoDisplay` helper 不创建图标；
  - `ezhou-sync-favorites` 新装应用测试断言创建桌面图标且基线应用不创建；
  - AI 上下文静态测试：压缩函数、摘要长期记忆、两条请求路径的动态 max_tokens、bridge state；
  - AI runtime 压缩测试（Linux/CI）：30 轮长对话后 messages 低于预算、生成摘要、写入长期记忆。
- 本机直接执行 Python 压缩探针（bundled Python，模拟 30 轮中文长对话、摘要服务不可达时本地回退）：
  `before=17986, after=3414, budget=3424, count=12, removed=true, system_has_summary=true,
  remembered=true, safe_max=512`，通过；该探针与 CI runtime 测试路径一致。
- 语法检查：`python -m py_compile`（AI/应用中心/商店 catalog/deb 安装/sync）；
  `bash -n`（0192 hook、verify）；Node `--check`。
- 未在 Windows 本机真实运行 PyQt6；r47 的 Linux 实机验收由用户下载 ISO 后自行完成
  （按用户要求，构建成功后 agent 不再自动启动 QEMU/VM 验收）。

## 5. CI 构建与实机验证

- **提交 `363a804`（tag `v1.0.0-trixie-plasma6-r47`）**：
  GitHub Actions run `52461559788` **成功**；fast regression tests、AI desktop headless tests、
  `Build ISO`、`Verify ISO contents`、产物上传和 Draft Release 创建全部成功。
  产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r47-20261229.iso`，
  **2,222,653,440 字节**（Draft Release 拆分为 `.part01` 1,992,294,400 字节 +
  `.part02` 230,359,040 字节）；SHA-256 以 Draft Release 的 `SHA256SUMS` 为准
  （本机访问 release-assets 时出现网络连接失败，未能在本地复核该文本）。
- r47 **只构建并校验了一个 ISO**（tag `v1.0.0-trixie-plasma6-r47`、run `52461559788`），
  没有重复构建。为应用中心新增的 `vm_r47` QEMU 冒烟 job（workflow 提交 `ef2ae8d`，run
  `52464516737`）按用户要求取消，**未完成**；从 r47 起构建成功后由用户自己测试。
- 用户自测建议：
  1. 打开桌面“应用中心”：只出现分类/软件列表/安装/卸载/进度条；无 About、Updates、Settings、
     Home 等 Discover 页面；抽查 apt/Flatpak 安装与卸载、进度条；
  2. `systemctl list-timers` 查看 `apt-daily*`/`ezhou-flatpak-update.timer`，确认后台更新配置；
  3. 本地 AI 连续发送 > 20 轮消息/长上下文，确认不再 HTTP 400；观察压缩状态、模型记住旧内容；
     重启后新会话能引用此前摘要；`memory show`/GUI 记忆窗口能看到 `conversation_summary`；
  4. 安装一个带 `.desktop` 的本地 deb（如微信）后桌面出现可执行图标；从应用中心安装应用后同样出现；
     已存在的用户安装应用登录后应被补图标；系统自带应用不产生新桌面图标；
  5. 回归 r46：开始菜单仅浏览器+AI、通知铃铛、NTP、浏览器预热、面板/右键关于仍正常。

## 6. 风险与回滚

- 应用中心新前端依赖 `python3-pyqt6`；若 PyQt6 加载失败将无法打开商店。回滚可将
  `ezhou-app-center` 恢复为 r46 的 `exec plasma-discover` 包装（但会重新出现 Discover 的关于/更新页）。
- AppStream 数据为空/损坏时应用列表为空；代码跳过损坏 XML，需 `apt update`/`appstreamcli refresh` 后重开。
- `pkcon` 安装 apt 包可能弹出 polkit 密码框（安装后的普通用户）；Live `user` 的 PackageKit polkit 规则
  仍允许免密。卸载/安装失败在窗口状态行提示，不自动删除应用。
- 自动更新（unattended-upgrades/Flatpak timer）在后台占用网络/磁盘；均不自动重启（apt 配置 false）。
  如需停用，可删除 `0192` 对应配置/定时器并重建，或在硬盘系统 `systemctl disable --now apt-daily*.timer
  ezhou-flatpak-update.timer`。
- AI 压缩会在上下文接近满时额外调用一次本地模型生成摘要，首次压缩会增加响应延迟；
  摘要失败自动回退本地拼接，不阻断对话。长期记忆中的摘要可在记忆界面删除，`forget_memory` 支持；
  如不希望保存，可删除 `profile.json` 中 `conversation_summary` 条目或设置 `incognito`.
- 桌面图标创建只复制用户安装的入口；若用户手动删除了图标，`ezhou-sync-favorites` 后续运行会再次补
  （除非把该应用加入基线或维护自定义忽略）；基线自带软件不会补。
- 回滚整体：回退到 r46 tag `v1.0.0-trixie-plasma6-r46`/提交 `c0e16f9` 重新构建；或仅回滚某应用，
  不影响 r46 的菜单/预热/NTP。

## 7. 后续维护与测试约定（r47 起）

- **构建成功后由用户自行在虚拟机中测试**；agent 不再自动或主动触发 QEMU/VM 验收 workflow，
  也不因为文档修改而重新构建 ISO。只有用户明确要求时才重新构建或推送新标签。
- 每次修复都必须更新对应的 `docs/rNN-*.md`（r47 为本文档），至少记录：
  1. 用户现象与复现条件；2. 根因；3. 改动文件与具体行为；4. 自动化测试/语法检查结果；
  5. GitHub Actions 构建 run、tag、ISO 大小与校验值（取不到时说明原因和获取位置）；
  6. 实机验证由谁完成、结果或未验证边界；7. 风险与回滚方式。
- 纯文档更新只提交并推送对应分支，不移动已发布标签、不触发新的 ISO 构建；
  功能修复需要重建时才打新的 `v*` 标签。
- 后续如果在实机中发现新问题，请带上错误文本/截图和新场景，按问题现象→根因→确认→
  修复→补测试→更新文档→构建→用户测试的流程继续。
