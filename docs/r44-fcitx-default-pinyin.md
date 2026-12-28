# r44 修复中文输入法：登录后默认激活拼音

日期：2026-12-28　基线：`v1.0.0-trixie-plasma6-r43`（提交 `5e7d3c8`）

## 1. 用户反馈

r43 ISO 中“中文没有了 / 输入法打不出中文（fcitx5 无法输入）”。只修复这一个问题，
r43 的豆包式 AI 对话、开始菜单精简、显示桌面、锁屏电源均保持不变。

## 2. 复现与排查（r43 ISO 冷启动实机 VM `r43test`）

1. fcitx5 进程存在（`/usr/bin/fcitx5 -d`、`app-ezhou\x2dfcitx5@autostart.service` 运行），
   KDE 会话环境 `GTK_IM_MODULE=fcitx`、`QT_IM_MODULE=fcitx`、`XMODIFIERS=@im=fcitx`、
   `LANG=zh_CN.UTF-8` 均正确。
2. `~/.config/fcitx5/profile` 为 `DefaultIM=pinyin`、含 `keyboard-us` 与 `pinyin`；
   `~/.config/fcitx5/config` 含 Windows 风格热键 `Control+space` / `Super+space`。
3. **但冷启动后 `fcitx5-remote -n` 返回 `keyboard-us`、`fcitx5-remote` 状态为 1（未激活）**，
   系统托盘指示器显示 `en`。此时在 AI 输入框直接打 `nihao` 只会得到英文字母。
4. 在 AI 输入框聚焦时按真实键盘事件的 `Ctrl+Space`，托盘 `en`→`拼`，状态变 2，
   输入 `nihao` 出现“1.你好 2.拟好 …”候选，空格上屏“你好”（截图
   `r44-before-after-ctrlspace.png`）；即拼音、候选、上屏都正常，
   只是**登录后输入法默认处于非激活（英文）状态**。
5. 对照 fcitx5 源码 `src/lib/fcitx/globalconfig.cpp`：
   `BehaviorConfig` 的 `Option<bool> activeByDefault{this, "ActiveByDefault", ...}` 默认
   `false`。因此仅设置 `profile` 的 `DefaultIM=pinyin` 并不会让 fcitx5 启动即激活拼音，
   需要 `[Behavior] ActiveByDefault=True`。

> 注：r32 文档中“默认输入法为拼音”仅指 profile 的第一输入法；实际启动仍是英文态，需要
> 先按 Ctrl+Space。本次把该体验补齐，让用户点开输入框即可直接打拼音。

## 3. 修复

- `overlay/includes.chroot/etc/skel/.config/fcitx5/config` 末尾追加：

  ```ini
  [Behavior]
  ActiveByDefault=True
  ```

  Live 用户与安装后的新用户都从 `/etc/skel` 复制该配置；`DefaultIM=pinyin` 保持。
  `Ctrl+Space` / `Super+Space` / `Shift` 热键保持不变，仍可切回英文。
- `verify.sh`：FCITX 配置校验新增 `grep -q '^ActiveByDefault=True$'`。
- `tests/test_desktop_config.mjs`：在 “Fcitx defaults ship a Pinyin profile…” 用例中断言
  `Behavior/ActiveByDefault = True`。

## 4. 验证

- 在 r43 实机 VM 的 `~/.config/fcitx5/config` 追加 `[Behavior] ActiveByDefault=True` 并
  重启 fcitx5 后：原来英文态的 AI 输入框（此前必须先按 Ctrl+Space）**无需任何热键**，
  点击输入框输入 `nihao` 直接出现“拼”托盘与“1.你好 …”候选（截图
  `docs/test-evidence/r44-ime-active.png`；修复前英文态见
  `docs/test-evidence/r44-before-english.png`，修复前托盘见 `r44-before-boot.png`）。
- 完整 Node 测试：**86 项，78 通过、8 跳过、0 失败**；`bash -n verify.sh` 通过。
- r44 提交 `f4148c5`（tag `v1.0.0-trixie-plasma6-r44`），CI run `52263096215` 成功。
- 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r44-20261228.iso`，
  2,218,295,296 字节，
  SHA-256 `2b986a115e28514a584df1b95d54e37145ce9a01654210fa3a3d1c3506151640`（与发布
  `SHA256SUMS` 一致）。
- **r44 ISO 全新 VM `r44test` 冷启动复测**：登录后桌面正常；点开 AI 输入框（不按任何
  切换键）时 `fcitx5-remote` 为状态 2、当前输入法 `pinyin`，输入 `nihao` 直接出现
  “1.你好 2.👋 …”候选与托盘“拼”（截图 `docs/test-evidence/r44-iso-ime-ai.png`）。
  说明：桌面本身没有文本输入焦点时托盘可能仍显示 `en`；一旦聚焦到输入框（如 AI 输入框），
  fcitx5 即按 `ActiveByDefault=True` 激活默认拼音，无需再按 Ctrl+Space。
