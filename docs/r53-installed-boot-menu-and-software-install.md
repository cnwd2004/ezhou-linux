# r53 安装后 GRUB 菜单、软件安装失败与残留“安装到硬盘”图标修复

日期：2026-12-30　基线：`v1.0.0-trixie-plasma6-r52.1`（构建提交 `f96b017`）

## 1. 用户反馈（带照片）

r52.1 已成功安装到硬盘并能进入 Ezhou Linux，但用户实测又发现：

1. 开机显示 GRUB 菜单，其中有 `Advanced options for Ezhou Linux GNU/Linux`、
   `Windows Boot Manager (on /dev/nvme0n1p1)`、`UEFI Firmware Settings` 等英文项，
   不是 LIVE 那样自动进入系统；
2. 双击下载的 `WeChatLinux_x86_64.deb`、`TRAE_CN-linux-x64.deb` 安装时，
   弹出 `PackageKit 安装失败（退出码 7）`，安装不了，不知道原因；
3. 已经安装到硬盘，桌面和开始菜单里仍有“安装到硬盘”图标，认为逻辑不对。

用户提供了 GRUB 菜单和 deb 安装错误两张照片。第 2 项未提供日志文件内容，因此
本版同时修复可确定的鉴权/后端回退路径，并让以后弹窗显示真实错误。

## 2. 根因

### 2.1 开机显示英文引导菜单

- r52 为了让双系统用户看到 Windows，把安装后的 `/etc/default/grub` 改成
  `GRUB_TIMEOUT=5` + `GRUB_TIMEOUT_STYLE=menu`（可见 5 秒菜单），并开启
  `GRUB_DISABLE_OS_PROBER=false`；
- Debian GRUB 的 `/etc/grub.d/10_linux` 会自动生成
  `Advanced options for Ezhou Linux GNU/Linux` 子菜单（旧内核/恢复模式）；
- Debian 的 `/etc/grub.d/30_uefi-firmware` 会生成英文 `UEFI Firmware Settings` 项；
- `Windows Boot Manager (on /dev/nvme0n1p1)` 由 os-prober 生成，是双系统所需的
  Windows 项。
- 我们的 `/etc/default/grub` 原先只保证 `GRUB_DEFAULT=0`，没有强制第一项、
  没有关闭恢复模式目标，也没有在安装后把 `Ezhou_Linux` 排到 UEFI 启动顺序前面；
  在固件仍优先启动 Windows Boot Manager 的机器上还需要手动按 F12。

### 2.2 `PackageKit 安装失败（退出码 7）`

- PackageKit 的 `pk-console.c` 中 `PK_EXIT_CODE_TRANSACTION_FAILED = 7`，
  退出码 7 只表示“安装事务失败”，**不包含具体原因**；
- r49 的 `ezhou-deb-install` 只把 `pkcon` 的 stderr 拼进 `CompletedProcess.stderr`，
  而 `_run_streaming()` 把 stderr 合并进 stdout 后返回 `stderr=""`，于是错误弹窗只显示
  “退出码 7”，真正原因只留在
  `~/.cache/ezhou-software/deb-install-*.log`；这是错误提示实现上的缺陷；
- 已安装系统没有 live 专用 polkit 规则
  （`49-ezhou-live-software.rules` 只对 `subject.user == "user"` 放行）；
  另外 PackageKit 的 Debian apt 后端、未联网/软件源不可达、缺少依赖或授权未完成，
  都会以事务失败退出 7 的形式出现；
- 安装后的 apt 源由 Debian `calamares-sources-final` helper 写入；如果该 helper 因
  `packages` 模块先移除 `calamares-settings-debian` 等原因未生效，或
  `/etc/apt/sources.list.d/debian-live-media.list` 残留，安装后系统的软件源也会不可用；
- 用户实际日志未提供，无法确认本次是 PackageKit 后端、权限还是网络导致；因此修复方案
  不依赖单一假设：PackageKit 失败时改用系统 `apt-get` 回退（经 pkexec 授权），并显示
  两边的真实错误输出，同时保证安装后 apt 源正确。

### 2.3 安装到硬盘后仍残留“安装到硬盘”图标

- live 专用入口在镜像中同时存在三份：
  - `/etc/skel/Desktop/install-ezhou.desktop`（桌面图标模板，安装用户时被复制到
    `/home/qq/Desktop/`）；
  - `/usr/share/applications/install-debian.desktop` 和
    `/usr/share/applications/install-ezhou.desktop`（开始菜单）；
  - `/usr/local/share/ezhou/install-ezhou.desktop`（模板）；
- Calamares 的 `shellprocess` 收尾脚本只删除 live 专用 sudoers/polkit 规则、
  锁屏密码文件、live 锁屏服务，**没有删除这些安装器入口**；
- 另外 Plasma 桌面布局文件里还写死了 `desktop:/install-ezhou.desktop` 位置，并把它列入
  系统桌面图标顺序，所以即使删除截图里看到的文件，布局的引用仍应一并清理。

## 3. 修改

### 3.1 安装后的 GRUB：隐藏 3 秒自动进入，Esc 可选 Windows

`overlay/hooks/normal/0100-ezhou-brand.hook.chroot`：

- `/etc/default/grub` 改为：
  - `GRUB_DEFAULT=0`（强制默认项为第一项 Ezhou Linux，不选 Advanced options）；
  - `GRUB_TIMEOUT=3`、`GRUB_TIMEOUT_STYLE=hidden`（开机隐藏菜单，3 秒后自动进入；
    根据 GNU GRUB 手册，隐藏倒计时期间按 **Esc / F4 或按住 Shift** 会显示菜单）；
  - `GRUB_DISABLE_OS_PROBER=false`（保留 Windows 项，供 Esc 菜单选择）；
  - `GRUB_DISABLE_RECOVERY=true`（不再生成恢复模式项）；
- 删除 `/etc/grub.d/30_uefi-firmware`，不再生成英文 `UEFI Firmware Settings` 项
  （需要进固件设置时仍可按 F2/F12 等固件按键）；
- 新增 `/usr/local/libexec/ezhou-uefi-boot-first`：安装完成时在 UEFI 条件下用
  `efibootmgr` 把已有的 `Ezhou_Linux` 启动项移到 BootOrder 首位（不创建/删除启动项；
  非 UEFI 或固件拒绝时静默跳过）。这样下次开机直接进入安装后的 GRUB，而不是
  Windows Boot Manager。

### 3.2 安装收尾清理 live 专用入口与 apt 源

- 新增 `/usr/local/libexec/ezhou-installed-finalize`，由 Calamares `shellprocess`
  在目标 chroot 中执行，删除：
  - `/usr/share/applications/install-debian.desktop`、`install-ezhou.desktop`；
  - `/usr/local/share/ezhou/install-ezhou.desktop`；
  - `/etc/xdg/autostart/calamares-desktop-icon.desktop`；
  - `/etc/skel/Desktop/install-debian.desktop`、`install-ezhou.desktop`；
  - `/root/Desktop/` 与 `/home/*/Desktop/` 下同上文件（当前已创建的用户也清理）；
  - 刷新桌面应用数据库；
- 同一脚本删除 `/etc/apt/sources.list.d/debian-live-media.list`，并在
  `/etc/apt/sources.list` 缺失、没有 `deb` 行、含 `cdrom:`/`file:` 或仍指向 live 介质时，
  写入 Debian trixie 的 `main non-free-firmware`、`trixie-updates`、
  `trixie-security`、`trixie-backports` 软件源；
- `overlay/includes.chroot/etc/calamares/settings.conf` 把 `shellprocess` 从 `packages`
  后移到 `sources-final` 之后、`umount` 之前，确保能清理最终状态并兜底 apt 源；
- `overlay/includes.chroot/etc/calamares/modules/shellprocess.conf` 追加调用上述两个
  脚本（`ezhou-installed-finalize`、`ezhou-uefi-boot-first`）；
- `0100` hook 给三个新脚本设置 0755。

### 3.3 本地 deb 安装：失败回退系统 apt 并显示真实错误

- 新增 `/usr/local/libexec/ezhou-apt-install`：
  - 仅接受 `install` / `remove` 两种模式；
  - `DEBIAN_FRONTEND=noninteractive`、`DPkg::Lock::Timeout=120`（等待首次启动时的
    unattended-upgrades/apt 锁）；
  - `apt-get -o "DPkg::Lock::Timeout=120" install -y --allow-downgrades <本地 deb 或包名>`；
  - 用于 PackageKit 事务失败时的回退。
- `ezhou-deb-install`：
  - 新增 `_error_summary()`，从命令输出中筛出最后的关键错误行；
  - `pkcon -p -y --allow-untrusted install-local` 失败后，记录失败并调用
    `pkexec /usr/local/libexec/ezhou-apt-install install <本地 deb...>`（由 KDE
    polkit 代理弹出管理员密码窗口；授权后直接运行系统 apt-get）；
  - 回退成功则继续校验 `dpkg-query` 状态、创建桌面快捷方式、运行
    `ezhou-package-finalize`，只显示进度窗口，不弹成功弹窗；
  - PackageKit 与 apt 回退都失败时，弹窗同时显示两个退出码、过滤后的真实错误行和日志
    路径，并提示“如果弹出管理员密码窗口，请输入安装系统时设置的密码”；
  - 支持 `EZHOU_APT_HELPER` 以便测试替换 helper。
- `ezhou-app-center`：
  - `CommandWorker` 支持备用命令：`pkcon` 失败时同样通过 `pkexec` 调用 apt helper；
  - 记录最后 8 行输出并把真实错误附在失败弹窗中，不再只显示退出码；
  - 仅对 apt 包启用回退，Flatpak 路径保持不变。

### 3.4 构建校验与测试

`verify.sh` 新增/修改：

- 必需与解包列表加入三个新脚本、`etc/calamares/settings.conf`；
- 校验 `ezhou-installed-finalize` 存在且可执行、清理 `install-ezhou/install-debian`
  入口、删除 live 媒体 apt 源并包含 `trixie-security` 兜底源；
- 用 awk 校验 `settings.conf` 中顺序为 `sources-final` → `shellprocess` → `umount`；
- 校验 `ezhou-deb-install` 和 `ezhou-app-center` 都引用 apt helper；
- 校验 `/etc/default/grub` 为 `GRUB_DEFAULT=0`、`GRUB_TIMEOUT=3`、
  `GRUB_TIMEOUT_STYLE=hidden`、`GRUB_DISABLE_OS_PROBER=false`、
  `GRUB_DISABLE_RECOVERY=true`，且 rootfs 不再包含
  `/etc/grub.d/30_uefi-firmware`；
- 校验 `ezhou-uefi-boot-first` 可执行且包含 `efibootmgr -o` / `Ezhou_Linux`；
- 输出新的 OK 文案（已安装 GRUB 自动启动、UEFI 固件项已移除、安装后清理与 apt 源兜底、
  App Center apt 回退、deb 安装器回退）。

`tests/test_desktop_config.mjs` / `tests/test_software_center.mjs`：

- r52 的“可见 5 秒菜单”断言改为 r53 的“隐藏 3 秒 + Esc 菜单 + 默认 0 + 禁用恢复模式”；
- 新增 r53 清理/回退静态测试，覆盖 shellprocess 插件、settings 顺序、新 helper、
  deb 安装器与 App Center 的回退/错误摘要；
- 新增 Linux 才运行的 Python 集成测试：模拟 `pkcon` 退出 7，确认回退到
  `pkexec` + apt helper 后成功并写日志；Windows 本机按既有规则跳过。

## 4. 测试与验证

- 本机（Windows，PortableGit bash/perl，bundled Python）：
  - Shell 语法检查：`verify.sh`、`0100` hook、三个新脚本均通过；
  - Python 编译检查：`ezhou-deb-install`、`ezhou-app-center` 通过；
  - 全量 Node 测试：**106 项，95 通过、11 跳过、0 失败**；
    Windows 跳过的是 POSIX-only 用例（含新增 pkexec 回退 Python 用例）。
- 上游/文档依据：
  - Calamares v3.3.14 `ShellProcessJob`/`CommandList` 使用 `/bin/sh -c` 执行每条
    `script`，并支持 `dontChroot: false`；
  - GNU GRUB 手册：`GRUB_TIMEOUT_STYLE=hidden` 时先等待 `GRUB_TIMEOUT`，期间按
    Esc/F4 或按住 Shift 显示菜单，超时后启动默认项；
  - Debian `30_uefi-firmware` 脚本会无条件生成 `UEFI Firmware Settings`，删除它即可
    消除该项；
  - PackageKit `pk-console.c`：`PK_EXIT_CODE_TRANSACTION_FAILED = 7`；
  - Debian `packagekit` 使用 `-Dpackaging_backend=apt`，`apt-job.cpp` 支持
    `PK_ROLE_ENUM_INSTALL_FILES`，但本地 deb 事务仍可能失败，因此保留回退。
- 实际 GRUB 隐藏/自动启动、Esc 显示菜单、Windows 保留、UEFI BootOrder 调整、
  PackageKit 失败后的 pkexec 授权与 apt 回退，需由用户用 r53 ISO 重新安装后在真机/VM
  验证；agent 未自动启动 VM 验收。

## 5. CI 构建

### 5.1 首次构建失败（保留已发布的失败 tag）

- 提交 `dfaf980`（tag `v1.0.0-trixie-plasma6-r53`）触发的 run `52656017925`
  在 `Run fast regression tests` 阶段失败，`Build ISO` 及后续步骤均未执行、未生成 ISO。
- 失败原因是新增的 Linux 集成测试自身写错了路径：测试里
  `writeExecutable(helper, ...)` 传入绝对路径，而辅助函数再次 `path.join(bin, name)`，
  导致拼接出不存在的 `/tmp/.../bin/tmp/.../bin/fake-apt-install`。这是测试代码 bug，
  不是产品回退逻辑失败（产品 Python 脚本的编译检查通过）。
- 修正测试为 `writeExecutable("fake-apt-install", ...)` 后重新提交并打新 tag
  `v1.0.0-trixie-plasma6-r53.1`；已发布的 `v1.0.0-trixie-plasma6-r53` 失败 tag 不移动、不删除。

### 5.2 修正构建

- 修正提交 `6230487`（tag `v1.0.0-trixie-plasma6-r53.1`，在 r53 分支上；不移动
  `v1.0.0-trixie-plasma6-r53` 失败 tag）：GitHub Actions run `52657223499` **成功**
  （fast regression tests、AI desktop headless tests、`Build ISO`、`Verify ISO contents`、
  产物上传、Draft Release 创建全部成功）。
  - Linux CI 中新增的 Python 集成测试
    `r53: deb installer falls back to privileged apt-get when PackageKit fails` 通过
    （日志 `ok 99`）；该用例在 Windows 本机按既有规则跳过。
  - `Verify ISO contents` 日志确认：
    - `OK: installed GRUB auto-boots Ezhou Linux after a hidden 3-second timeout; Esc reveals the Windows/Linux menu`
    - `OK: the English UEFI Firmware Settings GRUB entry is removed from the installed system`
    - `OK: installed cleanup runs after sources-final, removes live installer icons and guarantees Debian apt sources`
    - `OK: App Center is the simplified category/install/progress store with a system-apt fallback (no Discover pages)`
  - 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r53.1-20261230.iso`，
    **2,239,365,120 字节**（Draft Release `.part01` 1,992,294,400 字节 +
    `.part02` 247,070,720 字节）；
  - SHA-256：`b5afd8309bf1692da761d2bbc55c4772bc488c983528bb9345f94aa744f9deb1`
    （取自构建日志的 `ISO SHA-256` 行，与 Draft Release 的 `SHA256SUMS` 对应）。
- 构建成功后由用户自行测试；agent 未自动启动 VM 验收。开机是否自动进入 Ezhou Linux、
  Esc 是否能调出 Windows 菜单、`Ezhou_Linux` UEFI 顺序、重装后图标是否消失，以及
  WeChat/TRAE 等本地 deb 在 pkexec 授权后能否由 apt-get 成功安装，需用户用 r53.1 ISO
  重新安装后在真机/VM 验证。

## 6. 风险与回滚

- **隐藏菜单**：单系统也会等待 3 秒（无可见菜单）；要进 Windows，需在 3 秒内按
  Esc/F4 或按住 Shift。若超时，会直接进入 Ezhou Linux；这是按“开机自动进入”的要求做的
  取舍。可把 `GRUB_TIMEOUT_STYLE` 改回 `menu`、`GRUB_TIMEOUT` 调大后重新构建。
- **UEFI 启动顺序**：`ezhou-uefi-boot-first` 只重排已有的 `Ezhou_Linux` 项，不改/不删
  Windows 启动项；若固件拒绝 `efibootmgr -o`，脚本静默跳过，需在固件设置里手动把
  `Ezhou_Linux` 放在第一位。如果 Ezhou GRUB 损坏，可在固件菜单里选 Windows Boot Manager。
- **apt 回退需要管理员授权**：`pkexec` 会弹 KDE 授权窗口，必须输入安装系统时设置的用户
  密码（该用户属于 sudo 组）。如果取消或没有 polkit 代理，将显示明确错误。没有添加
  安装后免密安装规则，避免放宽系统权限。
- **软件安装根因未确认**：因未取得用户日志，本次通过“PackageKit 失败后直接 apt-get”
  绕过后端差异，并显示真实错误；若失败原因是机器没有联网/软件源无法访问，回退也会失败，
  弹窗会显示真实网络/源错误，用户需先联网。WeChat/TRAE 第三方 deb 本身若缺少 Debian 仓库
  依赖，apt 同样会报错（但错误可见）。
- **残留图标清理**：只在安装完成时清理目标系统和已创建用户家目录；已经安装好的 r52.1
  系统不会自动变化，需重新用 r53 安装，或手动删除
  `~/Desktop/install-ezhou.desktop` 及 `/usr/share/applications/install-{debian,ezhou}.desktop`。
- **回滚**：回退本 r53 提交即恢复 r52.1 的可见 5 秒菜单、PackageKit-only 安装（无回退）
  和残留 live 安装入口；整体回退 tag `v1.0.0-trixie-plasma6-r52.1`（提交 `f96b017`）
  后重新构建。
