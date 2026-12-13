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
`I`=最小化、`A`=最大化、`X`=关闭、`S`=卷起、`H`=帮助。Fluent-light 主题
自身也声明 `RightButtons=IAX`；`kwinrc` 必须保持同一组有效按钮，使用
`ButtonsOnRight=IAX`（左起：最小化、最大化、关闭），`ButtonsOnLeft` 留空。
错误的 `IMX` 会让最大化按钮消失，并可能连带破坏关闭按钮的布局。

## 8. 桌面右键菜单排版

Plasma 自带的“添加小工具 / 添加面板 / 进入编辑模式”对普通用户用途有限。
现在把实用动作挂到固定位于最后的 wallpaper 组：

- 刷新桌面
- 新建文件夹
- 打开终端
- 显示设置（KScreen）
- 应用中心
- 系统设置
- 关于鄂州品牌网（始终保持最后一项）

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

- `my-computer.desktop`：`Name[zh_CN]=此电脑`，`Exec=dolphin computer:/`，
  `Icon=ezhou-computer`
- `trash.desktop`：`Name[zh_CN]=回收站`，`Exec=dolphin trash:/`，
  `Icon=ezhou-recycle-bin`

两个自定义图标名分别指向 Fluent 图标包内的 `computer.svg` 和 `user-trash.svg`，
不再依赖可能与 Adwaita/Breeze 混合解析的通用图标名。Folder View 使用
`sortMode=-1` 和按屏幕分辨率保存的 `positions`，固定为：

1. 此电脑
2. 回收站
3. 应用中心
4. Chromium
5. 安装到硬盘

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
| `overlay/hooks/normal/0058-ezhou-windows11.hook.chroot` | 生成唯一的 `org.ezhou.windows11.desktop` 全局主题及其品牌化 ksplash，并移除其他全局主题、Plasma 视觉风格和配色 |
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
用户，再设置密码和状态文件，避免十多次串行的用户数据库更新。这个账号仍然只在
Live 会话运行时创建，不会写入安装后的用户系统。
