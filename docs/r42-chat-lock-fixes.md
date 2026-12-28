# r42 AI 对话气泡、锁屏密码与眼睛图标修复

日期：2026-12-28　基线：`v1.0.0-trixie-plasma6-r41`（提交 `a28a553`）

用户补充反馈后，本版还包含：复制按钮移到卡片边框外并在成功后显示“已复制”；
任务栏右端新增电源按钮（关机/重启/注销/睡眠）。

## 1. AI 对话气泡布局

### 1.1 用户看到的问题

- 只发“你好”两个字，用户气泡仍被拉成约 480 px 宽；
- 助手回复“你好，很高兴见到你。”被放进一个占满聊天区宽度、很高的空白卡片；
- “复制”出现在卡片中部而不是底部，且气泡不随文字多少收缩。

### 1.2 根因（`desktop/ezhou-ai/src/main.rs` 的 `render_message`）

- 用户消息的 `TextEdit::multiline(text)` 写死 `.desired_width(480.0)`，短消息也至少 480 px。
- 助手消息外层层用 `ui.horizontal_top(...)`：该辅助函数会分配聊天滚动区剩余的全部高度，
  所以一行回复也会变成很高的卡片；内层又用 `ui.set_width(text_width + 10.0)` 把宽度
  固定为“聊天区可用宽度”。
- “复制”按钮放在 `ui.with_layout(Layout::right_to_left(Align::Center), …)` 中，该布局
  占满剩余高度并把按钮垂直居中，看起来悬在卡片中间，没有贴在底部。
- 流式回复气泡（`AssistantPartial`）同样用了 `horizontal_top` + 固定宽度；工具消息也用了
  `horizontal_top`。
- 第一次改为 `with_layout(left_to_right)` 后，`Frame::show` 继承了横向父布局，导致“复制”
  与文字在同一行重叠——随后在 Frame 内部显式包了一层 `ui.vertical(...)` 才正确。

### 1.3 修复

- 新增 `bubble_text_width(ui, text, max_width, color)`：用界面正文同款字体、按最大宽度
  换行后测量文本实际宽度。
- 用户气泡：宽度 = 测量值 + 内边距，最大 520 px；去掉 `.desired_width(480.0)`。
- 助手气泡：不再 `horizontal_top` / `set_width`；`with_layout(left_to_right(Align::TOP))`
  放头像与卡片，卡片内部 `ui.vertical`，文本宽度 = 测量值（上限 720 px），`TextEdit`
  保留 `desired_rows(1)`（可选择/编辑，多行自动增高与换行）。
- “复制”按钮：位于助手卡片**边框之外**、卡片正下方，右对齐卡片右边缘：
  卡片（`Frame::show`）结束后另起固定 18 px 高的
  `allocate_ui_with_layout(vec2(card_width, 18.0), Layout::right_to_left(Align::Center))`
  行；用户补充要求“在边框下面”后由原来的卡片内底部改为卡片外。
- 复制成功反馈：点击后按钮文字临时变为绿色的“已复制”（约 1.8 秒后恢复“复制”），
  状态保存在 egui 临时数据 `Id::new("ezhou-copy-feedback").with(text)` 中；通过
  `request_repaint_after(100 ms)` 保证界面空闲时也会按时恢复。`copy_button()` 同时
  仍把文本写入剪贴板。
- 流式气泡：同样按测量宽度收缩，`preview` 用 Label 自动换行；工具卡片改为内容高度并
  在 Frame 内垂直布局。
- 验证：
  - `tests/test_ai_desktop.mjs` 新增 “r42: chat bubbles size to their text and copy sits
    at the bottom-right”，断言宽度测量函数、`.desired_width(user_text_width)`、
    `.desired_width(text_width)`、不存在 `desired_width(480.0)` / `set_width(text_width+10)` /
    `ui.horizontal_top(`，并检查 `card_width` 的卡片外 18 px 右对齐行与 `copy_button`。
  - 另有 “r42: copy button confirms success with a temporary status label” 断言
    “已复制”、临时数据、1.8 秒与重绘。
  - `cargo check` 通过；`node --test` 的受影响用例全部通过。
  - 交叉编译 Linux release 后把新桌面二进制放进 r41 虚拟机，用包含“你好”和长回复
    的会话实测：用户气泡收缩为约 70 px；助手短回复卡片收缩并带右下角“复制”，长回复在
    上限宽度换行、卡片自动增高；“复制”在卡片下边框外，点击后显示“已复制”
    （见 `docs/test-evidence/r42-ai-copy-outside.png`、`r42-ai-copy-feedback.png`；
    修复前：`r42-ai-bubbles-before.png`）。

## 2. 锁屏输入正确密码仍进不去

### 2.1 复现

在 r41 ISO 的 VM 中：

- 锁定后直接打字 `ezhou` 并回车：因预填文本处于“全选”状态，输入替换了它，可解锁；
- 锁定后等待超过锁屏淡出时间（约 10 秒），再直接输入 `ezhou` 并回车：密码点从 5 个
  变成约 13 个，界面显示“解锁失败”——即实际输入了 `ezhouezhou`。
- 截图：`docs/test-evidence/r42-lock-append-repro.png`。

### 2.2 根因

r40/r41 为了“默认密码已填好”，在 `MainBlock.qml` 的 `passwordBox` 上用
`Component.onCompleted` 预填 `ezhou`。用户看到的是圆点，但锁屏空闲淡出/鼠标点击后
“全选”状态会丢失，光标落在已有 `ezhou` 之后；用户按提示输入正确的 `ezhou` 时变成追加，
密码错误。默认值预填本身就是误导性设计。

### 2.3 修复（`0185-ezhou-live-lockscreen.hook.chroot`）

- **删除预填密码**：不再在 `Component.onCompleted` 写入 `ezhou`，密码框初始为空；
- 提示改为“Live 默认密码：ezhou（输入后按 Enter 或点击右侧箭头解锁）”，明确要输入；
- 保留 `onAccepted` 不检查 `lockScreenUiVisible`、空密码提示“请输入密码”、非空提交清空
  旧通知、提交后清空 `root.notification` 的逻辑；
- Live 单用户镜像仍隐藏“切换用户”；安装后的系统保持 stock QML；
- `verify.sh` 新增检查：预填 QML 中不得出现 `text = "ezhou"`，必须包含“输入后按 Enter”；
- `tests/test_ai_desktop.mjs` 断言 hook 中不再有 `text = "ezhou"` / `PasswordSync.password = "ezhou"`。
- **VM 实测**：把同一补丁手工应用到 r41 VM 后，重新锁定：
  - 密码框为空，右侧眼睛图标正常，提示“Live 默认密码：ezhou（输入后按 Enter 或点击右侧箭头解锁）”
    （`docs/test-evidence/r42-lock-empty-eye-icon.png`）；
  - 等待锁屏淡出后不点击密码框、直接输入 `ezhou` 并回车 → 解锁成功回到桌面
    （`r42-lock-unlocked-empty-field.png`）。此前同一操作会得到 `ezhouezhou` 而失败。

## 3. 密码显示按钮显示“?”

### 3.1 根因

- 锁屏使用 `PlasmaExtras.PasswordField`，其字体图标来自 Kirigami `PasswordField.qml`：
  `icon.name: root.showPassword ? "password-show-off" : "password-show-on"`。
- Fluent 图标主题没有 `password-show-on/off` 这两个名字，`KIconLoader` 回退到 hicolor
  也找不到，于是显示缺省“?”。
- 主题里其实已有睁眼/闭眼 SVG，只是名为
  `org.remmina.Remmina-password-reveal-symbolic.svg` /
  `org.remmina.Remmina-password-conceal-symbolic.svg`，且只在 24x24/actions 下。
- 实测点击该“?”确实能切换显示/隐藏密码（截图可见明文 `ezhou`），说明交互本身正常，
  纯粹是图标名缺失。

### 3.2 修复

- `0046-ezhou-fluent.hook.chroot` 在建立图标别名后：
  - 校验 reveal/conceal 两个源 SVG 存在，缺失即构建失败；
  - 把它们分别复制为 16x16、22x22、24x24 `actions/password-show-on.svg` 与
    `password-show-off.svg`；
  - 随后照常重建 Fluent 图标缓存。
- `verify.sh` 新增检查三档尺寸的 `password-show-on.svg` / `password-show-off.svg` 存在；
- `tests/test_ai_desktop.mjs` 新增测试，断言 hook 使用 Remmina 眼睛源文件并生成两个别名。

## 4. 构建与验证

- 测试：`tests/test_ai_desktop.mjs` 25 项（含 r42 新增四项）、
  `tests/test_desktop_config.mjs` 32 项，全部通过；`cargo check` 通过；完整 Node 测试
  **85 项 / 77 通过 / 8 跳过 / 0 失败**。
- r42 CI：run `52231232529`（tag `v1.0.0-trixie-plasma6-r42`，commit `e95a127`）成功，
  `verify.sh` 全部通过（含新增的眼睛图标、锁屏不预填、电源按钮检查）。
- 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r42-20261228.iso`，
  2,218,295,296 字节，SHA-256
  `4c4eaf8563f5303df45c473eb9e94de2f9c4635a6f4e0177f3ecf68f5aa8487e`（与
  `SHA256SUMS` 一致），已放到桌面。
- r42 ISO 冷启动实机（VirtualBox `r42test`，1280×800，4 GB）：
  - 桌面首次登录即带右下角电源按钮（`docs/test-evidence/r42-iso-desktop-power-button.png`）；
  - 锁屏默认空密码框、右侧眼睛图标、提示“Live 默认密码：ezhou（输入后按 Enter 或点击右侧箭头解锁）”
    （`r42-iso-lock-empty-eye.png`）；
  - 等待锁屏淡出后不点击密码框、直接输入 `ezhou` 并回车 → 解锁成功回到桌面
    （`r42-iso-lock-unlocked-after-fade.png`）；
  - 点击电源按钮弹出“睡眠 / 重启 / 关闭 / 注销 / 取消”对话框
    （`r42-iso-power-menu.png`）。
- 证据：`docs/test-evidence/r42-ai-bubbles-before.png`、
  `r42-ai-bubbles-after.png`、`r42-ai-copy-outside.png`、`r42-ai-copy-feedback.png`、
  `r42-lock-append-repro.png`、`r42-lock-empty-eye-icon.png`、
  `r42-lock-unlocked-empty-field.png`、`r42-taskbar-power-button.png`、
  `r42-taskbar-power-menu.png`。

## 5. 任务栏电源按钮（用户补充需求）

### 5.1 问题与根因

- 默认布局把 `org.kde.plasma.kickoff` 的 Favorites 限定为仅浏览器（`preferred://browser`），
  开始菜单里的“关机/重启/注销”入口不可见；桌面右键菜单的 `_lock_screen` / `_logout`
  又被 prelayout 禁用；任务栏此前没有独立的电源按钮，用户只能关虚拟机或终端执行命令。
- 基础镜像中有 `org.kde.plasma.lock_logout`（KDE 标准会话按钮）但布局未使用；其
  `SessionManagement` 提供 `requestLogoutPrompt()`，会弹出 KDE 标准关机确认框
  （睡眠 / 重启 / 关闭 / 注销 / 取消）。

### 5.2 修复

- 新增自建 Plasma 小程序 `org.ezhou.power`（GPL-2.0-or-later）：
  - `metadata.json`：`KPackageStructure=Plasma/Applet`、Id `org.ezhou.power`、
    中文名“电源”；
  - `contents/ui/main.qml`：`SessionManagement { id: session }`，
    `PlasmaCore.ToolTipArea` + `TapHandler`，点击调用 `session.requestLogoutPrompt()`，
    `Kirigami.Icon` 使用 `system-shutdown`。需要 `import QtQuick.Layouts` 才能使用
    `Layout.minimumWidth/Height`（首版漏掉导致 “Non-existent attached object”，已修）。
- `org.kde.plasma.desktop-layout.js` 在 `digitalclock` 之后追加
  `panel.addWidget("org.ezhou.power")`，显示在任务栏最右端；仅对新 profile 生效。
- `verify.sh`：抽取并校验电源小程序两个文件、sessions 导入、
  `requestLogoutPrompt()`、`system-shutdown` 以及布局中的 `panel.addWidget`；
  `tests/test_desktop_config.mjs` 增加布局组件顺序断言与电源按钮测试（含 `QtQuick.Layouts`）。

### 5.3 实测

- 在 r41 VM 中把该小程序装入 `~/.local` 对应的系统路径并
  `qdbus6 … evaluateScript 'panels()[0].addWidget("org.ezhou.power")'` 后，任务栏最右端出现
  电源图标（`docs/test-evidence/r42-taskbar-power-button.png`）；
- 点击图标弹出 KDE 标准会话对话框，包含“睡眠 / 重启 / 关闭 / 注销 / 取消”
  （`docs/test-evidence/r42-taskbar-power-menu.png`）；
- r42 ISO 首次登录即自带该按钮（布局脚本已包含），不需要手工添加，已冷启动确认。
