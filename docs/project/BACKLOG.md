# OnePlayer 待办

本文是对 0.15.39 / Build306（`main` `9d39150`）源码的诊断，全部是“代码已读”级别：没有编译，也没有真机验证。开工时把对应条目复制到 `tasks/<slug>.md`，完成后从这里删除。

## #1 混合库排序不对

- 代码位置：`Sources/UI/EmbyServerBrowseV3.swift` 中的 `fetchPage` / `changeSort`，以及 `Sources/Networking/EmbyLibraryHubAPI.swift` 中的 `libraryHubItemsPage`。
- 根因：
  - 从不传 `sortOrder`，所有排序都固定为 `Descending`，所以标题排序是 Z→A，菜单里也没有升序/降序切换。
  - 只有一个排序键。STRM 批量入库时，`DateCreated` 大量相同，服务器返回顺序不稳定，分页会重复或漏项。
  - 剧集按 Series 自身的 `DateCreated` 排序，有新集更新的剧不会上浮。
- 修法：
  - 改为复合排序键：`DateCreated,SortName`；剧集和混合库考虑 `DateLastContentAdded,SortName`；发行日期用 `ProductionYear,PremiereDate,SortName`。
  - 增加升序/降序状态，并按排序键给默认方向。
  - 契约 D017 规定 `sortBy` 是用户偏好，排序方向也一并按偏好处理。
- 可以用模拟器验证。

## #2 详情页 / 库页面顶部栏偶发异常

- 代码位置：`Sources/UI/ImmersiveUIComponents.swift` 中的 `ImmersiveNavigationAppearanceViewController`。
- 根因：
  - 根页面用 `.navigationBarHidden(true)`，详情页用 `.navigationBarHidden(false)`，两者作用在同一个 UINavigationController 上，push/pop 动画过程中（尤其是取消的侧滑返回）会来回翻转。
  - 桥接 VC 在 appear 时和每次 `updateUIViewController` 时，都会异步修改宿主的 `navigationItem` 外观；还会给上一页截图并盖在上一页上，只在 `viewDidDisappear` 或 dismantle 时移除。SwiftUI background 子 VC 的生命周期回调并不可靠，回调没配对时，旧截图就残留在库页面上。
- 修法：
  - 删除截图方案。
  - 外观在创建时一次性静态声明，不再做 restore 竞争。
  - 统一导航栏的显示/隐藏策略，侧滑返回仍归系统所有（契约 D007）。
- 基本可以用模拟器复现。

## #5 横竖屏切换时画面短暂出屏

- 代码位置：`Sources/UI/MPVPlayerSurface.swift` 中的 `layoutSubviews`，以及 `MPVMetalLayer`。
- 根因（中等把握）：drawableSize 由 MoltenVK 管理，layout 时只改 layer frame。旋转时 frame 立即变化，但 swapchain 要等下一帧才重建（暂停时更慢），中间这段时间旧方向的画面被拉伸或错位。
- 修法候选：
  - 过渡期间设 `contentsGravity = .resizeAspect`，或在旋转时盖一层静帧遮罩。
  - 契约 D006 规定不接管 drawable，所以不在 layout 里强行写 drawableSize。
- 必须真机验证。

## #6 PiP 不丝滑：回来黑屏，PiP 中快进卡住但有声音

- 代码位置：`PlayerPiPSamplePipeline.swift`、`PlayerPiPSessionCoordinator.swift`，以及 `MPVPlayerEngine.suspendInlineRendererForPictureInPicture`。
- 根因（架构问题）：进 PiP 时 MPV 设 `vid=no`，只保留音频；PiP 画面由另一条独立的 libavformat 解码管线生成。两个解码器、两个时钟。
  - 回到 App 时，MPV 要重建视频解码器并等关键帧，所以黑屏。
  - PiP 中 seek 时，两条管线各自 seek；PiP 管线读数据被阻塞时画面停住，而 MPV 的音频照常播放。
- 方向：只用一个解码器。MPV 输出的帧（libmpv render API → IOSurface 支持的 CVPixelBuffer）始终送进同一个 AVSampleBufferDisplayLayer，内联播放和 PiP 共用这一层。属于大重构，会修改契约 D006 和 D008（已获用户授权）。
- 必须真机验证。

## #7 媒体管理页：新增的库藏在列表底部之外，顺序也没有跟随 Emby

- 现象（用户反馈，基于 Build311）：在 Emby 新增一个库后，从首页左上角进入“媒体管理”，新库排在列表最后，而且要把列表拉过边界才能看到；它的位置也没有按 Emby 里设置的库顺序排列。
- 代码位置：`Sources/UI/EmbyHomeModelV3.swift` 中的 `reconcilePreferences`，以及 `Sources/UI/EmbyHomeMediaManagementOverlayV3.swift`。
- 根因：
  - 顺序：`reconcilePreferences` 以本地保存的顺序为准，Emby 新出现的库一律追加到末尾，不参考 `/Views` 返回的顺序。
  - 看不到（推测，待确认）：这个覆盖层是挂在首页上的，`List` 底部没有给底部 Dock 和 Home 指示条留出空间，所以排在最后的那一行被遮住，要往上拉过边界才露出来。
- 修法方向：
  - 新出现的库按它在 Emby 顺序里的相对位置插入。如果用户从没在 App 里手动排过序，就完全跟随 Emby 的顺序。
  - 打开覆盖层时隐藏 Dock，或者给 `List` 加上底部避让（Dock 契约见 `CONTRACTS.md`）。
- 负责人：Antigravity。等 `fix/library-ui` 合并之后，再从最新的 `main` 新建分支 `fix/media-management` 开工（两者都改了首页文件，同时做会冲突）。

## #8 首页下拉刷新过程中往上滑，页面底部背景花屏

- 现象（用户反馈，Build314）：首页按住往下拉、触发刷新后，在刷新还没结束时往上滑，整个页面底部的背景出现花屏，看起来像是别的画面“串”了进来；刷新结束后自动恢复。
- 可能相关的代码（尚未定位，下面只是排查起点）：
  - `Sources/UI/EmbyHomeRefreshControlStylerV3.swift`：给首页的 `UIRefreshControl` 设样式，并设了 `zPosition`。
  - `AdaptiveHeroNativeScrollObserver`（`Sources/UI/ImmersiveUIComponents.swift`）：用 `contentOffset.y + adjustedContentInset.top` 计算位移，但只监听 `contentOffset`。刷新时 `UIRefreshControl` 会改变 `adjustedContentInset.top`，这时计算出的位移可能是错的。
  - 首页轮播的底部纯色底和 Hero 拉伸（契约里的首页轮播一节，D030 / Build293）。
- 排查方法：在刷新进行中往上滑，对比位移日志与底部纯色底、Hero 遮罩的位置。
- 首页轮播是 🔒 冻结模块，修改前要在任务文件里说明原因。

## 仓库清理

- 删除没有被引用的旧视图：`Sources/UI/EmbyServerRootView.swift`、`EmbyServerRootViewV2.swift`，以及 `EmbyServerBrowseV3.swift` 中的 `V3EmbySearchView`。
- README 改为只写现状，历史版本记录移到 `docs/changelog/`。
- `project.mdklab.yml`、`project.kslab.yml` 的版本号仍是旧值，实验版本出包前要对齐。
- 约 500 个历史 `ci/buildNNN` 远端分支可以清理（只删 CI 控制分支，产品分支保留）。
- `docs/history/chat-exports`（12 MB）建议移出仓库；如果仓库是公开的，先检查其中有没有敏感信息。

## 产品方向（之后再做）

- 首页改为多个 Emby 服务器的聚合视图，去掉“服务器列表 → 进入某个服务器”的两级结构。
- 整体视觉设计的提升。
