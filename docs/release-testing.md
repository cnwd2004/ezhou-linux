# 发布前虚拟机验收

构建成功不等于发布就绪。v1.7.22 暴露过两类自动化测试没有覆盖的运行时问题：

- `/etc/skel` 中存在 Soda Wine Runner，但 Live 用户已有的 `$HOME` 没有该目录；
- 安装器启动失败时没有把 Calamares 日志反馈到桌面。

因此从下一个版本开始，tag 触发的 GitHub Actions 只创建 **Draft Release**。
ISO 校验通过后，仍需完成以下虚拟机验收，才能手动发布 Draft。

## 一、启动镜像

1. 下载 Draft Release 中的全部分卷和合并脚本。
2. 在 Windows 上运行 `JOIN-ISO-WINDOWS.cmd`。
3. 用新 ISO 启动一台干净的 VirtualBox 或 QEMU 虚拟机。
4. 至少测试一次重启，确认不是偶然状态。

`join-iso.ps1` 必须使用带 BOM 的 UTF-8；没有 BOM 时 Windows PowerShell 5.1
会误读中文并报“string is missing the terminator”。发布测试会检查该 BOM。

## 二、桌面与文件管理器（1.9.0 起为 Cinnamon）

1. 登录后必须进入 Cinnamon 桌面，顶部面板出现。
2. 开始菜单（左下角）必须可以点击并展开。
3. 桌面图标双击必须能运行（`.desktop` 已被标记为可信）。
4. 界面文字必须是中文（`cinnamon-l10n` 已装进镜像）。
5. 打开终端后检查：

```bash
echo "$XDG_CURRENT_DESKTOP"     # 期望 X-Cinnamon
pgrep -a cinnamon-session
pgrep -a nemo
gsettings get org.cinnamon.desktop.interface font-name
gsettings get org.cinnamon.desktop.background picture-uri
```

若界面是英文、或桌面没有图标，不得发布。

## 三、Windows EXE

官方 Soda 压缩包的顶层目录是 `soda-11.0-10-x86_64`，而 Bottles 在用户
主目录中固定查找 `runners/soda-11.0-10`。安装脚本必须在解压后把目录
改名；不能只看“镜像里有 Runner 文件”。

1. 双击一个真实的 Windows 安装程序，例如合法下载的软件安装包。
2. 不得出现“缺少 Wine Runner（soda-11.0-10）”。
3. 在终端确认用户主目录中存在运行器：

```bash
test -f "$HOME/.var/app/com.usebottles.bottles/data/bottles/runners/soda-11.0-10/bin/wine"
echo $?
```

输出必须是 `0`。再删除一次运行器并重新打开 EXE，确认系统会自动恢复。

用户选择的 EXE 会先复制到 Bottles 自己的
`~/.var/app/com.usebottles.bottles/data/ezhou-launches/` 后再交给 Flatpak。
不得依赖 `/home/user/Downloads` 直接穿透沙箱；缺少 Document Portal 时
Flatpak 会报 `Can't get document portal mount path`。

如果失败，Bottles 或 `ezhou-windows-open` 必须显示错误；不得静默退出。
EXE 失败的底层日志位于：

```bash
cat "$HOME/.cache/ezhou-windows-run.log"
cat "$HOME/.cache/ezhou-windows-init.log"
```

桌面只允许从 Windows 开始菜单创建用户程序快捷方式。不得扫描
`Program Files` 后把 `iexplore`、`wordpad`、`wrunplayer` 等 Wine 内置
程序显示给用户；升级时应清理旧版本生成的这些快捷方式。

## 四、安装到硬盘

1. 给虚拟机准备一块全新的空虚拟磁盘。
2. 点击“安装到硬盘”，完成分区、用户创建和引导器安装。
3. 安装结束后移除 ISO，重启进入已安装系统。
4. 检查顶部面板、开始菜单和网络。
5. 如果失败，收集日志：

```bash
cat "$HOME/.cache/ezhou-installer.log"
```

安装成功前不得发布 Draft Release。
若日志出现 `The branding component name should match the name of the
component directory`，检查 `branding.desc` 的 `componentName` 是否等于它实际
所在的目录名；当前目录是 `debian`。
若 Calamares 报告“寻找 unsquashfs 失败”，镜像缺少 `squashfs-tools`，安装器
无法把 `filesystem.squashfs` 解包到目标磁盘。

## 五、发布 Draft

所有验收通过后，在 GitHub Release 页面点击 **Publish release**。
如任一项失败，保留 Draft，修复后重新打 tag，不能把失败版本改成正式版。
