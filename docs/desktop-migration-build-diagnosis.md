# 从 XFCE 迁到 KDE 后"编译失败"的诊断记录

## 结论先行

**"宿主桌面环境（KDE）残留的配置/依赖/环境变量导致编译失败"这个判断不成立。**

依据来自 `.tools/logs-48935910499/`（最近一次 CI 运行的完整日志）：

| 观察点 | 日志证据 | 含义 |
| --- | --- | --- |
| 构建在哪跑 | 作业容器 `debian:bookworm`，`--privileged` | 构建发生在一次性容器里，与你的 KDE 桌面无关 |
| ISO 是否编出来 | `P: Build completed successfully`、`ISO image produced: 930240 sectors`、`完成：output/ezhou-linux-amd64-...iso` | **编译本身是成功的**（1.8G ISO 已生成） |
| 失败发生在哪 | `./verify.sh` → `KDE ISO verification failed` → `Process completed with exit code 1` | 失败的是**产物校验闸门**，不是编译 |
| 校验为何失败 | `FAIL: XFCE/LightDM/picom files are still in the image`，命中项全是 `/var/lib/swcatalog/icons/debian-bookworm-main/*.png` | 命中的是 AppStream **图标目录**，不是已安装的 XFCE |

所以准确的说法是：*迁移到 KDE 后，镜像里出现了 XFCE 相关的图标资源，被 verify.sh 的"全盘文件名 grep"判定为残留*。
这是**项目构建配方（镜像内容）**的问题，不是你桌面的问题。

## 为什么桌面环境不可能污染这个构建

1. CI 里 `build.sh` 在 `debian:bookworm` 容器内执行，容器内没有你的 `~/.config`、没有 XFCE/KDE 会话、没有桌面的 `XDG_*`/`QT_*` 变量。
2. `configure.sh` 用 `lb config --mirror-* https://deb.debian.org/...` 固定源，不继承宿主 apt 源。
3. `chroot` 是 debootstrap 出来的全新 Debian 12，宿主已装软件包列表与它无关。
4. `verify.sh` 在**构建出来的 ISO/squashfs** 上运行（`xorriso` + `unsquashfs`），读的是镜像内文件，与运行它的机器无关。

换言之：即使你把桌面换回 XFCE 或换成 GNOME，这次失败的报错也一模一样。

## 真正的因果链

1. KDE 方案引入了 Plasma Discover。
2. Discover 需要 AppStream 元数据，于是装上 `appstream` + `apt-config-icons*`。
3. `apt-config-icons*` 在 `/etc/apt/apt.conf.d/60icons*` 里启用 `DEP-11-icons*` 索引目标。
4. 每次 `apt-get update` 都会下载整个发行版的图标包并解包到 `/var/lib/swcatalog/icons/<suite>/<size>/`——**包含未安装的 XFCE 应用图标**（catfish、gigolo、mousepad、orage、parole、ristretto、thunar）。
5. live-build 在 `chroot_hooks` 结束后还会再跑一次 `apt-get update`：

   ```text
   [05:26:25] lb chroot_hooks
   [05:29:54] lb chroot_prep remove all mode-archives-chroot
   [05:29:54] lb chroot_archives chroot remove
   Get:10 ... bookworm/main DEP-11 48x48 Icons [3595 kB]
   Get:11 ... bookworm/main DEP-11 64x64 Icons [7295 kB]
   ```

   所以编号 8999/9999 的清理钩子**永远清不掉**：它们先删，apt 后解包。
   `lb binary_hooks` 又排在 `lb binary_rootfs`（生成 squashfs）之后，二进制钩子也改不了镜像。
6. `verify.sh` 用 `grep -Ei '(xfce|thunar|...)'` 扫整个文件清单，把图标当成残留 → 构建产物明明是好的，闸门却红了。

修复前的历次提交正是在"删文件 → 又冒出来 → 再删"的循环里打转，还留下了 `8999-` 与 `9999-` 两个内容完全相同的钩子。

## 修复

| 文件 | 改动 |
| --- | --- |
| `overlay/hooks/normal/0002-ezhou-no-dep11-icons.hook.chroot` | 从源头禁掉 `DEP-11-icons*` 索引目标：写 `99-ezhou-no-dep11-icons`，并把 `apt-config-icons*` 自带 conf 里的 `DefaultEnabled "true"` 改成 `"false"`（不猜目标名、不 `--force-depends` 卸载，避免破坏 appstream 依赖）；删掉已解包的 `/var/lib/swcatalog/icons` |
| `overlay/hooks/normal/0100-ezhou-brand.hook.chroot` | 不再删除 `/usr/share/icons` 与 swcatalog 下的图标（那是包/目录资产，且删了也会被重解包） |
| `overlay/hooks/normal/9999-ezhou-no-xfce.hook.chroot` | 只保留真正的运行时残留清理（live-config 片段、`/usr/share/lightdm`、`/usr/share/xfce4`、kmoretools 预设） |
| `overlay/hooks/normal/8999-ezhou-no-xfce.hook.chroot` | 删除（与 9999 完全重复） |
| `verify.sh` | XFCE 判定改为**以镜像内 dpkg 数据库为准**（`xfce4*`/`thunar`/`lightdm*`/`picom` 等已安装或残留 config-files 即失败）；文件名扫描只排除两处美术资源树；新增 DEP-11 关闭项的回归检查 |

## 诊断步骤（可复用）

### 1. 先确认失败发生在哪个阶段

```sh
# 在 CI 日志里区分：构建失败 vs 校验失败
grep -nE 'Build completed successfully|verification failed|##\[error\]' output/build-*.log
```

编译成功但 `verify.sh` 退出 1，就与宿主环境无关，直接看 `FAIL:` 行。

### 2. 判断命中的是不是"真残留"

```sh
# 命中项在 swcatalog / 图标主题里 → 是目录美术资源，不是桌面
grep -Ei 'xfce|thunar|lightdm' /tmp/fs.list | grep -c '/var/lib/swcatalog/'
# 真正的判据：镜像里到底装了什么
awk 'BEGIN{RS="";FS="\n"} /Status: install ok installed/ && /Package: (xfce4|thunar|lightdm)/' \
  /tmp/squashfs-root/var/lib/dpkg/status
```

### 3. 确认构建环境是否被宿主编译变量影响

```sh
# 与桌面会话相关的变量（对 live-build 没有语义，但值得确认没被误用）
env | grep -E '^(XDG_|QT_|GTK_|KDE|DESKTOP_SESSION|LANG|LC_|http_proxy|https_proxy|APT_CONFIG)'
# live-build / 发布相关（这些才真正影响产物）
env | grep -E '^(EZHOU_|SOURCE_DATE_EPOCH|LB_|DEBIAN_FRONTEND|DEB_)'
```

本项目里唯一真正"吃宿主环境"的地方是 locale：`lb chroot_archives` 之后的
`1020-create-locales-files` 会把 `/etc/default/locale` 重置为 **构建宿主的** locale，
所以 `1030-ezhou-locale.hook.chroot` 必须排在它后面重写。这与桌面是 XFCE 还是 KDE 无关。

### 4. 清理构建状态（宿主侧唯一值得做的事）

```sh
CLEAN=1 ./build.sh     # 内部会 lb clean + 删 cache/chroot/binary/config
```

`cache/`、`chroot/`、`binary/`、`config/` 是上一次构建的中间态；只有它们才会让
"上一轮的残留"影响这一轮。它们都在项目目录里，不在桌面的配置目录里。

## 验收

```sh
# CI: Build ISO (live-build) 成功 + Verify ISO contents 通过
# 本地只有 Linux 宿主才能跑完整构建；Windows 上只能推送后看 Actions
```

日志里应当看到：

```text
P: Build completed successfully
  OK: no XFCE/LightDM/picom runtime files
  OK: no XFCE/LightDM/picom packages installed
  OK: DEP-11 icon index targets disabled
KDE ISO verification passed.
```
