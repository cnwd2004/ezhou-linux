# r51 安装器密码校验与默认国家/位置修复

日期：2026-12-29　基线：`v1.0.0-trixie-plasma6-r50`（构建提交 `6baed8c`）

> 后续：r51 实测时密码和位置问题已解决，但安装到硬盘在启动加载器安装阶段失败，
> 且双系统分区流程对新手不友好；已由 r52 修复，见
> `docs/r52-grub-and-dualboot.md`。

## 1. 用户反馈

r50 ISO 实测 Calamares“安装到硬盘”：

- 设置用户密码时，输入了大小写混合的密码仍然被拒绝并显示“新密码无法通过字典检查”，
  “下一步”不可用，系统无法安装到硬盘；
- 位置页面默认国家/地区是美国，用户期望默认国家为中国。

按约定构建成功后由用户自行测试，agent 只更新本修复文档，不自动启动 VM 验收。

## 2. 根因

### 2.1 密码被拒：Debian 的 libpwquality 字典/复杂度检查仍启用

- r50 为修复 `error loading dictionary` 安装了 `cracklib-runtime`。字典装好后，
  libpwquality 检查真正开始执行，问题从“找不到字典”变成“字典检查拒绝普通密码”。
- Debian `calamares-settings-debian 13.0.13-1` 的 `/etc/calamares/modules/users.conf`
  保留了 `libpwquality` 配置：
  ```yaml
  passwordRequirements:
      nonempty: true
      minLength: -1
      maxLength: -1
      libpwquality:
          - minlen=0
          - minclass=0
  ```
  即使 `minlen=0`、`minclass=0`，libpwquality 的字典检查、用户名/gecos 检查等默认检查仍然生效；
  `minlen=0` 只是不检查长度。Calamares `pwquality_check()` 返回
  `PWQ_ERROR_CRACKLIB_CHECK`，界面显示“新密码无法通过字典检查 - …”，
  导致普通密码（含字母大小写的常见密码）无法通过。
- Calamares 3.3.14 的 `src/modules/users/Config.cpp` 只根据 `passwordRequirements`
  中的键添加检查（`minLength`、`maxLength`、`nonempty`、`libpwquality`）；
  不出现 `libpwquality` 键就不会启用 libpwquality 检查。
  因此镜像需要自己的 `users.conf`，保留 Debian 的分组/sudo 设置，但移除 `libpwquality`，
  只要求密码非空且长度 ≥ 1。

### 2.2 默认国家美国：缺少 `/etc/calamares/modules/locale.conf`，回退到 Calamares 默认值

- 仓库 `overlay/includes.chroot/etc/calamares/modules/` 原先只有 `shellprocess.conf`，
  没有 `locale.conf`；
- Calamares 3.3.14 内置默认（`src/modules/locale/Config.cpp` 的
  `getStartingTimezone()`）在 `region`/`zone` 缺失时回退
  `America/New_York`；上游示例 `locale.conf` 默认也是
  `region: "America"`、`zone: "New_York"`，并启用了 `geoipUrl`；
- 同时 live 环境/LANG 为中文，但位置页面（地图/国家）来自 locale 模块的时区区域，
  所以显示美国。r50 镜像没有覆盖该配置。

## 3. 修改

### 3.1 新增 `overlay/includes.chroot/etc/calamares/modules/users.conf`

- 保留 Debian 原分组：`userGroup: users`；
  `defaultGroups: cdrom, floppy, sudo, audio, dip, video, plugdev, netdev, lpadmin,
  scanner, bluetooth`；`autologinGroup: autologin`；`sudoersGroup: sudo`；
  `setRootPassword: false`；
- `passwordRequirements` 改为：
  ```yaml
  passwordRequirements:
      nonempty: true
      minLength: 1
      maxLength: -1
  ```
- **删除 `libpwquality` 配置块**：不再做字典、用户名/gecos、字符类别/复杂度检查，
  任意非空密码（长度 ≥ 1）都可以通过，安装不再被密码设置卡住。
- 文件内含注释说明为何故意不启用 libpwquality。
  （Calamares 3.3.14 对 `nonempty` 键会忽略并提示改用 `minLength: 1`，该键保留以兼容旧版本；
  真正生效的是 `minLength: 1`。）

### 3.2 新增 `overlay/includes.chroot/etc/calamares/modules/locale.conf`

```yaml
---
region: "Asia"
zone: "Shanghai"
useSystemTimezone: false
```

- 默认位置固定为中国/上海；
- **不写 `geoip:` 配置块、也不写 `geoipUrl`/`geoipStyle`**：Calamares 3.3.14 的
  `getGeoIP()` 只读取 `geoip` 子映射，缺省即不创建 GeoIP 处理器，避免联网时把默认国家
  切换为其他国家；
- `useSystemTimezone: false` 避免被 live 系统时区覆盖；语言仍从 live 环境
  `LANG=zh_CN.UTF-8` 自动推导，保持中文。

### 3.3 构建校验（verify.sh）

- 必需文件与解包列表新增：
  `etc/calamares/modules/users.conf`、`etc/calamares/modules/locale.conf`；
- 新增检查：
  - `users.conf` 存在、有 `passwordRequirements:`、`    nonempty: true`、
    `    minLength: 1`，**不存在 `libpwquality:` 键**，且保留 `- sudo` 与
    `sudoersGroup: sudo`；通过时输出
    `OK: installer accepts any non-empty user password (no pwquality dictionary/complexity rejection)`；
  - `locale.conf` 存在、`region: "Asia"`、`zone: "Shanghai"`、`useSystemTimezone: false`，
    且不存在 `geoip:` 键；通过时输出
    `OK: installer location defaults to China/Shanghai without GeoIP override`。

### 3.4 测试

- `tests/test_desktop_config.mjs` 新增用例
  `r51: installer accepts any non-empty password and defaults location to China/Shanghai`：
  断言 `users.conf` 的密码要求、无 `libpwquality`、保留 sudo/autologin/setRootPassword；
  断言 `locale.conf` 的 Asia/Shanghai/useSystemTimezone/无 geoip；
  断言 `verify.sh` 包含两条新的 OK 文案。

## 4. 测试与验证

- 本机全量 Node 测试（Windows，bundled Python）：
  **103 项，93 通过、10 跳过、0 失败**；新增 r51 用例通过；
- 语法检查：`bash -n verify.sh` 通过；
- 与上游 Calamares v3.3.14 源码对照：
  `Config.cpp` 的 `passwordRequirements` 解析只对出现的键添加检查；
  `locale/Config.cpp` 的 `getStartingTimezone()` 使用 `region`/`zone`，`geoip` 子映射为空则不启用
  GeoIP；`settings.conf` 的 `show` 序列包含 `locale`，`exec` 包含 `users`；
- Debian trixie 的 `calamares-settings-debian 13.0.13-1` 的 `users.conf` 与上述根因一致
  （来自 Debian Sources 的包内文件）；
- 本机 Windows 无 X/Qt，无法启动 Calamares 实机界面；密码输入、国家/时区页面实际显示与
  最终安装成功由用户下载 r51 ISO 后在虚拟机中测试。

## 5. CI 构建

- **提交 `6f26f8a`（tag `v1.0.0-trixie-plasma6-r51`）**：
  GitHub Actions run `52514453264` **成功**（fast regression tests、AI desktop headless
  tests、`Build ISO`、`Verify ISO contents`、产物上传、Draft Release 创建全部成功）；
  只构建了一次。
  - `Verify ISO contents` 日志确认：
    `OK: installer accepts any non-empty user password (no pwquality dictionary/complexity rejection)`、
    `OK: installer location defaults to China/Shanghai without GeoIP override`；
    新增测试 `r51: installer accepts any non-empty password and defaults location to China/Shanghai`
    在 CI 中输出 `ok 81`；
  - 产物：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r51-20261229.iso`，
    **2,224,832,512 字节**（Draft Release `.part01` 1,992,294,400 字节 +
    `.part02` 232,538,112 字节）；
  - SHA-256：`ab2b1dcd4fa4b67a7268f8dae3c0dad476218a40240de793b24bc213e53343eb`
    （取自构建日志的 `ISO SHA-256` 行，与 Draft Release 的 `SHA256SUMS` 对应）。
- 构建成功后由用户自行测试；agent 未自动启动 VM 验收。Calamares 实际密码输入、默认国家/
  时区显示以及能否继续完成硬盘安装由用户下载 r51 ISO 后在虚拟机验证。

## 6. 风险与回滚

- **密码策略放宽**：r51 后安装器只要求密码非空（长度 ≥ 1），允许非常简单的密码
  （例如 `1`）。这是按用户“任意密码可继续安装”要求做的有意取舍；安装后用户可在系统设置中
  自行改强密码。如未来要恢复复杂度/字典检查，可添加 `libpwquality` 配置并保留 cracklib 字典，
  但需同时提供中文错误提示或说明，否则普通密码仍会被拒。
- **默认位置固定为中国/上海**：不再跟随 IP 定位，因此海外用户进入位置页面时需要手动更改时区；
  live 环境 `LANG=zh_CN.UTF-8` 仍使默认语言为中文；`Asia/Shanghai` 属于 tzdata 标准时区，
  `Verify ISO contents` 会检查 `locale.conf` 内容，但不会在 QEMU 中实机验证。
- `locale.conf` 只影响 Calamares 位置页面初始值；安装时仍可在页面中修改。
- 回滚：仅回退本 r51 提交（`git revert`）即恢复 r50 行为（密码重新受 libpwquality 拒绝、
  默认位置美国）；整体回退 tag `v1.0.0-trixie-plasma6-r50`（提交 `6baed8c`）后重新构建。
