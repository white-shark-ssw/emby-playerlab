# 仓库清理（BACKLOG 仓库清理）

- 目标：将 `README.md` 重写为当前现状并把旧版本记录移入 `docs/changelog/`；对齐 `project.mdklab.yml`、`project.kslab.yml` 版本号到当前 `main`；对 `docs/history/chat-exports` 做只读敏感信息排查并向用户报告。
- 分支 / PR：`chore/repo-cleanup` / PR #304
- Build / 版本：不涉及正式包构建（对齐实验 spec 至当前 `main` 的 `0.15.55 / Build322`）
- 证据等级：代码已写（文档与工程 spec 整理，未改动 App 运行源码）
- 负责人 / 工具：Antigravity

## 方案

1. **README 重写与旧版本归档**
   - 将原 `README.md` 中的 `0.2.1 – 0.9.4` 历史版本记录原文迁移到 `docs/changelog/README_HISTORY_0.2_to_0.9.md`。
   - 重写 `README.md`，只保留当前现状：功能概览、GitHub Actions `Build IPA` 构建方式、仓库目录结构与文档入口链接。
2. **实验工程配置版本号对齐**
   - 将 `project.mdklab.yml` 与 `project.kslab.yml` 的全局及 target 级 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` 统一对齐为当前 `main` 的 `0.15.55` / `322`。
   - 备注：`.github/workflows/build-ksplayer-lab.yml`（L152/L153/L193）仍有旧版 `0.13.3` / `69` 硬编码，本任务按最小改动原则未触碰 workflow，后续若需跑 KSPlayer 实验包前需同步更新。
3. **`docs/history/chat-exports` 敏感信息只读排查**
   - 只读扫描全部 19 份导出（`v01.md`–`v19.md`），不删除也不修改任何文件，结果直接以清单报告给用户。
4. **远端 `ci/` 历史分支清理（按 `docs/project/ci-branch-cleanup.md`）**
   - B 组 29 个含未合入源码的分支已全部推送 `archive/ci/<name>` 存档标签并删除远端分支；A 组 92 个分支已直接删除。
   - 校验结果：远端剩余 `ci/*` 分支 `0` 个，`archive/ci/*` 存档标签 `29` 个；已删除 `docs/project/ci-branch-cleanup.md` 并更新 `docs/project/BACKLOG.md`。

## 进展与结论

- 已完成 `README.md` 重写、历史记录迁移、两个实验 spec 版本号对齐、`docs/history/chat-exports` 全量只读扫描（未发现真实私有服务器地址、账号密码、Emby/GitHub Token、115 Cookie、Bark Key 或带签名 115 直链；仅存在 ChatGPT 附件签名 URL、ChatGPT GitHub Connector 内部连接路径 ID 与附件文件名引用），以及 121 个历史 `ci/` 远端分支清理（29 个存档后删，92 个直删）。

## 否决过的方案

- 顺手修改 `.github/workflows/build-ksplayer-lab.yml` 或移动 `docs/` 根目录旧 `CHANGELOG_*.md`：超出本次明确任务范围，保持最小改动。

## 下一步

- 等待用户确认后合并 PR #304，删除本任务文件并更新 `main` 上的 `STATUS.md`。
