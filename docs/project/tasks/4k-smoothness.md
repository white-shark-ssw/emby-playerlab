# 4K 片源掉帧（1x 偶发，长按 2x 明显）

- 目标：4K HEVC 片源 1x 播放流畅，长按 2x 不明显掉帧。
- 分支 / PR：`fix/4k-smoothness`
- Build / 版本：0.15.70 / 348（诊断包）；0.15.71 / 351；0.15.72 / 354；0.15.73 / 355；0.15.74 / 356
- 证据等级：355 真机 1x 通过（render 2.6–3.2 ms，voDrops 0）；356 待真机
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

## 351 真机结果
- 省算力渲染生效时每帧 2.1–3.7 ms（原 9.2–14 ms），渲染瓶颈解决；但续播起步时倍速计划没下发，1x 仍是原渲染（render 9.2 ms）→ 平时仍掉帧。
- 2x 时 `framedrop=decoder+vo` 下 decoderDrops 始终为 0，推进仍约 1.05x；且运行时改 `vd-lavc-framedrop` 会让解码器重启，切倍速瞬间出现上百条 HEVC "Could not find ref with POC"。已撤回（恢复 rate>2 才进 decoder-budgeted）。
- 结论：这台机器 VideoToolbox 解 4K HEVC 10bit 上限约 126 帧/秒，4K120 片源的 2x 属硬件上限。

## 354 改法
- 文件加载时就按 MPV 实测的宽高、container-fps 和当前倍速判断省算力渲染；换倍速、开关画质增强时重新判断。不再依赖 Emby 的帧率。

## 2x 处理（用户选 C，355）
- 按住期间照常 2x（声音 2x，画面能解多少是多少）；松手时若画面（time-pos）落后声音（audio-pts）超过 0.5 秒，按拖动进度条的关键帧路径直接 seek 到声音位置，不让画面一路追赶。
- 否决：A 不倍速提示、B 自动降到可解码倍速（4K120 只能约 1.05x）。

## 355 真机结果与 356 改法
- 1x：从起播即省算力渲染，voDrops=0。松手对齐生效（落后 3.2 s / 1.8 s，约 0.1 s 落地）。
- 松手后仍卡：用户开着画质增强，续播起步时没下发，第一次长按下发计划后增强生效（去色带 + ewa_lanczossharp），每帧 16–17 ms，每 5 秒丢 400+ 帧。
- 356：渲染量超过 4K60 时省算力渲染优先，画质增强不生效（ack 返回空，"超画"标记不显示）；两套设置先撤后开，各自基线不串。

## 下一步
请用户测 356：开着画质增强长按 2x 再松手，之后 1x 是否流畅（MPVRate render=budget、MPVFrameHealth voDrops）。
