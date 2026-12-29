# r48 应用中心空列表修复与 deb 安装进度体验

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r47`（构建提交 `363a804`）

## 1. 用户反馈

r47 ISO 实测后用户反馈：

1. 打开应用中心后软件列表为空，没有任何软件，也没有分类；
2. 安装本地 `.deb` 时没有进度条/安装动画，无法知道安装进度；
3. 安装成功后屏幕黑一下，并弹出一个带“日志：...”的弹窗。

## 2. 根因

### 2.1 应用中心为空

- r47 的 `ezhou_store_catalog.py` 只扫描：
  - `/var/lib/swcatalog/xml/*.xml.gz`
  - `/var/cache/app-info/xmls/*.xml.gz`
  - `/var/lib/app-info/xmls/*.xml.gz`
  - `/usr/share/app-info/...`
- Debian 13 的 AppStream 1.0 使用 `appstreamcli refresh --source=os` 把
  Debian DEP-11 元数据生成到 **`/var/cache/swcatalog/xml`**（AppStream 的
  `as_metadata_location_get_prefix()` 对 CACHE 返回 `/var/cache`，再加
  `swcatalog/xml`）。r47 的路径列表没有 `/var/cache/swcatalog/xml`。
- 因此 `appstream_paths()` 为空，`load_apps()` 返回 0 个应用；分类列表由应用对象
  推导，所以"全部"之外没有任何分类。r47 的 `verify.sh` 只检查了
  `/var/lib/swcatalog/icons` 和 parser 文件存在，没有检查 cache XML，也没有实际
  解析应用数量，导致这个空列表问题在构建期没有暴露。

### 2.2 deb 安装无进度、成功后弹日志窗

- `ezhou-deb-install` 对 `pkcon install-local` 使用 `subprocess.run(..., capture_output=True)`，
  子进程的输出被完整捕获在内存中，安装期间没有任何 GUI 进度反馈（只有开始确认框）。
- 安装成功后调用 `_message(gui, "info", "安装 deb", f"安装完成…\n日志：{log_path}")`，
  这是一个阻塞式 kdialog；主体内容还包含日志路径，用户看到的就是"日志弹窗"。
  安装期间窗口切换（确认框关闭→长时间无窗口→最后 info 弹窗）表现为黑屏闪现。
- `zenity` 虽已安装但未用于安装流程；`pkcon -p` 输出可用于判断阶段/百分比，
  但 r47 没有读取流式输出。

## 3. 修改

### 3.1 应用中心读取真实 AppStream 缓存

- `overlay/includes.chroot/usr/local/libexec/ezhou_store_catalog.py`：
  - `XML_CACHE_PATTERNS` 新增 `/var/cache/swcatalog/xml/*.xml.gz` 与 `*.xml`，
    同时补充 `/var/lib/swcatalog/xml`、`/usr/share/swcatalog/xml` 的 `.xml`/`.xml.gz`；
  - 增加保底扫描：对 `/var/cache/swcatalog`、`/var/lib/swcatalog`、`/usr/share/swcatalog`
    递归查找 `*.xml.gz`/`*.xml`（跳过 icons 目录），并用 `seen` 去重；
  - Flatpak `appstream.xml.gz` 仍按 active 子目录查找；仍解析 zh_CN 名称/摘要、
    分类、pkgname、bundle、installed。
- `verify.sh` 新增：
  - 检查 `/var/cache/swcatalog/xml/*.xml(.gz)` 真实存在（`$TMP/fs.list`）；
  - 检查 parser 包含该路径；避免再次出现“parser 在但目录为空”。

### 3.2 deb 安装进度窗口

- 新增 `overlay/includes.chroot/usr/local/libexec/ezhou-deb-progress`（PyQt6）：
  - 独立进度窗口，读取 stdin 命令：`text <阶段>`、`percent <0-100>`、`done`；
  - 默认 `QProgressBar::setRange(0,0)`（Qt 忙碌动画）；只有安装器收到真实
    PackageKit 百分比时才切换为确定进度；
  - 窗口样式与系统 Fluent 浅色一致，中文标签。
- `ezhou-deb-install`：
  - 新增 `_Progress` 封装（启动/关闭 helper、发送 text/percent；关闭时等待进程退出）；
  - 新增 `_run_streaming()`：用 `Popen` 逐行读取 `pkcon` 输出并写日志，不再吞掉输出；
    从行内解析 `Percentage: N` 或 `N%`，仅把真实百分比传给进度窗（上限 95%，
    给桌面集成阶段留余量）；不能解析时保持动画进度条，不伪造百分比；
  - 流程阶段：确认后创建进度窗显示“正在检查依赖关系…”→ 依赖预检 →
    “正在安装软件包…”（流式）→ 验证 `dpkg-query` → 创建桌面图标 →
    90%“正在完成桌面集成…”→ 完成 100% 后关闭；
  - 所有失败/超时路径都会先关闭进度窗，再显示错误/警告对话框；
  - 成功不再调用 `_message(..., "info", ...)`，改为 `_notify()`：
    `kdialog --passivepopup`（6 秒自动消失）/ zenity notification，不阻塞、不带日志路径；
  - CLI 模式仍打印“安装完成: ...”；成功通知文本包含应用名和桌面图标创建数量。
- `0100-ezhou-brand.hook.chroot` 给 `ezhou-deb-progress` 设置 0755。

## 4. 测试与验证

- 本机全量 Node 测试（Windows，bundled Python）：**98 项，88 通过、10 跳过、0 失败**；
  本轮新增/更新：
  - `test_software_center.mjs` 断言 catalog 模块包含 `/var/cache/swcatalog/xml` 路径，
    deb installer 包含 `_Progress`/`_run_streaming`/`--passivepopup`/90% 阶段，
    且成功路径不再调用 info 日志弹窗；进度 helper 含 `QProgressBar`、`setRange(0,0)`、
    `percent` 命令解析。
- 语法检查：`python -m py_compile`（ezhou-ai/app-center/deb 安装/store catalog/sync）、
  `bash -n verify.sh`、Node `--check`。
- 手动探针（与 r47 相同 30 轮压缩）仍保持通过。
- 本机 Windows 无法运行 PyQt6/真实 pkcon；进度窗口与 PackageKit 真实百分比的实机表现
  按用户约定由用户下载 r48 ISO 后测试。

## 5. CI 构建

- 待提交并触发 `v1.0.0-trixie-plasma6-r48`；构建成功后再由用户自行测试，
  agent 只更新本修复文档，不自动启动 VM 验收。
- 构建结果、tag、ISO 大小与 SHA-256 完成后补记。

## 6. 风险与回滚

- 应用中心依赖 `/var/cache/swcatalog/xml` 中 XML 可解析；若发行版更新改用 YAML-only
  缓存，当前 XML parser 会跳过，需要补 YAML 解析或 `appstreamcli refresh --source=os`
  生成 XML（当前 Debian 13 配置确认会生成 XML 缓存）。
- 进度窗 helper 依赖 PyQt6（r47 已加入）；缺失时 `_Progress` 静默不显示但安装仍进行，
  错误仍会弹对话框。`pkcon -p` 若完全不输出百分比，减速条保持动画态，不显示假进度。
- 成功提示依赖 kdialog/zenity；两者都缺失时 GUI 安装仍成功但不显示通知。
- 回滚：仅回滚本 r48 提交即可恢复 r47 行为（会回到空列表/日志弹窗）；整体回退 tag
  `v1.0.0-trixie-plasma6-r47`（提交 `363a804`）后重新构建。
