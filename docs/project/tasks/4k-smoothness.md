# 4K 片源掉帧（1x 偶发，长按 2x 明显）

- 目标：4K HEVC 片源 1x 播放流畅，长按 2x 不明显掉帧。
- 分支 / PR：`fix/4k-smoothness`
- Build / 版本：0.15.70 / 348（诊断包）；0.15.71 / 351（修复）
- 证据等级：348 诊断已拿到日志；351 修复待真机
- 负责人 / 工具：用户本人的 Claude

## 已知证据（2026-12-06 日志，泰坦尼克号 4K mkv，3840x2160 HEVC，约 18.7 Mbps）
- 网络不是瓶颈：全程前向缓冲约 90 秒，没有 starving / emergency。
- 2x 期间 MPV 报 "Audio/Video desynchronisation detected"，画面位置只按约 1x 推进：视频解码 + 渲染跟不上 2 倍帧数。
- 起播 4 秒内 VO 丢帧 141（每秒约 35），推进速率 0.88。
- Emby 报的 sourceFPS=120（AverageFrameRate），可疑；倍速策略用它判断，需和 MPV 的 container-fps / estimated-vf-fps 对照。
- 日志里没有 HDR 参数和渲染耗时，无法区分瓶颈在 VideoToolbox 解码、VT→Vulkan 互操作，还是 gpu-next 着色（HDR 色调映射 / 峰值检测、缩放）。

## 诊断包内容
- `MPVVideoParams`：首个样本记录 hwdec、container/estimated fps、解码与输出视频参数（是否 HDR / PQ / DV）。
- `MPVFrameHealth`：每 5 秒记录 speed、实际推进、VO / 解码丢帧、avsync、估计帧率、每帧着色总耗时和最重的 3 个 pass。

## 348 诊断结论（同片源，确认为 120 帧 4K SDR HEVC Main10）
- 1x：解码跟得上（estimatedFPS 120、解码丢帧 0），但 gpu-next 每帧着色 9.5–14 ms（lanczos 色度放大 + hermite 两遍缩小），超过 120 Hz 的 8.3 ms 预算，每秒约 65 帧被 VO 丢掉 → 抖。耗时随时间上升（发热降频）。
- 2x：需要 240 帧/秒，VideoToolbox 只解得出约 130 帧/秒，视频实际只按 1.08x 推进，音画差距涨到 14.5 秒。

## 351 改法
- 每秒渲染像素超过 4K60 时切到省算力渲染：scale/dscale/cscale=bilinear，关闭 correct/linear-downscaling、sigmoid-upscaling（开了画质增强时不切）。
- 解码需求超过屏幕刷新率时（rate>1 即可，原来要求 >2），framedrop=decoder+vo + vd-lavc-framedrop=nonref，让解码按需跳过非参考帧，保住音画同步。
- 保留 348 的 MPVFrameHealth 诊断，用来验证。

## 下一步
请用户用同一片源测 351：1x 是否流畅、长按 2x 是否同步；导出日志看 MPVFrameHealth 的 voDrops / avsync / render avgMs。
