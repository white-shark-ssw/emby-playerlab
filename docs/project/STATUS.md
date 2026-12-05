# OnePlayer 当前状态

只记录“现在”。历史验收记录见 `docs/archive/project-2026-10/`（只在追溯时读）。

## 当前基线

- **OnePlayer 0.15.39 / Build306**：2026-10-09 真机验收通过，已合并到 `main`（PR #294，`dca5f14`）。
- **2026-12-06 合并**：双击 Seek 智能模式 + 音量松手不回弹（PR #297，main 上的版本为 0.15.47 / Build314）。音量已真机通过；智能模式在长关键帧间隔的片源上停手后会回跳，属于已知限制，见 `CONTRACTS.md`。
- **2026-12-06 合并**：混合/剧集库复合排序 + 静态沉浸式顶部栏 + 死代码清理（PR #298，`9c66602`，Build313 真机通过）。
- **2026-12-06 合并**：PiP 丝滑化 + 旋转不出屏（PR #302，`ec93010`，0.15.48 / Build320 真机通过）。
- **2026-12-06 合并**：媒体管理页新库顺序跟随 Emby 与底部 Dock 避让（PR #300，`44c5f41`，0.15.55 / Build322 真机通过）。
- 下一个可用 Build 号：**327**（占号时在下表登记，并把这里加一）。

## 进行中任务

| 任务文件 | 分支 / PR | 负责人 / 工具 | 已占 Build | 状态 |
|---|---|---|---|---|
| BACKLOG #8 首页下拉刷新时大图错位 / 花屏 / 转圈被灵动岛挡住 | `fix/home-refresh-scroll`（PR #299） | 用户本人的 Claude | 316–324、325 | 324 真机：只剩一个转圈，但从系统转圈切到自绘转圈很突兀；325 从下拉到刷新结束只用一个转圈 |
| `tasks/detail-multi-source.md` 详情页多来源（跨服务器 / 多版本） | `feat/detail-multi-source`（PR #305，草稿） | Claude（项目线程） | 326 | 方案已确认；阶段 1（同服务器多版本选择）出包中 |
| `tasks/visual-polish.md` 海报墙质感 + 库页沉浸式 + 全局多彩背景 | `feat/visual-polish` | Claude（项目线程） | — | 方案阶段，待用户确认，未写代码 |
| `tasks/repo-cleanup.md`（BACKLOG 仓库清理） | `chore/repo-cleanup` | Antigravity (Gemini) | — | 开工中 |
| `tasks/aether-multi-engine-comparison.md` | 见任务文件 | — | Build235（未出包） | 暂停中，自 2026-08 起未推进 |

## 模块状态一览

各模块的契约细节见 `CONTRACTS.md`。

| 模块 | 状态 |
|---|---|
| 播放核心：MPV、UnifiedTransport、Session Cache、STRM/302/115 | 🔒 稳定 |
| 双击 Seek | 快速 / 智能（默认）/ 精确，Build314 已合并 |
| 音量 / 亮度手势 | 稳定；松手回弹已修（Build307 真机通过） |
| 旋转 / 渲染层 | 稳定；Build320 起 `resizeAspect` 防出屏 |
| PiP | 🔒 Build320（Build173 架构 + 返回 resync / 快进关键帧对齐） |
| 详情页导航 / 沉浸式顶部栏 | 🔒 Build313 真机通过（静态透明外观，统一显隐，PR #298 已合并） |
| 库页面 | 🔒 混合/剧集复合排序（Build313，PR #298）与媒体管理页顺序/底部避让（Build322，PR #300）均已真机通过并合并 |
| 首页轮播 | 🔒 Build293 |
| 底部 Dock | 🔒 Build294 |
| 海报墙 / 海报返回保留 | 🔒 Build303 / Build306 |
| 搜索 | 🔒 Build256 |
| 选集 / 自动下一集 / 剧集顺序 | 🔒 Build176–195 |
| 服务器管理 / 多线路 / Keychain | 🔒 Build199 |
| MDK、Aether | 实验性，仅手动选择 |
