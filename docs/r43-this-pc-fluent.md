# r43：修复“此电脑”界面与原型桌面入口

日期：2026-12-27　基线：`codex/winux-shell-r42`（`fab5017`）

## 首次云端构建后的补修

新标签构建在 `Run fast regression tests` 停止，尚未进入 live-build。
首次的 `v1.0.0-trixie-plasma6-r43` 标签与失败记录保留，不移动；构建补修
使用新的 r43 修订标签 `v1.1.0-trixie-plasma6-r43` 及对应分支提交。

- 更新 Windows 风格收藏的测试，期望默认不包含 Konsole，并拒绝其反复
  出现在新建配置中。给 Dolphin 默认配置与默认配置渲染器补上
  `ShowTerminalPanel=false`，与已有的终端面板状态隐藏项一致。
- 修复后，在本机 r43 工作树运行与 CI 同组的八份 Node 测试：
  `tests: 98, pass: 90, fail: 0, skipped: 8`（8 项为 Windows 主机跳过）。
  Linux 的 ISO 构建、启动和虚拟机界面验收仍需看云端实际结果。

## 真实虚拟机截图后的补修

`v1.1.0` 工作流成功不等于新窗口已进入桌面。用户打开此电脑仍看到 Dolphin
主文件夹与底部终端，原因是镜像没有安装该窗口需要的 PyQt6/QML 运行依赖，
并且旧的 Dolphin 配置和会话状态只补缺失键，不会纠正已经启用的终端。

- 用 Debian 13 `Contents-amd64` 文件归属核对实际可安装包，补入
  `python3-pyqt6`、`python3-pyqt6.qtqml`、`python3-pyqt6.qtquick` 以及
  Qt Quick / Window / Layouts / Controls 的 QML 运行时包。
- 默认配置/渲染器继续写入 `ShowTerminalPanel=false`。启动时对已有 Dolphin
  用户配置仅纠正这一展示项，并让两份 dolphin 状态文件的终端面板隐藏；
  保留其它设置，重复执行不改写相同值。
- 修订标签将创建于新的 r43 提交；原有标签不移动。须重新构建 ISO 后在
  虚拟机验证，旧 ISO 不会自动变成新版本。

## 根因与范围

- `ezhou-this-pc` 原名指向可选的 `winux-shell/ThisPC.qml`。这个 QML 是一张
  静态卡片原型：用 `⌂ ▣ ▤ ⇩ ▰ ⌫` 字符绘图，无鼠标响应，Alt-Tab/任务栏上还
  像普通 Qt 窗口；即使有图标别名，也无法替代 Win11 文件资源管理器的层级、
  导航和窗口操作。
- 可选 Winux 的 `ContextMenu.qml` 仍是独立的菜单实现，其中保留“打开终端”；
  它在可选桌面会话中调用 Konsole。Dolphin 和已安装的 Konsole 属于普通
  KDE Plasma 工作用途，本轮没有卸载或移除它们的正常入口。默认 Plasma
  桌面右键菜单和 `my-computer.desktop` 的主入口仍由原逻辑提供。

## 实现

- 保留桌面快捷方式的 `Exec=/usr/local/bin/ezhou-this-pc`，改为启动独立的
  PyQt6/Qt Quick 窗口 `/usr/local/bin/ezhou-this-pc-window`；没有 PyQt6
  图形运行条件时回退到文件管理器。删除已停止使用的 `ThisPC.qml` 原型，
  不把它继续当作备选。
- 新 `this-pc-view.qml` 使用浅色 Fluent 资源管理器布局：紧凑选项卡、重做
  导航、路径和搜索、左侧分组、卷根视图白色内容页、网格卡片与列表状态栏。
  首页不再有硬编码成三列固定像素的原型卡片。图标由本地 Canvas
  路径绘制，无终端、终端图标或控制台按钮；没有硬编码外部图标文件或网络
  资源。
- `ezhou-this-pc-window` 从用户真实文件夹读取列表。桌面、文档、下载、
  图片、音乐、视频从 XDG 用户目录读取；没有伪造 C:/D: 盘。“本地磁盘
  (Ezhou)”只映射真实的 Linux `/`，常规打开仍交给已有
  `ezhou-explorer`，不新增退出会话/清空目录等危险动作，也不启动 shell。
  文件按常见后缀绘图，不可读或无效路径显示错误页。
- 支持点击导航和文件夹、文件打开、Alt+方向键/退格、F5、Ctrl+F 搜索、
  要确认的路径输入、返回/前进历史；Ctrl+Shift+N 只调用已有“新建文件夹”
  辅助程序。“剪切/重命名/共享/删除”等需要确认的写操作显示提示并转到
  文件资源管理器，不在新窗口里直写文件。
- 可选 Winux 右键菜单和收藏列表均删除 Konsole 的默认入口，保留助手、
  应用中心、文件资源管理和普通系统设置。Winux 配方、Plasma 的默认收藏
  校验与已有用户数据迁移分开处理，未静默改写照搬用户的偏好。
- 新窗口在 GTK/Qt 可用时以 `ezhou-this-pc` 作为 Wayland app_id / X11
  desktop filename，应用名为“此电脑”，使窗口管理器可匹配 Windows 11
  Fluent-light 装饰。所需 PyQt6 / Qt Quick 来自镜像既有的 KDE/Qt 软件栈，
  未添加独立 runtime 或下载资源。

## 验证

- `node --test --test-name-pattern r43 tests/test_r40_desktop_usability.mjs`；
  4 个改动 Python 脚本经 AST/Py_compile 语法验证；隔离 fixture 检查了
  真实目录读取、文件类型、全局搜索、空目录、无效位置、根目录映射。
- 使用 Playwright 和本机 Edge 看过的 `verify/r43-reference-layout.png`
  **只验证布局参考稿**。当前开发主机没有 PyQt6 与可用
  VirtualBox/QEMU 图像服务，且外部 wheel 文件下载超时；**没有在本轮
  启动真实 Qt QML 引擎做新窗口截图或交互验收**。
- 未运行 `./verify.sh`（需 ISO/squashfs 输入）或 `./build.sh`（需确认）；
  现有 ISO 没被改动。用户必须从本轮代码重新构建并生成新 ISO，再在
  VM 中核对“此电脑”窗口、导航、搜索、F5、Alt-Tab、普通 Plasma 右键
  菜单。若 Qt 6.4 对单文件 component 的生成语法有兼容问题，在 VM 日志
  核对 `QQmlApplicationEngine` 报错，替换成单独文件组件并复验。
- Plasma 自身 QML 补丁的版本变化、Qt 窗口实际套用的装饰、物理
  音频/视频设备等，不作为本轮已验证项。

## 文件与回滚

- 修改：`overlay/includes.chroot/usr/local/bin/ezhou-this-pc`、
  `overlay/includes.chroot/usr/local/bin/ezhou-winux-launcher`、
  `overlay/includes.chroot/usr/local/bin/ezhou-winux-shell`、
  `overlay/includes.chroot/etc/xdg/kicker-extra-favoritesrc`、
  `overlay/includes.chroot/usr/local/share/ezhou/winux-shell/ContextMenu.qml`、
  `tests/test_r40_desktop_usability.mjs`。
- 新增：`overlay/includes.chroot/usr/local/bin/ezhou-this-pc-window`、
  `overlay/includes.chroot/usr/local/share/ezhou/winux-shell/this-pc-view.qml`、
  本文档。删除：`overlay/.../winux-shell/ThisPC.qml`。
- 回滚只需还原上述改动并删除两个新运行文件；旧用户若已按 r41/r42
  安装，重新用新 ISO 安装前请备份其 `~/.config/ezhou-linux/winux-pinned.json`，
  此版本不会删除用户自选的桌面快捷方式。
