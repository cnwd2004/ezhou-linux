# 已安装系统的品牌启动链

适用范围：Calamares 安装到硬盘后的系统。这里不修改 Live ISO 自身的启动菜单。

## 从 Live 到硬盘时为什么容易失效

- Calamares 的 `plymouthcfg`、`initramfscfg`、`initramfs` 在 `bootloader` 之后运行。Live 镜像的
  `quiet splash` 与品牌主题不保证被写入目标内核的参数和实际使用的 initrd。
- 安装器生成的 GRUB 有自己的配置和启动记录；ISO 的 `grub.cfg` 后处理不会进入硬盘。
- 安装时生成 grub 配置属于目标系统步骤，不能由通用 ISO 后处理脚本代替。

## 交付行为

1. Calamares 已包安装、bootloader 和原生 initramfs 步骤结束后，
   `/usr/local/libexec/ezhou-installed-plymouth` 在目标根文件系统运行（不是宿主）。
   它重新选定 `ezhou` 的 Plymouth `script` 主题，重建并展开检查 initrd 内的真实主题文件和配置。
   保留 `quiet splash loglevel=3 vt.global_cursor_default=0`，但不把 Live 的 `boot=live`
   或 `systemd.mask=ldconfig.service` 当成安装参数。
2. `/usr/local/libexec/ezhou-installed-grub` 使用 **目标系统已有的** grub-mkconfig，
   保留系统根设备、加密、独立 /boot 和恢复项。将合格候选校验成功后替换目标 `/boot/grub/grub.cfg`。
   检查必须同时通过：有 `menuentry`、内核参数含图形启动与静默、对应 initrd 存在、没有 Live 的 ldconfig mask。
3. `/etc/grub.d/42_ezhou-installed` 是安装目标专用的展示钩子：优先使用能载入 Unicode 字体和当前可用
   图形模式的原厂显卡后端；显示已安装的 `ezhou-grub.bmp`，保留文本/串口与恢复能力。
   它不写死 4K 菜单、不把 ISO 脚本当作已安装配置，也不覆盖一次性的 `next_entry`。
   失败启动记录的菜单只给 1 秒；正常启动仍以 `/etc/default/grub` 为准。

## 窗口内先看什么

- 快速离开 GRUB 后，屏幕应由品牌背景+进度点接管，再进 SDDM。短暂的模式切换闪烁可能发生；
  不应替用户跳过磁盘解锁、文件系统检查或显示驱动加载。
- 无显示后端或真实启动耗时较长时，先用 `journalctl -b -u plymouth-start -u sddm`、
  `cat /proc/cmdline`、`lsinitramfs` 判断是绘制失败还是实际等待。不要只延长黑屏超时。

## 回归

    sh tests/test_installed_boot.sh
    sh tests/test_installed_r37.sh

单元测试验证设置合并、错误参数拒绝及策略语法；完整安装/重启仍需用新构建的 ISO 在 QEMU 或实机走通
“安装到硬盘 → 第一次重启 → 登录页”的路径。CI 的 ISO 内容校验和静态测试不代替该验收。
