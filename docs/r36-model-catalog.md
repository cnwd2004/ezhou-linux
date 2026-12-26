# r36 模型目录：在线最新模型 · 五类任务分类 · 按硬件推荐

日期：2026-12-26　桌面端：`desktop/ezhou-ai`；后端：`overlay/includes.chroot/usr/local/bin/ezhou-ai`

## 改动

- 模型条目增加 `category`（`chat` 对话 / `reasoning` 推理 / `office` 办公 / `image` 修图 / `video` 视频），
  `models --json` 同时输出 `category_label` 与 `runnable`；内置目录三条 Qwen2.5 默认分别归入对话/办公/推理。
- 在线发现除原有热门 GGUF 榜外，新增最新 GGUF 榜（`sort=lastModified`）以及 flux、qwen-image、wan2、hunyuanvideo
  的 GGUF 检索；总数上限 24，每个榜单最多 3 个候选，请求间隔 0.25s，429 等待 1.5s 重试一次。
- 发现条目按仓库名、标签、pipeline 分类。只有对话/推理/办公（`MODEL_TEXT_CATEGORIES`）可被现有 llama.cpp
  运行；修图/视频条目 `runnable=false`，界面显示「当前引擎仅支持对话/推理/办公模型…需另装专用引擎」，不提供下载/使用按钮。
- 硬件建议：文本模型沿用原内存/显存判定；修图/视频模型需要独立显卡与足够显存，CPU 机器提示「需独立显卡」，
  GPU 不足提示显存不足，满足时标注「硬件满足（引擎待装）」。
- 桌面「模型管理」窗口：删除标题栏下方重复的「模型管理」大标题；增加分类标签（全部/对话/推理/办公/修图/视频，带数量）；
  每个卡片显示分类徽标；列表按可用性、本机推荐等级排序，并显示「按本机硬件适配度排序 · 本机首选：…」；
  低内存提示不再硬编码 Qwen2.5。

## 验证

- `tests/test_ai_desktop.mjs`：20/20 通过（新增分类、排序、禁用非 runnable 的静态断言）。
- `tests/test_ai_advanced.mjs`：12/12 通过（新增分类与硬件测试：GPU 下五类均被发现，修图/视频 `runnable=false`；
  CPU 4GB 下修图模型给出「需独立显卡」）。
- 真实网络演练（16384 MB 内存 / 8192 MB 显存）：`models --json --refresh` 得到 version `…+live12`，
  自动发现 12 个模型：推理 1、修图 6、视频 2、对话 3（无 discovery_error），内置三条仍保留。
- 本机工具链（`.tools/cargo` + `.tools/rustup` + `.tools/mingw` + `.tools/zigcc.cmd`）重编：
  Windows debug/release 和 Linux `x86_64-unknown-linux-gnu` release ELF；Linux ELF 同步复制到
  `desktop/ezhou-ai/target/release/ezhou-ai-desktop`（VM 的 `remote_build.sh` 使用）。

## 边界

本次只实现模型目录/分类/硬件推荐。修图与视频推理需要图像/视频引擎（如 stable-diffusion.cpp），当前镜像只安装
llama.cpp（`llama-server`），因此这两类模型不会伪装成可运行；界面已明确提示。

## 状态提示改为自动消失（本轮追加）

- 输入卡片上方的状态行（“正在连接本地助手…”、“本地助手已就绪”、“新对话”、“已切换到历史对话”、
  “本轮完成”、“已发送，等待本地模型…”等）不再永久停留：新增 `status_changed_at` 与
  `last_status_seen`，每次 `logic()` 检测到 status 变化就重新计时；`status_alpha()` 让它在
  3.6 秒内完全显示、随后 1 秒淡出并消失。模型回复/工具确认进行中（`busy` 或有 `pending_confirm`）
  时保持常显，不会被隐藏。
- 对话内的短提示 `UiMessage::Notice` 也带创建时间（`Option<Instant>`），`logic()` 中超过 5.5 秒的
  提示自动从消息列表移除：如“开始下载模型…”，“XXX：模型下载完成，已设为当前模型。”，
  “已加入知识库：kb.txt”、“正在切换到模型…”等都会先显示再自动消失，不再长期占据对话记录。
  历史会话中保存的 notice 重新加载后按新时间重新计时。
- 有淡出中的状态或有待消失的提示时，`request_repaint_after(120ms)` 保证自动刷新；其余时间不额外耗电。
- 持久化结构兼容：notice 仍只保存 `{"kind":"notice","text":...}`；渲染/解析签名相应调整
  （`UiMessage::Notice(String, Option<Instant>)`、`fn notice(text) -> UiMessage`）。

## 模型下载慢：改用 ModelScope（魔搭）为第一下载源

实测（同一台开发机、同一时段）：
- `hf-mirror.com` 单连接约 **93 KB/s**（4 个并发 Range 请求 40 s 内超时）；
- `modelscope.cn` 同一文件约 **0.9–3 MB/s**（1.5B 约 1.1 MB/s、3B 约 3.2 MB/s），
  `HTTP Range` 返回 206，Qwen2.5 0.5B/1.5B/3B 的 GGUF 仓库均存在。

改动：`_download_mirrors()` 默认顺序改为
`https://modelscope.cn` → `https://hf-mirror.com` → `https://huggingface.co`；
ModelScope 地址格式为 `/models/<repo>/resolve/master/<file>`（其余镜像仍为
`/<repo>/resolve/main/<file>`）；在线发现得到的 HF-only 仓库（`catalog_source == "live"`）
不走 ModelScope，直接用 hf-mirror/huggingface。`EZHOU_AI_HUBS` / `download_mirrors` 覆盖仍然生效。
测试断言更新为三镜像顺序；实测后端拼出的 ModelScope URL 返回 206，约 0.9 MB/s。

## 为什么“桌面上的本地大模型还是老的版本”

- 桌面图标启动的是 ISO 里安装的 `/usr/local/bin/ezhou-ai-desktop`；r35/r36 的新界面在构建完成前
  只存在于开发机产物和我通过 `/tmp/gui7`、`/tmp/gui8` 手动启动的测试进程里（测试脚本用
  `EZHOU_AI_BIN=/tmp/ezhou-ai-r36`），没有替换桌面图标指向的已安装程序。
- 用户当前 VirtualBox 虚拟机（514/7454）的虚拟光驱仍挂着 **r34 ISO**，所以从桌面图标打开的
  仍是 r34 的旧版界面。解决办法是换成新的 **r36 ISO** 启动（或安装到硬盘）：r36 ISO 内已包含
  白色极简 + 原型布局的桌面程序、r36 模型目录/分类与 toast 逻辑、ModelScope 下载源。
- 本轮把 r36 ISO 构建出来后，用 r36 ISO 替换测试机光驱并实际点击桌面图标验证。

