# r33 修复记录：WPS 安装卡死、本地 AI 卡顿、锁屏无法解锁

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r32`（commit `524c4d2`）

用户在 VirtualBox 中运行 r32 Live ISO（默认 2 GB 内存、4 vCPU）时遇到三个问题：
安装 WPS Office 一直卡住、本地 AI 回复特别慢、被 KDE 锁屏后无法解锁。本文记录在
真实 r32 Live 虚拟机中复现到的根因、代码改动和验证结果。

## 1. 安装 WPS 一直卡住不动

**实测现象**：r32 Live 会话里 `df -h /` 显示根文件系统是只有 **2.0 GiB** 的
overlay，`mount` 显示它的 upperdir 是 `/run/live/overlay`，即 **tmpfs（占内存）**；
`free -m` 显示内存 3.9 GiB、**交换 0**。`swapu` 里没有任何 swap，kernel 也没有启用
zram。Flatpak 从 Flathub 下载 WPS Office 时，需要拉取
`org.freedesktop.Platform/x86_64/25.08`（下载 260 MB / 安装约 671 MB）以及 GL、
Locale、codecs 等运行时，加上 WPS 本体（约 643 MB 下载 / 681 MB 安装），最终要往
内存盘写入 **约 1.4 GiB** 的文件。2 GiB 上限很快写满（实测安装到一半 overlay 已用
619 MB、内存占用升到 2.3 GiB），之后要么因 tmpfs 满导致复制失败、要么把内存耗尽
触发 OOM，桌面看起来就是“一直卡着不动”。

同时我实测在 4 GiB 的 VM 里从国内访问 `dl.flathub.org` 速度只有 **约 4 KB/s**，
Flatpak 会反复 `Timeout was reached`，这是第二个“看起来卡住”的原因（纯网络慢）。

**修复**：

- 新增 `ezhou-live-memory.service` + `/usr/local/libexec/ezhou-live-memory`（由
  `0180-ezhou-live-memory.hook.chroot` 安装并启用）。它只在 **Live 模式**
  （`/run/live/overlay` 存在）下运行：
  - 用 `zram` 建一个 **75% RAM、上限 8 GiB 的压缩 swap**（zstd），实机 4 GiB VM 得到
    3 GiB swap（实测 `swapon` 成功）；
  - 把 `/run/live/overlay` 的 tmpfs 上限从 live-boot 默认的 50% RAM 提高到 **80%**
    （4 GiB VM 从 2.0 GiB 提到 **3.2 GiB**），且若用户用内核参数指定了更大的
    `size=` 则保持更大的那个；
  - 已安装到硬盘的系统没有 `/run/live/overlay`，service 的
    `ConditionPathExists` 和脚本里的判断都会直接跳过，不做任何改动。
- 应用中心入口 `ezhou-app-center.desktop` 改为先经过
  `/usr/local/bin/ezhou-app-center`：在 Live 模式且内存小于约 3.6 GiB 时，用 KDialog
  明确提示“大型应用需要约 1.4 GB 内存盘空间，建议先安装到硬盘”，用户可选“仍要打开”
  或“安装到硬盘”；内存足够的 Live 会话或硬盘系统直接启动 Discover，行为不变。
- 另：实测 `flatpak remote-info flathub org.freedesktop.Platform/x86_64/25.08` 的
  下载与安装路径正常，只是直连 flathub 很慢，属于网络环境问题，非本镜像缺陷。

## 2. 本地 AI 大模型特别卡

**根因**：

1. `ezhou-ai` 调 llama-server 时一直用 `"stream": false` 的普通响应，`ezhou-ai-desktop`
   要等整段回复完全生成完才显示任何文字；CPU-only 的小模型生成一段几百字的回答需要
   几十秒，界面看起来就是“卡死”。
2. llama-server 启动参数没有指定线程数，在虚拟机上不能保证用满可用的 CPU 核心。
3. 模型目录没有针对低内存 CPU 虚拟机给出选型提示，4 GiB 的 VM 里默认推荐 1.5B
   （约 1.12 GB 权重加 KV cache），还提供 3B 选项，容易把内存占满、变慢。

**修复**：

- `ezhou-ai gui-bridge` 改用 `_chat_request_stream`：向服务器请求
  `"stream": true` 并解析 SSE `data:` 分块，把每个 `delta.content` 立即通过
  `{"type":"assistant_partial","delta":"..."}` 发给桌面界面。对不支持 SSE、直接返回
  普通 JSON 的兼容服务器（包含测试桩）自动回退到非流式解析。Agent 循环不变。
- `ezhou-ai-desktop` 收到增量后把文字**追加到同一条“正在生成…”消息**上，最终
  `assistant` 事件到来时把这条消息替换成完整回复，不会重复显示。
- llama-server 现在固定带 `--threads N --threads-batch N`（N 为逻辑 CPU 数，上限
  8，可用配置文件 `threads` 覆盖），保证在 CPU 虚拟机上用满核心。
- 模型目录标签按内存给出建议：0.5B 标为“4GB 内存/CPU 虚拟机首选”，1.5B 为
  “8GB 以上内存推荐”，3B 为“16GB 以上内存推荐”；「模型管理」窗口在检测到
  <6 GB 内存时显示一行橙黄色选型提示（Linux 读取 `/proc/meminfo`）。

## 3. 被锁屏后无法解锁

**根因**：r32 的 Live 用户 `user` 是 `live-config` 创建的、**密码处于锁定状态**
（`passwd -S user` -> `L 2026-12-26 0 99999 7 -1`），KDE 锁屏询问密码时用户根本
没有可输入的密码，也没有任何提示。触屏/鼠标进入锁屏界面后只能一直卡在密码框。

**修复**（仅 Live 会话；硬盘安装的用户仍使用 Calamares 里自己设置的密码）：

- `0060-ezhou-user.hook.chroot` 里改写的 live `user-setup` 在 `useradd` 之后立即用
  `chpasswd` 给 `user` 设置默认密码 **`ezhou`**。实机验证 `passwd -S user` 变为
  `P`，在锁屏里输入 `ezhou` 回车可解锁。
- 新增 `ezhou-live-lockscreen.service` + `/usr/local/libexec/ezhou-live-lockscreen`
  和 `0185-ezhou-live-lockscreen.hook.chroot`：构建时生成一份
  `/usr/share/ezhou/live/MainBlock-prefilled.qml`——在 Plasma 锁屏 `passwordBox`
  的 `Component.onCompleted` 里写入 `text = "ezhou"; PasswordSync.password = "ezhou"`。
  Live 启动时（SDDM 之前）该 service 把这份 QML 复制到内存 overlay 的锁屏目录，
  于是**锁屏一出现密码框里已经填好 5 个圆点**，直接按回车或点“→”即可解锁。
  **不改动系统原始 `/usr/share/plasma/.../MainBlock.qml`**。
- 安装到硬盘后：Calamares `shellprocess.conf` 会删掉
  `/etc/ezhou/live-lock-password`、`/usr/share/ezhou/live` 以及两个 live-only
  systemd unit，且 `ConditionPathExists=/run/live/overlay` 使它们不会运行，所以
  硬盘系统仍是空密码框。

> 说明：我先后试过在 `LockScreen.qml` / `LockScreenUi.qml` 里用
> `StackView.onStatusChanged` 触发一个读取文件的 helper，但该回调在真实
> kscreenlocker_greet 进程里没有触发到密码框；最终采用的、经实机验证可行的是
> 在 `MainBlock.qml` 的 `passwordBox` 的 `Component.onCompleted` 里直接赋值。

## 验证结果

### 自动化（开发机）

| 检查 | 结果 |
| --- | --- |
| `cargo test --locked --manifest-path desktop/ezhou-ai/Cargo.toml` | 1 passed |
| `cargo check --locked --target x86_64-unknown-linux-gnu` | 通过 |
| `cargo build --release --locked --target x86_64-unknown-linux-gnu` | 通过，10,705,728 字节 |
| `node --test tests/test_desktop_config.mjs tests/test_software_center.mjs tests/test_local_ai.mjs tests/test_ai_desktop.mjs` | **52 tests / 44 passed / 8 skipped / 0 failed**（新增 4 项：SSE 流式增量、非流式回退、CPU 线程与模型提示、锁屏预填/inner 内存服务） |

### 真实 r32 Live 虚拟机实测（VirtualBox，4 GiB / 4 vCPU）

| 场景 | 结果 |
| --- | --- |
| Live 根文件系统 | `overlay 2.0G`，`upperdir=/run/live/overlay`（tmpfs），无 swap |
| `ezhou-live-memory` 脚本实机运行 | `ram=4015460KiB overlay_cap=3276800KiB swap=/dev/zram0`；`free -m` 显示 Swap 3071 MiB；`df -h /` 从 2.0G 变为 3.2G；重复执行幂等 |
| WPS（Flatpak）真实安装 | 在 3.2G overlay + zram 下能持续下载并安装 runtime，不再因内存盘满而失败；但直连 `dl.flathub.org` 速度约 4 KB/s，超过网络超时后返回 `Timeout was reached`，这是网络原因。改从镜像下载的可行性另行评估 |
| `ezhou-ai` 流式桥接（VM 内 fake SSE 服务器） | 正确输出 `ready` → `turn_start` → 3 个 `assistant_partial.delta` → `assistant` → `turn_end(ok:true)` → `pong` |
| 新桌面二进制 + 流式显示（r33 构建产物，真实 r33 GUI 内跑 2.5 s/段的 SSE 假服务器） | 3.5 s 时截图（`r33-ai-streaming-mid.png`）已显示“鄂州品牌网 AI · 正在生成…”和第一、二段 `正在整理本周销售数据，`；状态行同时显示转圈 + “本地模型正在思考…”；约 14 s 后完成时截图（`r33-ai-streaming-done.png`）显示完整回复 `正在整理本周销售数据，并生成包含图表和分析结论的报告。已完成。`（只在最后一个气泡里出现一次），状态变成“本轮完成” |
| 低内存模型提示 | 模型管理窗口在 4 GiB VM 中显示橙色提示“本机内存约 4 GB：CPU 虚拟机建议选择 Qwen2.5 0.5B；1.5B/3B 会明显变慢，还可能占满内存。”以及三条按内存标注的模型说明（`r33-ai-model-hint.png`） |
| 设置 `user` 密码 `ezhou` 后锁屏 | `passwd -S user` = `P`；空密码框输入 `ezhou` 回车解锁成功 |
| 预填脚本 + service 运行后锁屏 | 锁屏密码框自动填好 5 个圆点（见 `docs/test-evidence/r33-lock-prefilled.png`），只按回车即解锁成功 |
| 安装到硬盘后是否受影响 | `ConditionPathExists=/run/live/overlay` + Calamares 删除 live 文件；`verify.sh` 断言系统原始 `MainBlock.qml` 不被修改 |

## 已知限制

- WPS 安装慢的直接原因之一是当前测试网络到 `dl.flathub.org` 速度只有约 4 KB/s，
  这不是镜像内代码能解决的；本修复解决的是“内存盘 2 GB 写满 + 无 swap 导致卡死”。
- 锁屏预填只对 Live ISO 生效；GPU 虚拟机/安装了增强工具的 8 GB 以上环境同样使用
  zram + 80% overlay 上限，表现只会更好。
- 本轮未能重新跑完整的 `lb build` 做安装后验收，需要 GitHub Actions 构建出 r33 ISO
  后再验证。
