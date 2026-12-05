# PiP 与旋转（BACKLOG #6 #5）

- 目标：#5 横竖屏切换时画面不再短暂出屏；#6 从 PiP 回到 App 不黑屏，PiP 中快进时画面与声音同步。以真机验收为准。
- 分支 / PR：`feat/pip-rotation`
- Build / 版本：Build308 / 0.15.41（#5 先单独出包）
- 证据等级：IPA 已出（#5，Build308，Actions run 47538377032）
- 负责人 / 工具：用户本人的 Claude

## 方案
- #5：`MPVSurfaceUIView` 给 CAMetalLayer 设 `contentsGravity = .resizeAspect`。旋转时 frame 立即变化而 drawable 要等 MoltenVK 下一帧才更新，默认 `.resize` 会拉伸旧画面。不碰 drawable / delegate（D006）。备选：旋转期间用 `presentationCoverView` 遮罩。
- #6（用户选定路线 B，保留 Build173 架构）：返回 App 时用 PiP layer 最后一帧盖住内联画面，直到 MPV 出新帧；PiP 内 seek 时 MPV 等 PiP 管线出新位置首帧后再一起继续。

## 进展与结论
- 读码发现：#6 的“返回时用 PiP 画面盖住、等 MPV 出帧再淡出”已经存在（`PlayerPiPSessionCoordinator` 的 visual bridge / return barrier），PiP seek 也已有 staging 机制。黑屏和卡住是这些流程某条路径失效，需真机日志定位后再改。
- 用户描述 #5：旋转中部分画面偏出屏幕，约 1 秒回正，不稳定复现。偏移 + 1 秒量级更像 MPV viewport 刷新滞后（RendererLayoutCoordinator 流程），`.resizeAspect` 可能只解决一部分，需看 Build308 日志。

## 否决过的方案
- BACKLOG 原方向“单解码器：libmpv render API → AVSampleBufferDisplayLayer”：render API 只有 OpenGL / SW，现为 gpu-next + Vulkan，等于重做播放核心；且 PiP 时 App 在后台，GPU 渲染大概率不被允许。

## 下一步
- 真机测 Build308 的 #5，附旋转时 `MPVSurface` 日志；同时录一次 PiP 内快进的 `PiPPipeline` / `MPVSeek` 日志，用于 #6。
