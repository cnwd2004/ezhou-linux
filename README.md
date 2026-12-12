# 鄂州品牌网 Linux

基于 Debian 12 (bookworm) 的可安装 XFCE 桌面发行版，面向鄂州品牌网门户与日常办公场景。

## 构建

```sh
CLEAN=1 ./build.sh
./verify.sh
```

构建需要 Debian/Ubuntu 宿主机上的 `live-build`、`debootstrap`、`xorriso`、`squashfs-tools`：

```sh
sudo apt install live-build debootstrap xorriso squashfs-tools
```

输出：

```text
output/ezhou-linux-amd64-<version>-<date>.iso
output/*.partNN            # GitHub Release 用分卷（单个 < 2 GiB）
output/join-iso*.{sh,ps1}   # 合并脚本
output/SHA256SUMS
```

## 当前实现

- **桌面**：XFCE 4.18 + Arc/Adwaita/Inter 的 Fluent 风格；48px 底部面板，左右两个 expand separator 让开始按钮和任务列表居中。
- **开始图标**：白底圆角 + 鄂州品牌红色印章，48/64/128/256 多尺寸；不再使用 Windows 四窗格标记。
- **主题**：`Arc` GTK2/GTK3/xfwm4，`Adwaita` 图标，`Inter 10` 字体；`gtk.css` 提供 8px 窗口圆角、4px 控件圆角、#0F6CBD 强调色。
- **登录/安装器**：LightDM Arc-Dark；Calamares 使用独立 `stylesheet.qss`、双语品牌名和安装后 live 权限清理。
- **本地化**：`zh_CN.UTF-8` 由晚于 live-build `1020` 的 `1030-ezhou-locale.hook.chroot` 生成，避免被重置为 `C.UTF-8`；fcitx5 中文输入法；Chromium 中文语言包。
- **启动**：BIOS 菜单 10 秒超时；Plymouth 使用真实启动进度 + 呼吸点动画。
- **Windows 程序**：默认 **Lite** 构建不内置 Bottles/Runtime/Runner；应用中心可从 Flathub 安装 Bottles，首次运行 EXE 时自动创建 Bottle。需要离线内置时使用 `EZHOU_WINDOWS_COMPAT=1 ./build.sh`。
- **应用中心**：内置 GNOME Software + Flatpak 后端，菜单和桌面均提供“应用中心”入口；支持 apt/Flatpak 软件的一键安装、运行、卸载、进度与结果提示。
- **安装介质**：`dosfstools`/`btrfs-progs`/`xfsprogs`/`lvm2`/`mdadm`/`gdisk`/`parted` 显式安装，UEFI 分区不再缺 `mkfs.fat`。
- **桌面右键**：新建文件夹、打开终端、运行 Windows 程序、桌面设置、显示桌面、关于鄂州品牌网。

## 通知与弹窗

默认启用 `xfce4-notifyd` 的 **Do Not Disturb**，并关闭 Chromium 的“设为默认浏览器”/推广页/指标上报，避免首次打开浏览器和其他应用时弹提醒。

- 需要恢复通知：`xfconf-query -c xfce4-notifyd -p /do-not-disturb -s false`
- 也可在“设置 → 通知”中调整。

## 体积

- 默认 **Lite** 构建不再打包 Bottles/Runtime/Wine Runner（约 1.5 GiB），实测 ISO 约 **1.6 GiB**（rootfs 约 4.6 GiB）。
- 完整版（`EZHOU_WINDOWS_COMPAT=1 ./build.sh`）约 **2.9 GiB**，用于离线 Windows 程序场景。
- CI 的 `ezhou-linux-iso` artifact 只保留 `.partNN` 和校验文件；完整 ISO 在 `iso-for-verification` artifact 中，避免同一 ISO 被重复上传导致 artifact 看起来接近 5.8 GiB。
- 已移除 `synaptic`、`fonts-wqy-microhei`、`gnome-icon-theme` 等可选包；Flatpak Bottles/Runtime/Wine Runner 是完整版的主要体积来源。

## 构建状态

最近一次 GitHub Actions 构建（run `48912031459`）成功，`verify.sh` 通过；Lite ISO 约 **1.6 GiB**。虚拟机桌面/应用中心/安装流程仍需按“已知限制”完成实机验收。

## 目录

```text
build.sh                  # 一键构建 + payload 暂存
configure.sh              # 生成 live-build 配置并覆盖 overlay
verify.sh                 # 校验 ISO 内容/主题/本地化/安装器
release.sh                # 生成分卷、SHA256、合并脚本
branding/                 # 品牌源文件与 Windows 兼容组件
overlay/                  # chroot/binary 覆盖文件、钩子、主题、Calamares
.github/workflows/        # ISO 构建与 ISO 校验
```

## 已知限制

- 尚未在 QEMU/VirtualBox 中完成桌面/安装/Windows 程序验收；构建与 `verify.sh` 通过不等于发布就绪。
- Mica/Acrylic 壁纸取样、Win11 开始菜单网格、页面转场、深色模式/强调色切换、高 DPI 混合缩放仍未完整实现。
- Windows 兼容层的 payload 若在 CI 暂存时损坏，`0075` 会回退到网络下载（已加 `zstd -t` 校验与告警），构建仍可完成。
- 错误弹窗仍以中文为主，尚未全部 gettext 化。
