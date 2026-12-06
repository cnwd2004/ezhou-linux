# 鄂州 Linux：精简桌面菜单与离线 Bottles 集成设计

## 1. 目标

在保持当前 Windows 7 外观、鄂州品牌和 XFCE 面板体验的前提下，增加以下能力：

1. 将桌面右键菜单精简为少量高价值操作。
2. 镜像离线包含 Bottles、GNOME Runtime 和一个可用的 Wine Runner。
3. `.exe`、`.msi` 和 Windows 快捷方式默认通过内置 Wine 运行时直接打开（Bottles 作为高级选项保留）。
4. 标准 Windows 安装器完成后，在桌面生成独立程序启动图标。
5. 所有 Bottles、菜单和辅助脚本集中到一个可校验的部署载荷中。

无法承诺所有 Windows 程序均可运行。反作弊、内核驱动、特殊浏览器组件和依赖特定硬件的程序仍可能失败。

## 2. 组件边界

### 2.1 XFCE 自定义菜单

Debian 12 使用 `xfdesktop4 4.18.1-1`。其桌面右键菜单动作写在程序内部，无法通过单个 XML 文件完整重排。实现方式：

- 从 Debian 对应源码构建 `xfdesktop 4.18.1`。
- 只修改右键菜单构造逻辑，不修改桌面图标、壁纸、面板或窗口管理器代码。
- 保留 XFCE 的桌面图标、拖放、监视器和壁纸功能。
- 生成可重复应用的补丁，不直接提交来源不明的二进制文件。

最终菜单只保留：

| 菜单项 | 行为 |
| --- | --- |
| 刷新 | 重新读取桌面目录并重建全部图标（进程内刷新） |
| 图标对齐 | 呼叫 `xfdesktop --arrange`，重新排列桌面图标 |
| 新建文件夹 | 在当前桌面创建文件夹 |
| 打开终端 | 在桌面目录启动 `xfce4-terminal` |
| 运行 Windows 程序 | 打开文件选择器，用内置 Wine 运行时直接运行 `.exe`/`.msi`/`.lnk` |
| 桌面设置 | 打开 `xfdesktop-settings`（其“帮助”按钮改为打开鄂州品牌网） |
| 显示桌面 | 最小化全部普通窗口 |
| 关于鄂州品牌网 | 用 Chromium 打开 `https://www.ezppw.com` |

菜单不显示“创建 URL”“创建文档”“粘贴”“应用程序”等低价值入口；品牌网站不再单独放桌面图标，而是作为菜单最后一项。图标与 Windows 7 主题保持一致，开始按钮使用宽版亮面设计图（旗帜 + “开始”），由 gtk.css 以按钮背景的方式呈现。

### 2.2 离线 Bottles

Debian 12 没有 Bottles 包，使用固定版本的 Flatpak：

- Bottles `com.usebottles.bottles` 67.7。
- `org.gnome.Platform/x86_64/50` Runtime。
- Soda Wine Runner `soda-11.0-10`：
  - 文件：`soda-11.0-10-x86_64.tar.xz`
  - 大小：174,028,776 字节
  - 上游校验值：`26dd7c203b6722c9702c8b661f27e888`
- `flatpak` 系统包。

所有版本、URL 和 SHA-256 写入仓库清单，禁止安装时解析“latest”。Runner 的 SHA-256 在组件冻结点计算并写入清单，上游提供的 MD5 校验值也必须同时保留。

Bottles 的 Flatpak 沙箱看不到 Debian 主机的 `/usr/bin/wine`。因此不能用“打包 Flatpak + 系统 Wine”替代 Runner；镜像必须包含一个 Bottles 可管理的 Wine Runner。

### 2.3 Windows 文件处理

提供以下用户级接口：

- `/usr/local/bin/ezhou-windows-open`：统一处理 EXE/MSI；无参数时打开文件选择器。
- `/usr/local/share/applications/ezhou-windows-app.desktop`：声明 Windows MIME 类型。
- `/usr/local/share/icons/hicolor/.../ezhou-windows-app.png`：文件关联图标。

默认关联：

- `application/x-ms-dos-executable`
- `application/x-msi`
- `application/x-ms-shortcut`
- `application/x-wine-extension-msp`

首次运行创建名为 `Windows 应用` 的 64 位 Windows 10 Bottle。后续安装器优先复用这个 Bottle。

## 3. EXE 打开与快捷方式流程

1. 用户双击 EXE、MSI，或从右键菜单选择 Windows 程序。
2. `ezhou-windows-open` 检查文件存在、扩展名和 MIME 类型。
3. 若没有默认 Bottle，则通过 Bottles 后台/CLI 创建 `Windows 应用` Bottle。
4. 调用 Bottles 打开文件；安装器运行时停留在 Bottles 窗口。
5. 安装结束后：
   - Bottles 已注册的程序直接使用其生成的快捷方式；
   - 未自动注册时，扫描 Bottle 的 `drive_c/Program Files`、`Program Files (x86)` 和开始菜单目录；
   - 排除卸载器、更新器和崩溃报告程序；
   - 为识别到的主程序生成 `.desktop` 启动器；
   - 同名的旧快捷方式会被更新，不产生重复图标。
6. 桌面快捷方式包含程序图标、名称和 Bottle 标识，双击后直接启动该 Windows 程序。

标准 NSIS、Inno Setup 和 MSI 安装器为自动路径。其他安装器进入“选择主程序”对话框，不猜测可执行文件。

## 4. 单文件部署载荷

构建时生成：

```text
output/ezhou-windows-compat-1.7.0.tar.zst
```

载荷内部结构：

```text
manifest.json
bottles/com.usebottles.bottles-67.7.flatpak
bottles/org.gnome.Platform-50-x86_64.flatpak
runner/soda-11.0-10-x86_64.tar.xz
system/menu/...
system/bin/...
system/share/...
```

要求：

- 每个大文件都有 SHA-256。
- 载荷本身记录 Bottles、Runtime 和 Runner 版本。
- 构建钩子展开载荷后安装 Flatpak、Runner 和桌面集成文件。
- Flatpak 安装完成后删除 `.flatpak` 文件与临时 Runner 压缩包，只保留 OSTree 去重后的运行数据。
- 最终 ISO 中不保留该 `tar.zst`，避免同一批数据存储两次。

单文件载荷主要用于构建、归档和增量分发。它不会让最终 ISO 大幅缩小；体积控制依赖固定一个 Runner、只保留一个 Runtime，以及安装后删除中间压缩文件。

预计镜像增加 1.5–2 GB，最终体积需以构建产物为准。

## 5. 数据与状态位置

- 系统 Flatpak：`/var/lib/flatpak`
- 默认 Runner 模板：`/etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners/`
- 用户 Bottle：`~/.var/app/com.usebottles.bottles/data/bottles/bottles/`
- Windows 程序快捷方式：`~/Desktop/` 与 `~/.local/share/applications/`
- MIME 默认值：`/etc/xdg/mimeapps.list`
- 菜单补丁与辅助脚本：项目 `overlay/` 与 `branding/windows-compat/`

所有用户可写状态由第一次登录时的用户身份创建，不依赖 root 写入用户目录。

## 6. 失败处理

- 下载或校验失败：构建直接失败，不生成 ISO。
- Runner 缺失：Bottles 可以打开，但 Windows 程序入口显示“运行环境不完整”，不得静默失败。
- Bottle 创建失败：保留详细日志并打开 Bottles 故障说明，不创建空快捷方式。
- 安装器失败：保留 Bottle，允许用户重试或在 Bottles 中修复。
- 快捷方式扫描有歧义：要求用户选择，不自动把卸载器或辅助程序放上桌面。
- 离线状态：已打包 Runner 可用；需要额外依赖时提示需要联网，而不是无限等待。

## 7. 安全边界

- Windows 可执行文件被视为不可信内容。
- 首次手动运行 EXE 时显示一次性提示：程序可能访问 Bottle 内的文件，只运行可信来源。
- Bottles 的 Flatpak 权限保持最小化；不授予系统目录写权限。
- 不在系统范围内自动执行未知 EXE。
- 自动生成的快捷方式必须指向固定 Bottle 和程序路径，不拼接 shell 字符串。

## 8. 测试与验收

### 8.1 自动测试

- 菜单补丁测试：构建后的菜单恰好包含八个目标动作（含刷新、图标对齐与“关于鄂州品牌网”）。
- 菜单动作测试：每个动作调用正确命令和当前桌面路径。
- 载荷测试：manifest、SHA-256、版本和文件完整性。
- MIME 测试：四类 Windows 文件解析到 `ezhou-windows-app.desktop`。
- 快捷方式测试：标准安装器模拟完成后只生成一个主程序图标，重复扫描不重复。
- 离线测试：断网状态下可从空用户首次启动 Bottles 并创建 Bottle。

### 8.2 VM 验收

1. 右键桌面，确认菜单只有八个操作，且刷新、图标对齐、打开终端、显示桌面、关于鄂州品牌网均可用。
2. 点击“打开终端”，确认工作目录是 `~/Desktop`。
3. 点击“显示桌面”，确认全部普通窗口最小化。
4. 从菜单选择 EXE，确认 Bottles 自动创建/复用 Bottle。
5. 运行标准 NSIS 和 MSI 测试安装器。
6. 确认桌面出现独立程序快捷方式且能启动。
7. 再次双击同一 EXE，确认不会创建重复 Bottle 或重复图标。
8. 禁用网络，确认 Bottles 和已安装程序仍可启动。

## 9. 实施顺序

1. 实现单文件载荷生成器和版本清单。
2. 打包并验证 Flatpak、Runtime 与 Runner。
3. 实现 EXE 文件关联和 Bottles 启动包装器。
4. 实现安装后程序扫描与桌面快捷方式。
5. 在 xfdesktop 4.18.1 上实现八入口菜单补丁。
6. 接入构建钩子、校验脚本和 VM 集成测试。
7. 构建 `v1.7.0`，发布后执行完整验收。

## 10. 非目标

- 不模拟完整 Windows 内核。
- 不支持反作弊驱动或需要管理员级内核服务的软件。
- 不用被盗版或来源不明的 Wine 构建。
- 不把 Bottles 安装目录复制进每个用户目录。
- 不通过重命名压缩包冒充 ISO。
