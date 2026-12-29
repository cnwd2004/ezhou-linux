# r52 安装到硬盘 GRUB 失败与 Windows 双系统引导修复

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r51`（构建提交 `6f26f8a`）

> 后续：r52.1 实测后用户反馈开机 GRUB 仍显示多个英文菜单项、安装本地 deb 失败，
> 且安装到硬盘后仍残留“安装到硬盘”图标；已由 r53 修复，见
> `docs/r53-installed-boot-menu-and-software-install.md`。

## 1. 用户反馈

r51 ISO 已能通过密码和位置页面，但继续安装到硬盘时在最后阶段失败：

- Calamares 弹窗“安装失败 / 启动加载器安装出错”，详情为
  `无法安装启动加载器。安装命令 <pre>grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=Ezhou_Linux --force</pre> 返回错误代码 1。`
- 用户同时提出：普通用户（“小白”）不知道怎样在分区页面安装双系统，担心被分区界面绕晕；
  要求保留原有 Windows 系统不变，安装 Ezhou Linux 时不删除 Windows。

按约定构建成功后由用户自行测试，agent 只更新本修复文档，不自动启动 VM 验收。

## 2. 根因

### 2.1 GRUB 失败：live 根文件系统缺少 GRUB 目标模块（UEFI 与 BIOS 均受影响）

- r51 构建日志显示，在 live-build 生成 `filesystem.squashfs`（`lb binary_rootfs`）之前，
  chroot 中与 GRUB 相关的包只有 `grub-common`（提供 `/usr/sbin/grub-install`、
  `grub-mkconfig` 等脚本）以及 `os-prober`、`efibootmgr`；
  **没有** `grub-efi-amd64-bin`、`grub-efi-amd64`、`grub-pc-bin`、`grub-pc`、`shim-signed`。
- live-build 只为 ISO 自身的启动准备 GRUB：它在 `binary_rootfs` 之后执行
  `lb binary_grub-pc`、`lb binary_grub-efi`，此时 squashfs 已经生成，
  这些 GRUB 模块只进入 ISO 的启动区，不会进入安装后复制到硬盘的 live rootfs。
  r51 的 `0001-ezhou-packages.hook.chroot` 使用了 `--no-install-recommends`，也没有显式
  安装 GRUB 包，因此最终目标系统只有 `grub-install` 可执行文件，却没有
  `/usr/lib/grub/x86_64-efi/`（或 `i386-pc/`）下的模块和 `modinfo.sh`。
- Calamares 的 `bootloader` 模块在目标 chroot 中调用
  `grub-install --target=x86_64-efi ...`；缺少目标模块时 `grub-install` 以 1 退出
  （典型错误 `/usr/lib/grub/x86_64-efi/modinfo.sh doesn't exist`），
  于是界面出现截图中的“返回错误代码 1”。这解释了为什么密码、位置、分区都通过，
  却卡在最后的启动加载器安装。
- 同样的缺失会让传统 BIOS 模式下的 `grub-install --target=i386-pc` 失败，
  因此 UEFI 与 BIOS 两条安装路径都要修复。
- `grub-install` 在 Debian trixie 中默认启用 UEFI Secure Boot 支持
  （`util/grub-install.c` 的 `uefi_secure_boot = 1` 默认值），需要签名版 GRUB
  `grub-efi-amd64-signed` 与 `shim-signed`；r51 rootfs 也未包含它们。

### 2.2 双系统：GRUB 菜单被隐藏且未启用 Windows 探测

- `overlay/hooks/normal/0100-ezhou-brand.hook.chroot` 生成的 `/etc/default/grub`
  为 `GRUB_TIMEOUT=0`、`GRUB_TIMEOUT_STYLE=hidden`（原 r45 为了单系统快速启动）；
  即使 Windows 被探测到，开机也没有菜单可选，默认直接进入 Ezhou Linux。
- Debian trixie 的 `grub-mkconfig.in` 把 `GRUB_DISABLE_OS_PROBER` 默认设为 `true`；
  必须显式写入 `GRUB_DISABLE_OS_PROBER=false` 才会调用 `os-prober` 生成 Windows 菜单项。
  r51 的 `/etc/default/grub` 没有该设置。
- `ntfs-3g`（含 `/usr/sbin/ntfsresize`）未在 live rootfs 中（r51 构建日志里只出现在
  推荐包列表），Calamares 的“并存安装”要缩小 Windows NTFS 分区时无法工作。
- r51 的分区页面使用 Calamares 上游默认配置（没有 `/etc/calamares/modules/partition.conf`）：
  初始不选择任何模式、显示手动分区/加密/LVM/交换类型/文件系统等多个选项，
  对不熟悉分区的用户容易误点“抹除磁盘”或手动删除 Windows。

## 3. 修改

### 3.1 在 live rootfs 安装完整 GRUB、签名 shim 与 NTFS 工具

`overlay/hooks/normal/0001-ezhou-packages.hook.chroot` 的 `apt-get install` 列表新增：

- `grub-efi-amd64-bin`（UEFI `x86_64-efi` 模块）；
- `grub-efi-amd64-signed`（签名版 GRUB，Secure Boot 用）；
- `shim-signed`（`grub-efi-amd64-signed` 的 Recommends，`--no-install-recommends`
  不会自动装，需显式加入）；
- `grub-pc-bin`（BIOS `i386-pc` 模块和 `grub-bios-setup`）；
- `os-prober`（已在 r51 rootfs 中，显式声明避免依赖变化后丢失）；
- `ntfs-3g`（`ntfsresize`，用于“并存安装”缩小 Windows NTFS 分区）。

没有安装 `grub-efi-amd64` / `grub-pc` 元包：Debian 中这两个元包互相 Conflicts
（首次 r52 构建因此失败，见第 5 节），而 Calamares 安装目标系统只需要它们依赖的
`-bin` 模块包。`grub-pc-bin` 把 `grub-bios-setup` 放在
`/usr/lib/grub/i386-pc/grub-bios-setup`，没有 `grub-pc` 元包提供的
`/usr/sbin/grub-bios-setup`；因此在同一 hook 末尾补建相对路径符号链接：

```
ln -s ../lib/grub/i386-pc/grub-bios-setup /usr/sbin/grub-bios-setup
```

（仅在文件存在且链接不存在时执行），保证 UEFI 和 BIOS 两种安装模式都能调用
`grub-bios-setup`。

目标系统由 Calamares `unpackfs` 从 live rootfs 解包，因而会自动带上这些包。
安装后的 `/usr/lib/grub/x86_64-efi/modinfo.sh`、`/usr/lib/grub/i386-pc/modinfo.sh`、
`/usr/lib/shim/shimx64.efi.signed`、`/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed`
使 UEFI/BIOS 和 Secure Boot 的 `grub-install` 都能工作。

### 3.2 简化分区页面：默认“并存安装”，隐藏高风险/高级选项

新增 `overlay/includes.chroot/etc/calamares/modules/partition.conf`：

- `initialPartitioningChoice: alongside`：有 Windows 的磁盘默认选中“并存安装”；
- `allowManualPartitioning: false`：隐藏“手动分区”，避免新手误删 Windows 或创建错误分区；
- `enableLuksAutomatedPartitioning: false`、`lvm.enable: false`：隐藏加密与 LVM 按钮；
- `userSwapChoices: [small]`、`initialSwapChoice: small`：只保留自动小容量交换分区，
  不显示交换类型下拉框；
- `defaultFileSystemType: "ext4"`、`availableFileSystemTypes: ["ext4"]`：
  只提供 ext4，不显示文件系统下拉框；
- `efi` 挂载点保持 `/boot/efi`（Calamares 在并存/取代模式下复用现有
  EFI 系统分区，不格式化 Windows 的 ESP）。

Calamares 3.3.14 的 `ChoicePage.cpp` 确认：并存模式下会保留现有 EFI 系统分区并自动
把它挂载到 `/boot/efi`；缩小的分区由 `doAlongsideApply()` 只调整所选分区尾部空间，
在空出的空间新建根分区，不会重建整个分区表或删除 Windows。

### 3.3 安装后启动菜单显示 Windows

`overlay/hooks/normal/0100-ezhou-brand.hook.chroot` 的 `/etc/default/grub`：

- `GRUB_TIMEOUT=5`、`GRUB_TIMEOUT_STYLE=menu`（由 r45 的隐藏 0 秒改为可见 5 秒菜单）；
- `GRUB_DISABLE_OS_PROBER=false`；
- 保留原有 `GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"`、背景图和 `GRUB_DISTRIBUTOR`。

这样安装后的 GRUB 菜单中会列出 Ezhou Linux 与 Windows（由 `os-prober` 生成），
默认等待 5 秒；ISO 自身启动菜单仍由 live-build 生成，保持隐藏 0.1 秒，不受影响。

### 3.4 启动器：检测到 Windows 时先给出双系统操作向导

`overlay/includes.chroot/usr/local/bin/ezhou-installer` 新增：

- `has_windows_partition()`：用 `lsblk -no FSTYPE` 检测 `ntfs`/`ntfs3`/`BitLocker` 分区
  （失败时回退 `blkid`），不挂载任何分区；
- 检测到 Windows 分区时，启动 Calamares 前用 zenity（回退 kdialog/yad）弹出
  中文“保留 Windows 的双系统安装”对话框，明确告诉用户：
  1. 选择“并存安装”（Install alongside）；
  2. 在磁盘条中点击 Windows 分区（通常是最大的 NTFS 分区）；
  3. 拖动底部滑块给 Ezhou Linux 留空间（建议至少 40 GB）；
  4. 不要选“抹除磁盘”或“取代一个分区”；
  5. 安装前先在 Windows 中关闭 BitLocker / 设备加密并正常关机（不要休眠）。
- 用户点“退出安装”则退出，不启动 Calamares；点“继续安装”后正常启动。
- 无 Windows 分区时不弹该向导，直接进入安装器。

### 3.5 构建校验与测试

`verify.sh`：

- 必需/解包文件列表新增 `etc/calamares/modules/partition.conf`，以及 GRUB 模块、
  `grub-install`、`os-prober`、`ntfsresize`、签名 shim/GRUB 文件检查；
- 安装器检查新增：
  - `partition.conf` 必须预选 `alongside`、隐藏手动/LUKS/LVM、只用 ext4 与单一
    `small` 交换选项；
  - 启动器必须包含 Windows 检测、`并存安装`、`BitLocker` 向导文本；
  - rootfs 必须含 `x86_64-efi`/`i386-pc` 的 `modinfo.sh`、`grub-install`、
    `os-prober`、`ntfsresize`、`shimx64.efi.signed`、`grubx64.efi.signed`；
- 安装后 GRUB 检查由“0 秒隐藏”改为 `GRUB_TIMEOUT=5`、`GRUB_TIMEOUT_STYLE=menu`、
  `GRUB_DISABLE_OS_PROBER=false`，输出
  `OK: installed GRUB shows the Windows/Linux boot menu for 5 seconds and probes Windows`。

`tests/test_desktop_config.mjs`：

- r45 的隐藏 GRUB 断言改为 r52 的可见菜单 + os-prober 断言；
- 新增用例 `r52: installer has GRUB UEFI/BIOS modules and a simple alongside-Windows flow`，
  断言包列表包含 GRUB/shim/os-prober/ntfs-3g、partition.conf 的并存默认与精简选项、
  启动器向导文本及 verify 新检查文案。

## 4. 测试与验证

- 本机全量 Node 测试（Windows，bundled Python）：
  **104 项，94 通过、10 跳过、0 失败**；
- 语法检查：`bash -n verify.sh`、`bash -n ezhou-installer`、
  `bash -n 0001-ezhou-packages.hook.chroot`、`bash -n 0100-ezhou-brand.hook.chroot`
  均通过；
- 对照上游 Calamares v3.3.14 源码：
  - `src/modules/bootloader/main.py` 的 `run_grub_install()` 确为
    `grub-install --target=<arch>-efi --efi-directory=/boot/efi --bootloader-id=<brand>
    --force`，与用户截图命令一致；这说明失败发生在缺少目标模块的 `grub-install`；
  - `src/modules/partition/gui/ChoicePage.cpp` 确认 `alongside` 会在离开页面时把现有 ESP
    挂载到 `/boot/efi`，`enableLuksAutomatedPartitioning/lvm` 控制高级按钮显示；
- 对照 Debian `grub2 2.12-9+deb13u4` 源码：`grub-install.c` 默认
  `uefi_secure_boot = 1`，`grub-mkconfig.in` 默认 `GRUB_DISABLE_OS_PROBER="true"`；
- Debian 包文件列表确认：`grub-efi-amd64-bin` 提供 `x86_64-efi/modinfo.sh`，
  `grub-pc-bin` 提供 `i386-pc/modinfo.sh`，`grub-efi-amd64-signed` 提供 signed grub，
  `shim-signed` 提供 `shimx64.efi.signed`，`ntfs-3g` 提供 `ntfsresize`；
- 本机 Windows 无 X/Qt，也无法启动 QEMU（按约定由用户测试），因此 GRUB 实际安装、
  分区缩小、Windows 菜单和启动结果由用户下载 r52 ISO 后在虚拟机/真机验证。

## 5. CI 构建

### 5.1 首次构建失败（保留已发布的失败 tag）

- 提交 `1730b9c`（tag `v1.0.0-trixie-plasma6-r52`）触发的 run `52542367348`
  在 `Build ISO (live-build)` 的 hooks 阶段失败，日志明确显示：
  `grub-efi-amd64 : Conflicts: grub-pc but ... is to be installed`、
  `E: Unable to correct problems, you have held broken packages.`
- 原因：Debian 的 `grub-efi-amd64` 与 `grub-pc` 元包互斥，不能同时安装。
  已发布的 tag 不移动/不删除；改用 `grub-efi-amd64-bin` + `grub-pc-bin` 模块包
  并补 `/usr/sbin/grub-bios-setup` 符号链接后，提交到 r52 分支并打新 tag 重新构建一次。
- 该失败发生在安装包解析阶段，尚未生成 ISO、未进入 `Verify ISO contents`。

### 5.2 修正构建

- 修正提交 `f96b017`（tag `v1.0.0-trixie-plasma6-r52.1`，在 r52 分支上；不移动
  `v1.0.0-trixie-plasma6-r52` 失败 tag）：GitHub Actions run `52544810722` **成功**
  （fast regression tests、AI desktop headless tests、`Build ISO`、
  `Verify ISO contents`、产物上传、Draft Release 创建全部成功）；修正后只构建了一次。
  - `Verify ISO contents` 日志确认：
    - `OK: live rootfs contains GRUB UEFI/BIOS modules, signed shim, os-prober and NTFS resize support`
    - `OK: installer preselects alongside-Windows mode, hides manual/LUKS/LVM and uses ext4 with automatic small swap`
    - `OK: installer shows the dual-boot guide when a Windows NTFS/BitLocker partition is present`
    - `OK: installed GRUB shows the Windows/Linux boot menu for 5 seconds and probes Windows`
  - 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r52.1-20261229.iso`，
    **2,239,365,120 字节**（Draft Release `.part01` 1,992,294,400 字节 +
    `.part02` 247,070,720 字节）；
  - SHA-256：`27e94af8d094140196e9ef634892fda8f8479dc8de9ad7113fd8605fa5fe97af`
    （取自构建日志的 `ISO SHA-256` 行，与 Draft Release 的 `SHA256SUMS` 对应）。
  - 与 r51 ISO（2,224,832,512 字节）相比增加约 14.5 MB，主要来自 GRUB UEFI/BIOS
    模块、签名 GRUB / shim 和 `ntfs-3g`。
- 构建成功后由用户自行测试；agent 未自动启动 VM 验收。GRUB 实际安装、
  “并存安装”缩小 Windows NTFS 分区、开机 5 秒菜单显示 Windows、Windows 是否正常保留
  以及能否进入 Ezhou Linux，由用户下载 r52.1 ISO 后在虚拟机/真机验证。

## 6. 风险与回滚

- **GRUB 包体积**：新增 `grub-efi-amd64-bin`、`grub-efi-amd64-signed`、`shim-signed`、
  `grub-pc-bin`、`ntfs-3g`，rootfs 增大约十几 MB，但这是修复 `grub-install` 失败和
  Windows 探测/缩小的必要条件。`grub-pc-bin` 与 `grub-efi-amd64-bin` 可共存；
  不能改成同时安装 `grub-pc`/`grub-efi-amd64` 元包（两者 Conflicts）。
- **Secure Boot**：`grub-install` 在 Debian 默认使用签名版 GRUB/shim；若某固件不信任
  Debian 签名或用户在固件中禁用了相关密钥，可能仍需在固件设置中关闭 Secure Boot 或
  导入签名。r52 已把签名文件放入目标系统，但未在真机 Secure Boot 环境验证。
- **默认并存模式**：`initialPartitioningChoice: alongside` 在空磁盘上不会选中任何可见按钮
  （并存不可用），用户仍需手动点击“抹除磁盘”；在有 Windows 的磁盘上需要用户点击
  Windows 分区并拖动滑块，向导已解释。若 Windows 分区启用了 BitLocker、没有足够可缩小
  空间或不是 NTFS，Calamares 可能不提供“并存安装”，此时不应强行安装，需先关闭
  BitLocker/腾出空间；手动分区已隐藏，如需高级布局可由维护者把
  `allowManualPartitioning` 改为 `true` 后重新构建。
- **GRUB 菜单可见**：单系统用户也会看到 5 秒菜单（不再 0 秒隐藏），这是双系统可选择的
  代价；如需恢复可改 `GRUB_TIMEOUT=0`/`GRUB_TIMEOUT_STYLE=hidden` 并重新构建，
  但会再次隐藏 Windows 选项。
- **Windows 保持**：并存模式只缩小所选的 Windows 分区并在其后的空闲空间新建 Linux 分区，
  不改写 Windows 分区内容；但分区操作本身有风险（BitLocker、休眠、磁盘错误、断电等），
  因此用户应先备份重要数据并关闭 BitLocker。
- **回滚**：仅回退本 r52 提交即恢复 r51（GRUB 安装失败、隐藏菜单、无并存向导）；
  整体回退 tag `v1.0.0-trixie-plasma6-r51`（提交 `6f26f8a`）后重新构建。
