# Winux 风格桌面壳迁移路线

日期：2026-12-27（方案 C：移植现有 Winux 风格外壳）

## 目标

不再继续扩展 Plasma Kickoff / Desktop containment 的 QML 补丁来模拟
Winux 菜单。保留 Debian 13、SDDM、KWin 和 KDE 应用后端，逐步把任务栏、
开始菜单、桌面图标、右键菜单和设置入口交给一个统一的 Winux 数据/壳体层。

## 已落地的基础层（r42）

- 新增 `/usr/local/bin/ezhou-winux-shell`：统一读取 XDG `.desktop`，
  按固定收藏 + 最近使用 + 其余应用生成单份目录；每个应用只出现一次。
- 开始菜单补丁不再同时展开 Pinned / Recent / All apps 三套列表。
- 桌面右键主菜单只保留“桌面图标”入口，对齐/排序位于该入口的选择器中。
- Dolphin 默认关闭 Terminal 面板，并清理旧测试版本遗留的错误状态文件。
- 以上修改都在 `0118-ezhou-desktop-usability` hook 中安装，不改变基础包清单。

## 下一阶段（真正替换 Plasma shell 时）

1. **会话入口**
   - 新增 `ezhou-winux-session`，由 Winux compositor/窗口管理进程启动。
   - 新增 `/usr/share/wayland-sessions/ezhou-winux.desktop`，与现有
     `plasmax11.desktop` 并存，先做可回退的候选会话，不立即删除 Plasma。

2. **任务栏与开始菜单**
   - 任务栏固定底部，左侧开始按钮，右侧托盘和两行时间。
   - 开始菜单只消费 `ezhou-winux-shell --list --json` 的单份目录；不再读取
     Kickoff 的 `favoritesModel`、`recentUsageModel` 和 `modelForRow(1)`。
   - 搜索、固定/取消固定、最近使用由 Winux shell 自己写入状态文件。

3. **桌面与右键**
   - 桌面图标层由 Winux shell 托管，右键菜单使用原生级联子菜单。
   - “自动对齐、按名称、按日期、按类型、按大小”统一调用
     `ezhou-desktop-icons`，不再依赖 Plasma contextualActions 的特殊补丁。

4. **兼容后端**
   - 文件管理器继续支持 Dolphin 作为可替换后端，但 Winux 壳负责启动参数、
     终端面板禁用和窗口托管。
   - 设置中心继续调用 KDE KCM，只替换壳层分类与搜索 UI。
   - 鄂州 AI、应用中心、输入法、品牌主题和 SDDM 登录保持不变。

## 回滚

- 第一阶段只涉及 overlay 脚本、测试和本文件；恢复这些文件即可。
- 真正切换会话时保留 `plasmax11.desktop` 作为登录界面可选项，直到 Winux
  会话通过所有 VM 验收。
