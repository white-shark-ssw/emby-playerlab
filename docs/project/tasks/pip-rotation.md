# PiP 与旋转（BACKLOG #6 #5）

- 目标：#5 横竖屏切换时画面不再短暂出屏；#6 从 PiP 回到 App 不黑屏，PiP 中快进时画面与声音同步。以真机验收为准。
- 分支 / PR：`feat/pip-rotation`
- Build / 版本：Build308（#5）、Build312（#6 第一轮，0.15.41）、Build315（合入 main #297 + 快进误暂停第二轮，0.15.48）、Build317（GOP 预解码 + 返回回跳）、Build320
- 证据等级：IPA 已出（#5 Build308 run 47538377032；#6 Build312 run 47541421734）
- 负责人 / 工具：用户本人的 Claude

## 方案
- #5：`MPVSurfaceUIView` 给 CAMetalLayer 设 `contentsGravity = .resizeAspect`。旋转时 frame 立即变化而 drawable 要等 MoltenVK 下一帧才更新，默认 `.resize` 会拉伸旧画面。不碰 drawable / delegate（D006）。备选：旋转期间用 `presentationCoverView` 遮罩。
- #6（用户选定路线 B，保留 Build173 架构）：返回 App 时用 PiP layer 最后一帧盖住内联画面，直到 MPV 出新帧；PiP 内 seek 时 MPV 等 PiP 管线出新位置首帧后再一起继续。

## 进展与结论
- 读码发现：#6 的“返回时用 PiP 画面盖住、等 MPV 出帧再淡出”已经存在（`PlayerPiPSessionCoordinator` 的 visual bridge / return barrier），PiP seek 也已有 staging 机制。黑屏和卡住是这些流程某条路径失效，需真机日志定位后再改。
- 用户描述 #5：旋转中部分画面偏出屏幕，约 1 秒回正，不稳定复现。偏移 + 1 秒量级更像 MPV viewport 刷新滞后（RendererLayoutCoordinator 流程），`.resizeAspect` 可能只解决一部分，需看 Build308 日志。

- Build308 真机日志（#6）：
  - 返回 App：`vid` 恢复后约 2.5 秒才出首帧，接着 MPV 报 A/V desync 并丢帧追赶（用户看到的“掉帧 2 秒”），而且偏差会留到下一次 PiP，PiP 起点取的是视频位置，所以 PiP 声画差 1–2.7 秒（用户的“声画不同步”）。修法：恢复 `vid` 后对当前音频位置做一次 `absolute+exact` seek，等 playback-restart 后再交接。
  - PiP 快进偶发超高延迟：快速连点时，AVKit 的 setPlaying(false) 比 skip 回调早约 100 ms 到达，被当成真暂停。修法：系统暂停延后 150 ms 执行，skip 到达时取消。
  - 待观察：resync seek 期间桥接画面仍在走（无声），交接时会回跳一次，幅度见日志 `visual bridge final one-shot align driftMs`。

- Build312 真机：切回 App 掉帧已消失（resync seek 后 0.4–0.6 秒交接）。快进仍常被当成暂停：日志显示 AVKit 在我们交付 skip completion 的同一时刻发 setPlaying(false)，此时 MPV 还没落地。Build315 改为 waitingForLanding 期间一律忽略系统暂停，并 invalidatePlaybackState 让 AVKit 按钮状态回正。

- Build315 真机：误暂停已全部被忽略，但快进仍卡顿掉帧。日志里每次 visual commit 都在 90 ms 内，问题在显示层：PiP 时 MPV 只有音频，keyframes seek 精确落在目标点，PiP 只能从前一个关键帧送 ~80 个样本，由系统解码整段 GOP 才能出目标帧。Build317：PiP 中若前一关键帧更近，MPV 直接 seek 到该关键帧，PiP 走 optimistic 提交、无需预解码。
- Build315 竖屏返回：resync seek 用了 1.4 秒，桥接画面无声前跑后回跳 1.2 秒。Build317：resync 期间冻结桥接时钟，交接时再放开。

- Build317 真机：用户反馈“好太多了”。剩余：① 一次切回卡 5 秒：MPV 已出帧，但 drawable 仍是进 PiP 前的方向，布局 ack 超时，gate 一直 hold 到 barrier 超时；Build320 在 renderer 就绪 0.4 秒后 gate 仍未释放时立即走 replay 重试。② 快速连续快进偶发“有声音画面不动”：9/73 次关键帧查询超过 20 ms 预算，退回整 GOP 预解码；Build320 在 PiP 中把查询预算放宽到 150 ms。

## 否决过的方案
- BACKLOG 原方向“单解码器：libmpv render API → AVSampleBufferDisplayLayer”：render API 只有 OpenGL / SW，现为 gpu-next + Vulkan，等于重做播放核心；且 PiP 时 App 在后台，GPU 渲染大概率不被允许。

## 下一步
- 真机测 Build308 的 #5，附旋转时 `MPVSurface` 日志；同时录一次 PiP 内快进的 `PiPPipeline` / `MPVSeek` 日志，用于 #6。
