# r49 deb 安装纯进度窗口与 WPS 桌面图标修复

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r48`（构建提交 `4598985`）

## 1. 用户反馈

测试 r48 安装 WPS 的 `.deb` 后反馈：

1. 进度条窗口还会“弹出别的内容”/出现额外界面，希望直接显示进度条，能看到安装进度；
2. 安装完成后桌面可以显示图标（保证 deb 安装后能正常使用）。

延续用户约定：r49 构建成功后由用户自己测试，agent 只更新修复文档，不自动启动 VM 验收。

## 2. 根因

### 2.1 deb 安装的额外弹窗/文字

r48 的 `overlay/includes.chroot/usr/local/bin/ezhou-deb-install` 有三处额外界面：

- **安装前确认框**（main 中 `_confirm(gui, "安装 deb", "将安装：…继续？")`）：双击 `.deb`
  后先弹一个 kdialog 确认框，然后才出现进度窗口；
- **进度窗口内的原始输出**：`_run_streaming()` 每读到一行 `pkcon` 输出，除真实百分比外
  还把原始文本通过 `progress.text(text[:160])` 发到进度窗口，ProgressWindow 的 label
  随 `pkcon` 状态/英文日志不断改写，看起来像进度条上又弹出了别的内容；
- **成功后的通知**：`progress.close()` 后调用 `_notify(...)`，用
  `kdialog --passivepopup`（或 zenity notification）再弹“安装完成：… 已创建桌面图标…”，
  仍属于额外弹出内容。
- 另外：如果在**装到硬盘的系统**上首次安装系统软件包，PackageKit/polkit 可能弹出管理员
  密码授权框；这是系统安全授权，不属于本项目 UI，也不应绕过（Live 的 `user` 账号仍按
  既有 polkit 规则免密）。

### 2.2 WPS 桌面图标

r48 的 `_create_desktop_shortcuts()` 只遍历 `dpkg-query -L <package>` 返回的 `.desktop`
文件，并且只接受位于 `/usr/share/applications`、`/usr/local/share/applications` 下的
文件。WPS 等 deb 可能：

- 在 postinst 阶段生成 `.desktop` 入口（不属于包文件列表）；
- 入口的 `Exec`/`TryExec` 指向 `/opt/kingsoft/wps-office/office6/wps` 等 `/opt` 程序，
  或包名与 desktop 文件名不一致；
- 因此仅靠包内文件列表可能漏掉桌面入口，安装完成后桌面看不到 WPS 图标。

## 3. 修改

### 3.1 只保留单个进度窗口

- `overlay/includes.chroot/usr/local/libexec/ezhou-deb-progress`（PyQt6）：
  - 窗口只有静态安装标签 + `QProgressBar`，不再接受/显示 `text` 命令；
  - 标签在启动时一次性设置（如“正在安装 wps-office…”，取用户看到的包名）；
  - 进度条 `setTextVisible(True)`、`setFormat("%p%")`，未收到真实进度时保持 Qt
    `setRange(0, 0)` 忙碌动画；收到 `percent N` 后显示确定进度与百分比；
  - `done` 关闭窗口；该 helper 只负责窗口动画与百分比。
- `ezhou-deb-install`：
  - **GUI 不再弹安装前确认框**：只有 CLI（`not gui and not args.yes`）保留 y/N 确认；
    GUI 直接启动进度窗口；
  - 删除 `_Progress.text()` 和 `_notify()`；`_run_streaming()` 只把百分比解析结果
    `progress.percent(...)` 发给进度窗，原始 `pkcon` 行只写私有日志文件
    （`~/.cache/ezhou-software/deb-install-*.log`），不再显示在界面；
  - 删除主流程中所有 `progress.text(...)` 调用与安装完成后的通知弹窗；
  - 成功后进度设为 100%，GUI 停留约 0.4 秒让用户看到完成，然后关闭窗口；CLI 仍打印
    “安装完成：…”；
  - 错误/超时/校验失败仍先关闭进度窗再弹错误/警告对话框（保证安装失败可诊断）。
  - 依赖的 `zenity`/`kdialog` 仍用于错误/警告/文件选择，不再用于安装过程中的成功或进度提示。

### 3.2 WPS 等 deb 桌面图标补全

`ezhou-deb-install` 新增：

- `_desktop_program_tokens(fields)`：解析 `Exec`/`TryExec`，跳过 `env`、`变量=值` 前缀，
  取实际程序路径/token；
- `_desktop_entry_matches(fields, owned_paths, owned_names)`：当 desktop 入口是
  `Type=Application`、有 `Exec`、非 `NoDisplay`/`Hidden`，且 Exec/TryExec 指向的路径
  或程序名属于本次安装包通过 `dpkg-query -L` 列出的文件时匹配成功；
- `_create_desktop_shortcuts()` 现在收集每个包的 `owned_paths`/`owned_names`：
  1. 继续复制包内位于两个 applications 目录的 `.desktop`；
  2. 额外扫描 `/usr/share/applications` 与 `/usr/local/share/applications`（可用
     `EZHOU_DESKTOP_ENTRY_ROOTS` 覆盖）里的所有 `.desktop`，凡 `Exec`/`TryExec`
     指向本次包安装的程序（如 `/opt/kingsoft/wps-office/office6/wps`）即作为候选；
  3. 统一过滤 `Type=Application`、有 `Exec`、非 `NoDisplay`/`Hidden`，写入用户桌面
     （`xdg-user-dir DESKTOP`，回退 `~/Desktop`），权限 0755，已有同名文件不覆盖。
- 这样 WPS 的 Writer/表格/演示等入口（无论包内登记还是 postinst 生成）都会出现在桌面，
  双击即可用相应 `/opt` 程序启动；不会把无关应用或隐藏 helper 入口复制过去。
- `verify.sh` 的 deb 安装器检查同步更新为：无 `--passivepopup`、无 `_notify(`、
  GUI 不弹确认 `if not gui and not args.yes and not _confirm(`、存在
  `_desktop_entry_matches(`、进度窗口有 `setTextVisible(True)`。

## 4. 测试与验证

- 本机全量 Node 测试（Windows，bundled Python）：**101 项，91 通过、10 跳过、0 失败**；
  - 更新 `test_software_center.mjs` 静态断言：deb installer 不含
    `--passivepopup`/`_notify(`/`progress.text(`，包含
    `if not gui and not args.yes and not _confirm(`、`_desktop_entry_matches(`、
    `_desktop_program_tokens(fields)`；进度 helper 含 `setTextVisible(True)`、
    `setFormat("%p%")`，不含 `startswith("text ")`；
  - 新增 r49 纯函数测试：`Exec=/opt/kingsoft/wps-office/office6/wps %F` 入口在
    owned_paths/owned_names 命中；`Exec=env LANG=... /opt/.../wps %F` 跳过环境变量后
    仍命中；无关 Exec 与 `NoDisplay=true` 不命中；
  - 新增 r49 桌面图标测试（monkeypatch `_run` 返回 `/opt/.../wps`、`/opt/.../et`、
    `/usr/bin/wps` 等 owned 文件）：应用目录中 Writer/Spreadsheets 入口被复制到桌面，
    无关入口不复制，`Name[zh_CN]` 保留，创建 2 个图标（`chmod 0755`）。
- 语法检查：`python -m py_compile`（deb installer、progress helper）、`bash -n verify.sh`、
  Node `--check`。
- 本机 Windows 无法运行 PyQt6 实际进度窗；真实 WPS 安装的进度显示和桌面图标表现
  由用户下载 r49 ISO 后测试。

## 5. CI 构建

- **提交 `9b82a2c`（tag `v1.0.0-trixie-plasma6-r49`）**：
  GitHub Actions run `52483384114` **成功**（fast regression tests、AI desktop headless
  tests、`Build ISO`、`Verify ISO contents`、产物上传、Draft Release 创建全部成功）。
  只构建了一次。
  - 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r49-20261229.iso`，
    **2,222,653,440 字节**（Draft Release `.part01` 1,992,294,400 字节 +
    `.part02` 230,359,040 字节）；
  - SHA-256：`5bb60639122a3039e2b5629c9561a0a0f09d19ab12b782475f9143525e129ac5`
    （取自构建日志的 `ISO SHA-256` 行，与 Draft Release 的 `SHA256SUMS` 对应）。
- 构建成功后由用户自行测试；agent 未自动启动 VM 验收。
- 用户实测后继续反馈 **安装到硬盘（Calamares）侧栏黑色/关于调试按钮/密码字典错误**，
  见 r50 修复文档 `docs/r50-calamares-installer-fix.md`。

## 6. 风险与回滚

- GUI 取消安装前确认框后，双击 `.deb` 会立即开始系统安装；这是用户要求“直接显示进度条”
  的取舍。需要取消时由用户在 PackageKit 授权窗口取消（若出现）或安装结束后卸载。
  不想自动安装的用户可在文件管理器右键用 CLI 方式或联系维护者调整。
- 进度窗口依赖 PyQt6；helper 缺失时 `_Progress` 静默不显示但安装仍会继续，错误仍会
  弹对话框（此时用户看不到进度，需要检查日志）。`pkcon -p` 若不输出百分比，进度条保持
  忙碌动画，不显示假进度。
- 在 installed system 上首次包安装可能仍出现 polkit 管理员密码授权框；这是系统权限要求，
  本项目不绕过。Live `user` 仍免密。
- WPS 安装后自动复制多个入口（Writer/表格/演示等）；若用户不需要某个，可在桌面删除，
  后续不会自动重建（除非重新运行安装命令并同名覆盖策略仅“不存在才创建”）。
- 回滚：仅回退本 r49 提交恢复 r48 行为（会有确认框/原始输出/成功通知，且可能漏掉 WPS 图标）；
  整体回退到 `v1.0.0-trixie-plasma6-r48`（提交 `4598985`）重新构建。
