# OnePlayer 当前状态

只记录“现在”。历史验收记录见 `docs/archive/project-2026-10/`（只在追溯时读）。

## 当前基线

- **OnePlayer 0.15.39 / Build306**：2026-10-09 真机验收通过，已合并到 `main`（PR #294，`dca5f14`）。
- **2026-12-06 合并**：双击 Seek 智能模式 + 音量松手不回弹（PR #297，main 上的版本为 0.15.47 / Build314）。音量已真机通过；智能模式在长关键帧间隔的片源上停手后会回跳，属于已知限制，见 `CONTRACTS.md`。
- **2026-12-06 合并**：混合/剧集库复合排序 + 静态沉浸式顶部栏 + 死代码清理（PR #298，`9c66602`，Build313 真机通过）。
- 下一个可用 Build 号：**323**（占号时在下表登记，并把这里加一）。

## 进行中任务

| 任务文件 | 分支 / PR | 负责人 / 工具 | 已占 Build | 状态 |
|---|---|---|---|---|
| `tasks/pip-rotation.md`（BACKLOG #6 #5） | `feat/pip-rotation` | 用户本人的 Claude | 308、312、315、317、320（0.15.48） | 开工中：Build320 修切回 App 偶发 5 秒卡住、PiP 快进偶发画面不动 |
| `tasks/media-management.md`（BACKLOG #7 媒体管理页新库顺序 / 可见性） | `fix/media-management` | Antigravity (Gemini) | 322（0.15.55） | 代码已写，准备出 Build322 IPA |
| BACKLOG #8 首页下拉刷新时大图错位 / 花屏 | `fix/home-refresh-scroll`（PR #299） | 用户本人的 Claude | 316、318、319、321 | 316 真机通过（刷新中往上滑）；318 修松手后片名与“我的媒体”错位；319 把下拉刷新转圈移出灵动岛；321 转圈改为每次排版后重新下移 |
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
| 详情页导航 / 沉浸式顶部栏 | 🔒 Build313 真机通过（静态透明外观，统一显隐，PR #298 已合并） |
| 库页面 | 🔒 混合/剧集复合排序已合并（Build313 真机通过，PR #298）；媒体管理页新库顺序和可见性待修（BACKLOG #7） |
| 首页轮播 | 🔒 Build293 |
| 底部 Dock | 🔒 Build294 |
| 海报墙 / 海报返回保留 | 🔒 Build303 / Build306 |
| 搜索 | 🔒 Build256 |
| 选集 / 自动下一集 / 剧集顺序 | 🔒 Build176–195 |
| 服务器管理 / 多线路 / Keychain | 🔒 Build199 |
| MDK、Aether | 实验性，仅手动选择 |
