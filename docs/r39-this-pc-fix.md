# r39 修复“此电脑”启动器（Dolphin 的 computer: 协议不存在）

日期：2026-12-28　基线：`v1.0.0-trixie-plasma6-r38`（提交 `640d388`）

## 1. 用户反馈

用户在 r38 虚拟机里点击桌面“此电脑”，Dolphin 打开 `computer:/`，弹出：

> 无法创建 KIO 工作程序。未知的协议“computer:”

（窗口标题为 `computer:/ — Dolphin`。）r38 的居中任务栏已生效，桌面其余部分正常。

## 2. 根因

- 桌面“此电脑”由 `/etc/skel/Desktop/my-computer.desktop` 启动，r38 及更早版本写的是
  `Exec=dolphin computer:/`。
- Debian 13（trixie）的 Dolphin 25.04.3 源码中没有任何 `computer:` URL；Debian trixie
  的 Contents-amd64 索引中也没有提供 `computer` KIO 工作程序的 KDE 包（只有无关的
  peony/tuxpaint 文件）。KIO 插件目录里只有 `kio_file.so`、`kio_trash.so`、
  `kio_remote.so` 等，没有 `computer` 工作程序。
- 因此 `computer:/` 不是“主题/图标问题”，而是启动器使用了当前 Dolphin 不支持的 URL。
  之前 `verify.sh` 还把 `Exec=dolphin computer:/` 当成正确结果来检查，导致问题一直
  未被发现。

## 3. 修复

- `overlay/hooks/normal/0100-ezhou-brand.hook.chroot`：把“此电脑”的 `Exec` 从
  `dolphin computer:/` 改为 `dolphin`，并更新注释说明 Debian 13 没有 `computer:` 工作
  程序；`TryExec=dolphin`、`Icon=ezhou-computer`、`Name[zh_CN]=此电脑` 保持不变。
- 行为：点击“此电脑”直接打开 Dolphin 的常规主视图（主文件夹）；Dolphin 左侧 Places
  面板列出“存储设备”“可移动设备”等磁盘/设备，以及常用文件夹，功能上对应 Windows
  “此电脑”的入口，但不再依赖不存在的协议。
- `verify.sh`：改为检查 `^Exec=dolphin$`、且启动器内不含 `computer:/`；提示改为
  “opens a valid Dolphin location”。
- `tests/test_desktop_config.mjs`：新增测试，解析 `my-computer.desktop` 的 heredoc，
  断言 `Exec=dolphin`、没有 `computer:/`，并检查 `verify.sh` 的断言。
- `docs/desktop-shell.md`：更新“此电脑”的说明。

## 4. 验证

- `node --test tests/test_desktop_config.mjs`：31 个测试全部通过（含新增的 This PC 测试）。
- 完整 Node 测试套件：**81 个测试，73 通过、8 跳过、0 失败**。
- `bash -n verify.sh`、`bash -n overlay/hooks/normal/0100-ezhou-brand.hook.chroot` 通过。
- r39 CI：run `52205282514`（tag `v1.0.0-trixie-plasma6-r39`，commit `867f509`）。
- r39 ISO：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r39-20261228.iso`，大小与 SHA-256
  见第 5 节。

## 5. r39 构建产物

- CI：run `52205282514`（tag `v1.0.0-trixie-plasma6-r39`，commit `867f509`）成功；
  `verify.sh` 全部通过。
- 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r39-20261228.iso`，
  2,218,295,296 字节，SHA-256
  `0b9072e36553aef80093e1cd94c72e503ea87bd4fef9f8ab2b329520edafaae0`。
- r39 只修复了“此电脑”启动器；启动画面、居中任务栏和“自动对齐图标”与 r38 相同。
  r40 在此基础上继续修复本地 AI 模型管理和桌面图标排序优先级。

## 6. 说明

- r38 的启动画面修复、SDDM 根窗口壁纸、居中任务栏和“自动对齐图标”动作都保留在 r39。
  r38 的启动实测结果见 `docs/r38-boot-splash.md` 第 4 节。
- 用户仍可继续用 r38，只需避免点击“此电脑”，或升级到 r39；r39 是包含本修复的重新构建。
