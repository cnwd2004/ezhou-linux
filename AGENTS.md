# AGENTS.md — 协作规则（ezhou-linux-r37）

本文件对本目录下的所有 AI Agent 会话生效。

## 工作流程（必须遵守）

1. **先计划再动手**：任何涉及修改文件、运行构建/安装命令、删除或覆盖的操作，先输出简短计划：
   - 要做什么、为什么要做；
   - 会涉及哪些文件/目录；
   - 预期影响范围与回滚方式；
   等用户确认后再执行。只读排查（read/grep/ls）可直接进行。
2. **一次只做一件事**：不顺手改与当前目标无关的文件；发现额外问题只汇报，不擅自处理。
3. **每步有反馈**：每完成一步立即简短汇报：“改了什么 → 如何验证 → 结果”。任务结束时给出明确结论：
   - 修改/新增/删除的文件清单；
   - 验证方式与结果；
   - 遗留问题或未验证项。
4. **不确定就问**：需求有歧义、有多个合理方案、或需要改变既定约定时，先问再做，不替用户做产品决策。

## 浏览器/界面的验证截图

- 桌面端不会渲染工具返回的图片，所以网页或界面验证必须把截图**存成文件**（例如 `verify/*.png`），并在回复里用桌面端可访问的 URL 展示：
  - 路径按段 encodeURIComponent 后拼成 `/api/files/<编码后的路径>?type=read`，例如：
    `![登录页](/api/files/C%3A/Users/cnwd2004/Desktop/ezhou-linux-r37/verify/login.png?type=read)`
- playwright MCP 已启用 `--allow-unrestricted-file-access`（见 `~/.pi/agent/mcp.json`），可直接打开 `file:///...` 本地页面（如 `verify/*.html`）做截图，无需起 HTTP 服务。
- 截图文件不要提交进仓库（放 `verify/` 之类的临时目录或 /tmp），除非用户要求留档。

## 项目约定

- 构建/测试入口见 `README.md`（`./tests/run.sh`、`CLEAN=1 ./build.sh`、`./verify.sh`），未经确认不要跑耗时构建。
- 已有的验证报告在 `docs/` 下（如 `r32-fix-verification.md` … `r36-model-catalog.md`），改动后按既有格式补充。
