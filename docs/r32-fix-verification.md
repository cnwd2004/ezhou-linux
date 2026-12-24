# r31 本地 AI 桌面体验问题修复与验证记录

日期：2026-12-24　基线：`v1.0.0-trixie-plasma6-r31`（commit `693656c`）

本文记录 r31 用户反馈的四个问题的根因、代码改动与验证结果。所有截图均来自
VirtualBox 7.2.22 中运行的 r31 Live 系统（1280×800，2 GB 内存，Plasma X11，
fcitx5 5.1.x，系统自带 Noto Sans CJK），运行的是本次重新编译的
`ezhou-ai-desktop`（只替换了桌面程序本身，用于先验证程序修复；完整 ISO 需另行
构建）。

## 1. 输入法快捷键在 AI 输入框里失效

**根因**：r31 使用 eframe/egui 0.32.3 + winit 0.30.12。Plasma X11 下 winit 通过
XIM 接入 fcitx5，而 winit 在已聚焦窗口上切换 `set_ime_allowed(true)` 时会销毁并
重建 XIM 输入上下文，却不把 XIC 焦点转交给新的上下文（上游
rust-windowing/winit#4727；fcitx 侧对应 fcitx/fcitx5#1641 的吞键竞态）。r31 的
输入框在模型回复期间还会被 `add_enabled(!busy)` 禁用，于是每一轮回复都会再触发
一次 IME 允许状态切换——这正是“用了几句之后输入法快捷键没反应、只能看见预编辑
的一两个字符”的直接来源。egui 0.32.3 自身的 IME 处理也存在已知的预编辑/提交问题
（egui#7967、#7983）。

**修复**：

- `desktop/ezhou-ai/Cargo.toml` 升级到 eframe/egui **0.38.1**（重写后的 IME 流程：
  egui#7967 / #7983 / #8083 / #8885）。显式保留 r31 的 **glow/OpenGL** 渲染器并
  关闭 wgpu、system_fonts，避免 VirtualBox 软件渲染环境下换后端带来的性能与兼容
  回归。
- `desktop/ezhou-ai/vendor/winit/`：内置 winit 0.30.13 的本地补丁副本，把
  winit#4727 的修复适配到 0.30.13——`Ime::set_ime_allowed` 回报上下文是否被替换，
  `event_processor` 在一批 IME 请求处理完后为活跃窗口补 `XSetICFocus`。其余代码
  保持上游原样。Cargo 通过 `[patch.crates-io] winit = { path = "vendor/winit" }`
  使用该副本。
- 启动时自动把键盘焦点放到输入框（窗口一出现就带着已允许的 IME 上下文）；
  发送后（无论是点发送还是 Ctrl+Enter）把焦点还给输入框。
- 等待回复期间输入框保持可编辑（可继续起草下一条），不再切换 IME 允许状态。
- 进程在 Linux 上发现 `XMODIFIERS` 缺失时补上 `@im=fcitx`，从终端或非标准启动器
  直接启动也能打开 fcitx XIM 上下文。

## 2. AI 输入框只能输入两个字符

**根因**：与第 1 项同源——XIM 上下文被重建后失去 XIC 焦点，fcitx 只送出首个词的
预编辑/提交便不再投递按键；同时 r31 每轮回复都会把输入框禁用再启用，进一步触发上
述上下文重建。不是文字长度限制：egui 的 `TextEdit` 默认没有两字符上限。

**修复**：随第 1 项一起解决上下文问题；另外把输入配置收敛到唯一的
`composer_text_edit()`，显式给出宽松的 `char_limit(16_000)`，并加入三个无显示器
的回归用例（分多次输入长中文、`preedit → commit → preedit → commit → text`
的连续输入法序列、一次性粘贴长文本）。`--self-test` 和 `cargo test` 都会执行它们。

## 3. 本地 AI 桌面快捷方式缺失

**根因**：`0100-ezhou-brand.hook.chroot` 只把 `ezhou-browser`、`ezhou-app-center`
复制到 `/etc/skel/Desktop`，没有 `ezhou-ai`；首发 Plasma 布局的固定图标位置表
（`org.kde.plasma.desktop-layout.js` 的 `positions`）也没有 `ezhou-ai` 这一项。
Calamares 的 users 模块用 `/etc/skel` 建立用户家目录，因此安装后的桌面自然缺这一
个图标。

**修复**：

- `0100-ezhou-brand.hook.chroot` 的桌面启动器循环加入 `ezhou-ai`（0755，和浏览器、
  应用中心一致）。
- Plasma 首启布局把 `desktop:/ezhou-ai.desktop` 固定在“Chromium 浏览器”之后、
  “安装到硬盘”之前。
- `verify.sh` 必需文件清单、强校验和本地 AI 集成检查加入
  `/etc/skel/Desktop/ezhou-ai.desktop` 与布局位置。
- `tests/test_desktop_config.mjs` 新增/加强断言；README、`docs/desktop-shell.md`、
  `docs/local-ai.md` 同步。

## 4. 思考状态 UI 位置错误

**根因**：r31 把 `self.status` 放在 `发送` 按钮所在的同一竖列中，状态文本被窗口
下边缘裁切，也会把发送按钮挤离输入框的垂直中心。

**修复**：状态（连接/就绪/思考/完成/错误）现在占输入框**上方**独立的一整行，
左对齐；忙碌时在该行前显示转圈进度。发送按钮单独一列，不再承载任何状态文本。
输入框同时保持可编辑（见第 1 项），思考期间可以继续起草。

## 验证结果

### 自动化测试（本机，Windows 10/11 开发机）

| 检查 | 结果 |
| --- | --- |
| `cargo test --manifest-path desktop/ezhou-ai/Cargo.toml` | **1 passed**（长文本多段输入、连续 IME 预编辑/提交、长文本粘贴） |
| `ezhou-ai-desktop --self-test` | `logo=286x512 pixels=585728 cjk_font=ok`、`composer_input=ok ime_sequence=ok`，exit 0 |
| `node --test tests/test_desktop_config.mjs tests/test_software_center.mjs tests/test_local_ai.mjs tests/test_ai_desktop.mjs` | **47 tests / 40 passed / 7 skipped（Windows 上既有的 POSIX-only 用例）/ 0 failed** |
| `node --test tests/test_ai_desktop.mjs` | **4 passed**：egui/winit 版本与补丁、输入上限、思考状态在输入框上方、`XMODIFIERS` 兜底 |
| `cargo check --target x86_64-unknown-linux-gnu` | 通过（含本地补丁 winit 的 Linux 代码） |
| `cargo build --release --locked --target x86_64-unknown-linux-gnu` | 通过；产出 10,701,632 字节 ELF，用于下面的 VM 实测 |

> Windows 上运行 Node 测试需要 `PYTHON`、`EZHOU_BASH`、`EZHOU_PERL` 指向本机的
> Python/PortableGit；同时要把 `TMP/TEMP` 放到仓库工作树之外（或设置
> `GIT_CEILING_DIRECTORIES`），否则 build/push 的“非 git 目录”守卫用例会被误判。
> 这是 Windows 开发机环境适配，不影响 Linux CI。

### 真实 VM 实测（r31 Live ISO 内运行新桌面二进制）

启动命令（Live 用户下）：

```sh
EZHOU_AI_BIN=/tmp/fake-ai EZHOU_AI_INPUT_FILE=/tmp/ezhou-ai-input3.txt \
EZHOU_AI_CJK_FONT=/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc \
LIBGL_ALWAYS_SOFTWARE=1 /tmp/ezhou-ai-desktop
```

输入法测试使用系统原配的 fcitx5 与 `etc/skel/.config/fcitx5`（`Control+space`、
`Super+space` 为 TriggerKeys，`Shift_L/R` 为 AltTriggerKeys，`keyboard-us`/`pinyin`
为组内两个输入法）。未修改其配置，也没有运行 `fcitx5-remote` 去直接切输入法。

| 场景 | 结果 | 证据 |
| --- | --- | --- |
| Ctrl+Space 在 AI 窗口内切换 `英/拼` | 通过：托盘指示由 `en`→`拼`，再按回到 `en` | `docs/test-evidence/r32-ime-preedit.png`、`r32-ime-full-input.png` |
| Win+Space（Super+Space）切换 | 通过：`en`→`拼`，随后输入的 `ceshi` 提交为 `测试` | `docs/test-evidence/r32-ime-super-space.png`、`r32-ime-full-input.png` |
| Shift 切换 | 通过：`拼`→`en`，随后输入的 `shiftkey` 原样进入输入框 | `docs/test-evidence/r32-ime-shift.png` |
| 输入法预编辑/提交 | 通过：`nihao`+空格 → `你好`；`shijie`+空格 → `世界` | `r32-ime-preedit.png`、`r32-ime-full-input.png` |
| 提交第一段后继续输入 | 通过：`你好世界` 后切英文、输入 26 个字母+10 个数字、再用 Win+Space 切回拼音提交 `测试`；最终输入框为 `你好世界 abcdefghijklmnopqrstuvwxyz 0123456789 测试` | `r32-ime-full-input.png` |
| 思考状态位置 | 通过：转圈 + `本地模型正在思考…` 在输入框上方独立状态行，发送按钮下方不再有文字、不被裁切 | `r32-thinking-status-draft.png` |
| 思考期间可继续输入 | 通过：思考状态持续 30 s，期间输入 `draft while busy` 成功，完成后草稿仍在、发送按钮重新可用 | `r32-thinking-status-draft.png`、`r32-thinking-finished-draft.png` |
| 桌面入口 | 通过：把新 `ezhou-ai.desktop`（0755）放进 Live 用户 `~/Desktop` 后，桌面立即出现“鄂州品牌网 AI 助手”图标；旧布局下 Plasma 自动放到下一格 | `r32-desktop-shortcut.png` |

> 说明：桌面入口这一项在 Live 系统中只能验证“文件出现在 Desktop 后图标可见”；
> `/etc/skel/Desktop` 的复制与固定位置是构建期逻辑，由 Node 测试和 `verify.sh`
> 的断言覆盖，最终仍需重新构建 ISO 才能做安装后全流程验收。本环境没有执行完整
> `lb build`（仅交叉编译了桌面程序并在 r31 ISO 中替换运行）。
>
> 另：Win+Space 的验收截图见 `r32-ime-super-space.png`（托盘指示从 `en` 变为
> `拼`），随后输入的 `测试` 提交成功见 `r32-ime-full-input.png`。
