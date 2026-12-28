# r43 豆包式 AI 对话界面、开始菜单精简、显示桌面与锁屏电源

日期：2026-12-28　基线：`v1.0.0-trixie-plasma6-r42`（提交 `fa95a5f`）

本轮根据用户反馈完成：

1. AI 对话改版为**豆包式**（无边框回复、回答区域思考动画、发送键紧跟输入框、Enter 发送）；
2. 开始菜单右键只保留**“设置开始图标的方向”**和**“显示替代部件…”**两项，可切换居中/最左；
3. 任务栏最右端改为**显示桌面**按钮（仅图标、无文字），**电源菜单移回锁屏右下角**。

---

## 1. AI 对话界面（`desktop/ezhou-ai/src/main.rs`）

### 1.1 问题定位

- 错误位置：`composer()` 用 `egui::Panel::bottom("ezhou-ai-composer")` 做输入区，默认带一条分隔线；
  在输入框上方画 `ui.spinner()` 和 `RichText::new(&self.status)`（“本地模型正在思考…”）。用户看到的
  “思考 + 横线”就在输入区，是错误位置。
- 流式回答 `AssistantPartial` 已经收到文字后仍显示 `ui.spinner() + "正在生成…"`，一直持续到回答结束。
- AI 回复此前使用带边框/填充的 `Frame`，不是豆包式纯文字回答。
- 发送按钮 `↑` 在输入框**下方**工具行（附件/模型标签同一行）的最右端；仅支持 `Ctrl+Enter` 发送。
- r42 的“复制在卡片下边框外 + 已复制提示”（见 `docs/r42-chat-lock-fixes.md`）在本次改版中保留。

### 1.2 修改

- **删除输入区上方的思考/状态行**；`Panel::bottom(...).show_separator_line(false)` 去掉横线。
  `status` 字段仍保留（状态提示逻辑不变），只是不再显示在输入区上方。
- **回答区域的思考动画**：`chat_panel()` 的消息列表末尾，当 `self.busy` 且最后一条是
  `User` / `Tool` / 空白 `AssistantPartial` 时调用 `thinking_indicator(ui, &logo, &p)`：
  头像 + 三个跳动的点（按时间相位变化透明度，每 120 ms 重绘）。一旦 `assistant_partial`
  带来第一个非空字符，该状态不再满足，动画自动消失，由回答文字接管。
- **豆包式 AI 回复**：`UiMessage::Assistant` 不再使用带边框/填充的 Frame，而是
  头像 + 直接在背景上的正文（`TextEdit` 保留可选中/编辑、自动换行、高度随内容）；
  `AssistantPartial` 同样改为无边框文本，且**文字出现后不再显示“正在生成…”**。
  用户提问仍是右侧浅色圆角气泡（`user_bubble`，宽度按文字测量，最大 520）。
- **复制**：位于回答下方、与文字左对齐的 18 px 行（框外），点击后文字变绿色“已复制”约 1.8 秒
  （沿用 r42 的临时状态实现）。
- **发送按钮与快捷键**：发送圆形按钮“↑”移到输入框同一行、紧跟输入框右侧
  （使用 `ui.horizontal`，输入框宽度 `available - 48`）；支持**纯 Enter 发送**（焦点在输入框时
  `consume_key(Modifiers::NONE, Key::Enter)`），多行输入保留 `Shift+Enter` 换行、`Ctrl+Enter` 也可发送。
  Enter 触发后清空输入并聚焦输入框。
  发送后若没有真实模型/模型未下载，界面会显示后端提示（这是真实行为，与 UI 无关）。
- **测试**：`tests/test_ai_desktop.mjs` 新增/更新 r43 用例：
  输入区无 `status_alpha()`/`&self.status`/`ui.spinner()`、有 `show_separator_line(false)`、
  发送按钮在 `composer_text_edit` 之后且同一行、`consume_key(...Key::Enter)`；
  AI 回复无 `.fill(p.panel)`/`stroke`、头像 + 文本、复制按钮在回答下方左对齐；
  `AssistantPartial` 无 spinner/“正在生成…”；`thinking_indicator` 函数及触发条件、三点绘制与
  120 ms 重绘。
- **本地实测（r42 ISO 的 VM 中运行新编译的 Linux 二进制）**：
  - 构造会话的截图显示：回答为头像 + 无边框文字，下方是“复制”，用户消息为右侧圆角气泡；
  - 用假后端（6 秒沉默后输出）验证：发送后回答区域出现三个跳点，首段文字到达后跳点消失、
    文字直接显示，输入区始终没有“思考”行或横线；
  - 输入 hello 按 Enter 成功发送（消息出现在右侧气泡，输入框清空）。
  - 发现并修正一个细节：文本测量宽度比实际排版略小，导致单行末尾提前换行；`content_width`
    增加 slack（`text_width + 16.0`）。

---

## 2. 开始菜单右键菜单与开始图标位置

### 2.1 验收目标

右键开始按钮只保留两项：**“设置开始图标的方向”**与**“显示替代部件…”**（用户口中的“替代挂件”）；
默认开始按钮在中间，可切换为最左；不出现“编辑应用程序”“配置启动器”“移除”等。

### 2.2 实现

- `ezhou-patch-plasma-desktop` 新增对 Kickoff `main.qml` 的补丁（标记 `ezhou-kickoff-menu-v1`）：
  - 把 stock 的 `Plasmoid.contextualActions`（原只有 “Edit Applications…”）整体替换为一个
    `PlasmaCore.Action { text: i18n("设置开始图标的方向"); icon.name: "transform-move";
    onTriggered: ezhouStartPositionDataSource.connectSource("/usr/local/bin/ezhou-start-position") }`；
  - 用 `Plasmoid.internalAction("configure"/"remove")` 把它们 `visible=false; enabled=false`，
    并在 `Component.onCompleted` 和 `onInternalActionsChanged` 里反复应用；
  - libplasma 的 “Show Alternatives…”（替代部件/替代挂件）内建动作保持可见：Kickoff 的 metadata
    声明 `X-Plasma-Provides = org.kde.plasma.launchermenu`，alternatives 对话框即由它决定。
- 新增 `/usr/local/bin/ezhou-start-position`（Python）：通过
  `qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript` 读取面板的两个
  `org.kde.plasma.panelspacer`：
  - 默认（居中）：两个 spacer 都 `expanding=true`，`length=-1`；
  - 切换（最左）：把第一个 spacer 设为 `expanding=false, length=0`，第二个保持 expanding，
    Start + 图标任务靠左，托盘和时钟仍在右侧；
  - 状态保存在 appletsrc 的 spacer 配置中，重启后保持；再次触发切回居中并打印结果。
- 实测：在 r42 VM 应用补丁并重启 plasmashell 后，右键开始按钮只显示：
  “设置开始图标的方向”“显示替代部件…”。点击“设置开始图标的方向”后，开始按钮与任务图标移动到
  采集器最左端；再次操作可回到居中（截图保存待整理）。

---

## 3. 任务栏显示桌面按钮（纯图标）

- 之前 r38 之后任务栏移除了 `org.kde.plasma.showdesktop`；r43 在布局末尾（时钟之后）加入
  Plasma 的 **`org.kde.plasma.minimizeall`**（与 showdesktop 共用实现），并把它的 `icon` 配置为
  `user-desktop-symbolic`（Fluent 主题中已存在），效果为 Win7 风格“显示桌面”：第一次点击最小化
  所有窗口、再次点击恢复。
- 用户要求**不显示任何文字**：`ezhou-patch-plasma-desktop` 同时补丁
  `org.kde.plasma.showdesktop/contents/ui/main.qml`（标记 `ezhou-showdesktop-icon-only-v1`）：
  - `toolTipSubText: ""`；
  - `toolTipMainText: ""`（面板 `CompactApplet.qml` 用它作为悬停提示主标题；只改 title 不够）；
  - `Plasmoid.title: ""`。
- 实测任务栏右端显示方形桌面图标，无文字（图标本身是缺省风格的方框→桌面图案）；悬停提示在
  修改 `toolTipMainText` 后不再显示“最小化所有窗口”。（备注：r42 VM 的现场改动中先只改了
  toolTipSubText 导致提示仍显示 Applet 名称，补上 toolTipMainText 后消失；最终 ISO 由补丁一次
  性写入两行。）
- 测试：`tests/test_desktop_config.mjs` 断言布局加入 minimizeall、图标配置、无 `org.ezhou.power`、
  showdesktop 不再在移除列表；patcher fixture 增加 showdesktop 夹具并断言 title/tooltip 被清空、
  二次运行幂等；`verify.sh` 检查三处 `""` 与图标配置。

---

## 4. 电源菜单移到锁屏（任务栏不再有电源按钮）

- 删除 r42 新增的自建 `org.ezhou.power` 小程序（文件与布局引用均移除），任务栏右端不再是关机图标。
- `0185-ezhou-live-lockscreen.hook.chroot` 在生成 Live 版 `LockScreenUi-live.qml` 时，在底部 footer 的
  `Battery {}` 之前插入 `PlasmaComponents3.ToolButton`（id `ezhouLockPowerButton`，图标
  `system-shutdown`，文本“电源”）：
  - 点击打开 `Menu`（id `ezhouLockPowerMenu`）；
  - `MenuItem "重启"` → `sessionManagement.requestReboot()`；
  - `MenuItem "关机"` → `sessionManagement.requestShutdown()`；
  - `SessionManagement` 是 LockScreenUi 里已有的对象（与“切换用户/睡眠”同一机制）。
- 只修改 Live 变体：安装后的系统保持 stock `LockScreenUi.qml`，没有这个电源按钮。
- `verify.sh` 检查 `LockScreenUi-live.qml` 含 `ezhou-live-power-menu`、两个 SessionManagement 调用、
  `ezhouLockPowerButton`；布局中不得再出现 `org.ezhou.power`。
- 在 r42 VM 中把该块手工应用到 Live 锁屏未及完成截图（VM 现场已被重启），最终以 r43 冷启动验证为准。

---

## 5. 测试与构建

- 完整 Node 测试（Windows 主机）：**86 项，78 通过、8 跳过、0 失败**；
  `cargo check` 通过；`bash -n verify.sh`、hook、`python -m py_compile ezhou-start-position` 通过；
  `perl -c ezhou-patch-plasma-desktop` 通过。
- r43 待提交、CI 构建与 ISO 校验后在此补充。
- CI：run `52254674157`（tag `v1.0.0-trixie-plasma6-r43`，commit `5e7d3c8`）进行中。
- 中间验证截图（r42 ISO 的 VM 中加载 r43 新二进制/QML 后截取）：
  `docs/test-evidence/r43-ai-borderless-replies.png`（无边框回答 + 下方复制）、
  `r43-composer-send-inline.png`（发送箭头紧跟输入框）、
  `r43-thinking-dots.png`（回答区域三点思考动画）、
  `r43-answer-after-thinking.png`（文字到达后动画消失）、
  `r43-start-menu-two-items.png`（右键只有两项）、
  `r43-start-position-left.png`（切换到最左）、
  `r43-taskbar-show-desktop.png`（任务栏右端显示桌面图标，无文字）。
- 最终 r43 ISO 冷启动实测后在此补充。
