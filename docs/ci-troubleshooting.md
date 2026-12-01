# CI 构建排障手册（卡在 Build ISO）

本项目在 GitHub Actions 上构建 Debian 发行版 ISO。`Build ISO` 是最耗时、
最容易"看起来卡住"的环节。这份文档说明**如何判断是真卡死还是只是慢**，
以及卡住后如何定位到具体阶段。

---

## 一、先判断：是真卡，还是只是慢？

live-build 全流程（debootstrap → chroot → 装包 → squashfs → ISO）
在普通 runner 上实测耗时 **20–29 分钟**。

用本仓库自带的诊断脚本（无需 `gh` CLI）：

```bash
python3 scripts/ci_status.py                # 列出最近 8 次 run 和各自状态
python3 scripts/ci_status.py --run <run_id> # 某个 run 的步骤级时间线 + 健康判定
python3 scripts/ci_status.py --watch <id>   # 轮询直到结束并自动出报告
```

脚本内置判定阈值：

| Build ISO 已用时 | 判定 | 处置 |
|---|---|---|
| < 12 分钟 | `[OK]` 正常区间 | 继续等，不要动它 |
| 12–45 分钟 | `[WAIT]` 偏慢 | 抓日志看当前阶段 |
| > 45 分钟 | `[SUSPECT]` 疑似卡死 | 抓日志、取消、重跑 |

> 历史上多次失败的 run，Build ISO 步骤本身都是 **success**（20–29 分钟），
> 真正失败的是后面的 `Verify ISO contents`。所以"UI 上一个大步骤在转"
> 往往不是故障点，要看它**之后**的步骤。

---

## 二、拿到现场日志

### 关键限制

GitHub 的 REST API **只在 step 结束后**才提供日志 blob。步骤还在跑时：

- `GET /actions/jobs/<job_id>/logs` → `404 BlobNotFound`
- `GET /actions/runs/<run_id>/logs` → `404`

所以**进行中无法用 API 抓日志**，这是 GitHub 的限制，不是脚本问题。
进行中要看日志，只能：

1. **打开网页**：<https://github.com/cnwd2004/ezhou-linux/actions/runs/<run_id>>
   页面会流式渲染当前步骤的输出（需要登录）。
2. **看 job summary**：每个 Build ISO 子步骤的输出末尾会写入
   `$GITHUB_STEP_SUMMARY`，页面右侧 Summary 面板可见。

### 日志结束后

```bash
python3 scripts/ci_status.py --run <run_id> --log
```

会拉取 job 日志并打印最后 80 行。也可以直接在网页上下载
`build-log` artifact。

---

## 三、CI 已内置的分段与诊断能力

workflow 把原本一个黑盒的 `Build ISO` 步骤拆成了四段，
**卡住时 UI 会直接显示停在哪一段**：

| 步骤 | 超时 | 作用 |
|---|---|---|
| `Build ISO (configure skeleton)` | 10 min | 生成 live-build 配置 |
| `Build ISO (fetch windows-compat components)` | 30 min | 下载 Bottles 运行时 + Wine Runner（~1.5 GiB） |
| `Build ISO (live-build)` | 120 min | debootstrap → chroot → squashfs → ISO |
| `Verify ISO contents` | 15 min | 校验 ISO 内的 squashfs |

配套的诊断能力：

- **心跳输出**：`build.sh` 在构建期间每 60 秒打印一行
  `::heartbeat:: +N s | disk_free=… | <日志最后一行>`，
  页面日志里能看到"还活着"以及停在哪一行。
- **阶段标记**：`stage()` 函数给每个阶段打上时间戳
  （`===== [09:12:33] +482s : lb build =====`）。
- **行缓冲**：`stdbuf -oL` 保证 live-build 输出实时刷出，
  否则 4 KiB 块缓冲会让日志看起来"冻住"几分钟。
- **失败诊断**：`Collect failure diagnostics` 步骤在失败时输出
  磁盘/inode/内存、chroot apt 索引、构建日志尾部 120 行。
- **日志始终上传**：`Upload build log` 用 `if: always()`，
  超时（timeout）导致的挂起也能拿到日志——超时不会有 failure 结论，
  只靠 `if: failure()` 会漏掉。

---

## 四、按阶段排查

### 卡在 `fetch windows-compat components`

网络下载 Bottles 运行时（~1 GiB）和 Wine Runner（174 MB）。

- 缓存命中时应看到 `Bottles runtime: reusing cached copy` /
  `Wine Runner: reusing cached copy`。
- 若显示 `downloading` 且长时间不动：flatpak 源或 GitHub Releases
  下载受阻。缓存目录 `.wcompat-cache` 按 `components.lock.json` 的
  哈希做 key，改 `overlay/` 不会让它失效——所以第二次构建起应该
  基本跳过下载。
- 缓存 key **刻意不含 `overlay/`**：品牌文件每次都改，若把 overlay
  放进 key，每次都要重下 1.5 GiB，构建时间会剧烈波动。
  `tests/test_windows_compat_cache.sh` 守护这条不变量。

### 卡在 `live-build`

最常见的原因是 **apt 索引被 CDN 返回的损坏元数据清空**，
导致 install 阶段所有包 `Unable to locate`。

`build.sh` 已有三层兜底：

1. 失败后打印 `APT STATE DUMP`（sources.list / lists 目录 / 包索引大小）。
2. 在 chroot 内 `apt-get update` 重建索引后断点续跑。
3. 仍失败则 `lb clean` + 删 `cache` 从头再来一次。

所以 live-build 步骤**失败**通常能自愈；**长时间无输出**才是真问题。
这时看心跳行的最后一条日志内容：

- 停在 `debootstrap` → 下游 Debian 镜像不可达。
- 停在 `chroot_install-packages` / `chroot_package-lists` → apt 索引问题。
- 停在 `chroot_install-packages` 且日志里是 `debconf` 交互提示 →
  dpkg conffile 冲突，hook 里需要 `--force-confdef --force-confold`。
- 停在 squashfs 压缩 → 磁盘空间。`Collect failure diagnostics` 里有
  `df -h`。

### 卡在 `Verify ISO contents`

ISO 已构建成功，是校验脚本的问题，不是构建的问题。
历史上出现过：`xorriso -find` 输出的路径带单引号、
大小写不同、或带 ISO9660 `;1` 后缀，导致找不到 squashfs 而退出码 5。

### 构建成功但桌面没有开始菜单

这类问题不是构建失败，不能只看 GitHub Actions 的绿色状态。
XFCE 面板配置必须嵌套在 `/panels/panel-1`，而不是 `/panel-1`；
启动菜单背景也不能直接复用 2048×1152 的桌面图。

完整约束、运行时诊断命令和发布前验收步骤见
[`desktop-panel-and-boot.md`](desktop-panel-and-boot.md)。

在源码和生成的 ISO 中都必须运行：

```bash
sh tests/test_panel_config.sh
sh tests/test_ensure_panel.sh
sh tests/test_boot_background.sh
```

Windows 兼容层和安装器还必须按
[`release-testing.md`](release-testing.md) 在虚拟机中完成运行态验收。
tag 构建现在只创建 Draft Release，虚拟机验收通过后才允许手动发布。

Windows Runner 的压缩包目录名是 `soda-11.0-10-x86_64`，但 Bottles 查找
`soda-11.0-10`。安装后目录名必须修正，且登录用户 `$HOME` 中要实际存在
`runners/soda-11.0-10/bin/wine`；仅存在于 `/etc/skel` 不算通过。

生成的 `join-iso.ps1` 必须带 UTF-8 BOM。Windows PowerShell 5.1 会把无 BOM
文件按 ANSI 读取，中文错误文本中的字节会被误判为引号并导致整段脚本解析失败。
`tests/test_release_packaging.sh` 会直接检查生成文件的前三个字节。

Windows 快捷方式只能从 Wine 的 Windows Start Menu 目录生成，不能把
`Program Files` 中自动生成的 `iexplore`、`wordpad`、`wrunplayer` 当作
用户软件。EXE 启动失败时查看 `~/.cache/ezhou-windows-run.log`，对话框
现在会显示其中的最后几行和真实退出码。

Flatpak 不应依赖 `/home/user/Downloads` 直接穿透沙箱。EXE 需要先复制到
Bottles 自己的 app data 目录再运行；同时镜像必须包含
`xdg-desktop-portal` 与 `xdg-desktop-portal-gtk`，否则会出现
`Can't get document portal mount path`。

Calamares 的 `branding.desc` 必须与安装目录同名：文件位于
`/etc/calamares/branding/debian` 时，内部必须是 `componentName: debian`。
不匹配会导致安装器启动即 FATAL。

Live 镜像还必须包含 `squashfs-tools`，否则 Calamares 的 unpackfs 阶段无法
找到 `unsquashfs`，安装到硬盘会在解包 `filesystem.squashfs` 时失败。

---

## 五、下一步动作

```bash
# 1. 看当前状态
python3 scripts/ci_status.py

# 2. 看某个 run 的步骤时间线
python3 scripts/ci_status.py --run <run_id>

# 3. 结束后拉日志
python3 scripts/ci_status.py --run <run_id> --log

# 4. 盯到结束
python3 scripts/ci_status.py --watch <run_id>

# 5. 确认是误报还是真卡
curl -s "https://api.github.com/repos/cnwd2004/ezhou-linux/actions/runs" | \
  python3 -c "import json,sys; [print(r['run_number'], r['status'], r['conclusion']) \
  for r in json.load(sys.stdin)['workflow_runs']]"
```

## 六、取消一个卡住的 run

```bash
curl -s -X POST \
  -H "Authorization: token $TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/cnwd2004/ezhou-linux/actions/runs/<run_id>/cancel
```

（`$TOKEN` 取自临时目录的 `ghcred.txt` 中的 `password=` 行。）
