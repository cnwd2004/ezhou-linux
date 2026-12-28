# r38 启动黑屏修复、Windows 11 居中任务栏与桌面图标自动对齐

日期：2026-12-28　基线：`v1.0.0-trixie-plasma6-r37`（提交 `74add33`）

本轮处理三项用户反馈：

1. 开机时“偶发黑屏”，要求系统排查完整启动链（BIOS/UEFI → GRUB → 内核 → initramfs →
   显示初始化 → 启动画面 → 服务 → SDDM 登录），修掉启动画面的资源加载、显示模式与
   启动状态同步缺陷，并在多种场景下反复验证；
2. 桌面整体布局不像 Windows 11，要求更接近 Win11（居中任务栏）；
3. 桌面右键菜单缺少“自动对齐图标”。

---

## 1. 启动链路与黑屏复现

### 1.1 链路

```
BIOS/UEFI
  → GRUB（isolinux/efi 双启动；timeout=1、隐藏菜单、品牌背景）
  → kernel 6.12.122+deb13-amd64（quiet splash loglevel=3 vt.global_cursor_default=0）
  → initramfs（Plymouth：plymouthd + drm.so/frame-buffer.so + script.so + ezhou 主题）
  → systemd（plymouth-start 4.59 s；plymouth-quit 7.4 s）
  → sddm.service（Xorg vt2，DisplayServer=x11，Autologin User=user，Session=plasmax11.desktop）
  → startplasma-x11（setupKSplash 启动 ksplashqml；10.3 s）
  → ksplashqml（org.ezhou.windows11.desktop 的 Splash.qml，壁纸 + 印章 + 忙碌指示器）
  → kwin_x11 / ksmserver / plasmashell（ShellCorona 加载桌面与面板）
```

`verify.sh` 会检查 Plymouth 主题、脚本插件、SDDM 会话固定为 X11 等关键项；本轮又增加了
Plymouth 脚本方言、真实 API 名称、主题选择以及 SDDM 根窗口壁纸的检查（见第 3 节）。

### 1.2 截图实测（修复前，r37 ISO）

用 `.tools/capture_boot.py` 在 VirtualBox 7454（1280×800，VMSVGA，8 GB）冷启动时约每
0.5–0.9 秒截一帧，取 64×40 缩略图求平均亮度（`.tmp/bootcap/brightness.csv`，已存档为
`docs/test-evidence/r38-boot-brightness-before.csv`）：

| 截图时间 | 画面 | 平均亮度 |
| --- | --- | --- |
| 0.6–3.6 s | GRUB 品牌启动图 | 7.2–11.9 |
| **4.16–19.01 s（连续 27 帧）** | **纯黑** | **0.0** |
| 19.96–21.89 s | 壁纸（ksplash 初始阶段，无印章/指示器） | 147.5–148.0 |
| 22.48 s | 纯黑（约 0.5 s） | 0.0 |
| 23.42–27.25 s | 壁纸 + 印章（ksplash 主体） | 147.5 |
| 27.85–29.00 s | 纯黑（约 1.5 s） | 0.0 |
| 29.93–36.64 s | 壁纸 + 印章 | 147.5 |
| 37.57 s 起 | 桌面（壁纸 + 图标 + 任务栏） | 185.4 |

也就是说，**从 GRUB 结束到第一个启动画面出现，中间约 15.8 秒完全黑屏**；之后在
ksplash / KWin 合成器交接时还有三次 0.5–1.5 秒的短暂黑帧。这就是用户看到的
“偶发黑屏”：它并非每次的时长都相同，但根因是确定的。

### 1.3 日志时间线（`journalctl -b -o short-monotonic`，r37 实机）

| 时间 | 事件 |
| --- | --- |
| 4.59 s | `plymouth-start.service`：`plymouthd --mode=boot --attach-to-session`；`plymouth show-splash` |
| 7.39–7.43 s | `plymouth-quit.service`：`/usr/bin/plymouth quit`（由 `multi-user.target` 拉起） |
| 7.80–9.88 s | SDDM 启动 Xorg：`/usr/bin/X … -seat seat0 vt2 … -displayfd 16` → “Display server started.” |
| 9.93 s | 自动登录认证成功 |
| 10.30 s | `startplasma-x11` 启动会话 |
| 15.7 s 左右 | `plasmashell` 进程启动 |
| 18.67–18.87 s | 用户会话 `plasma-ksplash-ready.service`（KSplash “ready” 阶段） |
| 之后 | `kwin_x11` 进入合成器；桌面图标、面板出现 |

### 1.4 根因一：Plymouth 主题脚本整体无法解析（主因）

`overlay/hooks/normal/0080-ezhou-plymouth.hook.chroot` 生成的
`/usr/share/plymouth/themes/ezhou/ezhou.script` 用的是 **Lua 语法**，而 Plymouth 24 的
`script` 插件使用的是 C 风格的小语言：

- `function layout(width, height) … end` → 应为 `fun layout() { … }`；
- `if … then … end` → 应为 `if (…) { … }`；
- `~=`、`and`/`or` → 应为 `!=`、`&&`/`||`；
- `math.max`、`math.sin`、`nil` → 应为 `Math.Max`、`Math.Sin`、`null`。

更关键的是第一行就调用 `Plymouth.SetDisplayModeFunction(layout)`。Plymouth 24.004.60
的 `script.so` 导出函数中没有这个 API（只有 `SetDisplayHotplugFunction`、
`SetRefreshFunction`、`SetBootProgressFunction` 等）。解析/执行失败后 Plymouth 不显示
任何内容，主题图片其实早已打进 initramfs（`lsinitramfs` 可看到
`usr/share/plymouth/themes/ezhou/{background.png,dot.png,ezhou.script}`），所以这不是
资源缺失或显卡驱动问题，而是**脚本方言 + API 名称错误**。

### 1.5 根因二：Plymouth 退出到 SDDM/ksplash 之间的黑窗

- `plymouth-quit.service` 和 `plymouth-quit-wait.service` 都由 `multi-user.target` 拉起；
  `graphical.target` 在 `multi-user.target` 之后，SDDM 才启动。因此不能靠“让 Plymouth
  多等一会儿”来盖住 SDDM 启动时间：那样会卡住 `plymouth-quit-wait`，进而推迟 SDDM 和
  它自己的 X 服务器（直到超时），形成死锁式延迟。
- SDDM 的 X 服务器约 2.5 秒后才就绪（7.8 → 9.9 s），这期间 X 根窗口是纯黑的。
- `startplasma-x11` 启动 ksplashqml 后，ksplash 使用透明 ARGB 窗口并异步加载壁纸；
  在冷启动的 Live 系统上，它要过数秒才真正映射并绘制。期间 SDDM 的 X 根窗口一直黑着。

### 1.6 根因三：KWin 合成器接管时的短暂黑帧（未完全消除）

`kwin_x11` 启动合成器时会接管屏幕（日志中可见 `kwin_scene_opengl`、`glSwapInterval`
等初始化信息），此刻 ksplash 的窗口短暂消失/被遮挡，截图表现为 0.5–1.5 秒纯黑。
这属于 KWin 合成器启动时序，不是 Plymouth 或 ksplash 的脚本错误；本轮用 X 根窗口
壁纸来减小其可见影响，但 VirtualBox 下仍可能出现短黑帧（见第 4 节）。

### 1.7 另一个独立问题：切换用户/注销后重新登录黑屏（未在 r38 修复）

在 r37 VM 上锁定后选择“切换用户”，SDDM 正常显示登录页；输入同一用户重新登录后，
SDDM 在 **VT1** 启动第二个 Xorg（`:1`），而原会话仍在 **VT2**（`:0`）存活，新的
`startplasma-x11` 长时间没有子进程，屏幕持续纯黑（截图仅 3057 字节）。日志里旧
plasmashell 仍在周期性报 PipeWire 错误。该问题与开机启动链独立，本轮未改 SDDM 的
多会话/注销策略，作为已知限制记录（第 5 节）。

---

## 2. 本轮修改

### 2.1 Plymouth 主题脚本（`0080-ezhou-plymouth.hook.chroot`）

按 Plymouth 24 的 C 风格语法重写 `ezhou.script`：

- `fun layout() { … }`、`fun refresh() { … }`、`fun progress(value, remaining) { … }`；
- 用 `null` 表示空值，`!=`、`||` 比较/逻辑运算，`Math.Max` / `Math.Sin`；
- 不再调用不存在的 `SetDisplayModeFunction`；
- 显示模式同步：`Plymouth.SetDisplayHotplugFunction(layout)` 在显示器热插拔时重排；
  `refresh()` 每帧检查 `Window.GetWidth()/GetHeight()` 是否变化（覆盖脚本解析时显示器
  已存在、不会触发 hotplug 回调的情况）；
- 背景按 2048×1152 原图等比覆盖屏幕并居中（16:9、16:10、4:3 都不拉伸）；
- 指示点在 `height*0.84` 处按真实启动进度沿 28% 屏宽的轨道移动并呼吸闪烁；
- 没有文字：initramfs 字体不适合中文。

脚本仍然在构建时写入主题目录、由 `plymouth-set-default-theme ezhou` 选中并
`update-initramfs -u`；hook 继续校验主题在 initrd 内。

### 2.2 SDDM 根窗口壁纸（`0001` + `0070` hook）

- `0001-ezhou-packages.hook.chroot` 增加 `hsetroot`（Debian trixie main，1.0.5-1+b1）。
- `0070-ezhou-backgrounds.hook.chroot` 在 `/usr/share/sddm/scripts/Xsetup` 末尾幂等追加：

  ```sh
  # ezhou-root-wallpaper
  if command -v hsetroot >/dev/null 2>&1 && [ -f /usr/share/backgrounds/ezhou/wallpaper.png ]; then
      hsetroot -fill /usr/share/backgrounds/ezhou/wallpaper.png >/dev/null 2>&1 || true
  fi
  ```

  SDDM 以 root 身份、带 `DISPLAY` 和 `XAUTHORITY` 执行 Xsetup，因此 X 服务器一就绪
  （约 9.9 s）根窗口就显示与 Plymouth/ksplash 相同的品牌壁纸，Plymouth → SDDM → ksplash
  的交接不再是一段黑屏。hook 在缺少 `hsetroot` 或 Xsetup 时直接失败，避免静默退回黑屏。

### 2.3 桌面右键“自动对齐图标”

- `ezhou-patch-plasma-desktop` 新增对 `org.kde.desktopcontainment/contents/ui/FolderView.qml`
  的补丁（标记 `ezhou-align-icons-v1`）：在 FolderView 根对象上增加

  ```qml
  function ezhouAlignIconsToGrid() {
      if (!Plasmoid.isContainment || sortMode !== -1) {
          return;
      }
      positioner.reset();
  }
  ```

  `Folder.Positioner::reset()` 是 Plasma 自带的 Q_INVOKABLE：清空手工保存的位置，按当前
  arrangement/perStripe 重新排布并保存。这里用 `Plasmoid.isContainment`（FolderView.qml
  是独立组件，看不到 main.qml 的 `isContainment` 属性）。
- `main.qml` 的 `Plasmoid.contextualActions` 在“新建文件夹”之后新增：

  ```qml
  PlasmaCore.Action {
      text: i18n("自动对齐图标")
      icon.name: "view-grid"
      enabled: isContainment && folderViewLayer.ready && folderViewLayer.view.sortMode === -1
      onTriggered: folderViewLayer.view.ezhouAlignIconsToGrid()
  }
  ```

  只有桌面 containment 且排序模式为手动（-1）时可用；点击后图标按列自动对齐，之后仍可
  手动拖动。
- `verify.sh` 检查新动作文本、FolderView 补丁函数以及 `folderViewLayer.view` 调用；
  `tests/test_desktop_config.mjs` 的补丁测试新增 FolderView.qml 夹具、动作顺序和幂等快照。

### 2.4 Windows 11 居中任务栏（`org.kde.plasma.desktop-layout.js`）

原布局用 `loadTemplate("org.kde.plasma.desktop.defaultPanel")` 加载默认面板，Start 在左、
任务在中间、托盘在右。现在改为显式创建面板，顺序为：

```
[expanding Panel Spacer]  [Kickoff] [Icons-only Task Manager]  [expanding Panel Spacer]  [marginsseparator] [System Tray] [Digital Clock]
```

- 两个 `org.kde.plasma.panelspacer` 的默认配置 `expanding=true`。Plasma 的 spacer 会
  根据两侧组件的 preferred size 计算各自应占的宽度：左侧 spacer 把
  “开始 + 任务管理器”这一组精确居中，右侧 spacer 把托盘 + 时钟推到右边缘，视觉上就是
  Windows 11 的居中任务栏。
- `panel.floating=false`、`panel.lengthMode="fill"` 保持不变，避免窗口吸边和分辨率变化
  导致任务栏跳动；`panel.alignment="center"`（fill 模式下对齐不改变位置，但语义与新的
  居中布局一致）。高度仍为 `2 * floor(gridUnit * 2.75 / 2)`。
- 保留：清除任务管理器固定启动项、两行 24 小时时钟、Kickoff 蓝色四格开始图标、托盘
  Fcitx 文本指示器置顶、桌面列式图标和固定位置。
- 运行时迁移脚本 `ezhou-render-desktop-config` 的面板重置脚本同步改为
  `p.alignment = "center"`。注意：它只对已有 profile 重置面板属性；已有用户 profile
  不会自动添加两个 spacer，新用户/新 profile 才会得到完整的居中布局。

---

## 3. 测试

- `node --test`（Windows 主机，PortableGit bash/perl/python 环境）：
  **80 个测试，72 通过、8 跳过、0 失败**（与 r37 基线一致；本轮新增/修改的
  `tests/test_desktop_config.mjs` 共 30 个全部通过）。
- `node --check` 检查布局脚本；`perl -c` 检查补丁脚本；`bash -n` 检查 `verify.sh` 与
  `0001`/`0070`/`0080` hooks。
- `verify.sh` 新增检查：Plymouth 脚本为 C 风格方言（去注释后禁止 `function`/`then`/`~=`/
  `math.`/`nil`/`SetDisplayModeFunction`，要求 `fun layout()`、`fun refresh()`、
  `fun progress(`、`Math.Max`、`Math.Sin`、三个真实的 `Plymouth.Set*Function`）；主题
  被选中且 `script.so` 在镜像中；SDDM Xsetup 含 `hsetroot -fill` 且 `hsetroot` 在镜像中；
  桌面“自动对齐图标”动作与 FolderView 补丁存在；布局脚本包含 `var panel = new Panel;`
  和 spacer 顺序。
- CI 构建与 r38 VM 实测结果见第 4 节。

---

## 4. r38 构建与实测

- CI：run `52201181022`（tag `v1.0.0-trixie-plasma6-r38`，commit `640d388`）成功。
  `verify.sh` 全部通过，包括新增的 Plymouth 脚本方言/真实 API、主题选择与 `script.so`、
  SDDM Xsetup 根窗口壁纸、桌面“自动对齐图标”和居中任务栏布局检查。
- 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r38-20261228.iso`，
  2,218,295,296 字节，SHA-256
  `12a159d63bfeb4cf8c2165e119008dbc83b2c12964cd1f52e1b17dc527568c99`。
- 实测环境：VirtualBox，新建 VM `r38boot`（Debian 13 64-bit，4 GB，2 CPU，VMSVGA，
  128 MB 显存，BIOS，NAT，无硬盘，r38 ISO 从 DVD 启动），1280×800。用
  `.tools/capture_boot.py` 约每 0.5–1 秒截图，共 100 秒、108 帧。
- 修复后的亮度时间线（`docs/test-evidence/r38-boot-brightness-after.csv`）：

| 时间 | 画面 | 平均亮度 |
| --- | --- | --- |
| 0–4.4 s | GRUB 品牌启动图 | 6.2–11.9 |
| 4.99–8.45 s | 内核/initramfs 加载，Plymouth 尚未接管显示 | 0.0 |
| **9.51–14.90 s** | **Plymouth 品牌启动画面（鄂州印章 + 进度点）** | **12.4** |
| 15.51–17.87 s | Plymouth 退出 → SDDM X 启动 | 0.0 |
| **18.86–21.86 s** | **SDDM X 根窗口品牌壁纸（hsetroot）** | **186.5** |
| 22.50 s | KSplash 窗口初始暗色（约 0.5 s） | 25.3 |
| 23.59–26.91 s | KSplash 壁纸 + 印章 | 147.5 |
| 28.00 s | X 根窗口壁纸（KWin 合成交接，约 1 s） | 186.5 |
| 29.08–44.15 s | KSplash 壁纸 + 印章 | 147.5 |
| 45.15 s 起 | 桌面（图标 + 居中任务栏） | 185.4 |

- 与修复前对比：GRUB 之后的连续纯黑从约 **15.8 秒**（r37）降为两个短段——约 3.5 秒的
  内核/initramfs 加载和约 2.4 秒的 SDDM X 启动；Plymouth 启动画面真实出现并保持约
  5.4 秒（9.51–14.90 s）；SDDM 的 X 根窗口在 18.86 s 就显示同一张品牌壁纸，一直覆盖到
  KSplash 映射（23.59 s）。KWin 合成交接仍有约 1 秒的壁纸/ksplash 切换，但不再是纯黑，
  也没有再出现 15 秒级的黑屏。
- 说明：修复前对照采集自 VM 7454（8 GB/2 CPU），修复后采集自新建 VM r38boot
  （4 GB/2 CPU）；两者启动耗时不同，时间线按各自测量列出，不做逐毫秒对比。
- 用户实测反馈：r38 的居中任务栏已生效；但点击桌面“此电脑”时 Dolphin 报
  “无法创建 KIO 工作程序。未知的协议 ‘computer:’”。原因是启动器使用
  `Exec=dolphin computer:/`，而 Debian 13 的 Dolphin 没有 `computer:` KIO 工作程序
  （Debian Contents 中也没有该插件）。r39 将启动器改为 `Exec=dolphin`，直接打开
  Dolphin 主视图，设备与磁盘在其 Places 侧栏列出；详见 `docs/r39-this-pc-fix.md`。

---

## 5. 已知限制

- **切换用户/注销重登黑屏**：如 1.7 节所述，SDDM 为第二个会话在 VT1 启动新 Xorg，旧会话
  仍在 VT2；新 `startplasma-x11` 未完成初始化，屏幕纯黑。本轮未修复。绕开方法：直接
  重启或注销后等待会话完全退出；该问题需要改 SDDM 的会话/VT 策略或禁止同用户多会话，
  留待后续。
- **KWin 合成器启动瞬间的短黑帧**：VirtualBox 上仍可能在 ksplash 阶段看到约 0.5–1.5 秒
  的黑帧（1.6 节）。X 根窗口壁纸能覆盖 ksplash 尚未映射的时段，但合成器接管屏幕的
  瞬间由 KWin 控制；本轮不修改 KWin 合成策略。
- **只在 VirtualBox 验证**：BIOS/UEFI、GRUB、Plymouth（drm/frame-buffer）、SDDM、
  ksplash、KWin 的时序在真实 Intel/AMD/NVIDIA 硬件上可能不同；Plymouth 的 `script`
  插件在部分显卡上会回退到 frame-buffer 渲染器，需要后续在实机复测。
- **已有用户 profile 的居中布局**：`ezhou-render-desktop-config` 只改面板属性，不向已有
  profile 插入 spacer；已有用户需要新建 profile 或手动添加两个“面板间隔器”才能看到
  与 Windows 11 一致的居中任务栏。
- 这是 Plasma 6 上的开源 Fluent 风格实现，不是 Windows 11 原版外壳；开始菜单、Snap
  布局等仍与 Windows 不同。

---

## 6. 证据文件

- `docs/test-evidence/r38-boot-grub.png`：GRUB 品牌启动图（修复前）。
- `docs/test-evidence/r38-boot-black-before.png`：修复前纯黑帧（3057 字节）。
- `docs/test-evidence/r38-boot-ksplash.png`：修复前 ksplash 初始壁纸帧。
- `docs/test-evidence/r38-boot-desktop.png`：修复前桌面（37.57 s）。
- `docs/test-evidence/r38-boot-brightness-before.csv`：修复前逐帧亮度（含黑屏时间）。
- 修复前的诊断日志保存在 `.tmp/vm-files/bootdiag*.txt`、`blacknow*.txt`；采集脚本为
  `.tools/capture_boot.py`。
