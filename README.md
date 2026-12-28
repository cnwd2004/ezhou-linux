# 鄂州品牌网 Linux

基于 Debian 13 (trixie) 的可安装 **KDE Plasma 6** 桌面发行版，面向鄂州品牌网门户与日常办公场景。

> 本项目已从 XFCE 迁移到 KDE Plasma；XFCE、Thunar、LightDM、picom、xfdesktop 相关文件已删除。

## 构建

```sh
./tests/run.sh
CLEAN=1 ./build.sh
./verify.sh
```

需要 Debian/Ubuntu 宿主机：

```sh
sudo apt install live-build debootstrap xorriso squashfs-tools nodejs \
  build-essential pkg-config libx11-dev libxcursor-dev libxrandr-dev \
  libxi-dev libxkbcommon-dev libwayland-dev libgl1-mesa-dev \
  libegl1-mesa-dev libxcb1-dev libxcb-render0-dev libxcb-shape0-dev \
  libxcb-xfixes0-dev
# 桌面 AI 客户端需要较新的 Rust stable
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable
```

输出：

```text
output/ezhou-linux-amd64-<version>-<date>.iso
output/*.partNN
output/join-iso*.{sh,ps1}
output/SHA256SUMS
```

## 当前实现

- **桌面**：Debian 13 Trixie、KDE Plasma 6（`task-kde-desktop`）、KWin X11，内置第三方 Fluent-kde 的 Windows 11 风格主题（Fluent-light Plasma、Aurorae、Kvantum、Fluent 配色和 Fluent 图标）。界面字体统一为开放的 Inter，并以 Noto Sans CJK SC 显示中文；它们不是微软专有的 Segoe UI Variable。
- **桌面外观**：全局主题、Plasma 视觉风格和配色都只提供 Windows 11 Fluent 一套，不显示 Breeze、Debian、Oxygen 或其他可切换外观。任务栏使用非浮动、随分辨率自适应全宽的固定底栏（`floating=false`、`lengthMode=fill`），开始菜单与图标任务管理器通过两个“面板间隔器”（`org.kde.plasma.panelspacer`）居中，系统托盘和两行 24 小时时钟固定在右侧，近似 Windows 11 的居中任务栏；避免窗口吸边和 VirtualBox 分辨率变化导致整条栏跳动；应用图标不再回退到 Breeze，Dolphin、Konsole、Spectacle、Discover 等均使用补齐的 Fluent 别名。任务栏右键菜单只保留“任务管理器”，隐藏“配置图标任务管理器”、“显示替代部件”、“添加或管理挂件”和“显示面板配置”。桌面右键提供刷新、新建文件夹、终端、显示设置、应用中心、系统设置和“关于鄂州品牌网”。壁纸插件固定为 `org.kde.image`，使用鄂州品牌图和等比缩放裁剪，升级配置时也会同步；系统同时保留 KDE 自带的 Slideshow、Picture of the Day 等动态壁纸插件，可在壁纸设置中切换。
- **品牌与 Start 按钮**：开始按钮改为 Fluent 蓝色的四格矢量图标 `ezhou-win11-start`，不再使用与 Windows 11 差异明显的红色九点印章；鄂州印章继续用于 ksplash、SDDM 登录页和“关于鄂州品牌网”，品牌水彩壁纸也保留。登录页和锁屏用户头像使用带透明留白的方形 `ezhou-avatar.png`，不裁切竖版印章；应用及“关于此系统”图标也使用方形透明资源。会话名改为“Ezhou Desktop / 鄂州桌面”，镜像中不出现 KDE 齿轮或“Plasma made by KDE”。
- **登录**：SDDM，使用 `/usr/share/sddm/themes/ezhou` 品牌主题和鄂州登录背景。
- **应用中心**：Plasma Discover + Flatpak 后端，界面固定为中文；启用 Debian/Flathub AppStream 图标与截图目录，并预取包含微信、VS Code、Jan、LM Studio 等常用应用的 Flathub 目录，支持 apt/Flatpak 软件的安装、运行、卸载、进度和结果提示。
- **办公**：移除 LibreOffice；应用中心提供 Flathub 的 WPS Office（`com.wps.Office`），由用户自行安装，并保留 Office 文件关联候选和中文字体别名；宋体、微软雅黑、黑体、楷体、仿宋等文档字体名映射到 Noto CJK、文泉驿和文鼎字体。
- **应用中心增强**：应用详情中的关联网址通过 `/usr/local/bin/ezhou-open-url` 和带 `%U` 的浏览器桌面项传递，按 UTF-8 规范编码一次后直接以 argv 启动 Chromium；XDG MIME 策略为音频、视频、图像、PDF、Office 文档和压缩包补充缺失的默认关联，并提供“文件关联”图形入口；本地 `.deb` 通过 PackageKit 事务安装，安装后自动刷新桌面、MIME、图标、AppStream 和 KDE 菜单缓存，并检查 `install ok installed`、ELF 依赖和桌面入口。系统默认收藏只保留 Chromium 浏览器（`preferred://browser`），并通过 `/etc/xdg/kicker-extra-favoritesrc` 的 `Prepend=preferred://browser` + `IgnoreDefaults=true` 在 Plasma 6.2+ 首次播种时忽略 KDE 自带的系统设置/Dolphin/Discover 默认收藏；旧配置中的这些默认收藏也会在首次登录时清理一次；安装完成后，新桌面菜单项仍会自动加入开始菜单收藏夹，按使用频率倒序排列（未使用时按安装时间倒序），在收藏夹中右键移除后不会被自动加回。
- **文件/终端**：Dolphin、Konsole。
- **Windows 程序**：默认 **Lite** 构建不内置 Bottles/Runtime/Runner；应用中心可从 Flathub 安装 Bottles。需要离线内置时用 `EZHOU_WINDOWS_COMPAT=1 ./build.sh`。
- **本地化与输入法**：`zh_CN.UTF-8` 由 `1030-ezhou-locale.hook.chroot` 生成，Chromium 中文语言包。Fcitx5 默认组明确包含 `keyboard-us` 与 `pinyin`（默认输入法为拼音），由静态桌面自启动项无条件启动，沿用 Windows 习惯：`Win+Space` 或 `Ctrl+Space` 切换拼音/英文，`Shift` 切换中英文；输入法文本图标（英文 `EN` / 拼音 `拼`）固定显示在右侧系统托盘中、紧邻时钟。镜像同时安装 `kde-config-fcitx5` 与 `fcitx5-config-qt`，点击“输入法设置”会打开真正的图形配置页，不再弹出列出 `KCModule`/软件包名的内部警告；菜单、设置页和“关于此系统”的可见标签统一为“鄂州拼音 / 桌面环境版本”等品牌文案，详见 `docs/branding-surfaces.md`。
- **启动**：BIOS/GRUB 菜单隐藏文字，只显示品牌背景；内核命令行强制 `quiet splash loglevel=3`，并在 Live 启动时屏蔽重复的全量 `ldconfig.service` 重建（安装到硬盘的系统不受此屏蔽）；Live 启动参数带 `timezone=Asia/Shanghai`，避免 `live-config` 默认重置为 UTC；Plymouth 全屏品牌图 + 启动进度点（r38 起主题脚本改为 Plymouth 24 的 C 风格脚本语法并改用真实存在的 `SetDisplayHotplugFunction`；此前脚本因 Lua 语法和不存在 API 被解析器拒绝，导致 GRUB 之后约 15 秒黑屏）。SDDM 的 Xsetup 用 `hsetroot -fill` 把同一张壁纸画到 X 根窗口，使 Plymouth → SDDM → ksplash 交接保持同一画面。
- **桌面会话**：修正 Debian 13 的 `live-config 0085-sddm` 仍写入已失效的 `plasma.desktop` 名称、导致 SDDM 优先命中 Wayland 的回归。构建时修补运行时生成脚本、禁用竞争性的 Wayland Plasma 入口并清理旧 `state.conf`，实际会话固定为 `plasmax11.desktop`；CI 图形启动必须检测到 `Starting X11 session` 且不得出现 `startplasma-wayland`。
- **安装器**：Calamares，双语品牌、Fluent QSS、安装后清理 live 权限；安装启动失败时只显示品牌化的通用提示并把原始诊断留在日志，不把 Qt/KDE 日志直接弹给用户。
- **安装介质**：`dosfstools`/`btrfs-progs`/`xfsprogs`/`lvm2`/`mdadm`/`gdisk`/`parted` 显式安装。
- **桌面入口**：固定顺序为此电脑、回收站、应用中心、Chromium、本地 AI 助手、安装器；其中本地 AI 启动器会随 `/etc/skel/Desktop` 一起进入安装后的用户桌面。系统图标直接映射到 Fluent 图标文件。构建时还会校验 `index.theme` 无 BOM、目录声明合法，并为已安装的 KDE 应用补齐 Fluent 图标别名，避免与 Adwaita/Breeze 混用。
- **显示**：显式安装 KScreen，自动读取显示器能力；可从桌面右键“显示设置”修改分辨率、缩放和刷新率。空的“未连接可移动设备”托盘项目默认隐藏。
- **启动**：BIOS 菜单实际等待 1 秒，GRUB 所有配置均为隐藏菜单和 1 秒超时；Live 用户创建改为一次 `useradd`，减少 `live-config` 的串行用户组更新耗时。
- **应用安装**：Live 会话中的 `user` 账号通过 polkit 规则免密使用 Discover/PackageKit 与 Flatpak 系统助手；安装到硬盘后的普通用户仍按 polkit 默认策略需要认证。
- **性能**：KWin 检测到 `llvmpipe`/`softpipe`/`swrast` 软件渲染时自动关闭模糊和背景对比度，硬件渲染时保持原有 Fluent 效果；登录时的文件关联扫描只执行一次；Discover 的常驻更新通知器默认停用（手动打开 Discover 仍可检查和安装更新）。
- **本地 AI 助手**：ISO 内置固定版本的 llama.cpp CPU 与 Vulkan GPU 运行时（自动识别显卡并选择后端），`llama-server` 作为普通用户 systemd 服务按需启动，默认只监听 `127.0.0.1:8080`。`/usr/local/bin/ezhou-ai` 负责下载/校验 GGUF 模型、启动服务并通过 OpenAI 兼容工具调用让模型打开网页和应用、读写文件、生成/编辑表格、处理 Word/PDF、执行需要确认的 shell 命令；回复以 SSE 流式返回，桌面界面边生成边显示。开始菜单和桌面都提供 Rust 编写的原生桌面应用 `ezhou-ai-desktop`：窗口、欢迎页、助手头像和菜单/窗口图标都显示鄂州品牌网 logo，支持图形化模型管理、对话、工具确认和清空对话；终端命令仍保留用于排查和自动化。模型权重不放进 ISO，首次使用时下载。助手在本地记录使用习惯并注入后续提示词，空闲 30 分钟自动停止模型服务。详见 `docs/local-ai.md`；r31 的输入法/输入框/桌面入口/思考状态修复与 VM 验收见 `docs/r32-fix-verification.md`；r32 的 WPS 安装卡死、本地 AI 慢、锁屏无法解锁三项修复见 `docs/r33-fix-verification.md`；r34 新增 Vulkan GPU 自动加速与硬件识别、四套可切换主题与界面重构、带断点续传/暂停恢复的模型下载管理、MCP 客户端、图片与文档附件解析、长期记忆与习惯分析（可选的应用使用统计默认关闭），详见 `docs/r34-ai-upgrade.md`。 r35 进一步把本地 AI 界面改为默认白色极简风、移除主界面的记忆与主题等设置入口（长期记忆/学习全自动后台运行）、新增可保存/切换/恢复上下文的对话历史、消息可编辑复制剪切粘贴并给 AI 回复加边框，模型目录改为联网自动同步并带离线缓存，并可按硬件从 hf-mirror 热门榜单实时发现最新适配模型（含本地知识库），详见 `docs/r35-ai-ui-refresh.md`。
- **无 XFCE 残留**：`verify.sh` 以镜像内 `dpkg` 数据库为准，拒绝安装了 `xfce4*`/`xfdesktop4`/`xfwm4`/`thunar`/`lightdm*`/`picom`/`whisker*` 的镜像，并拒绝 `usr/share/icons`、`var/lib/swcatalog` 与 `var/lib/flatpak/appstream` 之外的 XFCE 运行时文件。Debian 和 Flathub 的 AppStream 图标目录按设计包含未安装 XFCE 应用的图标，不算残留。
- **体积优化**：移除服务器级网卡固件、NVIDIA Tesla 固件及其元包，保留桌面/显卡/Wi-Fi/音频固件；构建后删除 Fluent GTK 源码和 `sassc`，并清理 APT 下载缓存。详见 `docs/size-optimization.md`。

## 体积

- 默认 Lite 不打包 Bottles/Runtime/Wine Runner；KDE Plasma 本身比 XFCE 大，具体大小以构建日志的 `ISO size` 为准。
- 本地 AI 包含 llama.cpp 运行时、Rust 桌面界面和轻量脚本，不包含几 GB 的模型权重。
- 体积优化移除服务器专用固件和构建期工具，桌面、Wi-Fi、显卡和音频固件保留。
- 完整版（`EZHOU_WINDOWS_COMPAT=1 ./build.sh`）额外包含 Bottles/Runtime/Runner。

## 目录

```text
build.sh                  # 一键构建 + Windows payload 暂存
configure.sh              # 生成 live-build 配置并覆盖 overlay
verify.sh                 # KDE ISO 内容校验
release.sh                # 生成分卷、SHA256、合并脚本
branding/                 # 品牌源文件、Windows 兼容组件
overlay/                  # KDE/SDDM/Calamares/Plymouth 覆盖文件
docs/                     # 迁移诊断与桌面外观说明（docs/desktop-shell.md）
.github/workflows/        # ISO 构建与校验
```

## 已知限制

- 已在 VirtualBox 中验证桌面外观（图标方向、两行时钟、面板毛玻璃）；SDDM、Discover、Calamares 仍需逐项实机验收，构建和 `verify.sh` 通过不等于发布就绪。
- 毛玻璃依赖 KWin 合成：虚拟机必须开启 3D 加速（VirtualBox → 显示 → 启用 3D 加速），否则 KWin 没有 OpenGL 合成器，面板会退化为不透明背景。
- 毛玻璃只覆盖 Plasma 面板、开始菜单、弹窗和通知；Dolphin/Konsole 等 Qt 窗口内部仍是实色（Windows 11 的应用窗口默认也不是全透明），应用级 Acrylic 需要 Kvantum 或 `kwin-effects-forceblur` 之类的额外组件。
- 这是 KDE Plasma 6 上的开源 Fluent 风格实现，不是微软 Windows 11 原版外壳；没有使用受版权保护的 Windows 二进制主题、Segoe 字体或原版壁纸。Mica/Acrylic 只做近似，任务栏已按 Windows 11 改为居中开始与任务图标、右侧托盘；但仍不是原版外壳，开始菜单样式、Snap 布局等并不相同；Snap 布局动画也需要额外 KWin 脚本。
- 桌面右键使用 Plasma 原生刷新动作，并追加新建文件夹、自动对齐图标、终端、显示设置、应用中心、系统设置和“关于鄂州品牌网”；完整配置来源见 `docs/desktop-architecture.md`。
- 错误弹窗仍以中文为主，尚未全部 gettext 化。
- 品牌化范围是发行版自己的启动、登录、输入法设置、系统信息字段、安装提示与桌面入口。Dolphin/Konsole 等第三方应用的“关于、作者、许可证”页面，软件商店的软件元数据，以及 `/usr/share/doc`、软件包数据库、终端/日志中的上游名称继续保留：这些是开源归属和排障所需信息，不属于应伪装成“原创”的界面文案。完整边界见 `docs/branding-surfaces.md`。
