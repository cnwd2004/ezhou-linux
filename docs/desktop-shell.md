# 桌面外观：图标方向、时钟、毛玻璃

本文记录 2026-12-12 VM 验收中提出的三个外观问题和对应的实现，便于后续调整。

## 1. 桌面图标为什么是横向的

Plasma 5.27 的桌面是 "Folder View" containment，图标排布由
`containments/desktop/package/contents/config/main.xml` 里的 `arrangement` 决定：

| 值 | 含义 |
| --- | --- |
| `0` | Rows：从左到右填满一行，再换下一行（KDE 默认） |
| `1` | Columns：从上到下填满一列，再换下一列（Windows 习惯） |

同一组配置里还有 `sortMode`（0 不排序 / 1 名称 / 2 大小 / 3 类型 / 4 日期）、
`alignment`（0 左 / 1 右）、`iconSize` 等。默认值为 Rows + 不排序，所以
`/etc/skel/Desktop` 里的入口会排成一行。

修复：首启布局脚本把 `arrangement` 写成 `1`，并按名称排序
（`sortMode=1`），保证新用户第一眼就是左侧一列、从上到下。

## 2. 时钟为什么是 "2026/12/12 2:29 下午"

数字时钟（`org.kde.plasma.digitalclock`）默认：

- `use24hFormat=1`，即 `Qt.PartiallyChecked`：跟随 locale。`zh_CN` 的短时间是
  12 小时制，于是出现 "下午 2:29"；
- `dateDisplayFormat=0`（Adaptive）：面板够宽时把日期和时间挤在同一行；
- `dateFormat=shortDate`：日期用 locale 短格式，于是 "2026/12/12"；
- `autoFontAndSize=true`：字体大小由面板高度自动推算。

修复后的配置（`[Applets][N][Configuration][Appearance]`）：

| 键 | 值 | 说明 |
| --- | --- | --- |
| `use24hFormat` | `2` | `Qt.Checked`，强制 24 小时制 |
| `dateDisplayFormat` | `2` | `BelowTime`，日期固定在时间下方 |
| `dateFormat` | `custom` | 使用自定义格式 |
| `customDateFormat` | `M月d日 ddd` | 显示为 `12月12日 周六` |
| `showSeconds` | `false` | 不显示秒 |
| `showLocalTimezone` | `false` | 不显示时区 |
| `autoFontAndSize` | `false` | 允许指定字体 |
| `fontFamily` / `fontWeight` / `fontSize` | `Inter` / `63`（DemiBold）/ `12`pt | 时间 16px、日期 12.8px（96 dpi） |

为了让两行放得下，面板高度从 `2 * floor(gridUnit * 2.5 / 2)`（约 40–44px）改为
`2 * floor(gridUnit * 2.75 / 2)`（约 44–48px）。

## 3. 为什么没有毛玻璃

Windows 11 外观使用仓库内已经 vendored 的 Fluent-kde 主题，而不是 Debian
自带的 Breeze。

### 修复

1. `0046-ezhou-fluent.hook.chroot` 为
   `/usr/share/plasma/desktoptheme/Fluent-light/plasmarc` 开启
   `[ContrastEffect]` 和 `[BlurBehindEffect]`，并关闭
   `[AdaptiveTransparency]`，避免最大化窗口让任务栏变回不透明。
2. `/etc/skel/.config/plasmarc` 使用 `name=Fluent-light`。
3. `/etc/skel/.config/kwinrc` 显式写 `[Plugins] blurEnabled=true`、
   `backgroundcontrastEnabled=true`、`[Compositing] Enabled=true`（KWin 5.27 默认已开，
   写出来是为了防止旧配置/精简环境把它们关掉）。
4. `ezhou-kde-defaults` 运行时应用唯一的全局主题
   `org.ezhou.windows11.desktop`，该主题组合 Fluent-light Plasma、Fluent-light
   Aurorae、Kvantum Fluent 和 Fluent 图标。
5. `0058-ezhou-windows11.hook.chroot` 从系统设置中移除其他 Look-and-Feel、
   Plasma 视觉风格和 `.colors` 配色，只保留 Fluent-light / FluentLight。
   Breeze 图标和光标文件仍保留作缺失资源回退，但不能再作为桌面主题选择。

### 虚拟机注意

毛玻璃需要 KWin 的 OpenGL 合成器。VirtualBox 里必须勾选
“显示 → 启用 3D 加速”（显存建议 ≥ 128 MB）；否则 KWin 会退回 XRender
（没有模糊）甚至不启动合成器（面板用 `opaque/` 素材，完全不透明）。
VM 里可以用下面的命令确认：

```sh
qdbus org.kde.KWin /KWin supportInformation | grep -i compositing
```

### 底栏为什么跳动

Plasma 6 默认创建浮动面板，KWin 会在窗口接近或最大化到底部时把面板吸附到
屏幕边缘，窗口离开后又恢复浮动，因此整条任务栏看起来会上下“跳”。首次布局
此前还把 `minimumLength`、`maximumLength`、`length` 固定为启动时的屏幕宽度；
VirtualBox 使用缩放窗口或 KScreen 后置分辨率变化时，这会让开始按钮、托盘和
时钟再次错位。

现在布局脚本明确设置：

```js
panel.floating = false
panel.lengthMode = "fill"
panel.alignment = "left"
```

不再写入固定像素长度。已有用户配置由 `ezhou-kde-defaults` 的 v9 迁移通过
PlasmaShell D-Bus 立即修正，新用户由 Look-and-Feel 布局脚本直接生成正确值。

## 4. 开始按钮与开机 KDE 标识

### 4.1 开始按钮

`org.kde.plasma.kickoff` 的 `[General] icon` 默认是 `start-here-kde`；面板里的
紧凑表示由 `Tools.iconOrDefault()` 把它换成 `start-here-kde-symbolic`，也就是
KDE 齿轮。布局脚本把该键改成 `ezhou-win11-start`。

早期版本使用 `ezhou-start` 的红色圆角方块 + 3×3 白点。它在真实虚拟机里与
Windows 11 的蓝色四格 Start 图标差异很大，是“看起来仍不像 Win11”的直接原因
之一，因此不再用于开始按钮。

当前图标是
`overlay/includes.chroot/usr/share/icons/hicolor/scalable/apps/ezhou-win11-start.svg`：
24×24 设计网格、四个柔和圆角的独立方块，颜色从左上浅蓝逐步过渡到右下深蓝
（`#50B8F5`、`#2297EA`、`#0F85DD`、`#0874CE`）。它是项目自绘矢量图，不依赖
微软文件；在任务栏 22–32px 尺寸下也能保持清晰。旧的红色 `ezhou-start` 位图
仅作为历史素材保留，不再被面板布局引用。

### 4.2 ksplash（登录后的第一屏）

Breeze 的启动画面在
`/usr/share/plasma/look-and-feel/org.kde.breeze.desktop/contents/splash/`：

- `Splash.qml` 正中画 `images/plasma.svgz`；
- 右下角画 `images/kde.svgz`，并显示 “Plasma made by KDE”。

这正是开机时最显眼的 KDE 标识。`0058` 在唯一的
`org.ezhou.windows11.desktop` 全局主题里：

- 删掉 `images/kde.svgz` 和 `images/plasma.svgz`；
- 写入新的 `Splash.qml`：鄂州壁纸 + 居中鄂州印章 + Breeze 的转圈动画，不再有
  Plasma/KDE 字样；
- `/etc/skel/.config/ksplashrc` 写
  `[KSplash] Theme=org.ezhou.windows11.desktop`
  （`ksplashqml` 用 `QCoreApplication::setApplicationName("ksplash")` 读 `ksplashrc`，
  `SplashWindow` 再按该名字加载 LnF 包）。

### 4.3 SDDM 登录页

`0070` 从 `sddm-theme-breeze` 复制主题，其 `theme.conf` 里
`logo=.../default-logo.svg` 就是 KDE 齿轮；上游默认 `showlogo=hidden`，但不同
打包/旧配置可能把它显示出来。现在 hook 强制写成：

```ini
showlogo=shown
logo=/usr/share/pixmaps/ezhou-logo.png
```

并删除复制主题里的 `default-logo.svg`，保证登录页只可能出现鄂州印章。

### 4.4 会话名称

`/usr/share/xsessions/plasma.desktop` 的 `Name=Plasma` / `Comment=Plasma by KDE`
会显示在 SDDM 的会话选择器里；`0070` 改成 `Name=Ezhou Desktop`、
`Name[zh_CN]=鄂州桌面` 与对应 Comment。

### 4.5 已经品牌的启动环节

Plymouth 主题（`0080`）只画鄂州背景和进度点；GRUB/isolinux 使用品牌 splash；
两者都不含 KDE 标识，不需要再改。

## 5. 登录后“键盘布局”报错

VM 里进入桌面会弹出：

```text
对不起，加载 键盘布局 时发生错误。
.../org.kde.plasma.keyboardlayout/contents/ui/main.qml:7:1:
module "Qt.labs.platform" is not installed
```

默认面板包含 `org.kde.plasma.keyboardlayout`，它的 QML 顶部
`import Qt.labs.platform`；Lite 包列表里没有提供该模块的
`qml-module-qt-labs-platform`。修复：`0001` 显式安装该包，`verify.sh`
校验 `usr/lib/x86_64-linux-gnu/qt5/qml/Qt/labs/platform/qmldir` 存在。

## 6. 桌面右键“关于鄂州品牌网”

Plasma 的标准右键项属于它自己的 C++ context-menu 插件，例如添加面板、
配置显示和进入编辑模式。项目不再尝试从 QML 隐藏这些私有对象，而是在
Look-and-Feel 的 `org.kde.plasma.desktop-prelayout.js` 在 Plasma 加载桌面容器前，
通过 `ConfigFile` 写入 `[ActionPlugins][0][RightButton;NoModifier]`，关闭它们。

Folder View 只保留 Plasma 原生的 `refresh` 共享动作。随后一个可测试的 Perl
补丁在桌面 containment 中按固定顺序追加新建文件夹、终端、显示设置、应用中心、
系统设置和“关于鄂州品牌网”。每一个动作都由 `PlasmaCore.DataSource` 启动对应
脚本；上游文件结构不符合预期时构建直接失败，不再静默留下半截菜单。

## 7. 窗口按钮

`kwinrc` 的 `[org.kde.kdecoration2] ButtonsOnRight` 用字母表示按钮：
`I`=最小化、`A`=最大化、`X`=关闭、`S`=卷起、`H`=帮助。Fluent-light 主题
自身也声明 `RightButtons=IAX`；`kwinrc` 必须保持同一组有效按钮，使用
`ButtonsOnRight=IAX`（左起：最小化、最大化、关闭），`ButtonsOnLeft` 留空。
错误的 `IMX` 会让最大化按钮消失，并可能连带破坏关闭按钮的布局。

## 8. 桌面右键菜单排版

Plasma 自带的“添加小工具 / 添加面板 / 进入编辑模式”对普通用户用途有限，
现在由原生 context-menu 配置统一关闭。保留和追加的动作为：

- 刷新（Plasma 原生动作）
- 新建文件夹
- 打开终端
- 显示设置（KScreen）
- 应用中心
- 系统设置
- 关于鄂州品牌网（追加顺序中的最后一项）

同时调整首启面板：清空 Icons Tasks 的固定程序，但保留它作为中间伸缩区，
把右侧系统托盘和数字时钟稳定推到最右侧。分页器、输入法面板和显示桌面按钮
从面板移除。系统托盘把 `org.kde.plasma.devicenotifier` 放入 `hiddenItems`，
没有可移动设备时不再显示“未连接可移动设备”。

## 8.1 显示分辨率与自动识别

镜像显式安装 `kscreen`。登录后 KScreen 按显示器 EDID/连接状态自动选择推荐
分辨率；需要修改时可以从桌面右键“显示设置”或在系统设置中打开“显示与监视器”，
选择分辨率、缩放和刷新率。虚拟机若没有安装增强工具，虚拟显卡可能只暴露有限
分辨率，这是虚拟机驱动限制，不是 KScreen 缺失。

## 9. 桌面图标：此电脑 / 回收站

Plasma 桌面就是一个文件夹，所以“此电脑/回收站”用普通 `.desktop` 启动器实现
（`/etc/skel/Desktop/`）：

- `my-computer.desktop`：`Name[zh_CN]=此电脑`，`Exec=dolphin`，
  `Icon=ezhou-computer`。Debian 13 的 Dolphin 没有 `computer:` KIO 工作程序，
  `dolphin computer:/` 会报“未知的协议 computer:”；因此直接打开 Dolphin 主视图，
  设备与磁盘在它的 Places 侧栏中列出。
- `trash.desktop`：`Name[zh_CN]=回收站`，`Exec=dolphin trash:/`，
  `Icon=ezhou-recycle-bin`

两个自定义图标名分别指向 Fluent 图标包内的 `computer.svg` 和 `user-trash.svg`，
不再依赖可能与 Adwaita/Breeze 混合解析的通用图标名。Folder View 使用
`sortMode=-1` 和按屏幕分辨率保存的 `positions`，固定为：

1. 此电脑
2. 回收站
3. 应用中心
4. Chromium
5. 本地 AI 助手
6. 安装到硬盘

本地 AI 助手（`ezhou-ai.desktop`）和浏览器、应用中心一样，由
`0100-ezhou-brand.hook.chroot` 以 0755 权限复制进 `/etc/skel/Desktop`。
Calamares 的 `users` 模块为新账号建立家目录时会复制整个 `/etc/skel`，
所以安装完成后的桌面也会出现该入口。

“关于鄂州品牌网”从桌面图标里移除（右键菜单和应用菜单已有，避免重复）。

## 10. Live 会话安装软件为什么免密

Live 会话的账号是 live-config 建的临时 `user`，没有可用密码；Discover 走
PackageKit 的 polkit 动作（默认 `auth_admin`），于是只能弹出“输入密码”的死路。
`0060` 新增 `/etc/polkit-1/rules.d/49-ezhou-live-software.rules`：

```js
polkit.addRule(function(action, subject) {
    if (subject.user == "user" && subject.local && subject.active) {
        if (action.id.indexOf("org.freedesktop.packagekit.") === 0 ||
            action.id.indexOf("org.freedesktop.Flatpak.") === 0) {
            return polkit.Result.YES;
        }
    }
});
```

只对 `user` 这个 live 账号生效；Calamares 安装到硬盘后创建的用户不受影响，
仍按发行版默认策略需要认证。

## 实现位置

| 文件 | 作用 |
| --- | --- |
| `overlay/includes.chroot/usr/local/share/ezhou/plasma/org.kde.plasma.desktop-layout.js` | 首启布局脚本（面板、时钟、桌面图标、开始按钮图标） |
| `overlay/includes.chroot/usr/share/icons/hicolor/scalable/apps/ezhou-win11-start.svg` | 开始按钮用的 Fluent 蓝色四格矢量图标 |
| `overlay/hooks/normal/0058-ezhou-windows11.hook.chroot` | 生成唯一的 `org.ezhou.windows11.desktop` 全局主题及其品牌化 ksplash，并移除其他全局主题、Plasma 视觉风格和配色 |
| `overlay/hooks/normal/0070-ezhou-backgrounds.hook.chroot` | SDDM 主题背景与 logo、会话名称 |
| `overlay/hooks/normal/0100-ezhou-brand.hook.chroot` | `/etc/skel` 的 kdeglobals / kwinrc / plasmarc / ksplashrc 与运行时默认值 |
| `verify.sh` | 校验主题文件、透明度、布局脚本、ksplash、SDDM logo、会话名与 skel 默认值 |

## 生效方式

- **新用户/新 Live 会话**：`/etc/skel` 被复制后首次登录，Plasma 没有
  `plasma-org.kde.plasma.desktop-appletsrc`，因此会执行全局主题里的布局脚本。
- **已有用户**：布局脚本不会重跑。v8 主题戳会触发一次新的字体/图标默认值；
  要连任务栏的新 Start 图标也恢复，删除
  `~/.config/plasma-org.kde.plasma.desktop-appletsrc` 后重启 plasmashell：

  ```sh
  rm ~/.config/plasma-org.kde.plasma.desktop-appletsrc
  plasmashell --replace &
  ```

  主题部分即时生效（`plasma-apply-lookandfeel --apply
  org.ezhou.windows11.desktop`），不需要删配置。

## 可调参数

- 面板更透明/更实：改 `Fluent-light/plasmarc` 的透明度素材和
  `[ContrastEffect]` 参数。
- 时钟字号：改布局脚本里的 `fontSize`（pt，96 dpi 下 12pt≈16px）。
- 时钟位置：布局脚本里 `loadTemplate` 之后的 applet 顺序由上游模板决定，
  如需把时钟放到托盘左侧，需要在脚本里重建面板（见
  `plasma-desktop` 的 `layout-templates/org.kde.plasma.desktop.defaultPanel`）。

## 11. Fluent 主题（Windows 11 风格）

选了 Fluent-kde 的 light 变体，vendored 到 overlay（GPL-3.0，见
`/usr/share/doc/ezhou-linux/fluent/LICENSE`）：

- Plasma 主题：`/usr/share/plasma/desktoptheme/Fluent-light`（Fluent 基础 + Fluent-light 覆盖）
- 窗口装饰：`/usr/share/aurorae/themes/Fluent-light`，`kwinrc` 用
  `library=org.kde.kwin.aurorae`、`theme=Fluent-light`
- Qt 控件样式：`/usr/share/Kvantum/Fluent`，`kdeglobals widgetStyle=kvantum`、
  `~/.config/Kvantum/kvantum.kvconfig theme=Fluent`，
  `plasma-workspace/env/10-ezhou-qt-style.sh` 设 `QT_STYLE_OVERRIDE=kvantum`
- 配色：`/usr/share/color-schemes/FluentLight.colors`
- 图标：`/usr/share/icons/Fluent`
- GTK 3/4：编译后的 `Fluent-Light`，图标使用 `Fluent`

### 11.1 图标索引修复（BOM 与断行）

真实 VM 的 journal 在 `kwin`、`ksplashqml`、`kded6`、`plasmashell`、
`DiscoverNotifier` 等进程中反复报告：

```text
KConfigIni: In file /usr/share/icons/Fluent/index.theme, line 1:
Invalid entry (missing '=')
KConfigIni: In file /usr/share/icons/Fluent/index.theme, line 10:
Invalid entry (missing '=')
```

根因不在 Fluent-kde 的 Plasma 样式，而是 vendored 的 Fluent 图标描述文件：

1. 第一行 `[Icon Theme]` 前带 UTF-8 BOM，KConfig 把它当成无名键；
2. `Directories=` 后面直接换行，数百项目录列表在下一行却没有键名。

因此 Plasma 无法正确注册 `Fluent` 图标主题，系统设置只显示 Breeze，随后许多
进程反复解析同一坏文件并回退 Breeze。修复后 `index.theme` 使用无 BOM UTF-8，
`Directories=` 与目录列表位于同一行，并按 freedesktop/KDE 格式规范补全了
`Actions`、`Applications`、`MimeTypes` 等上下文名以及 Scalable 目录的
`MinSize`/`MaxSize`（不再使用无效的 `Size=0` 和小写上下文）；`0046` 在镜像构建时执行
`gtk-update-icon-cache -f /usr/share/icons/Fluent`。快速测试会逐行校验索引、
声明的所有目录以及各目录段的 Size/Type/Context。

### 11.2 已安装 KDE 应用的图标补齐

上游 Fluent 图标仓库把大量应用别名放在单独的 `links/` 图中，而 vendored
`src/` 只有规范文件名。只修索引后，Chromium、系统设置等会恢复 Fluent，但
Dolphin、Konsole、Spectacle、Discover 仍可能落到 Breeze，看起来继续“混搭”。

`/usr/local/libexec/ezhou-fluent-icon-aliases` 在 `0046` 中先验证全部源图标，
再复制真实 SVG 到规范别名，避免 Windows 检出把 Git 符号链接变成坏文本：

| 应用/入口 | 补齐的图标名 | Fluent 规范素材 |
| --- | --- | --- |
| Dolphin / 此电脑 | `org.kde.dolphin`、`system-file-manager` | `file-manager` |
| Konsole | `org.kde.konsole`、`konsole`、`utilities-terminal` | `terminal` |
| Spectacle | `org.kde.spectacle`、`spectacle` | `accessories-screenshot` |
| Discover / 应用中心 | `plasma-discover`、`discover`、`org.kde.discover` | `flatpak-discover` |
| Kate、Ark、Gwenview、Okular、KWrite、Elisa | `org.kde.*` | 同名 Fluent 图标 |
| KCalc、KDE Connect、KWallet、系统设置、Chromium | `kcalc`、`kdeconnect`、`org.kde.kwalletmanager5` 等 | `calc`、`preferences-kde-connect`、`keyring-manager`、`systemsettings`、`chromium` |

### 11.3 字体栈

微软官方 Windows 11 应用设计规范推荐 `Segoe UI Variable` 和
`Segoe Fluent Icons`；它们是微软专有字体，镜像不能合法打包。本项目使用开放
的 Inter 作为拉丁/数字替代，并由 fontconfig 对中文回退到 Noto Sans CJK SC。
`desktop-policy.sh` 现在集中定义字体：

- KDE 普通文本、菜单、工具栏、窗口标题：Inter 10pt；
- `smallestReadableFont`：Inter 8pt；
- GTK 3/4：`gtk-font-name=Inter 10`；
- KDE `Look-and-Feel` 的 `contents/defaults` 同步写入相同值，因此重设全局主题
  不会退回 Noto Sans/DejaVu；当前的 `ezhou-theme-v9` 让升级用户重新应用一次，
  同时迁移到非浮动、自适应全宽底栏。

`0046` 给 Fluent-light 写 `plasmarc`，保留 KWin blur/contrast 并关闭自适应透明。
Look-and-Feel 的 `contents/defaults` 与 `/etc/skel/.config/kwinrc` 都使用
`org.kde.kwin.aurorae` / `Fluent-light`，避免应用全局主题时退回 Breeze。
首次登录由 `ezhou-kde-defaults` 执行一次
`plasma-apply-lookandfeel --apply org.ezhou.windows11.desktop`，并显式写入
`LookAndFeelPackage=org.ezhou.windows11.desktop`，确保新的用户配置实际切换到
唯一的“Windows 11 Fluent”全局主题，而不只是写入 `kdeglobals`。
默认面板占满屏幕宽度，与 Windows 11 任务栏一致；开始按钮、任务图标和
系统托盘沿这条全宽任务栏排列。

## 12. 启动耗时审计

`-35` Live ISO 的实测数据：

```text
Startup finished in 9.634s (kernel) + 17.517s (userspace) = 27.151s
graphical.target reached after 17.302s in userspace
live-config.service: 9.820s
```

BIOS `isolinux.cfg` 是 `timeout 10`，但 ISOLINUX 的单位是 0.1 秒，所以实际
等待 1 秒；所有 GRUB（主配置、i386-efi、x86_64-efi）均为隐藏菜单、
`set timeout=1`。用户看到的“10 秒”不是菜单倒计时，而是内核/initramfs 阶段
约 9.6 秒加上 Live 用户初始化。

`live-config` 原先用 Debian `user-setup-apply` 为每个附加组分别运行一次
`usermod`，实测占 9.820 秒。`0060` 现在用一次 `useradd --groups` 创建 Live
用户并写入状态文件，避免十多次串行的用户数据库更新；该临时账号保持锁定密码，
特权软件安装只通过收窄到 PackageKit/Flatpak 的 polkit 规则完成。这个账号仍然
只在 Live 会话运行时创建，不会写入安装后的用户系统。

## 13. r3 实测与 r4 速度修复

2026-12-15 在 VirtualBox `888`（2 vCPU、4 GiB、VBoxSVGA、3D 加速关闭）上对 r3 做受控重启实测：

- ACPI 正常关机 10.8 秒；
- 从启动请求到桌面完全显示约 140 秒；
- `systemd-analyze`：kernel 7.718 秒 + userspace 23.973 秒 = 31.692 秒，其中 `ldconfig.service` 单独占用 16.575 秒，`live-config.service` 8.880 秒；
- 开始菜单可响应，但 Dolphin 到约 17 秒才可见，Discover 首次打开约 20 秒并曾出现一次 DrKonqi 崩溃提示；
- 实际 `$XDG_SESSION_TYPE=wayland`、`loginctl Type=wayland`，进程为 `kwin_wayland/startplasma-wayland`，与镜像声称的 X11 不符。

### 根因一：运行时 sddm.conf 覆盖了 X11 配置

r3 镜像内同时存在：

```text
/etc/sddm.conf.d/10-ezhou.conf: Session=plasmax11.desktop
/etc/sddm.conf:                 Session=plasma.desktop
```

后者由 Debian `live-config` 的 `/lib/live/config/0085-sddm` 在开机时重新生成，优先级更高。
该脚本对 `/usr/bin/startplasma-x11` 仍写旧名称 `plasma.desktop`；Debian 13 中 X11
会话文件已改名为 `plasmax11.desktop`，而 `plasma.desktop` 只存在于
`/usr/share/wayland-sessions/`，于是 SDDM 实际启动 Wayland。

`ezhou-force-x11-session` 在镜像构建期修补 `0085-sddm` 的 Plasma X11 分支为
`LIVE_SESSION="plasmax11.desktop"`，把 Wayland `plasma.desktop` 改名为 `.disabled`，
清除旧的 `/var/lib/sddm/state.conf`，并修正 `/etc/sddm.conf`。运行时 live-config
仍可正常生成登录用户，但只能选择 `plasmax11.desktop`。

### 根因二：Live 每次启动重复执行全量 ldconfig

Live 镜像的 `/etc/ld.so.cache` 已在构建时生成；`ldconfig.service` 在只读
squashfs、2 vCPU 的启动早期重新扫描全部库，造成 16.6 秒的主关键路径阻塞。
`configure.sh` 和 `0200-ezhou-splash.hook.binary` 现在给 BIOS 与 GRUB 的所有
Live 内核命令行加入 `systemd.mask=ldconfig.service`，仅影响 Live 介质；不会写进
安装后的用户系统，也不影响 apt/dpkg 在运行期按需运行 ldconfig。

`verify.sh` 与 `.github/workflows/verify-iso.yml` 新增硬性校验：

- 镜像内 live-config 必须写 `plasmax11.desktop`，Wayland Plasma 入口必须不存在；
- 内核命令行必须含 `systemd.mask=ldconfig.service`；
- QEMU 实际启动日志必须出现 `Starting X11 session` 并调用 `/usr/bin/startplasma-x11`，出现
  `startplasma-wayland` 或 `Starting Wayland user session` 即判定失败。

## 14. 中文输入法与系统托盘“中/英”

镜像已经安装 `fcitx5`、`fcitx5-chinese-addons`、GTK3、Qt5、Qt6 前端，并在
`/etc/environment` 设置 `GTK_IM_MODULE`、`QT_IM_MODULE`、`XMODIFIERS`。
为避免首次运行 Fcitx5 的自动探测在不同环境里生成不同结果，r5 在 `/etc/skel` 中固定：

```text
~/.config/fcitx5/profile
  Groups/0/Items/0 = keyboard-us
  Groups/0/Items/1 = pinyin
  DefaultIM        = pinyin

~/.config/fcitx5/conf/classicui.conf
  PreferTextIcon=True
  UseInputMethodLanguageToDisplayText=True
  TrayFont="Inter Bold 10"
```

Fcitx5 的 StatusNotifier Item 的 `Id` 固定为 `Fcitx`。Plasma 6 系统托盘配置中，
`shownItems` 强制显示、`hiddenItems` 强制折叠、`disabledStatusNotifiers` 完全禁用。
`org.kde.plasma.desktop-layout.js` 把 `Fcitx` 加入 `shownItems`，从另外两组移除，
并继续把空的 `org.kde.plasma.devicenotifier` 折叠。这样文本指示器与其他托盘图标
一起显示在右侧时钟左边，不新增会挤压时钟的独立输入法面板，也不占用左侧开始区。

操作方式：`Ctrl+Space` 激活或关闭 Fcitx；激活后默认使用智能拼音，输入拼音按空格或
数字键选字；拼音状态单击 `Shift` 临时切换英文。需要增删输入法或改快捷键可在开始
菜单打开 Fcitx 5 配置。`verify.sh` 同时校验默认 profile、文本图标设置和系统托盘的
`shownItems/hiddenItems/disabledStatusNotifiers` 逻辑。

### 14.1 r5 真机复测：为什么首次仍看不到拼音

在用户正在运行的 VirtualBox `88`（挂载 r5）中实测发现：profile、classicui 配置和
环境变量均已复制，但 `pgrep -a fcitx5` 没有进程，`/etc/xdg/autostart` 也没有 Fcitx
启动项。根因是 r5 的 `1030` 条件误把
`/usr/share/applications/org.fcitx.Fcitx5.desktop`（应用菜单项）当成自启动文件，
于是跳过了创建；原始镜像从未启动输入法，自然也没有托盘指示。

r6 改为静态安装 `/etc/xdg/autostart/ezhou-fcitx5.desktop`：

```ini
Exec=/usr/bin/fcitx5 -d
OnlyShowIn=KDE;
X-GNOME-Autostart-enabled=true
```

并在同一个运行中的 r5 虚拟机里手动执行 `fcitx5 -d` 验证后续链路：右下角网络和
音量左侧立即出现 `EN`；按 Ctrl+Space 后变为 `拼` 并加载 pinyin/拼音候选，证明
文本图标、Pinyin profile、Qt/GTK 环境与托盘固定都有效。r6 把已验证的手动启动步骤
固化为每次 KDE 登录自动执行。`verify.sh` 现在强制检查该自启动项存在、Exec 正确且
`OnlyShowIn=KDE;`。
