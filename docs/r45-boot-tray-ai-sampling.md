# r45 开机等待、任务管理器、通知图标与本地模型复读修复

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r44`（提交 `f4148c5`）

## 1. 用户反馈与现象

r44 ISO 在虚拟机测试中发现四个问题：

1. 开机要等待几秒；
2. 任务栏右键找不到“任务管理器”；
3. 托盘里看不到通知（铃铛）图标；
4. 本地大模型对话会反复输出同一句话。

本轮只修复这四个问题，保留 r44 默认激活拼音、r43 的豆包式 AI 对话与任务栏布局。

## 2. 根因

### 2.1 开机等待几秒

- `overlay/hooks/normal/0200-ezhou-splash.hook.binary` 生成 ISO 启动配置时，
  GRUB 用 `set timeout=1`，isolinux 用 `timeout 10`（=1 秒），
  对 Live 启动也会多等 1 秒；
- `overlay/hooks/normal/0100-ezhou-brand.hook.chroot` 原本打算把
  `/etc/default/grub` 写成 `GRUB_TIMEOUT=3`、`GRUB_TIMEOUT_STYLE=menu`（后改 0/hidden），
  但 live-build 的 GRUB 包只在 binary 阶段、`filesystem.squashfs` 完成之后安装并随即 purge，
  所以 chroot 阶段的 `/etc/default/grub` 实际不存在，原 `if [ -f ... ]` 分支从未执行。
  首次 r45 CI（run `52419530275`）的 `verify.sh` 正因此报
  `FAIL: installed GRUB still waits on a visible menu`。

### 2.2 任务管理器不见了

- `ezhou-patch-plasma-desktop` 只把“任务管理器”放在
  `Plasmoid.contextualActions`（图标任务管理器小程序自己的右键菜单）；
- 桌面布局清空了所有固定启动项，登录后没有打开窗口时
  `org.kde.plasma.icontasks` 会收缩到最小宽度（`shouldShrinkToZero`），
  任务栏上几乎没有可右键命中的小程序区域；
- 同一补丁把面板 `containment.contextualActions` 替换成两个
  `visible: false` 的占位 Action，于是右键任务栏空白处没有任何可见动作，
  用户看到的就是“任务管理器不见了”。

### 2.3 通知图标不见了

- 系统托盘的 `shownItems` 只固定了 Fcitx，未固定 Plasma 的 Notifications 小程序；
- `org.kde.plasma.notifications` 在没有未读通知时上报 `PassiveStatus`
  （`effectiveStatus` 计算见 plasma-workspace `systemtraymodel.cpp`），
  Plasma 会把它折叠到托盘溢出弹窗里而不显示在主任务栏，所以默认会话看不到铃铛。

### 2.4 本地大模型反复说同一句话

- 镜像固定使用 llama.cpp `b13368`。该版本 `common_params_sampling` 默认
  `penalty_repeat = 1.00f`（即关闭重复惩罚）、`dry_multiplier = 0.0f`（DRY 关闭）；
- `ezhou-ai` 的流式和非流式请求此前只设置 `temperature: 0.2` 与 `max_tokens`，
  没有发送 `repeat_penalty`、`repeat_last_n`、`presence_penalty`、`frequency_penalty`
  或 DRY 参数；
- 接近贪心的低温度叠加关闭的重复惩罚，让小参数模型在中文长回答中很容易陷入
  同一句/同一短语的复读循环。

## 3. 修改

### 3.1 启动菜单不再等待

- `0100-ezhou-brand.hook.chroot`：
  - 若 `/etc/default/grub` 不存在（当前 live rootfs 的实际情况）则先创建最小文件，
    再统一写入 `GRUB_TIMEOUT=0`、`GRUB_TIMEOUT_STYLE=hidden`、品牌 `GRUB_DISTRIBUTOR`、
    `GRUB_GFXMODE` 和 `GRUB_BACKGROUND`；
  - 该文件会随 squashfs 进入 Calamares 目标系统，供安装后的 GRUB 配置继承。
- `0200-ezhou-splash.hook.binary`：
  - ISO 的 GRUB 配置统一改为 `set timeout=0`、`set timeout_style=hidden`；
  - BIOS 的 isolinux 配置改为 `timeout 1`（最小非零值 0.1 秒，保留
    `ontimeout` 自动引导默认 Live 项；`timeout 0` 在 isolinux 里表示永久等待，不能用）。
- 影响：r45 ISO 的 GRUB/isolinux 自动跳过菜单等待；目标系统若由 Calamares 复制
  该文件，新安装系统也使用 0 秒隐藏菜单（安装路径仍待实机验证）。已有 r44 硬盘系统
  需要手动把 `/etc/default/grub` 改为上述值并执行 `sudo update-grub` 才能生效。

### 3.2 任务栏右键恢复“任务管理器”

- `ezhou-patch-plasma-desktop` 的 `ezhou-taskmanager-v1` 补丁块新增
  `ezhouContainmentTaskManagerAction`（文字“任务管理器”、图标
  `utilities-system-monitor`、点击运行 `/usr/bin/plasma-systemmonitor`）；
- `ezhouInstallTaskbarMenuAnchors()` 把面板 `containment.contextualActions`
  设为 `[ezhouContainmentTaskManagerAction, 两个隐藏占位 Action]`；
- 原 `Plasmoid.contextualActions` 中的动作保留。这样无论右键面板空白处还是
  右键图标任务管理器小程序，都能看到“任务管理器”；其余默认面板菜单项仍隐藏。
- 仍然禁止 `configure` / `alternatives` 内部动作，避免重新出现面板配置项。

### 3.3 托盘固定通知铃铛

- `org.kde.plasma.desktop-layout.js` 新增 `notificationsTrayId = "org.kde.plasma.notifications"`：
  - `ensureTrayItem(shown, ...)`，让通知小程序始终处于强制显示（Active）；
  - 从 `hiddenItems`、`disabledStatusNotifiers` 中移除该 id，避免被旧配置折叠或禁用；
  - Fcitx 的固定逻辑保持原样。
- 作用范围：新建用户/新 profile 的首次布局；已有 profile 若之前手动隐藏了通知，
  可在托盘设置里重新拖出或删除 `~/.config/plasma-org.kde.plasma.desktop-appletsrc`
  中对应托盘配置后重新登录。

### 3.4 本地模型采样参数去复读

- `ezhou-ai` 新增 `_sampling_payload()`，`_chat_request`（非流式）和
  `_chat_request_stream`（GUI 流式）都通过 `payload.update(_sampling_payload())` 使用同一组参数：

  ```python
  "temperature": 0.6,
  "top_p": 0.9,
  "top_k": 40,
  "min_p": 0.05,
  "repeat_penalty": 1.12,
  "repeat_last_n": 256,
  "presence_penalty": 0.2,
  "frequency_penalty": 0.2,
  "dry_multiplier": 0.8,
  "dry_base": 1.75,
  "dry_allowed_length": 2,
  "dry_penalty_last_n": 256,
  ```

- 说明：这些是 llama.cpp server 支持的采样字段；`dry_*` 是 llama.cpp 的
  DRY（重复序列惩罚），不改变模型权重。`max_tokens` 仍来自配置（默认 1536）。
- 影响范围：所有走 `ezhou-ai` 本地 chat completions 的对话（CLI ask、GUI
  gui-bridge、工具调用循环）。远端/自定义 OpenAI 兼容服务若拒绝未知扩展字段，
  本项会报 HTTP 错误；默认本地 `llama-server` 已确认支持这些字段。

## 4. 测试与验证

本机（Windows 主机，使用仓库内置 PortableGit 的 bash / perl、bundled Python）验证：

- Node 完整测试（`tests/test_desktop_config.mjs`、`test_software_center.mjs`、
  `test_local_ai.mjs`、`test_ai_desktop.mjs`、`test_ai_advanced.mjs`）：
  **87 项，79 通过、8 跳过、0 失败**（Windows 下 Python 集成用例按既有规则跳过）；
- 新增/更新的断言：
  - hook 会创建缺失的 `/etc/default/grub`，且包含 `GRUB_TIMEOUT=0` +
    `GRUB_TIMEOUT_STYLE=hidden`；
  - isolinux `timeout 1`、GRUB `set timeout=0` 且二进制 hook 二次运行保持；
  - 补丁生成 `ezhouContainmentTaskManagerAction` 并加入
    `containment.contextualActions`；
  - 托盘 `shownItems` 包含 `org.kde.plasma.notifications`，且不在 hidden/disabled；
  - `test_ai_desktop.mjs` 静态校验采样字段、`_sampling_payload()` 和两条请求路径；
  - `test_local_ai.mjs` 运行时断言（Linux/CI 执行）校验请求中的
    `repeat_penalty > 1`、`dry_multiplier > 0`、温度 >= 0.5。
- `python -m py_compile ezhou-ai`、`ezhou-fcitx-hotkeys`：通过；
- `bash -n verify.sh`、`0100`/`0200` hooks：通过；
- `perl -c ezhou-patch-plasma-desktop`：通过；
- `node --check` 布局脚本与新增/修改的测试文件：通过；
- 未修改 Rust 桌面程序，不需要重新 `cargo test`。

`verify.sh` 同步更新：检查 GRUB 默认值、ISO isolinux/GRUB 超时、任务管理器
面板动作、通知托盘固定 id。构建后由 CI/`verify.sh` 再做镜像级验证。

## 5. CI 构建与实机验证

- r45 首次提交 `18b6469`（标签 `v1.0.0-trixie-plasma6-r45`）触发
  GitHub Actions run `52419530275`：代码测试、Rust 测试、ISO 构建均成功，
  但 `Verify ISO contents` 失败于新增的 `/etc/default/grub` 检查（见 2.1）；
  已按 3.1 让 hook 在文件缺失时创建它；
- 第二次提交 `4494739`（run `52422730166`）仍然只在同一检查失败：`verify.sh`
  的 `unsquashfs` 白名单没有提取 `etc/default/grub`，所以 `$TMP/root` 里看不到它；
  已在白名单补上 `etc/default/grub`，再次更新标签重建；
- **最终提交 `07c1c99`（tag `v1.0.0-trixie-plasma6-r45`）**：
  GitHub Actions run `52425810784`
  （https://github.com/cnwd2004/ezhou-linux/actions/runs/52425810784）
  **成功**；其中 `Build ISO (live-build)`、`Verify ISO contents`、产物上传和
  Draft Release 创建全部成功。`verify.sh` 已包含新增的 GRUB/托盘/任务管理器检查。
  产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r45-20261229.iso`，
  **2,218,295,296 字节**，
  SHA-256 `7fdbfd4a43c4791dc8ba034fc119b3f7e8479dbfccba38b398830095415bcc3f`
  （与 Draft Release 的 `SHA256SUMS` 一致）。Draft Release 已将 ISO 拆为
  `.part01`（1,992,294,400 字节）和 `.part02`（226,000,896 字节），
  并附带 `SHA256SUMS`、`PARTS-SHA256SUMS`、`RELEASE.txt` 和合并脚本。
- 尚未完成的实机验证（需 r45 ISO 或新装系统）：
  1. 冷启动：GRUB/Plymouth 结束后应无菜单等待；已有 r44 硬盘系统需先按第 3.1 节修改
     `/etc/default/grub` 并执行 `update-grub`，r45 新装系统应继承镜像内的 0 秒隐藏配置；
  2. 桌面空白处与任务栏中间右键，应各能看到“任务管理器”且可打开
     `plasma-systemmonitor`；
  3. 托盘右侧应常驻铃铛（通知）图标，可点开通知中心/勿扰；
  4. 本地模型（至少 qwen2.5-1.5b）连续问 3 个中文问题，回答应完整且不重复同一句；
     若仍偶发复读，先确认请求日志包含 `repeat_penalty`/`dry_multiplier`，再调整
     `docs/local-ai.md` 中列出的采样值并复测。

## 6. 风险与回滚

- GRUB 设 0 秒隐藏菜单后开机不再有菜单选择窗口；需要时可在开机时按 Esc/Shift
  唤出 GRUB，或从 Live 系统修改 `/etc/default/grub` 改回
  `GRUB_TIMEOUT=3`/`GRUB_TIMEOUT_STYLE=menu` 后 `update-grub`。
  isolinux 0.1 秒极短，需通过修改 ISO 配置回滚。
- 通知铃铛常驻会多占一个托盘图标位置；若用户不喜欢可在托盘设置里隐藏，或回滚
  布局脚本中 `notificationsTrayId` 相关行。
- 任务管理器动作同时存在于面板和小程序菜单；若实机出现重复菜单项，可只保留
  面板级动作（删掉原 `Plasmoid.contextualActions` 内的动作）重新构建验证。
- 采样参数会让本地模型回答比 r44 更有多样性；若工具调用稳定性下降，可先把
  `temperature` 调回 0.3–0.4，同时保留 `repeat_penalty`/DRY 不变。
- 回滚代码：`git revert` 本次提交并向 r45 之前版本回退；回滚后需重新构建 ISO。
