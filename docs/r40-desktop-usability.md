# r40 Windows 风格桌面可用性优化

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r39`

本轮把桌面交互进一步对齐 Windows 使用习惯，覆盖 7 项反馈，全部实现为可重复部署的
脚本/配置/构建补丁，不依赖手动设置。

## 1. 系统设置分类导航

- 新增 `/usr/local/bin/ezhou-settings`：Windows 风格设置中心，一级分类为
  **系统 / 个性化 / 应用 / 设备 / 账户与安全 / 更新与恢复**，二级直达具体 KCM 模块或
  桌面功能（显示、声音、网络、时间语言、电源、壁纸、外观、字体、任务栏、桌面图标、
  锁屏、默认应用、输入法、启动应用、应用中心、鼠标键盘、蓝牙、打印机、可移动设备、
  用户账户、隐私、权限、更新、安装器、诊断等）。
- 提供“搜索设置…”入口与 `--search`/`--list`/`--category`/`--open` 命令，搜索匹配
  名称、描述、分类和关键字。
- `/usr/share/applications/*systemsettings*.desktop` 在构建时隐藏，应用菜单只保留
  `ezhou-settings.desktop`（系统设置）与 `ezhou-explorer.desktop`（文件资源管理器）。
- 生成 `/etc/xdg/systemsettingsrc` 与 `~/.config/systemsettingsrc` 的侧栏分类默认值；
  桌面右键“系统设置”改为打开 `ezhou-settings --gui`。

## 2. 文件资源管理器（我的电脑）

- 新增 `/usr/local/bin/ezhou-explorer`：启动前写入 Windows 资源管理器风格 Dolphin
  配置：左侧 Places 导航栏可见、面包屑地址栏（非全路径编辑框）、经典操作工具栏、
  状态栏与详情视图；配置写入 `~/.config/dolphinrc` 与
  `~/.local/state|share/dolphin/dolphinstaterc`，只在缺失时写入以保留用户修改。
- `/etc/skel/.config/dolphinrc`、`/etc/xdg/dolphinrc` 与状态默认由
  `ezhou-render-desktop-config` 统一生成。
- 新增 `/usr/local/libexec/ezhou-patch-dolphin`：在构建时重写安装后的 `dolphinui.rc`
  主工具栏为 后退/前进/上一级/主页/新建/地址栏/搜索/视图切换（幂等，找不到文件时仅警告）。
- 桌面“此电脑”“回收站”以及系统文件管理器入口均改为通过 `ezhou-explorer` 启动；
  文件管理器菜单只保留一个可见入口（原 stock Dolphin 桌面项设为 NoDisplay）。

## 3. 开始菜单分类、排序、搜索与固定区域

- `ezhou-patch-plasma-desktop` 修补 Kickoff `main.qml`：把源码硬编码的
  `showAllAppsCategorized: false`、`showRecentApps: false` 改为 `true`（标记
  `ezhou-kickoff-menu-v1`，幂等），让全部应用按分类展示并显示最近使用。
- 首启布局与 `/etc/xdg/kicker-extra-favoritesrc` 固定常用应用区：
  浏览器、文件资源管理器、终端、鄂州 AI 助手、应用中心、系统设置；同时启用
  `alphaSort=true`（字母排序）、`favoritesDisplay=0`（网格固定区）、
  `applicationsDisplay=1`（列表视图）、非紧凑模式。
- Kickoff 搜索框保持原生全局搜索（应用 + 文件 + 设置）；分类/排序不再混乱。
- 自动收藏同步继续按“使用频率优先、安装时间次之”排序，并仅清理旧版 KDE 默认收藏。

## 4. 任务栏右侧“显示桌面”按钮

- 首启布局不再移除 `org.kde.plasma.showdesktop`，并在模板缺少该控件时通过
  `panel.addWidget("org.kde.plasma.showdesktop")` 补齐，固定在右侧任务栏区域。
- `/usr/local/bin/ezhou-desktop-show` 优先调用 KWin 原生 `Show Desktop` 全局快捷动作，
  失败时回退 `wmctrl -k on`；桌面右键也提供“显示桌面”作为补充入口。

## 5. 桌面右键壁纸设置

- 新增 `/usr/local/bin/ezhou-wallpaper-settings`：
  - 右键菜单“壁纸设置”打开分类对话框；
  - “选择并预览壁纸图片…”使用 Zenity 文件选择器的图片预览（回退 KDialog），
    支持任意自定义图片路径；
  - 显示模式：填充（裁剪铺满）、适应屏幕、拉伸、平铺、居中，对应 Plasma
    `org.kde.image` 的 `FillMode` 0/1/2/3/6；
  - 通过 PlasmaShell `evaluateScript` 即时应用全部桌面，回退
    `plasma-apply-wallpaperimage`；状态保存在 `~/.config/ezhou-linux/wallpaper.json`；
  - 支持 `--get/--set/--mode/--reset/--json` 命令行自动化。
- 桌面右键新增“壁纸设置”动作，保留原内置壁纸配置的隐藏策略，避免双重菜单项。

## 6. 桌面右键图标对齐与排序

- 新增 `/usr/local/bin/ezhou-desktop-icons`，并在右键菜单中加入：
  **自动对齐图标、按名称排序、按类型排序、按大小排序、按修改日期排序**。
- 通过 PlasmaShell 脚本即时写入 FolderView 配置：`sortMode` 1=名称、2=大小、
  3=类型、4=日期；`sortDesc`、`sortDirsFirst=true`、`arrangement=1`、`alignment=0`；
  “自动对齐”设置手动模式（-1）并清空自定义 `positions`，让图标回落到规则网格。
- 支持 `--dry-run --json` 预览脚本以及 `--gui` 菜单。

## 7. 桌面刷新可靠性

- 重写 `/usr/local/bin/ezhou-desktop-refresh`：
  - 在桌面目录创建并立即删除隐藏临时标记，强制产生真实的 inotify 创建/删除事件，
    解决旧版只 `touch` 目录可能因时间戳精度/事件合并而失效的问题；
  - 更新桌面目录与 `.directory` 时间戳；
  - 通过 PlasmaShell `evaluateScript` 写入 `ezhouRefreshTick` 触发 Folder View 关注；
  - 返回 JSON 状态（桌面路径、条目数、标记事件、Plasma 刷新结果），失败时返回非零；
  - 新增登录后一次刷新自启动项 `ezhou-desktop-refresh.desktop`。
- 右键“刷新桌面”继续调用该脚本，文件增删后图标状态即时更新。

## 测试

- 新增 `tests/test_r40_desktop_usability.mjs`（静态接线 + Python 行为测试：设置分类搜索、
  Explorer 配置、壁纸自定义路径/模式/状态、图标排序脚本、刷新事件与标记清理、
  Dolphin XMLGUI 幂等补丁）。
- 更新既有 `tests/test_desktop_config.mjs`（首启布局、Kickoff 补丁、固定收藏、渲染器配置）。
- `verify.sh` 增加运行时辅助脚本、设置/资源管理器桌面项、Dolphin/SystemSettings 默认配置、
  Kickoff 分类补丁、右键动作、刷新标记等检查。
