# 可见品牌文案审计

## 截图中的弹窗为什么出现

点击输入法的“配置/输入法设置”时，Fcitx 的分发脚本
`/usr/bin/fcitx5-configtool` 会先检测当前桌面。检测到桌面会话后，它依次尝试：

1. 系统设置中的 `kcm_fcitx5` 模块；
2. 独立的 `fcitx5-config-qt` 图形配置程序；
3. 两者都不存在时，用 KDialog 说明缺少哪个包，并打开配置目录。

旧包清单只有 `fcitx5`、`fcitx5-chinese-addons` 和输入法前端，没有上面两种配置界面，所以命中了第 3 步。弹窗里的
`KDE`、`KCModule`、`kcm-fcitx5`、`kde-config-fcitx5` 是 Fcitx 上游脚本
写死的排障文字，不是鄂州 Linux 的界面文案。

修复分两层：

- `kde-config-fcitx5` 提供系统设置里的原生控制模块；`fcitx5-config-qt`
  提供不依赖 KCM 的备用图形界面。两者都装后，检测会直接打开设置页，
  不再走 KDialog 分支。
- `0110-ezhou-brand-surfaces.hook.chroot` 负责可见品牌标签：保留上游
  `.desktop` 的功能字段和执行命令，只改显示名、隐藏迁移/键盘查看器/
  Wayland 启动器等重复入口；给中文 Fcitx 配置目录和系统信息目录应用
  `zh_CN-brand.rules`，并安装 `ezhou-pinyin.desktop` 作为统一入口。
  翻译目录由纯 Perl 的 MO 重写器处理，不依赖额外的 gettext 包，也不会
  改动英文 msgid 或程序代码。

## 已覆盖的界面

| 位置 | 之前可见的上游文字 | 现在的处理 |
| --- | --- | --- |
| 拼音“配置”按钮 | KDialog 中的 `KDE`、`KCModule`、`kcm-fcitx5`、`fcitx5-configtool` | 安装 KCM + Qt 配置器，直接进入图形设置 |
| 开始菜单/应用入口 | Fcitx 5 配置、迁移向导、键盘布局查看器、Wayland 启动器 | 只留一个“鄂州拼音”入口；其余设置 `NoDisplay=true` |
| Fcitx 设置页 | “Fcitx 5”“Fcitx 5 配置”“KWin 下启用模糊”等 | 中文界面统一为“鄂州拼音 / 拼音输入法设置 / 启用界面模糊”等 |
| 设置 → 关于此系统 | “KDE Plasma 版本”“KDE 程序框架版本”“Qt 版本” | 改为“桌面环境版本”“界面框架版本”“图形工具包版本”，版本值仍如实显示 |
| 鼠标指针主题选择 | Breeze Cursors / Breeze 光标 | 显示名改为“Ezhou Pointer / 鄂州指针”，内部主题 ID 保持兼容 |
| 安装程序启动失败 | 直接拼接原始 Qt/KDE/Calamares 日志 | 弹窗只给品牌化提示和日志位置；原始日志仅供维护者查看 |
| Windows 程序兼容入口与失败提示 | 菜单写“用 Bottles 打开”，错误弹窗直接拼接 Wine/Flatpak/Bottles 日志 | 菜单改为“打开 Windows 程序”；弹窗给通用兼容环境提示，原始日志仍完整保留 |
| GRUB、Plymouth、SDDM、ksplash、会话名、开始按钮 | KDE 齿轮、`Plasma made by KDE`、Plasma 会话名 | 此前已由 `0070`/`0080`/`0058`/布局脚本替换为鄂州品牌；本轮回归保留 |
| 产品标识 | 系统启动项、更新器里的产品名 | `os-release`、`lsb-release`、GRUB distributor 已是 Ezhou Linux；本轮把输入法自启动项的 Name/Comment 也改为鄂州拼音 |

## 明确保留的上游名称

以下位置继续显示真实上游名称，**不应**为了“看起来原创”而抹掉：

- Dolphin、Konsole、Spectacle、Kate 等第三方应用自身的“关于”、作者、
  版权、许可证、帮助和 bug 报告页面；
- 软件中心/AppStream 中的软件包名称、描述、截图、厂商和许可证；
- `/usr/share/doc/*/copyright`、软件包数据库、命令行 `--version`、日志、
  systemd 单元和崩溃报告中的内部名称；
- KDE、Fcitx、Debian、Chromium、Bottles 等项目的开源许可证和归属声明。

这些是第三方软件的法定归属和用户判断软件来源所需的信息，不属于发行版
外壳的品牌文案。若把它们从“关于/许可证”里删掉，反而会造成误认。
如果产品目标是让第三方应用连“关于”对话框也完全改名，必须维护独立的
应用分支并随发行版提供对应源代码，不能只靠本次的桌面集成补丁。

## 新增可见文案时的检查清单

1. 先问这段文字属于发行版外壳、第三方应用，还是许可证/日志。
2. 外壳文案优先在 `.desktop`、QML、配置模板中改显示字段；不要改
   `Exec`、`TryExec`、D-Bus/KConfig 键名或文件名来“去英文”。
3. 编译进应用的翻译文字，用 `zh_CN-brand.rules` 只替换 `msgstr`；
   不修改英文 `msgid`，否则 gettext 查表会失效。
4. 技术日志保留原始名称；用户弹窗单独写品牌化的简短说明。
5. 更新 `verify.sh` 和 `tests/test_desktop_config.mjs`：既要验证新文案在，
   也要验证旧的可见翻译/入口不在。

本轮可用以下快速检查：

```sh
./tests/run.sh
# 完整镜像构建后：
./verify.sh
```
