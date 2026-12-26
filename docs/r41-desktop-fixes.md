# r41 桌面界面修复与 Winux 风格对齐（含虚拟机验证流程）

日期：2026-12-27　基线：`v1.0.0-trixie-plasma6-r40`

本轮针对截图反馈的三处实际异常和 Winux 参考设计完成修复，并在运行中的
VirtualBox Live 虚拟机中先替换文件、重启 Plasma Shell 验证效果后再进入构建。

## 1. 开发测试与虚拟机验证流程

- 新增 `scripts/vm-acceptance.sh`（镜像内安装为
  `/usr/local/share/ezhou/vm-acceptance.sh`），在虚拟机中检查设置中心、开始菜单、
  右键菜单、Dolphin 包装器、壁纸/图标/刷新脚本和常用应用命令与桌面入口。
- 新增 `docs/r41-vm-validation-process.md`：规定先跑自动化测试，再构建候选 ISO，
  然后在 VirtualBox VM 中运行验收脚本和人工截图核对，最后才允许推送正式标签发布。
- 本轮已在运行中的 r40 VM 上直接替换文件并重启 `plasma-shell` 完成截图验证：
  修复后开始菜单显示 Winux 风格 Pinned/All apps，不再出现
  `KICKER_FAVORITES_MODEL` 错误；Dolphin 打开根目录不再出现未知协议错误。

## 2. 桌面右键菜单清理

- 移除右键菜单中多余的“自动对齐图标 / 按名称排序 / 按类型排序 / 按大小排序 /
  按修改日期排序”条目及对应 DataSource，解决菜单过长和与 Winux/Windows 11
  不一致的问题；相关图标排列能力保留在“设置 → 个性化 → 桌面图标对齐与排序”。
- 右键菜单顺序调整为：刷新桌面、新建文件夹、打开终端、显示设置、壁纸设置、
  显示桌面、应用中心、系统设置、关于鄂州品牌网（保持关于最后）。

## 3. Winux 风格开始菜单

- 修复 `kicker-extra-favoritesrc` 列表分隔符：`readXdgListEntry()` 要求分号 `;`，
  之前错误的逗号导致收藏列表整体无效、Kickoff 显示
  `This shouldn't be visible! Use KICKER_FAVORITES_MODEL` 占位错误。
- Kickoff QML 补丁升级为 `ezhou-kickoff-menu-v2`：
  - `showAllAppsCategorized: false`（扁平字母排序 All apps）
  - `showRecentApps: true`（最近使用分区）
  - `showFavoritesPlaceholder: false`（彻底消除内部错误占位卡片）
- 新增 `ezhou-patch-kickoff-winux` 构建补丁：
  - 重写 `ApplicationsPage.qml`：上方全宽搜索、Pinned 网格、Recent 网格、
    All apps 垂直列表（扁平字母排序），无左侧分类栏；
  - 隐藏 Kickoff Header 中的头像/用户名、配置与固定按钮，使搜索栏像 Winux 一样
    全宽居中；
  - 隐藏 Footer 的“应用程序/常用位置”标签页，仅保留紧凑电源按钮；
  - `FullRepresentation.qml` 增加不透明浅色圆角背景与细边框，避免桌面/终端透出；
  - 隐藏侧栏分隔线，去掉分类侧栏占用宽度。
- 清理重复应用项：不再生成重复的 `install-debian.desktop`（“安装到硬盘”只保留
  一项）；在构建时隐藏 Debian 原始 Chromium 桌面项，只保留“Chromium 浏览器”。

## 4. 常用软件兼容性

- 修复“此电脑”桌面图标/资源管理器入口：Plasma 6 / Dolphin 25.04 已无 `computer:`
  KIO 协议，之前导致“无法创建 KIO 工作程序：未知的协议 computer”。
  - `my-computer.desktop` 改为 `/usr/local/bin/ezhou-explorer /`；
  - `ezhou-explorer` 增加 `normalize_target()`：把历史 `computer:/`、`computer:`、
    `computer:///` 映射到 `/`，避免旧快捷方式报错；
  - 默认 Dolphin 视图设为 Details（详细信息，ViewMode=1），隐藏 FoldersPanel
    以保持左侧 Places 导航栏简洁，并保留面包屑地址栏/工具栏/状态栏。
- 安装常用组件补齐：`kio-extras`（压缩包/网络/最近使用协议）、`kcalc`、`kfind`、
  `bluedevil`、`print-manager`、`kwalletmanager`、`user-manager`，确保设置中心和
  常用工具项可正常工作。

## 5. 验证

- 开发机自动化：`node --test` 全部测试通过（97 tests / 88 pass / Windows 9 skip）。
- 真实 VirtualBox r40 Live VM（1280×800）热替换文件并重启 Plasma Shell 后：
  - 开始菜单截图确认：白色不透明圆角面板、全宽搜索、Pinned 应用网格、All apps
    列表，无侧栏分类、无 `KICKER_FAVORITES_MODEL` 错误、重复项已清理；
  - Dolphin 截图确认：点击/命令打开根目录成功，无未知协议错误，面包屑地址栏、
    工具栏、左侧导航、主内容区正常显示；
  - 右键菜单源码检查已移除对齐/排序冗余项。
- 最终 ISO 仍需按 `docs/r41-vm-validation-process.md` 在完整构建 ISO 中复验后发布。
