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
`/etc/skel/Desktop` 里的四个入口会排成一行。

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

这里有两层原因。

### 3.1 Debian 把 Breeze 风格装成了 `default`

Debian 12 的 `plasma-framework` 把上游 Breeze Plasma 主题安装到
`/usr/share/plasma/desktoptheme/default`（该主题 `metadata.json` 的 `Id` 就是
`default`），并且没有 `desktoptheme/breeze` 目录。`/etc/skel/.config/plasmarc`
里写 `name=breeze` 时，`Plasma::Theme` 找不到这个主题，会静默回退到 `default`。

`default` 主题的面板和弹窗背景在 `translucent/` 变体里是 **0.85 不透明度**的浅灰，
所以即使 KWin 开了模糊，看起来也接近实色。

### 3.2 自适应透明度会把面板切回不透明

Breeze 的 `plasmarc` 默认 `[AdaptiveTransparency] enabled=true`。此时
`PanelView::opacityMode()` 使用 `Adaptive`：只要有最大化窗口碰到面板区域，
`Panel.qml` 就会把 `panelOpacity` 设为 1，改用 `solid/widgets/panel-background`
（完全不透明）。Windows 11 的任务栏始终保持 Acrylic，不会这样切。

另外，`translucent/` 变体只有在 **合成器开启且背景对比度效果可用** 时才会被
`ThemePrivate::findInTheme()` 选中；没有合成器时用的是 `opaque/` 变体。

### 修复

1. `0058-ezhou-glass.hook.chroot` 复制 `default` 主题为 `ezhou-glass`：
   - `translucent/widgets/panel-background.svgz` 的填充不透明度 `0.85 → 0.60`；
   - `translucent/dialogs/background.svgz` 的填充不透明度 `0.85 → 0.72`；
   - 覆写主题 `plasmarc`：保留 `[ContrastEffect]`，加 `[BlurBehindEffect] enabled=true`，
     并把 `[AdaptiveTransparency]` 关掉，面板永远走半透明分支。
2. `/etc/skel/.config/plasmarc` 改为 `name=ezhou-glass`。
3. `/etc/skel/.config/kwinrc` 显式写 `[Plugins] blurEnabled=true`、
   `backgroundcontrastEnabled=true`、`[Compositing] Enabled=true`（KWin 5.27 默认已开，
   写出来是为了防止旧配置/精简环境把它们关掉）。
4. `ezhou-kde-defaults` 运行时改为应用 `ezhou-glass`。

### 虚拟机注意

毛玻璃需要 KWin 的 OpenGL 合成器。VirtualBox 里必须勾选
“显示 → 启用 3D 加速”（显存建议 ≥ 128 MB）；否则 KWin 会退回 XRender
（没有模糊）甚至不启动合成器（面板用 `opaque/` 素材，完全不透明）。
VM 里可以用下面的命令确认：

```sh
qdbus org.kde.KWin /KWin supportInformation | grep -i compositing
```

## 4. 开始按钮与开机 KDE 标识

### 4.1 开始按钮

`org.kde.plasma.kickoff` 的 `[General] icon` 默认是 `start-here-kde`；面板里的
紧凑表示由 `Tools.iconOrDefault()` 把它换成 `start-here-kde-symbolic`，也就是
KDE 齿轮。布局脚本把该键改成 `ezhou-start`。

图标源文件是 `branding/source/linux-start-button-256.png`（红底圆角 + 3×3 白点，
像 Windows 的开始按钮），生成到
`overlay/includes.chroot/usr/share/icons/hicolor/{32,48,64,128,256}/apps/ezhou-start.png`。
面板实际显示约 22–32px，32px 下九宫格仍然清晰；不要换成带小字的图，小尺寸会糊。

### 4.2 ksplash（登录后的第一屏）

Breeze 的启动画面在
`/usr/share/plasma/look-and-feel/org.kde.breeze.desktop/contents/splash/`：

- `Splash.qml` 正中画 `images/plasma.svgz`；
- 右下角画 `images/kde.svgz`，并显示 “Plasma made by KDE”。

这正是开机时最显眼的 KDE 标识。`0058` 在复制出的 `org.ezhou.desktop` 里：

- 删掉 `images/kde.svgz` 和 `images/plasma.svgz`；
- 写入新的 `Splash.qml`：鄂州壁纸 + 居中鄂州印章 + Breeze 的转圈动画，不再有
  Plasma/KDE 字样；
- `/etc/skel/.config/ksplashrc` 写 `[KSplash] Theme=org.ezhou.desktop`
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

Plasma 5.27 的桌面右键菜单有固定的 action-group 顺序。通过
`plasmoid.setAction()` 添加的项目属于 `_context` 组，一定排在
“添加小工具 / 添加面板 / 进入编辑模式”之前，不能成为整个菜单的最后一项。

`0100` 因此修改
`/usr/share/plasma/wallpapers/org.kde.image/contents/ui/main.qml`，把动作挂到
Plasma 固定放在最后的 `_wallpaper` 组：

```qml
wallpaper.setAction("ezhouAbout", "关于鄂州品牌网", "ezhou-logo")
wallpaper.action("ezhouAbout").triggered.connect(function() {
    ezhouAboutDataSource.connectSource("/usr/local/bin/ezhou-about")
})
```

并在该文件根对象下加一个 `PlasmaCore.DataSource`（`executable` 引擎）执行
`ezhou-about`。这样右键桌面即可看到“关于鄂州品牌网”。

## 7. 窗口按钮

`kwinrc` 的 `[org.kde.kdecoration2] ButtonsOnRight` 用字母表示按钮：
`I`=最小化、`M`=最大化、`X`=关闭、`S`=卷起、`H`=帮助。原值 `MSH` 只有
最大化/卷起/帮助，所以窗口上没有关闭和最小化按钮。已改为 Windows 顺序
`ButtonsOnRight=IMX`（左起：最小化、最大化、关闭），`ButtonsOnLeft` 留空。

## 8. 桌面右键菜单排版

不替换 Plasma 的标准右键菜单，只把品牌动作挂到最后的 wallpaper 组。这样
“关于鄂州品牌网”位于“进入编辑模式”和壁纸动作之后，同时保留 Plasma 原生
新建、粘贴、刷新、添加小工具和编辑模式等菜单项。

## 9. 桌面图标：我的电脑 / 回收站

Plasma 桌面就是一个文件夹，所以“我的电脑/回收站”用普通 `.desktop` 启动器实现
（`/etc/skel/Desktop/`）：

- `my-computer.desktop`：`Exec=dolphin computer:/`，`Icon=computer`
- `trash.desktop`：`Exec=dolphin trash:/`，`Icon=user-trash`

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
| `overlay/includes.chroot/usr/share/icons/hicolor/*/apps/ezhou-start.png` | 开始按钮用的鄂州印章图标 |
| `overlay/hooks/normal/0058-ezhou-glass.hook.chroot` | 生成 `ezhou-glass` 主题、`org.ezhou.desktop` 全局主题及其品牌化 ksplash |
| `overlay/hooks/normal/0070-ezhou-backgrounds.hook.chroot` | SDDM 主题背景与 logo、会话名称 |
| `overlay/hooks/normal/0100-ezhou-brand.hook.chroot` | `/etc/skel` 的 kdeglobals / kwinrc / plasmarc / ksplashrc 与运行时默认值 |
| `verify.sh` | 校验主题文件、透明度、布局脚本、ksplash、SDDM logo、会话名与 skel 默认值 |

## 生效方式

- **新用户/新 Live 会话**：`/etc/skel` 被复制后首次登录，Plasma 没有
  `plasma-org.kde.plasma.desktop-appletsrc`，因此会执行全局主题里的布局脚本。
- **已有用户**：布局脚本不会重跑。想恢复默认外观，删除
  `~/.config/plasma-org.kde.plasma.desktop-appletsrc` 后重启 plasmashell：

  ```sh
  rm ~/.config/plasma-org.kde.plasma.desktop-appletsrc
  plasmashell --replace &
  ```

  主题部分即时生效（`plasma-apply-desktoptheme ezhou-glass`），不需要删配置。

## 可调参数

- 面板更透明/更实：改 `0058` 里的 `0.60`（面板）与 `0.72`（弹窗）。
  面板低于 `0.45` 时深色壁纸上的文字会比较吃力，建议同时提高
  `[ContrastEffect]` 的 `contrast`。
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

`0046` 给 Fluent-light 写 `plasmarc`，保留 KWin blur/contrast 并关闭自适应透明。
Look-and-Feel 的 `contents/defaults` 与 `/etc/skel/.config/kwinrc` 都使用
`org.kde.kwin.aurorae` / `Fluent-light`，避免应用全局主题时退回 Breeze。
首次登录由 `ezhou-kde-defaults` 执行一次
`plasma-apply-lookandfeel --apply org.ezhou.desktop`，并显式写入
`LookAndFeelPackage=org.ezhou.desktop`，确保新的用户配置实际切换到
“鄂州玻璃”全局主题，而不只是写入 `kdeglobals`。
默认面板缩短到屏幕宽度的 82% 并居中，形成接近 Windows 11 的居中任务栏。
