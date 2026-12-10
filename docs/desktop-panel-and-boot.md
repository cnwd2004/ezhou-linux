# 桌面环境与开机视觉回归检查

这份文档固定 Ezhou Linux 的两个易回归区域：

1. 桌面环境（1.9.0 起为 Cinnamon + Nemo）与中文界面；
2. BIOS（isolinux/VESA）与 GRUB 启动菜单背景。

修改相关文件后，必须运行本文末尾的测试。只确认“文件存在”或搜索
某个字符串不算通过；要用配置消费者能够识别的方式验证。

## 一、桌面环境：Cinnamon（1.9.0 起）

1.8.x 及更早版本是 XFCE + Win7 皮肤。1.9.0 起换成干净的 Cinnamon，
Windows 7 皮肤留到第二阶段。因此以下内容**已经移除，不要再加回来**：

- `overlay/includes.chroot/etc/skel/.config/xfce4/` 与 `/etc/xdg/xfce4/`
- `0062-ezhou-xfdesktop.hook.chroot`、`0065-ezhou-xfce-defaults.hook.chroot`
- `etc/xdg/Thunar/`、`etc/xdg/picom-ezhou.conf`
- `ezhou-apply-layout`、`ezhou-ensure-panel` 以及它们的 autostart 项
- Whisker 开始按钮图标替换与 `gtk.css` 紧凑样式
- `xfdesktop 4.18.1` 的右键菜单补丁

### 权威文件

```text
overlay/includes.chroot/etc/dconf/profile/user
overlay/includes.chroot/etc/dconf/db/local.d/00-ezhou
overlay/includes.chroot/etc/lightdm/lightdm.conf.d/99-ezhou-session.conf
overlay/includes.chroot/usr/share/nemo/actions/*.nemo_action
overlay/includes.chroot/usr/local/bin/ezhou-cinnamon-defaults
```

### 必须保持的约束

- `etc/dconf/profile/user` 必须包含 `system-db:local`，否则
  `etc/dconf/db/local.d/` 里的默认值永远不会生效；`0100-ezhou-brand.hook.chroot`
  结尾会执行 `dconf update` 把 `.d` 编译成 `local`。
- 字体必须是 `Noto Sans CJK SC`（界面与标题字体都要），否则中文会回退成
  点阵或方块。
- `99-ezhou-session.conf` 的 `[Seat:*]` 必须同时有
  `session-setup-script`、`user-session=cinnamon`、`autologin-session=cinnamon`。
  用 `99-` 前缀是为了排在 live-config 生成的片段之后，后者会覆盖同名键。
- `cinnamon-l10n` 必须显式列进 `0001-ezhou-packages.hook.chroot`：它只是
  `cinnamon` 的 Recommends，而构建用 `--no-install-recommends`，漏装就是英文界面。
- 所有 `etc/xdg/autostart/ezhou-*.desktop` 的 `OnlyShowIn` 必须是
  `Cinnamon;`（Cinnamon 的会话名是 `cinnamon`，不是 `XFCE`）。
- 桌面启动器（`.desktop`）需要在会话里被 `gio set metadata::trusted true`
  标记为可信，由 `ezhou-cinnamon-defaults` 完成；Cinnamon 默认不显示未信任的启动器。
- 默认终端仍是 `xfce4-terminal`：xterm 不支持 Ctrl+Shift+V。`xterm` 只是用来满足
  `gnome-terminal | x-terminal-emulator` 依赖，不要删。
- `verify.sh` 的硬性校验会检查 `cinnamon-session`、`muffin`、`nemo`、
  `99-ezhou-session.conf`、`etc/dconf/db/local` 与 Nemo 动作；改路径时同步更新。

### 运行时诊断

登录 Live 桌面后，在终端执行：

```bash
echo "$XDG_CURRENT_DESKTOP"            # 期望 X-Cinnamon
pgrep -a cinnamon-session
pgrep -a muffin
pgrep -a nemo
gsettings get org.cinnamon.desktop.interface font-name
gsettings get org.cinnamon.desktop.background picture-uri
gsettings get org.cinnamon.desktop.applications.terminal exec
dconf read /org/cinnamon/desktop/interface/font-name
```

若界面是英文，先查 `cinnamon-l10n` 是否装进镜像；若桌面没有图标，先查
`org.nemo.desktop show-desktop-icons` 与 `gio metadata::trusted`。

## 二、启动菜单背景

启动菜单按引导方式使用不同尺寸：

| 文件 | 尺寸 | 使用者 |
|---|---:|---|
| `overlay/includes.binary/isolinux/splash.png` | 640×480 | BIOS / isolinux VESA |
| `overlay/includes.binary/isolinux/splash800x600.png` | 800×600 | GRUB live theme |
| `overlay/includes.binary/boot/grub/splash.png` | 2048×1152 | 备用 GRUB 背景 |
| Plymouth 主题图 | 1920×1080 | 内核启动动画 |

不要把 1920×1080 或 2048×1152 的桌面图直接命名为 isolinux 的
`splash.png`。VESA 菜单在部分固件和虚拟机中会拒绝大图，最终表现为
黑底文字菜单。品牌 Logo 应放在画面上半区，菜单文字区域保持深色和低干扰。

`tests/test_boot_background.sh` 会直接读取 PNG 宽高，并验证两个启动菜单
资产的尺寸。

## 三、必须运行的测试

```bash
sh tests/test_boot_background.sh
sh tests/test_installer_branding.sh
sh tests/test_installer_access.sh
sh tests/test_desktop_brand_icons.sh
sh tests/test_desktop_ux.sh
sh tests/test_im_input.sh
sh tests/test_desktop_delete.sh
```

其中：

- `test_desktop_brand_icons.sh` 验证 dconf 默认值、lightdm 会话、Nemo 动作与
  启动器信任逻辑，并断言不再出现 `task-xfce-desktop`。
- `test_desktop_ux.sh` 验证输入法、mugshot、剪贴板、默认终端、.deb 双击安装、
  应用中心与 Cinnamon 会话名。
- `test_desktop_delete.sh` 验证桌面目录所有权、回收站与 lightdm 会话配置。
- `test_boot_background.sh` 验证启动菜单图尺寸。

ISO 构建完成后，`verify.sh` 会从 squashfs 中提取实际的 dconf 数据库、
lightdm 配置与会话二进制，再做一次硬性校验。因此不能只靠源码测试。

## 四、发布前验收

1. GitHub Actions 的 `Build ISO` 和 `Verify ISO contents` 都成功。
2. 用新版本 ISO 启动虚拟机，确认进入 Cinnamon 桌面、界面为中文。
3. 桌面图标双击可运行；右键「运行 Windows 程序」与「显示桌面」可用。
4. 打开终端，Ctrl+Shift+V 粘贴可用；Ctrl+空格能切换 fcitx5 中文。
5. 重启一次，确认桌面图标仍可运行。
6. 分别测试 BIOS 与 EFI 启动，确认启动菜单背景不是黑底。
