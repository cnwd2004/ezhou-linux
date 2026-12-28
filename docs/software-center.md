# 应用中心增强：关联网址、文件关联与 deb 安装

本文件对应 R8 之后的三项实现。r47 起应用中心前端改为简化的 `ezhou-app-center`
（PyQt6 + AppStream/Flatpak 目录），只保留分类、安装/卸载和进度条；
后台自动更新系统与 Flatpak 软件，不再提供 Discover 的 Home/更新/设置/关于页面。
下面保留的 Discover 相关说明是 r47 之前的历史实现，安装后处理、URL 规范化与
文件关联仍沿用。

## 1. 关联网址编码

### 根因

旧默认浏览器桌面项为：

```ini
Exec=/usr/bin/chromium --no-first-run --no-default-browser-check --password-store=basic
```

它声明了 `x-scheme-handler/http` 和 `x-scheme-handler/https`，却没有 `%U`。
Xdg-open/kde-open 无法通过桌面项字段码把详情页 URL 交给 Chromium。即使
某些调用路径额外拼接了 URL，字符串也会经过 shell 或非 UTF-8 locale 重新
解释，造成中文乱码或 `%25E4...` 双重编码。

### 实现

- 浏览器桌面项改为 `Exec=/usr/local/bin/ezhou-open-url %U`。
- `ezhou-open-url` 把 URL 解析成 `QUrl` 等价的 URI/IRI 模型：
  - 仅接受 `http` 和 `https`；
  - 保留合法 `%HH`，把裸 `%` 编码为 `%25`，绝不二次编码；
  - 原始 Unicode 路径、查询和片段按 UTF-8 百分号编码一次；
  - IDN 主机转为 punycode；
  - 用 `os.execv` 以 argv 启动 Chromium，不经过 `/bin/sh -c`。
- 启动参数保留 `--no-first-run --no-default-browser-check
  --password-store=basic`，不改变浏览器的用户数据策略。
- 桌面图标不带 URL 启动时会正常打开浏览器初始页，不会因为缺少参数退出。
- Debian Chromium 默认的 Debian.org 收藏页已替换为空；Chromium 策略只保留
  “鄂州品牌网”受管收藏项，并禁用用户书签编辑。
- 系统自带的 `chromium.desktop` 和旧的“鄂州品牌网”快捷方式均设为隐藏，
  应用菜单只保留一个 `Chromium 浏览器` 入口。

### 验证

- `tests/test_software_center.mjs` 覆盖中文、空格、`%`、已编码 UTF-8、
  `+`、`#`、IDN、非法协议。
- 本地 HTTP 回显测试应断言请求目标只有一层 UTF-8 百分号编码。

## 2. 文件格式与应用的智能关联

### 实现

- `/usr/local/bin/ezhou-file-associations` 基于 XDG MIME 和 `.desktop` 的
  `MimeType` 选择应用，不按扩展名猜类型。
- `/usr/local/share/ezhou/file-associations.json` 定义音频、视频、图像、
  PDF、Office、纯文本和压缩包的候选优先级。
- 优先级：
  1. 用户显式默认（`~/.config/mimeapps.list` 及桌面专用文件）；
  2. 系统或发行版默认；
  3. 用户 `Added Associations`；
  4. 精确 MIME 声明；
  5. 通配 MIME 如 `audio/*`；
  6. 已安装状态、`TryExec`、`Exec` 可用性和稳定桌面 ID。
- 只填充缺失或已损坏的默认，不覆盖有效的用户选择；默认程序被卸载或
  `Exec` 不可用时自动回退到下一候选。
- 图形入口“文件关联”提供：选择文件、查看当前默认、设置默认、仅本次
  打开、恢复系统默认。
- 登录时自动补充缺失关联；每次 dpkg 事务后刷新系统级关联。

### 验证

- 内容与扩展名故意不一致时以 `xdg-mime`/GIO 结果为准。
- 用户默认改变后立即生效；卸载默认应用后自动回退。
- 无候选应用时显示明确的安装提示。

## 3. deb 安装后开箱即用

### 实现

- 本地 `.deb` 默认交给 `/usr/local/bin/ezhou-deb-install`。
- 流程：
  1. 读取 `Package`、`Version`、`Architecture`，检查架构；
  2. 用 `apt-get -s install` 预演依赖，不修改系统；
  3. 用 `pkcon -p -y install-local` 安装，由 PackageKit/apt 处理依赖、
     维护脚本和触发器；
  4. 校验 `dpkg-query` 状态为 `install ok installed`；
  5. 调用 `ezhou-package-finalize` 刷新桌面数据库、KDE 菜单缓存、
     MIME 关联、AppStream 缓存，并用 `readelf`/`ldconfig` 检查 ELF
     动态依赖；
  6. 写安装日志到 `~/.cache/ezhou-software/`。
- `/etc/apt/apt.conf.d/99ezhou-package-finalize` 在 Discover/PackageKit
  安装完成后也执行同样的系统级收尾，覆盖非本安装器的路径。
- 发现 `.desktop` 的 `TryExec` 或 `Exec` 失效时，在用户级目录生成覆盖
  条目，不改写软件包拥有的系统文件。

### 验证标准

- 正常包、带 `Depends`/`Pre-Depends`/`Recommends` 的包、架构错误包、
  维护脚本失败包、缺 `.desktop` 包、只装到 `/opt` 的包。
- 安装后：`dpkg --audit` 无目标包异常，`apt-get check` 通过，依赖完整，
  菜单可见，首次启动成功。
- 失败时：保留日志，报告缺失依赖或维护脚本错误，不留下半安装状态。

## 自动测试

`./tests/run.sh` 运行 `tests/test_desktop_config.mjs` 和
`tests/test_software_center.mjs`，覆盖 URL 规范化、浏览器 argv、
关联优先级、用户默认保留、deb 安装参数和安装后收尾入口。
