# 系统体积优化分析

## 现状

- r26 构建产物中的 `ezhou-linux-iso` 分卷合计约 **2.23 GB**。
- r29 构建产物中的分卷合计约 **2.12 GB**：在加入 llama.cpp 运行时、办公文档库和本地 AI 助手之后，仍比 r26 减少约 **110 MB**，比 r27（含本地 AI 运行时）减少约 **132 MB**。
- r31 加入了 Rust 原生桌面 AI 客户端，分卷合计约 **2.13 GB**（`2,125,481,507` 字节）；桌面客户端只增加约 **3 MB**，仍比 r26 减少约 **107 MB**。
- 构建日志显示主要体积来自：
  - 内核 `linux-image-6.12...`（下载约 109 MB）
  - Chromium + Chromium common + 中文语言包（下载约 132 MB）
  - QtWebEngine 相关库（下载约 85 MB，KDE/浏览器依赖）
  - 字体：Noto CJK、文泉驿、文鼎、Inter（下载约 100 MB）
  - Debian 固件包（下载约 300 MB，其中大量是服务器网卡和 Tesla 固件）
  - KDE Plasma/Qt/Frameworks 与其余桌面组件

固件和浏览器/字体是主要体积项，不能简单删除；服务器专用固件属于真正的冗余组件。

## 已做清理

| 清理项 | 原因 | 预计节省 |
| --- | --- | --- |
| `firmware-marvell-prestera` | Marvell Prestera 交换机/网卡固件，办公桌面不需要 | 下载约 61 MB |
| `firmware-nvidia-tesla-535-gsp` | NVIDIA Tesla 数据中心 GPU 固件，桌面不需要 | 下载约 39 MB |
| `firmware-cavium`、`firmware-netronome`、`firmware-netxen`、`firmware-qlogic`、`firmware-myricom`、`firmware-bnx2x` | 服务器级网卡固件 | 下载合计约 10 MB |
| `firmware-linux`、`firmware-linux-nonfree` | 上述固件的元包；保留的桌面/显卡/Wi-Fi 固件先标记为手动安装，避免被 `apt autoremove` 误删 | 元包本身很小 |
| `sassc` | 仅用于构建期编译 vendored Fluent GTK 主题，运行期不需要 | 约 1 MB |
| Fluent GTK 主题源码 `usr/src/ezhou/fluent-gtk-theme` | 构建 0051 完成主题安装后删除源码，运行期只需要 `/usr/share/themes` | 约 15 MB |
| APT 下载缓存 | `apt-get clean`，避免 `.deb` 留在镜像 | 视构建缓存而定 |

`firmware-linux` 的清理通过 `0010-ezhou-slim.hook.chroot` 完成；保留了 AMD/Intel/NVIDIA 桌面显卡、Intel/Atheros/MediaTek/Broadcom Wi-Fi、音频、蓝牙等常用固件。

## 后续可继续评估

- `breeze-wallpaper`（下载约 43 MB）：镜像固定使用鄂州壁纸，但移除此包可能同时移除 `kde-standard`/`task-kde-desktop` 元包，需要单独评估。
- `kde-standard`/`task-kde-desktop` 元包重排：当前显式安装了 Plasma 桌面和常用应用，可进一步拆成最小包集合，避免把不需要的 KDE 应用带进来。
- QtWebEngine：若确认 Discover/KDE 应用不需要网页引擎，可评估移除，但风险较高。
- 非中文/英文 locale、部分 `/usr/share/doc`、未使用主题资源：可做更激进裁剪，但要保留许可证和帮助信息。

## 验证方法

构建后检查：

```sh
./verify.sh
ls -lh output/ezhou-linux-*-*.iso
```

`verify.sh` 会确认桌面、AI 助手、llama.cpp 运行时、用户服务和办公文档依赖完整，避免体积优化误删必需组件。
