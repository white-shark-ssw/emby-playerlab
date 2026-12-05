# OnePlayer 当前状态

只记录“现在”。历史验收记录见 `docs/archive/project-2026-10/`（只在追溯时读）。

## 当前基线

- **OnePlayer 0.15.39 / Build306**：2026-10-09 真机验收通过，已合并到 `main`（PR #294，`dca5f14`）。
- **2026-12-06 合并**：双击 Seek 智能模式 + 音量松手不回弹（PR #297，main 上的版本为 0.15.47 / Build314）。音量已真机通过；智能模式在长关键帧间隔的片源上停手后会回跳，属于已知限制，见 `CONTRACTS.md`。
- 下一个可用 Build 号：**317**（占号时在下表登记，并把这里加一）。

## 进行中任务

| 任务文件 | 分支 / PR | 负责人 / 工具 | 已占 Build | 状态 |
|---|---|---|---|---|
| `tasks/pip-rotation.md`（BACKLOG #6 #5） | `feat/pip-rotation` | 用户本人的 Claude | 308、312、315（0.15.48） | 开工中：Build312 返回掉帧已解决（真机）；Build315 合入 main(#297) + 修 PiP 快进被当成暂停 |
| `tasks/library-ui.md`（BACKLOG #1 #2 + 删除死代码） | `fix/library-ui` | Antigravity (Gemini) | 309、313（0.15.42） | 开工中：Build313 修混合库排序退化为 SortName |
| BACKLOG #7 媒体管理页新库顺序 / 可见性 | `fix/media-management` | Antigravity (Gemini) | — | 待开工：等 library-ui 合并后，从最新 main 开分支 |
| BACKLOG #8 首页下拉刷新时底部花屏 | `fix/home-refresh-scroll` | 用户本人的 Claude | 316 | 开工中：已从录屏定位根因 |
| `tasks/aether-multi-engine-comparison.md` | 见任务文件 | — | Build235（未出包） | 暂停中，自 2026-08 起未推进 |

## 模块状态一览

各模块的契约细节见 `CONTRACTS.md`。

| 模块 | 状态 |
|---|---|
| 播放核心：MPV、UnifiedTransport、Session Cache、STRM/302/115 | 🔒 稳定 |
| 双击 Seek | 快速 / 智能（默认）/ 精确，Build314 已合并 |
| 音量 / 亮度手势 | 稳定；松手回弹已修（Build307 真机通过） |
| 旋转 / 渲染层 | 稳定；旋转时短暂出屏待修（BACKLOG #5） |
| PiP | 🔒 Build173 架构；用户要求重做（BACKLOG #6） |
| 详情页导航 / 沉浸式顶部栏 | 🔒 Build288；偶发顶部栏 bug 待修（BACKLOG #2） |
| 库页面 | 稳定；混合内容排序待修（BACKLOG #1）；媒体管理页新库顺序和可见性待修（BACKLOG #7） |
| 首页轮播 | 🔒 Build293 |
| 底部 Dock | 🔒 Build294 |
| 海报墙 / 海报返回保留 | 🔒 Build303 / Build306 |
| 搜索 | 🔒 Build256 |
| 选集 / 自动下一集 / 剧集顺序 | 🔒 Build176–195 |
| 服务器管理 / 多线路 / Keychain | 🔒 Build199 |
| MDK、Aether | 实验性，仅手动选择 |
