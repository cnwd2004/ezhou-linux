# r37 本地图像生成（stable-diffusion.cpp）集成

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r36`（提交 `2b17194`）

用户反馈 r36 只做了修图/视频模型的“发现、分类、硬件评估”，没有真正生成能力。本轮把
**stable-diffusion.cpp** 图像引擎装进镜像，实现真正的本地文生图；视频生成仍未接入。

---

## 1. 引擎

- 新增 `overlay/hooks/normal/0175-ezhou-sd-engine.hook.chroot`：从官方
  `leejet/stable-diffusion.cpp` 发布 `master-1307-0a45f1e` 下载两套 Linux 构建并校验 SHA-256：
  - CPU 版 `sd-master-0a45f1e-bin-Linux-Ubuntu-24.04-x86_64.zip`
    （sha256 `f260e334…bf99d1`）→ `/usr/local/lib/ezhou-ai/sd/`；
  - Vulkan 版 `…-x86_64-vulkan.zip`（sha256 `1ad5020b…0c31e8`）→
    `/usr/local/lib/ezhou-ai/sd-vulkan/`（可选：下载失败只告警并保留 CPU 版）。
  - 解压后含 `sd-cli`、`sd-server` 及 ggml/libstable-diffusion 等共享库；hook 用
    `LD_LIBRARY_PATH=$dest sd-cli --help` 验证可在镜像中运行。
- 后端 `ezhou-ai` 新增：
  - `detect_image_engine(hardware)`：有真实 GPU（Vulkan 可用）且 Vulkan 版存在 → Vulkan；
    否则 CPU 版；都没有 → 未安装。`EZHOU_AI_SD_CLI` 可覆盖（测试用）。
  - `image_engine_summary()` 随 `models --json` 返回 `image_engine`
    （installed/backend/reason/version/video_supported=false）与 `image_model`。
  - `generate_image()`：调用
    `sd-cli -M img_gen -m <模型.gguf> -p <prompt> -o <out.png> --steps N -W W -H H -t <cpu数>
    --seed <seed> [-n negative]`，`LD_LIBRARY_PATH` 指向引擎目录；日志写到
    `$XDG_CACHE_HOME/ezhou-ai/image-generation.log`；默认输出到
    `~/Pictures/ezhou-ai/ezhou-ai-YYYYmmdd-HHMMSS.png`（无 Pictures 则 `~/图片/ezhou-ai`）。
    尺寸按 64 对齐、限制 256–1024；步数 1–50；超时 1800 秒。失败返回
    `{ok:false,error,detail}`。
  - CLI：`ezhou-ai image list|use <模型>|generate [--width --height --steps --seed
    --negative --output] [--json] <prompt>`；`image use` 写入 `config["image_model"]`。
  - `image` 类别下载完成后写 `image_model` 而不是切换文本 `model`（并跳过 `_stop_service()`）；
    交互选模型/ask 兜底列表只考虑 `chat/reasoning/office` 文本模型，避免把 SD 模型当成
    llama-server 文本模型。
  - Agent 工具 `generate_image(prompt,width,height,steps,seed,negative,output)`：模型在用户
    说“画图/生成图片/配图”时可调用；`ctx` 带 `config`；系统提示第 9 条说明；生成后返回文件
    路径并建议 `open_file` 打开。视频请求需如实告知尚不支持。

## 2. 模型目录（models/catalog.json，version `2026.12.26-r37`）

新增三个 `category: "image"` 的 SD1.5 单文件 GGUF 条目（sha256 来自 HF API 的 LFS oid）：

| 名称 | 来源 repo / 文件 | 大小 | 备注 |
| --- | --- | --- | --- |
| `sd15-q4-0` | gpustack/stable-diffusion-v1-5-GGUF · stable-diffusion-v1-5-Q4_0.gguf | 1,747,190,784 B | 已在 VM 中实际生成验证；ModelScope 可下载 |
| `sd15-pruned-q4-0` | second-state/stable-diffusion-v1-5-GGUF · …pruned-emaonly-Q4_0.gguf | 1,566,768,416 B | 更小，ModelScope 可下载 |
| `dreamshaper8-lcm-q4-0` | haven-ai-companion/dreamshaper8-lcm-gguf · DreamShaper8_LCM_q4_0.gguf | 1,625,373,856 B | LCM 快速采样；仅 hf-mirror 有（较慢） |

- 每个条目带 `min_ram_mb`（6.5–7 GB）、`recommended_ram_mb` 8192、`min_vram_mb` 4096。
- 目录版本号升级为 r37，`_catalog_urls` 的 ref 同步改为 `r37`
  （`api.github.com/.../models/catalog.json?ref=r37`、jsDelivr/raw `@r37`）。
- `model_recommendation(entry, hardware, free_disk, engine=None)`：图像类在有引擎时按
  GPU/显存/内存给出「推荐（图像引擎就绪）」/「可用（CPU 较慢）」/「显存不足（可 CPU 生成）」/
  「内存不足」；未安装引擎时仍为「需独立显卡」等并说明未装图像引擎。`runnable`：文本三类 true，
  image 类 = 引擎已安装，video 类恒 false。
- 下载沿用 r36 的可暂停/续传下载器，默认镜像顺序 modelscope.cn → hf-mirror.com → huggingface.co。

## 3. 桌面界面

- 模型管理：顶部显示“图像引擎：已安装（CPU/Vulkan）· stable-diffusion.cpp master-1307-0a45f1e”
  或“图像引擎：未安装”，并新增「生成图片」按钮（引擎已安装时）。
- 图像模型卡片（引擎已安装）：未下载显示「下载」；下载完成后显示「设为绘图模型」（调用
  `ezhou-ai image use <name>`），已选中的显示「当前绘图模型」。
- 视频模型或引擎未安装的图像模型：仍不提供下载/使用按钮，提示文字区分：
  - 图像引擎未安装 → “图像引擎（stable-diffusion.cpp）未安装，暂不能生成图片；视频生成尚未支持。请更新到较新的 ISO。”
  - 视频 → “视频生成尚未支持（当前引擎 stable-diffusion.cpp 仅接入了图片生成）；该模型已分类并评估硬件，暂不提供下载”。
- 输入卡片底部新增「生成图片」按钮，打开「生成图片」窗口：显示引擎状态、当前绘图模型、
  多行提示词输入框、尺寸选项（256×256 / 512×512 / 512×768 / 768×512 / 768×768）、
  步数滑块（1–30，默认 8）、「生成」按钮（引擎+绘图模型+提示词齐备才可用）；生成中显示
  转圈与“正在生成图片，可能需要几十秒到几分钟…”。完成后显示尺寸/步数/后端/耗时、图片预览
  （从文件加载纹理，按比例缩放）和路径，可点「打开图片」（xdg-open）。生成成功/失败以
  toast 形式提示（自动消失）。
- 新增 Rust 字段/事件：`ImageEngineInfo`、`ImageResult`、`ModelAction::UseImage`、
  `TaskEvent::ImageGenerated/ImageUseFinished`、`load_image_texture`、`use_image_model`、
  `start_image_generation`、`image_generation_window`；`models --json` 解析
  `image_selected`、`image_engine`、`image_model`。

## 4. 验证

### 自动化（开发机）

| 命令 | 结果 |
| --- | --- |
| `node --test tests/test_desktop_config.mjs tests/test_software_center.mjs tests/test_local_ai.mjs tests/test_ai_desktop.mjs tests/test_ai_advanced.mjs` | **80 tests / 72 passed / 8 skipped（Windows 既有 POSIX-only）/ 0 failed** |
| `cargo test --locked --manifest-path desktop/ezhou-ai/Cargo.toml` | **5 passed** |
| Windows release `--self-test` | `composer_input=ok ime_sequence=ok`、`themes=4 contrast=ok` |

新增测试：
- `tests/test_ai_advanced.mjs`（14 项）新增两项：
  - `r37: image engine detection…`：`EZHOU_AI_SD_CLI` 假引擎 → 检测为 cpu 引擎；用假的
    `subprocess.run` 捕获 `generate_image` 的命令行：`-M img_gen`、`-m <模型>`、`-p`、
    `--steps 4`、`-W 256 -H 256`、`--seed 7`、`-n blurry`、`-o <out>`，`LD_LIBRARY_PATH`
    包含引擎目录，返回 ok；无引擎 / 无图像模型时返回明确错误。
  - `r37: models --json marks image models runnable only with the engine…`：8 GB CPU 覆盖下
    引擎存在 → 图像模型 `runnable=true`、推荐“可用（CPU 较慢）/推荐”；无引擎 → `runnable=false`
    且 `not_recommended`；视频类始终 `runnable=false`。
- `tests/test_ai_desktop.mjs`（22 项）：新增图像引擎/生成/UI 接线断言；更新模型目录 ref=r37、
  `runnable` 逻辑、目录条目数等旧断言。

### 真实虚拟机验证（VirtualBox 7454，r36 ISO 上手动装引擎）

- 下载 stable-diffusion.cpp Vulkan 构建（48.9 MB）解压到 `/tmp/sdcpp`，`sd-cli --help` 正常；
  从 ModelScope 下载 SD1.5 Q4_0（1,747,190,784 B，约 1 分钟级，验证了模型源可用）。
- **4 GB 内存 VM** 运行 `sd-cli -M img_gen -m sd15-q4_0.gguf -p "a red apple on a wooden
  table" -o /tmp/out.png --steps 4 -W 256 -H 256 -t 2`：失败，日志
  `Insufficient reported host memory … execution_engine.cpp:734 / diffusion compute failed`。
  → SD1.5 Q4_0 在 4 GB 的 CPU 虚拟机里内存不足，目录把 `min_ram_mb` 设为 7000、推荐 8192。
- **8 GB 内存 VM** 同命令：**成功**，`RC=0`，`1/1 images saved`，生成 `/tmp/out.png`
  （127,232 字节，256×256）。图像已上传保存为 `docs/test-evidence/r37-sd15-real-output.png`
  （4 步 256px 的 Q4_0 结果比较粗糙，但确为引擎真实输出）；终端记录见
  `docs/test-evidence/r37-sd-cli-success.png`。
- 说明：这是直接调用 `sd-cli` 的实机验证；桌面 UI 的「生成图片」窗口与 `ezhou-ai image
  generate` 接线由自动化测试覆盖，r37 ISO 整盘启动后的 UI 端到端（下载 1.7 GB 模型→点生成）
  未在本次时限内重跑。

## 5. 边界（如实说明）

- **视频生成尚未接入**：sd.cpp 本身有 `vid_gen`，但需要 Wan/Hunyuan 等大模型（数 GB～十几 GB）
  加文本编码器，4–8 GB 虚拟机无法运行；本轮只把视频模型保留在发现/分类/硬件评估中并明确
  标注“尚未支持”，没有提供下载按钮。
- 图像生成质量取决于模型与步数：SD1.5 Q4_0 + 4 步 256px 是冒烟验证；实际使用建议 512×512、
  8–20 步（CPU 会慢，Vulkan GPU 快很多）。Vulkan 版 sd-cli 的 GPU 路径未在真实显卡机器上验证
  （测试机只有虚拟显卡，走 CPU）。
- 图像引擎占用 ISO 约 35–50 MB；图像模型不预装，首次使用需在模型管理里下载（~1.6 GB）。

## 6. 构建

（r37 ISO 构建、校验与整盘启动验证结果见文末追加。）

---

## 7. r37 ISO 构建与实机验证

- GitHub Actions run `51930809936`（标签 `v1.0.0-trixie-plasma6-r37`，提交 `d12600c`）：
  **success**（快速回归 80 项、AI 桌面无头回归、`verify.sh` 全部通过，`0175-ezhou-sd-engine`
  hook 在 chroot 内成功下载并校验 CPU + Vulkan 两套 sd-cli）。
- ISO：`ezhou-linux-amd64-1.0.0-trixie-plasma6-r37-20261226.iso`，**2,218,295,296 字节**
  （比 r36 大约 50 MB，即两套 stable-diffusion.cpp 运行时），SHA-256
  `26a0e6411e52e59d738e756ba2722eb19b6f219d814af94b809503717be6b69c`（与 workflow 的
  SHA256SUMS 一致，从 Actions artifact 下载合并后复算）。
- 测试 VM 7454（8 GB 内存）光驱换成 r37 ISO 整盘启动：
  - 桌面图标/`/usr/local/bin/ezhou-ai-desktop` 打开即为 r37 版（输入卡片底部出现
    「＋ 附件　生成图片」按钮）；
  - 模型管理窗口显示 **「图像引擎：已安装（CPU）· stable-diffusion.cpp master-1307-0a45f1e」**
    （`docs/test-evidence/r37-vm-model-window-engine.png`），分类标签 **修图 8 / 视频 3**，
    标题行「模型目录 2026.12.26-r37+live11 · 已同步 · 自动发现 11 个最新模型」，
    右上新增「生成图片」按钮。
  - 说明：VM 中通过 XTest 点击分类标签的尝试没有生效（窗口焦点/合成器交互问题，未能进一步
    确认）；修图标签页的卡片与「生成图片」窗口的交互由桌面端自动化测试（22 项）与
    `ezhou-ai image` 命令行测试覆盖，未做 VM 内的鼠标端到端点击验证。
- 构建期修正：stable-diffusion.cpp 的 release tag（`master-1307-0a45f1e`）与资产名前缀
  （`sd-master-0a45f1e-…`）不同，hook 用单独的 `SD_BUILD` 变量拼接资产名；首次构建因 404 失败，
  修正后构建成功。

