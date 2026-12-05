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

## #3 音量 1% 微调回弹

- 代码位置：`Sources/UI/PlaybackGestureOverlay.swift` 中的 `finishAdjustment()`。
- 根因：拖动时 HUD 显示的是目标值，松手时却读取 `AVAudioSession.outputVolume`。MPVolumeView 的设置是异步生效的，而且系统音量在多数输出设备上会量化到 1/16 档，所以读回来的是旧值或量化后的值。
- 修法：
  - 松手时上报最后一次的目标值。
  - 需要 1% 精度时，用 MPV `volume` 属性的软件音量补足两档之间的细分；系统音量只走整档。
- 必须真机验证。

## #4 双击 Seek：秒数固定且低延迟

- 代码位置：`Sources/Player/MPVPlayerEngine.swift` 中的 `seek(to:direction:)`，以及 `PlayerController.seek(by:)`。
- 根因：
  - 模式是 `absolute+keyframes`，并且 `hr-seek=no`，落点只能是关键帧，所以秒数随机；还会吸附到“下一个关键帧”，前进时跳得更远。
  - 发出 seek 前要 `await` 关键帧探测和 `session.prioritizeSeek`，这两步都在增加延迟。
- 用户的用法：连续快速双击，每一下都要立刻看到画面。不能用“新请求丢弃旧请求”的精确 seek，也不能让每一下等待解码。
- 方向（待真机数据确定）：
  - 每次双击立即发出关键帧 seek，去掉发出前的两个 `await`（传输层优先级改为不等待的旁路调用）。
  - 位置按逻辑目标累加，不按关键帧落点累加。
  - 只有在关键帧偏差超过阈值、并且用户停手时，才做一次精确校准。校准期间画面停在关键帧那一帧、声音短暂中断，持续时间取决于 GOP 长度和分辨率。
  - 做成设置开关（快速 / 智能 / 精确），用 `MPVSeek` 日志在同一片源上量化对比。
- 这会修改契约 D004（已获用户授权，见 `CONTRACTS.md`）。必须真机验证。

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

## 仓库清理

- 删除没有被引用的旧视图：`Sources/UI/EmbyServerRootView.swift`、`EmbyServerRootViewV2.swift`，以及 `EmbyServerBrowseV3.swift` 中的 `V3EmbySearchView`。
- 删除 `.github/workflows/temp-*.yml`、`.github/scripts/temp-*.py`、`DELETE_THESE_FILES.txt` 和根目录的 `*-trigger.txt`。
- README 改为只写现状，历史版本记录移到 `docs/changelog/`。
- 统一版本号：`project.yml`、`project.mdklab.yml`、`project.kslab.yml` 和 `AppIdentity.swift` 目前不一致。
- 新建一个通用的出包 workflow：`workflow_dispatch` 可指定分支，版本号从 `project.yml` 读取。现在的 `build-unsigned-ipa.yml` 写死了 `CFBundleVersion == 69`，实际出包依赖每个 Build 单独建的 `ci/buildNNN` 分支，已有约 500 个远端分支。
- `docs/history/chat-exports`（12 MB）建议移出仓库；如果仓库是公开的，先检查其中有没有敏感信息。

## 产品方向（之后再做）

- 首页改为多个 Emby 服务器的聚合视图，去掉“服务器列表 → 进入某个服务器”的两级结构。
- 整体视觉设计的提升。
