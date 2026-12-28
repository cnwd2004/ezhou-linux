# r46 开始菜单精简、浏览器预热、系统流畅性与时间同步

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r45`（提交 `07c1c99`）

## 1. 用户需求与确认结果

本轮按用户确认的方案执行四项：

1. 开始菜单只在菜单中显示浏览器和本地 AI，保留现有分类结构；移除主题注入的“关于”菜单项，
   **但按用户确认保留桌面右键“关于鄂州品牌网”**；
2. 对 Chromium 启动做专项优化，允许登录后按内存门控预热，目标是点击后秒开；
3. 全面降低系统后台与资源占用、改善桌面响应；
4. 修复系统时间与本地时间不一致。

## 2. 定位到的根因

### 2.1 开始菜单

- Kickoff `main.qml` 固定设置 `showAllApps: true`，会列出所有可见的 `.desktop` 应用；
  r45 的 `kicker-extra-favoritesrc` 只把浏览器放入收藏，`ezhou-sync-favorites` 还会把
  新安装的应用加回收藏。
- 主题通过 `0100-ezhou-brand.hook.chroot` 额外生成了 `/usr/share/applications/ezhou-about.desktop`，
  因此开始菜单里有“关于鄂州品牌网”应用入口；桌面右键动作是另一个入口。

### 2.2 浏览器启动

- 桌面入口每次执行 `/usr/local/bin/ezhou-open-url`（Python 规范化 URL）后
  `execv` 一个全新的 Chromium 进程；没有常驻实例或文件缓存预热。
- 冷启动耗时主要在 Chromium 进程/配置/扩展初始化与首次磁盘读取，仅减少 Python
  包装层不能保证 VM 中稳定秒开；因此需要登录预热。
- 原启动参数只关闭首启/默认浏览器检查/密码存储，仍允许组件更新、同步、域名可靠性、
  崩溃上报、后台网络等启动阶段工作。

### 2.3 系统流畅性

- 镜像中 `baloo6` 被 `task-kde-desktop` 安装，`/etc/xdg/autostart/baloo_file.desktop`
  默认启用，没有任何禁索引配置；
- `NetworkManager-wait-online.service` 在安装时被启用，网络慢时会拉长启动等待；
- KWin 软件渲染保护只关闭 `blurEnabled`/`backgroundcontrastEnabled`，淡入淡出、
  弹窗父窗口、最大化、缩放、魔法灯、半透明、滑动弹窗等默认特效仍开启；
- 现有 zram/内存调优只在 Live（`/run/live/overlay`）生效，装到硬盘后没有 swap
  的系统没有 zram；`vm.vfs_cache_pressure`、脏页回写阈值也未针对桌面交互调优。

### 2.4 时间同步

- r45 只设置 `/etc/localtime -> Asia/Shanghai` 和 `/etc/timezone`，以及 Live 内核参数
  `timezone=Asia/Shanghai`；`0001` 包列表和 hooks 中都没有 `systemd-timesyncd`/chrony，
  也没有启用 NTP 服务，没有明确 `/etc/adjtime` 的 RTC 模式。
- 因此系统时间只依赖开机时的 RTC，长时间运行或虚拟机挂起恢复后会漂移；
  RTC 被固件当作本地时间时还会出现整小时偏差。

## 3. 修改内容

### 3.1 开始菜单只保留浏览器与本地 AI

- 新增 `overlay/includes.chroot/usr/local/libexec/ezhou-app-menu-visibility`（Python）：
  - 扫描 `/usr/share/applications` 与 `/usr/local/share/applications` 的 `.desktop`；
  - 白名单 `ezhou-browser.desktop`、`ezhou-ai.desktop`；
  - 其余条目仅追加/替换 `NoDisplay=true`，不删除软件、不改 `Categories`、不卸载包；
  - `--check` 模式用于构建期与镜像校验。
- `0130-ezhou-favorite-apps.hook.chroot` 在记录基线后执行该脚本并 `--check`，失败则构建失败。
- `/etc/xdg/kicker-extra-favoritesrc` 改为 XDG 列表（分号分隔）：
  `Prepend=preferred://browser;applications:ezhou-ai.desktop`，
  使新 profile 的收藏只有浏览器和本地 AI。
- `org.kde.plasma.desktop-layout.js` 首次布局写入同样的两个收藏项。
- `0100-ezhou-brand.hook.chroot` 不再生成 `ezhou-about.desktop`，并删除旧文件；
  桌面右键“关于鄂州品牌网”动作及其 `/usr/local/bin/ezhou-about` 保留（按用户选择）。
- 行为边界：保留分类模型与 `.desktop` 的 `Categories`；原本已 `Hidden=true` 的重复入口保持隐藏；
  用户以后自行安装的新应用不在构建期文件里，仍会由现有的新装应用收藏逻辑加入 （这是原有行为，
  本次没有删除用户安装入口）。空分类会由 KDE 自动收起，但没有人为合并或重命名分类。

### 3.2 浏览器启动优化

- `ezhou-open-url` 的公共参数增加：`--disable-background-networking`、
  `--disable-component-update`、`--disable-default-apps`、`--disable-sync`、
  `--disable-domain-reliability`、`--disable-client-side-phishing-detection`、
  `--disable-breakpad`、`--metrics-recording-only`、`--no-pings`。保留 URL 规范化与
  `--no-first-run`/`--no-default-browser-check`/`--password-store=basic`。
- 新增 `ezhou-browser-preload` 与 `etc/xdg/autostart/ezhou-browser-preload.desktop`
  （`X-KDE-autostart-after=panel`）：
  - 只有 `/proc/meminfo` 总内存 ≥ 3,300,000 KiB（约 4 GB 虚拟机）才预热；
  - 已有 Chromium 进程时不重复启动；用 `nice -n 10`、`oom_score_adj=500`；
  - 以 `--no-startup-window` 启动后台 Chromium，加载 profile 但不打开窗口；
  - 用户点击时 `ezhou-open-url` 复用同一实例，只需创建窗口。
- 说明：低内存机器不预热，仍使用优化后的启动参数；在低内存冷启动下不承诺 1 秒。

### 3.3 系统流畅性

- `0001-ezhou-packages.hook.chroot` 新增 `systemd-timesyncd`（见 3.4）。
- 新增 `etc/xdg/baloofilerc`：`[Basic Settings] Indexing-Enabled=false`；
- 新增 `0190-ezhou-performance.hook.chroot`：
  - 给 `/etc/xdg/autostart/baloo_file.desktop` 加 `Hidden=true`；
  - `/etc/systemd/user/kde-baloo.service -> /dev/null`；
  - `/etc/systemd/system/NetworkManager-wait-online.service -> /dev/null`；
  - 启用 `ezhou-memory-tune.service`。
- 新增 `/usr/local/libexec/ezhou-memory-tune` 与
  `/etc/systemd/system/ezhou-memory-tune.service`（`ConditionPathExists=!/run/live/overlay`，
  只针对装到硬盘的系统）：无任何 swap 时创建 zram（50% RAM，上限 4 GiB，zstd，优先级 100），
  有 zram 时把 `vm.swappiness` 设为 100；Live 继续使用原有 `ezhou-live-memory`（zram 75%/8 GiB + 80% overlay）。
- 新增 `etc/sysctl.d/90-ezhou-performance.conf`：
  `vm.vfs_cache_pressure=50`、`vm.dirty_background_bytes=67108864`、`vm.dirty_bytes=268435456`。
- `ezhou-kwin-software-guard` 在检测到 llvmpipe/softpipe/swrast 时除模糊/背景对比外，
  再关闭 7 个动画/装饰特效（`kwin4_effect_fadingpopups/dialogparent/maximize/scale/magiclamp/translucency`
  与 `slidingpopups`）；合成与 Fluent 面板保持开启。
- 保留现有 `ezhou-ai-server` 的 `Nice=5`/`OOMScoreAdjust=500`、Discover notifier 静默、
  Live `ldconfig.service` 屏蔽与 zram 服务。

### 3.4 时间同步

- `0001` 安装 `systemd-timesyncd`。
- 新增 `0188-ezhou-time-sync.hook.chroot`：
  - 写 `/etc/systemd/timesyncd.conf.d/10-ezhou-ntp.conf`：
    `NTP=ntp.aliyun.com ntp.tencent.com ntp.ntsc.ac.cn`，
    `FallbackNTP=time.cloudflare.com pool.ntp.org`；
  - 创建 `/etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service` 启用服务；
  - 写 `/etc/adjtime`（第三行 `UTC`），强制 RTC 按 UTC 解释；
  - 现有 `/etc/localtime`/`/etc/timezone` 仍为 Asia/Shanghai。
- 这样本地时间 = UTC RTC + 东八区显示，并由 NTP 持续校准；离线时也从正确的时区/RTC 显示。

## 4. 测试

本机（Windows，仓库内置 PortableGit bash/perl、bundled Python）执行：

- 全量 Node 测试（`tests/test_desktop_config.mjs`、`test_software_center.mjs`、
  `test_local_ai.mjs`、`test_ai_desktop.mjs`、`test_ai_advanced.mjs`）：
  **93 项，85 通过、8 跳过、0 失败**（Windows 下 Python 集成用例按既有规则跳过；
  r46 新增菜单可见性/关于入口/性能/时间同步/浏览器预热测试均通过）。
- 语法检查：`python -m py_compile` 新增/修改 Python、`bash -n` 新 shell/hook/verify、
  `node --check` 测试文件与布局脚本。
- `verify.sh` 新增检查：白名单 visible 状态与 Categories、无 About 应用入口、favoritesrc 两项、
  浏览器预热脚本/autostart、Baloo/网络等待屏蔽、内存调优单元、timesyncd 包/配置/启用/RTC UTC。
- 新增 `test_desktop_config.mjs` 的白名单 fixture 测试：
  apply 前 `--check` 失败、apply 后系统条目 `NoDisplay=true` 且 Categories 保留、
  浏览器/AI 不变、已 Hidden 的重复入口不变、二次 apply 幂等、删除 AI 后 `--check` 失败。
- 未修改 Rust 桌面程序，不需要 cargo 回归。

## 5. CI 构建与实机验证

- 首次 run `52434339453`：测试和 ISO 构建成功，但 `verify.sh` 仍在检查旧的
  `writeConfig("favorites", "preferred://browser")` 单行写法，导致布局检查失败；
  已改为匹配新的浏览器 + 本地 AI 收藏字符串，更新标签后重建。
- **最终提交 `c0e16f9`（tag `v1.0.0-trixie-plasma6-r46`）**：
  GitHub Actions run `52437345549` **成功**；`Build ISO`、`Verify ISO contents`、
  产物上传和 Draft Release 创建全部成功。
  产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r46-20261229.iso`，
  **2,218,295,296 字节**，
  SHA-256 `c4471fb784f0a94ffb7fd997f0fa11649e69e5f5e603f5a12763989ac0d33bba`
  （与 Draft Release 的 `SHA256SUMS` 一致）。
- QEMU 图形诊断 run `52440590582` 成功启动 1280×800 桌面并上传 serial/截图：
  - 任务栏右侧出现通知铃铛图标；桌面截图见 `.tmp/r46-vm-test/shots/desktop.png`；
  - serial 日志：`systemd-timesyncd[442]: Contacted time server 119.28.230.190:123
    (ntp.tencent.com)`、`Initial clock synchronization to Tue 2026-12-29 11:27:31 CST`；
    任务栏时钟显示东八区当前时间；
  - `ezhou-memory-tune.service` 在 Live 会话被条件正确跳过，`ezhou-live-memory`
    正常创建 `/dev/zram0`（ram=2983756KiB overlay_cap=2387004KiB）；日志中无 Baloo 启动记录；
  - 后续 `vm_r46` 自动化（run `52443321077`）因 QEMU HMP 相对指针落在“显示桌面”按钮，
    Start 菜单/Chromium 点击截图检查失败（自动化坐标问题，不是产品报错）；
    用户实机反馈 r46 已解决开始菜单、浏览器/性能、时间同步问题，但应用市场内仍能看到
    Discover 的“关于”，该后续问题由 r47 处理。
- 全场景实机验证计划（r46 ISO，QEMU/VirtualBox 图形桌面）：
  1. 开始菜单只显示浏览器与本地 AI；抽查分类结构；无“关于鄂州品牌网”应用入口；桌面右键“关于鄂州品牌网”仍在；
  2. 浏览器登录后预热存在；测点击到窗口可交互耗时（冷启动/预热两组）；低内存场景不启动预热进程；
  3. `ps` 检查无 `baloo_file`；`systemctl --user is-enabled kde-baloo.service` 被 mask；
     `systemctl is-enabled NetworkManager-wait-online` 结果 masked；启动耗时、空闲 CPU、内存占用前后对比；
  4. `timedatectl` 时区 `Asia/Shanghai`、NTP active/synchronized、`LocalRTC=no`；与宿主时间对比；
  5. 桌面正常、面板/托盘/通知/开始按钮/安装器回归。

## 6. 风险与回滚

- 菜单白名单只影响包安装的 `.desktop`，用户新装应用仍可能出现在收藏（由原有新装应用逻辑决定）。
  如后续要求“永远只有两项”，需再调整 `ezhou-sync-favorites`，不在本轮范围。
- 移除开始菜单 About 入口但保留桌面右键 About；如要从桌面也移除，删除 patcher 中对应 Action。
- Chromium 预热会增加约 100–250 MB RSZ（仅 ≥4 GB RAM）；`--no-startup-window` 在某些版本/配置下
  可能不常驻，届时点击仍是冷启动；已通过 OOM 分值让内核优先回收。回滚：删除/隐藏
  `ezhou-browser-preload.desktop` 及脚本即可，`ezhou-open-url` 参数优化可单独保留。
- 关闭 Baloo 索引后 KRunner/Dolphin 的文件内容搜索不再有索引（文件名搜索仍可用）。回滚：删除
  `/etc/xdg/baloofilerc`、取消 autostart `Hidden=true` 与 `kde-baloo.service` mask 后重新登录。
- 屏蔽 `NetworkManager-wait-online` 只影响等待在线状态的服务启动顺序；依赖它的非关键服务会自行重试。
- RTC 设为 UTC 且时区东八区符合双系统常规；若固件把 RTC 存本地时间，显示会加 8 小时，需要
  `timedatectl set-local-rtc 1`（会牺牲 UTC 双系统一致性）。回滚：恢复 `/etc/adjtime` 与 NTP drop-in。
- 回滚整体：回退到 r45 tag `v1.0.0-trixie-plasma6-r45`/提交 `07c1c99` 后重新构建。
