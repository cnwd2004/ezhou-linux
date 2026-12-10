# 第二阶段：把 Win7 皮肤搬到 Cinnamon 上（计划，尚未实施）

第一阶段（1.9.0）已经把桌面换成干净的 Cinnamon；本文件记录第二阶段的“搬皮”
方案，避免到时候重新摸一遍资源。

## 现有资源（都已在镜像里）

| 资源 | 位置 | 说明 |
| --- | --- | --- |
| Win7 GTK 主题 | `overlay/includes.chroot/usr/share/ezhou/themes/Windows-7.tar.gz` | B00merang-Project-Windows-7，1.3 MB，707 个文件 |
| Win7 图标 | `overlay/includes.chroot/usr/share/ezhou/themes/win7-icons.tar.gz` | 17 MB |
| Aerobird-Sky 窗口边框 | `overlay/includes.chroot/usr/share/ezhou/themes/aerobird-sky-twilight.tar.gz` | 401 KB（x fwm4 时代产物） |
| Selawik 字体 | `overlay/includes.chroot/usr/share/ezhou/themes/selawik-fonts.zip` | Win7 的 Segoe UI 替代 |
| 品牌壁纸 | `usr/share/backgrounds/ezhou/wallpaper.png` | 已由 dconf 设为桌面壁纸 |

**关键发现**：`Windows-7.tar.gz` 里已经带了 Cinnamon 需要的目录——
`gtk-3.0/`(132 个文件)、`cinnamon/`(62 个文件，含 `cinnamon.css` 与面板/按钮切图)、
`metacity-1/`(45 个文件，Muffin 作为 metacity 分支直接吃这套窗口边框)、
`gtk-2.0/`、`gtk-4.0/`、`gnome-shell/`。
所以第二阶段**不需要手写 CSS**，主要是“注册主题 + 摆面板”。

55 号钩子（`0050-ezhou-win7theme.hook.chroot`）现在只做了两件事：解压 tar 包到
`/usr/share/themes/Windows 7`、把 `index.theme` 的 `Name=` 改成 `Windows 7`。
对 Cinnamon 来说还差三件事，见下。

## 第二阶段要做的事

1. **把 Cinnamon 指向这套主题**（改 `overlay/includes.chroot/etc/dconf/db/local.d/00-ezhou`）：
   - `[org/cinnamon/desktop/interface]`：`gtk-theme='Windows 7'`、`icon-theme='Windows-7'`
   - `[org/cinnamon/theme]`：`name='Windows 7'`（Cinnamon 用 `cinnamon/cinnamon.css`）
   - `[org/cinnamon/desktop/wm/preferences]`：`theme` 走 GTK 主题的 `metacity-1`；
     `button-layout='menu:minimize,maximize,close'`（与主题 `index.theme` 一致）
   - 字体保持 `Noto Sans CJK SC`（Selawik 只覆盖拉丁，中文必须回退 Noto），
     或把标题栏字体设为 `Selawik Bold 10` 让拉丁更像 Win7。
   - `cursor-theme` 不要跟随主题里的 `DMZ-White`（镜像里没装），维持 `Adwaita`。

2. **重做 Win7 面板布局**（新脚本 `usr/local/bin/ezhou-cinnamon-layout` +
   自动启动 `OnlyShowIn=Cinnamon;`；原来是 `ezhou-apply-layout` 的 xfconf 版，
   阶段一已删除）：
   - 单条底部面板：高度 40、`panel-zone-icon-sizes` 调成 24，
     `panel-autohide=false`，`layout-mode='traditional'`
   - 左侧放菜单 applet（默认 `Cinnamenu` 或经典 `Menu`），主题的 `cinnamon.css`
     会把开始按钮画成 Win7 圆角按钮；再用 `menu-icon` 指定
     `usr/share/icons/hicolor/48x48/apps/ezhou-start-orb.png`
   - 中间放窗口列表 + 右侧系统托盘（音量/网络/时钟/关机）
   - 用 `gsettings set org.cinnamon enabled-applets` 一次性写入（顺序、位置 id 同
     旧 `ezhou-apply-layout` 的 id 语义，参考 1.8.x 的 xfconf 版本）
   - 自动启动后要 `cinnamon --replace` 或 `dbus-send --session` 触发重载，
     否则用户登录后才改 gsettings 不会立刻生效

3. **收尾一致性**：
   - `tests/test_desktop_brand_icons.sh` / `verify.sh` 增加：主题名可用、
     `cinnamon/cinnamon.css` 存在、面板布局脚本可执行
   - 桌面/菜单图标用 `win7-icons`，但保持 `ezhou-start-orb.png` 作为开始按钮
   - 保留第一阶段的 dconf 字体/终端/浏览器/壁纸设置（第二阶段只叠加不覆盖）

## 已知风险

- B00merang 的 `cinnamon.css` 是按 Cinnamon 3.x~5.x 写的，bookworm 是 5.6.8，
  个别 applet（如 Cinnamenu、音量弹窗）可能样式错位；需要实际截图微调一两处选择器。
- Win7 的开始菜单是单栏弹出，Cinnamon 默认 Menu applet 是两栏（分类 + 收藏），
  想要“像 Win7”需要装 `cinnamenu` applet 或自己改 `menu.js`，这是第二阶段最大的
  工作量点；先做到“深蓝面板 + 圆角开始按钮 + 图标/边框/字体像 Win7”，够用再加细节。
- 主题包里的 `metacity-1` 没有窗口阴影参数，Muffin 会退回默认阴影，视觉上略有差异。
