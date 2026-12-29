# r48 应用中心空列表修复与 deb 安装进度体验

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r47`（构建提交 `363a804`）

> r48 实机反馈后，r49 进一步处理了 deb 安装中的确认框/成功通知/进度文字与 WPS
> 桌面图标匹配问题，见 `docs/r49-deb-progress-and-icons.md`。

## 1. 用户反馈与红线上报

r47 ISO 实测后用户反馈：

1. 打开应用中心后软件列表为空，没有任何软件，也没有分类；
2. 安装本地 `.deb` 时没有进度条/安装动画，无法知道安装进度；
3. 安装成功后屏幕黑一下，并弹出一个带“日志：...”的弹窗。

用户同时明确：**构建成功后由用户自己测试，agent 只需在构建后更新修复文档**；
因此 agent 不启动桌面 VM 验收，只读 ISO/构建日志做静态诊断和构建校验。

## 2. 根因

### 2.1 应用中心为空（含第一次修复尝试的修正）

- r47 的 `ezhou_store_catalog.py` 原只扫描
  `/var/lib/swcatalog/xml/*.xml.gz`、`/var/cache/app-info/xmls` 等旧路径；
  r47 的 `verify.sh` 只检查 `/var/lib/swcatalog/icons` 和 parser 文件存在，
  没有检查实际解析出的应用数量，导致空列表在构建期没有暴露。
- r48 第一次修复（提交 `e5e2e4a`）误以为 AppStream 1.0 的目录 XML 位于
  `/var/cache/swcatalog/xml`。构建 run `52467631847` 的 ISO 构建成功，但新增的
  `verify.sh` 检查 `squashfs-root/var/cache/swcatalog/xml/*.xml(.gz)` 失败：
  ISO 里根本没有该目录（`verify.sh` 输出
  `FAIL: AppStream category catalog parser or cached XML catalog is missing`）。
- 使用 workflow 的 `inspect_appstream` 诊断（run `52471253247`，只读 ISO、不构建）
  列出 ISO 内实际 AppStream 数据：
  - Debian apt 侧只有 **`/var/cache/swcatalog/cache/C-os-catalog.xb`**
    （还有 `C-local-metainfo.xb`、`C-flatpak-flathub-x86_64.xb`）——AppStream 1.0
    的二进制缓存（`src/as-cache.c` 中 `AS_APPSTREAM_SYS_CACHE_DIR =
    "/var/cache/swcatalog/cache"`），**没有 XML**；
  - `/var/lib/swcatalog/yaml/*.yml.gz` 是指向 `/var/lib/apt/lists/...` 的符号链接
    （镜像清理 apt 列表后不可读）；
  - Flatpak 实际文件是
    `/var/lib/flatpak/appstream/flathub/x86_64/<内容哈希>/appstream.xml(.gz)`，
    `active` 只是指向该哈希目录的符号链接。
- r47 的 Flatpak 扫描用 `Path.rglob("appstream.xml.gz")` 且要求路径 parts 含
  `"active"`；`rglob` 不跟随 `active` 符号链接，真实文件在哈希目录中又没有
  `"active"` 这个 part，因此 Flatpak 目录被全部跳过。apt XML 不存在 + Flatpak 被过滤
  → 0 个应用；分类由应用推导，所以分类也为空。

### 2.2 deb 安装无进度、成功后弹日志窗

- `ezhou-deb-install` 对 `pkcon install-local` 使用 `subprocess.run(..., capture_output=True)`，
  子进程输出被完整捕获在内存中，安装期间没有任何 GUI 进度反馈（只有开始确认框）。
- 安装成功后调用 `_message(gui, "info", "安装 deb", f"安装完成…\n日志：{log_path}")`，
  这是一个阻塞式 kdialog；内容还包含日志路径，用户看到的就是“日志弹窗”。
  安装期间窗口切换（确认框关闭→长时间无窗口→最后 info 弹窗）表现为黑屏闪现。
- `zenity` 虽已安装但未用于安装流程；`pkcon -p` 输出可用于判断阶段/百分比，
  但 r47 没有读取流式输出。

## 3. 修改

### 3.1 应用中心：构建期快照 DEP-11 + 运行时正确读取 Flatpak 目录

**构建期**新增 `overlay/includes.chroot/usr/local/libexec/ezhou-build-store-catalog.py`：

- 在 chroot hook 阶段读取 `/var/lib/apt/lists/*Components-*.yml.gz`（Debian DEP-11
  YAML，只取 `Type: desktop-application`）与 `/var/lib/flatpak/appstream` 下的
  Flatpak XML；
- 解析 zh_CN 优先的名称/摘要/描述（把 HTML/XML 段落、列表转成纯文本，去掉标签）、
  Categories、Package、AppStream ID、Flatpak app_id、Icon；
- 生成紧凑离线 JSON：`/usr/local/share/ezhou/store-catalog.json`（包含 counts、
  apps 列表），按 id + 小写名称去重，描述截断到 2000 字符；
- 如果 apt 或 Flatpak 任一来源为空，脚本以非零退出，构建失败，避免再次发布空商店。
- 新增 `overlay/hooks/normal/0116-ezhou-store-catalog.hook.chroot`：
  - 若 `/var/lib/apt/lists/*Components-*.yml.gz` 不存在先 `apt-get update || true`；
  - 运行 builder 生成 JSON；
  - 校验 JSON：应用 ≥20、apt/flatpak 来源计数均非零、分类标签 ≥4，否则构建失败。
- `0001-ezhou-packages.hook.chroot` 新增 `python3-yaml`（builder 需要解析 YAML）。

**运行时** `overlay/includes.chroot/usr/local/libexec/ezhou_store_catalog.py`：

- 新增 `_load_bundled_catalog()` / `BUNDLED_CATALOG`：默认读取
  `/usr/local/share/ezhou/store-catalog.json`（可用 `EZHOU_STORE_CATALOG` 或
  `catalog_path` 覆盖）；
- `load_apps()` 先加载内置 JSON，再合并运行时 XML 来源（用于后续 Flatpak 元数据刷新），
  按 id 和小写名称去重；apt 应用按 `pkgname` 检查 `dpkg-query`，Flatpak 按 `app_id`
  检查 `flatpak list`；
- 新增 `flatpak_appstream_paths()`：显式解析每个 remote/arch 下的 `active` 符号链接，
  同时兼容哈希目录本身，按 `os.path.realpath` 去重，不再依赖 rglob 跟随符号链接或
  `"active" in parts` 的过滤；
- `_localized(..., text_content=True)` 用 `ET.tostring` 转纯文本，保留段落/列表换行，
  修复 r47 嵌套 `<description><p>…` 被解析为空的问题；
- `XML_CACHE_PATTERNS` 保留旧 XML 路径作为兼容来源，但不再依赖它们。

**`verify.sh`**：

- 检查 `.xb` 缓存文件 `squashfs-root/var/cache/swcatalog/cache/*.xb` 存在；
- 检查 `store-catalog.json` 和 builder 存在，用 Python 解析 JSON：
  应用 ≥20、`counts.apt` 与 `counts.flatpak` 均非零、分类标签 ≥4，否则失败；
  输出 `store catalog: N apps, counts=..., categories=...` 便于构建日志核对。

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

- 本机全量 Node 测试（Windows，bundled Python）：**99 项，89 通过、10 跳过、0 失败**；
  本轮新增/更新：
  - `test_software_center.mjs` 断言 catalog 模块包含 `flatpak_appstream_paths`、
    `store-catalog.json`、`_load_bundled_catalog`，builder/hook 存在，`python3-yaml`
    已安装，`verify.sh` 检查“bundled store catalog is populated”；
  - 新增运行时 fixture 测试：Flatpak `appstream.xml.gz` 放在哈希目录（无 `active`）
    时 `flatpak_appstream_paths()` 仍发现 1 个路径；嵌套 `<description>` 解析为
    `Hello world\n• Item`；临时 `store-catalog.json` 提供 apt 应用，`load_apps` 合并
    Flatpak XML 后得到 2 个应用并正确设置 installed；
  - deb installer 包含 `_Progress`/`_run_streaming`/`--passivepopup`/90% 阶段，
    且成功路径不再调用 info 日志弹窗；进度 helper 含 `QProgressBar`、`setRange(0,0)`、
    `percent` 命令解析。
- 语法检查：`python -m py_compile`（ezhou-ai/app-center/deb 安装/store catalog/
  store builder/sync）、`bash -n verify.sh`、`bash -n` 0116 hook、Node `--check`。
- 手动探针：
  - 与 r47 相同 30 轮压缩仍通过；
  - 本机用临时 DEP-11 YAML 样本 + 哈希目录中的 Flatpak `appstream.xml.gz` 运行
    builder（`PYTHONPATH=.tmp/pyyaml`）：输出 `3 apps (apt=2, flatpak=1)`，
    VLC 名称 `VLC 媒体播放器`、zh_CN 描述含换行与列表，微信名称 `微信`、分类
    `Network`，addon 被过滤。
- 本机 Windows 无法运行 PyQt6/真实 pkcon；进度窗口与 PackageKit 真实百分比的实机表现
  按用户约定由用户下载 r48 ISO 后测试。

## 5. CI 构建

- 第一次构建 run `52467631847`（提交 `e5e2e4a`，tag `v1.0.0-trixie-plasma6-r48`）：
  代码测试、Rust 测试、`Build ISO` 均成功，但 `Verify ISO contents` 失败于
  `AppStream category catalog parser or cached XML catalog is missing`
  （见 2.1）；已改为构建期 DEP-11/Flatpak 快照方案。
- 诊断 run `52471253247`（`inspect_appstream`，提交 `9b97f74`）成功列出 ISO 内
  AppStream/SWCATALOG/Flatpak 文件（`.xb` 缓存、Flatpak 哈希目录），确认根因。
- **修正后最终提交 `4598985`（tag `v1.0.0-trixie-plasma6-r48`）**：
  GitHub Actions run `52472913144` **成功**（fast regression tests、AI desktop
  headless tests、`Build ISO`、`Verify ISO contents`、产物上传、Draft Release 创建全部成功）：
  - `Verify ISO contents` 输出：
    `store catalog: 4785 apps, counts={'apt': 2085, 'flatpak': 6840}, categories=12`；
  - 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r48-20261229.iso`，
    **2,222,653,440 字节**（Draft Release `.part01` 1,992,294,400 字节 +
    `.part02` 230,359,040 字节）；
  - SHA-256：`a12b0e3b3c58a8addb80db61b6527fbe2f52950497192a0e25620b282eab2a79`
    （取自 Draft Release 的 `SHA256SUMS` 资产）。
- **构建成功后由用户自行测试；agent 只更新本修复文档，不自动启动 VM 验收。**
- 因此 r48 实机中的软件列表/分类、deb 进度动画与完成通知的实际表现以用户测试为准；
  本机已确认内置 JSON 有 4785 个应用、12 个分类标签，Flatpak/XML 解析与 deb 进度代码
  通过单元/静态检查。**未启动桌面 VM 截图验收。**

## 6. 风险与回滚

- 应用中心依赖内置 `store-catalog.json`（构建时从临时 DEP-11 YAML 与 Flathub XML
  生成）；如果将来镜像构建时 apt lists 被提前清理且 `apt-get update` 失败，builder
  会以非零退出让构建失败（不会静默发布空商店）。运行时旧 XML 路径仅作兼容补充。
- 内置 JSON 不会实时反映 Debian 新包；Flatpak 目录每周后台更新后，新上架应用会在运行时
  通过 XML 合并进入列表（同名/同 id 去重），Debian 新包需重建镜像才会更新目录。
- 进度窗 helper 依赖 PyQt6（r47 已加入）；缺失时 `_Progress` 静默不显示但安装仍进行，
  错误仍会弹对话框。`pkcon -p` 若完全不输出百分比，进度条保持动画态，不显示假进度。
- 成功提示依赖 kdialog/zenity；两者都缺失时 GUI 安装仍成功但不显示通知。
- 回滚：仅回滚本 r48 提交即可恢复 r47 行为（会回到空列表/日志弹窗）；整体回退 tag
  `v1.0.0-trixie-plasma6-r47`（提交 `363a804`）后重新构建。
