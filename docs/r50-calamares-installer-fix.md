# r50 安装到硬盘（Calamares）侧栏、关于/调试按钮与密码校验修复

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r49`（构建提交 `9b82a2c`）

> 后续：r50 实测后用户反馈密码仍被 libpwquality 字典检查拒绝、默认国家为美国，
> 已由 r51 修复，见 `docs/r51-installer-password-and-locale.md`。

## 1. 用户反馈

r49 ISO 实测“安装到硬盘”（Calamares）界面异常：

- 左侧导航栏大面积为黑色（仅当前步骤“用户”一行白色）；
- 侧栏底部多出“关于 / 调试”按钮；
- 输入密码后红字提示 `新密码无法通过字典检查 - error loading dictionary`，无法点“下一步”完成用户创建，安装流程无法继续。

用户要求修复安装器，保证能正常安装到硬盘。按约定 r50 构建成功后由用户自行测试，agent 只更新文档。

## 2. 根因

### 2.1 左侧栏黑色：品牌样式键大小写错误

- Calamares 3.3 的 `Branding::validateStyleEntries()` 只接受枚举名大小写：
  `SidebarBackground`、`SidebarBackgroundCurrent`、`SidebarText`、`SidebarTextCurrent`
  （见上游 `src/libcalamaresui/Branding.cpp`）。
- Ezhou 的 `overlay/includes.chroot/usr/local/share/ezhou/calamares/branding.desc`
  写的是小写 `sidebarBackground`、`sidebarText`、`sidebarTextSelect`，
  对 Calamares 全部无效（日志会出现 Unknown branding style entry），侧栏使用默认
  palette（黑色背景）；当前步骤被 QSS `#sidebarApp`/控件样式显示成白底，于是出现
  “大片黑 + 一行白”的截图效果。
- 同时默认侧栏是 Calamares stock `widget` 侧栏（branding.desc 未指定 `sidebar`）。

### 2.2 “关于/调试”按钮

- `overlay/includes.chroot/usr/local/bin/ezhou-installer` 启动 Calamares 时传了
  `--debug`（`pkexec /usr/bin/calamares --debug` 与 sudo 回退同样），
  上游 widget 侧栏在 debug 模式会显示 `debugButton`（“调试”）；
- “关于”按钮 `aboutButton` 在 stock widget 侧栏中硬编码始终存在（CalamaresWindow.cpp）；
- 这两者与桌面风格不符，用户不需要。

### 2.3 密码字典错误：缺少 `cracklib-runtime`

- Calamares 密码质量检查依赖 `libpwquality1`（calamares 包 Depends 已拉入），
  但 libpwquality 运行时需要 cracklib 字典；
- 镜像安装包时使用 `apt-get install --no-install-recommends`，`cracklib-runtime`
  属于推荐依赖未被安装，字典缺失后 libpwquality 对所有密码返回
  `error loading dictionary`，Calamares 显示“新密码无法通过字典检查”并禁用下一步，
  因此即使用户输入了两次密码也不能继续安装。

## 3. 修改

### 3.1 自定义干净 QML 侧栏（正确蓝色 + 无关于/调试）

- 新增 `overlay/includes.chroot/usr/local/share/ezhou/calamares/calamares-sidebar.qml`：
  - 蓝底 `#0F6CBD`，当前步骤白底蓝字，其他步骤浅蓝字；
  - 顶部品牌印章 `brand-icon.png`，下方显示 `ViewManager` 步骤列表；
  - **完全移除 stock sidebar 的 `metaArea/aboutArea/debugArea` 与 About/Debug 文本/动作**；
  - 使用上游 3.3.14 `calamares-sidebar.qml` 相同的 QML API（`io.calamares.ui 1.0`、
    `io.calamares.core 1.0`、`ViewManager`）；颜色使用硬编码值，不依赖 brand style 查找，
    避免再次退回黑色。
- `overlay/includes.chroot/usr/local/share/ezhou/calamares/branding.desc`：
  - 增加 `sidebar: qml` 使用自定义 QML 侧栏；
  - style 键修正为大小写正确的
    `SidebarBackground: "#0F6CBD"`、`SidebarBackgroundCurrent: "#FFFFFF"`、
    `SidebarText: "#E8F1FB"`、`SidebarTextCurrent: "#0F6CBD"`。
- `overlay/includes.chroot/usr/local/bin/ezhou-apply-installer-branding`：
  把 `calamares-sidebar.qml` 复制到 `/etc/calamares/branding/debian/` 并设 0644。

### 3.2 去掉 `--debug`

- `overlay/includes.chroot/usr/local/bin/ezhou-installer` 两处启动命令去掉 `--debug`
  （pkexec 与 sudo 回退都改为不带 `--debug` 的 `/usr/bin/calamares`）；
  保留启动器自身日志 `~/.cache/ezhou-installer.log`，不再通过 Calamares 调试模式
  暴露上游 Debug 按钮。

### 3.3 安装 cracklib 字典

- `overlay/hooks/normal/0001-ezhou-packages.hook.chroot` 在 calamares 附近新增
  `cracklib-runtime`，确保 `/etc/cracklib/cracklib.conf`、`/usr/share/dict/cracklib-small`
  与生成的 `/var/cache/cracklib/cracklib_dict.pwd` 随镜像安装，Calamares 密码质量检查
  可正常给出强度而不是 `error loading dictionary`。

### 3.4 构建校验

`verify.sh` 新增：
- 必需/解包文件：`etc/calamares/branding/debian/calamares-sidebar.qml`；
- 检查 branding.desc：`sidebar: qml`、四个正确大小写的 `Sidebar*` 颜色值，且不存在
  旧的小写键；
- 检查 QML 侧栏包含 `ViewManager` 与品牌色，且不包含
  `metaArea/aboutArea/debugArea/qsTr("About")/qsTr("Debug")/debug.about/debug.toggle`；
- 检查启动器不包含 `calamares --debug`；
- 检查 ISO 文件列表存在 cracklib 字典文件。

## 4. 测试与验证

- 本机全量 Node 测试（Windows，bundled Python）：**102 项，92 通过、10 跳过、0 失败**；
  新增 `test_desktop_config.mjs` 用例：
  - `branding.desc` 必须 `sidebar: qml`、四个正确的 `Sidebar*` 颜色键；
  - 不得出现旧的小写 `sidebarBackground/sidebarText/sidebarTextSelect`；
  - `calamares-sidebar.qml` 含 `ViewManager`、`brand-icon.png`、`#0F6CBD`/`#FFFFFF`，
    不含 About/Debug/metaArea/debug 动作；
  - `ezhou-apply-installer-branding` 复制 `calamares-sidebar.qml`；
  - `ezhou-installer` 不含 `calamares --debug`；
  - `0001` 包含 `cracklib-runtime`。
- 语法检查：`bash -n verify.sh`、`bash -n ezhou-installer`、
  `bash -n ezhou-apply-installer-branding`、Node `--check`。
- 与上游 Calamares v3.3.14 源码对照：`src/calamares/calamares-sidebar.qml` 的
  imports/`ViewManager`/`display`/`currentStepIndex` 与我们的 QML 一致；
  Debian trixie 包为 calamares 3.3.14-1（支持 QML 侧栏及 `sidebar:` 设置）。
- 本机 Windows 无 X/Qt，无法启动 Calamares 实机界面；密码校验与 QML 侧栏实际显示由用户
  下载 r50 ISO 后在虚拟机中测试。

## 5. CI 构建

- **提交 `6baed8c`（tag `v1.0.0-trixie-plasma6-r50`）**：
  GitHub Actions run `52502940072` **成功**（fast regression tests、AI desktop headless
  tests、`Build ISO`、`Verify ISO contents`、产物上传、Draft Release 创建全部成功）；
  只构建了一次。
  - `Verify ISO contents` 日志确认：
    `OK: installer sidebar uses the calibrated QML palette and has no About/Debug buttons`、
    `OK: installer launcher does not enable Calamares debug sidebar`、
    `OK: cracklib dictionary is installed so Calamares password checks work`；
  - 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r50-20261229.iso`，
    **2,224,832,512 字节**（Draft Release `.part01` 1,992,294,400 字节 +
    `.part02` 232,538,112 字节）；
  - SHA-256：`db83fae3dcd7f72ab44282a1f9041a51e47175b2a28152361ed75e52274ee1e8`
    （取自构建日志的 `ISO SHA-256` 行，与 Draft Release 的 `SHA256SUMS` 对应）。
- 构建成功后由用户自行测试；agent 未自动启动 VM 验收。Calamares 实际界面和密码校验
  由用户下载 r50 ISO 后在虚拟机验证。

## 6. 风险与回滚

- 自定义 QML 侧栏依赖 Calamares 的 `sidebar: qml` 支持（Debian 3.3.14 已确认源码/配置）；
  若某版本被编译为无 QML 侧栏，Calamares 会回退/告警，安装本身仍可继续，但侧栏可能回到
  stock 样式（本镜像已验证随包安装 libqt6quick6/quickwidgets6）。回滚时可删除
  `sidebar: qml` 并恢复 widget 侧栏。
- 去掉 `--debug` 后，Calamares 上游调试窗口不再出现；启动器的 `ezhou-installer.log`
  仍记录启动/失败信息。需要维护者调试时可手动运行 `calamares --debug`。
- `cracklib-runtime` 会增加约数 MB 字典/工具体积，但这是密码校验正常工作的必要条件；
  如卸载会恢复 `error loading dictionary`。
- 回滚：仅回退本 r50 提交可恢复 r49（会重现黑色侧栏、关于/调试按钮与密码字典错误）；
  整体回退 tag `v1.0.0-trixie-plasma6-r49`（提交 `9b82a2c`）后重新构建。
