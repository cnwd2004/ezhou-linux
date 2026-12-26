# r39 本地 AI Harness2 式自评估与受控自优化升级

日期：2026-12-26　基线：`v1.0.0-trixie-plasma6-r38`

## 设计结论与边界

当前本地 AI 在 4GB 内存、CPU/小参数 GGUF 模型、普通用户权限和离线 ISO 的约束下，
不适合直接做“无审批修改自身代码/系统配置/模型权重”的 L4 自进化。本轮按可行性落地
**L1 评估闭环 + L2 受控自优化 + L3 声明式用户技能**：

- **L1 评估**：本地执行轨迹、工具成功率/延迟、失败工具统计、benchmark 历史、体检报告；
- **L2 自优化**：基于本地 benchmark 历史的线程数优化、配置越界修正、版本化快照与回滚、
  登录预加载时自动应用已被验证的配置优化、基于历史成功率的自适应提示策略；
- **L3 受限扩展**：用户级**声明式技能**（只保存文字流程，不执行自生成代码，不修改系统文件）；
- 明确不做：自动改写 `/usr/local` 程序、自动提权、自动运行未审计生成代码、自动微调模型权重。

所有数据保存在用户 XDG 目录，不进入系统级路径：
`~/.local/share/ezhou-ai/harness/{traces,benchmarks}.jsonl`、`~/.local/share/ezhou-ai/skills.json`、
`~/.config/ezhou-ai/history/config-*.json`。

## 实现内容

### 1. 本地执行遥测与评估

- `run_agent`（CLI）与 `_bridge_turn`（桌面 GUI）记录每次任务：
  - 来源、模型、轮数、总耗时、是否完成、错误摘要；
  - 每个工具调用名称、耗时、成功/失败（不保存完整用户文本，仅记录长度统计）。
- `_harness_metrics()` 汇总最近 500 条轨迹：成功率、平均轮数、工具调用/失败率、失败工具排行、常见错误。
- `_harness_adaptive_context()` 在任务成功率和工具失败率达到阈值后，向系统提示词注入一条
  最长约 300 字的“历史评估策略提示”，属提示词层自适应，不改变模型权重。
- 轨迹文件超过 2MB 自动轮转为 `.1`，避免长期占用磁盘。

### 2. Benchmark 历史与受控性能自优化

- `ezhou-ai benchmark` 的结果追加到 `benchmarks.jsonl`，记录模型、后端、线程、GPU 层数、
  上下文、TTFT、吞吐、tokens 数。
- `_benchmark_thread_plan()` 只在本地 benchmark 历史证明候选线程数平均吞吐较当前基线
  高 ≥5% 时给出优化建议；无基线或提升不足时保持原配置。
- `_harness_optimize()`：
  - 修正越界配置（上下文 1024–8192、max_tokens 128–4096、轮数 1–24、线程 1–CPU 核数上限 8、
    GPU 层数 1–99、空闲时间 5–240 分钟）；
  - 应用线程优化前写入版本化配置快照，可用 `harness rollback` 恢复；
  - 若本地服务正在运行且线程数变化，会停止服务，下次请求按新配置启动。
- benchmark 完成后若 `harness_auto_optimize` 开启（默认开启），自动应用有历史证据的
  优化；登录预加载 `preload` 也会执行一次同类的“仅依赖已有 benchmark 证据”的优化。
- `ezhou-ai harness tune --apply` 可显式进行候选线程数实测（会重启本地用户服务逐项 benchmark），
  仅在最佳候选较基线提升 ≥5% 时应用并保留快照。

### 3. Harness 命令

```sh
ezhou-ai harness status                 # 查看评估/优化/技能/历史概况
ezhou-ai harness report --json          # 完整本地评估报告
ezhou-ai harness optimize               # 预览安全优化计划
ezhou-ai harness optimize --apply       # 应用已有 benchmark 证据支持的安全优化
ezhou-ai harness tune --apply           # 实测候选线程数并择优（会重启本地服务）
ezhou-ai harness rollback               # 回滚最近一次优化前的配置快照
ezhou-ai harness history                # 查看配置历史快照
ezhou-ai harness doctor --repair        # 体检并修复安全可修项
ezhou-ai harness auto on|off            # 开关 benchmark 后自动应用优化
ezhou-ai harness skills list
ezhou-ai harness skills add weekly "先列出部门数据再生成电子表格"
ezhou-ai harness skills remove weekly
ezhou-ai harness clear-telemetry        # 清空轨迹与 benchmark 历史
```

### 4. 用户级技能与 Agent 工具

- 新增工具 `save_skill(name, description, instruction, forget)`，仅在用户明确要求保存可复用流程时调用。
- 技能为声明式 JSON（最多 20 个，单条指令 ≤1200 字），无脚本执行权限；系统提示词最多注入
  最近 3 个技能（≤700 字）。
- 技能文件权限 0600，可通过 CLI 或工具删除。

### 5. 体检与安全修复

`ezhou-ai harness doctor [--repair] [--json]` 检查：
配置安全范围、`llama-server` 运行依赖、模型完整性、Vulkan 失败标记、缓存/数据/配置目录可写性、
遥测与 benchmark 状态、技能数量，以及本机是否存在 `bwrap/podman/docker/firejail` 等隔离工具
（没有隔离工具时明确报告 L3 代码自修改不可用）。

安全修复仅限：修正用户配置越界值（带快照）、清理可写目录权限、在 CPU 运行时可用时清除过期
Vulkan 失败标记；不会修改 `/usr/local` 或 `/etc` 系统文件。

## 验证

- `tests/test_r39_harness.mjs` 覆盖：CLI/静态接线、轨迹与自适应提示、声明式技能、benchmark
  历史持久化、基于证据的 optimize 应用与 rollback、doctor 报告。
- 与既有 r38/r37 测试一起运行（Linux + Python 3）。
- 真实性能收益与线程调优效果需在目标 Debian/Live VM 中运行 `benchmark` 或 `harness tune --apply` 实测。
