# r41 桌面设计修改的虚拟机验证流程

本流程用于避免未在真实桌面环境中验证的设计修改直接构建发布，适用于
`ezhou-linux` 桌面外观、开始菜单、Dolphin、右键菜单、壁纸与系统设置相关改动。

## 强制顺序

1. **开发机自动化预检**
   ```sh
   ./tests/run.sh
   cargo test --locked --manifest-path desktop/ezhou-ai/Cargo.toml
   bash -n verify.sh configure.sh build.sh
   ```
2. **构建候选 ISO（不发布正式标签）**
   - 本地或在 GitHub Actions 中以手动 dispatch / 临时 `v*` 候选标签构建；
   - 候选 ISO 只作为 VM 验收载体，不直接对外发布 Draft Release。
3. **虚拟机完整验收**
   - 将候选 ISO 挂载到 VirtualBox 的测试虚拟机并整盘启动 Live 会话；
   - 在 VM 中运行 `/usr/local/bin` 与 `/usr/share/ezhou` 验收脚本：
     ```sh
     /usr/local/share/ezhou/vm-acceptance.sh
     ```
     或在已拷贝脚本的测试 VM 中运行，确认报告全部 OK；
   - 人工逐项确认：
     - 桌面右键菜单只有刷新 / 新建文件夹 / 终端 / 显示设置 / 壁纸设置 /
       显示桌面 / 应用中心 / 系统设置 / 关于，无多余对齐/排序项；
     - 开始菜单无 `KICKER_FAVORITES_MODEL` 错误占位符，显示固定区、最近使用、
       全部应用（按字母排序的扁平列表），搜索框可用；
     - 点击“此电脑”打开 Dolphin 无 `未知的协议 computer` 错误，左侧导航栏、
       地址栏、工具栏、主内容区完整；
     - 系统设置分类导航可打开，搜索“壁纸/显示/网络/输入法”可命中；
     - 右键“壁纸设置”可选择图片、预览、切换显示模式；
     - 桌面刷新可立即反映新建/删除文件；
     - 常用软件（Chromium、Dolphin、Konsole、Kate、Gwenview、Okular、VLC、
       Discover、系统设置、系统监视器、截图、Ark、计算器、查找、Fcitx5）
       可正常启动和完成基本功能调用；
     - 截图与报告保存到 `docs/test-evidence/`（或测试 VM 的
       `~/.cache/ezhou-vm-acceptance.txt`）。
4. **通过后再构建发布**
   - VM 验收通过后，才推送正式 `v*` 标签或发布 Draft Release；
   - 如果验收失败，先在 VM 中复现并修复，再回到步骤 1，禁止跳步发布。

## 说明

- `scripts/vm-acceptance.sh` 在虚拟机内运行，覆盖 r41 的已知回归点与常用软件启动检查；
- 它不能替代人工视觉检查，截图对比仍是发布前的必需证据；
- 禁止在未完成上述验证时直接发布正式版本。
