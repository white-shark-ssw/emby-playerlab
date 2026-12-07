# AI 字幕：手机本地语音识别 + 外文字幕翻译

- 目标：
  - 片子没有字幕时，在手机本地识别对白生成原文，再翻译成中文；
  - 片子只有外文文字字幕时，直接把它翻译成中文；
  - 字幕要领先播放进度准备好，看不出延迟；播 4K 时不能引起掉帧。
- 分支 / PR：`feat/ai-subtitles`
- Build / 版本：阶段 1 验证包 0.15.92 / Build384；第二包 0.15.93 / Build385；第三包 0.15.94 / Build386；第四包 0.15.95 / Build387；第五包 0.15.96 / Build388；第六包 0.15.97 / Build389
- 证据等级：Build384–387 真机已测（见下）；Build388 CI 自测见下
- 负责人 / 工具：同事的 Claude

## 用户已确定
- 入口：设置里有“自动生成 AI 字幕”开关，打开后遇到没有中文字幕的片子自动开始；字幕菜单里也能手动点“AI 字幕”。
- 显示：中文 / 原文 / 双语三种，随时切换。
- 识别：只在手机本地做，不上传音频。先支持中、粤、英、日、韩五种语言，同时留好加其他识别模型的扩展口。
- 翻译：DeepSeek（兼容 OpenAI 的接口）。
- 先做语音识别（用户的大部分片子没有字幕），外文字幕直接翻译排在后面，复用同一套翻译管线。
- 生成的字幕缓存在本地，重看直接用；上传回 Emby 放在最后。
- 暂不做：详情页“预生成字幕”；在线搜索现成字幕（用户的 Emby 没装字幕插件）。

## 方案
1. **翻译管线（所有来源共用）**
   - 输入：带时间轴的原文句子；输出：中文句子，按句子 id 对回原时间轴。
   - 按场景一次送 20–30 句，带上前后文；提示词里带 Emby 元数据（片名、简介、演员和角色名），保证人名译法统一。
   - 领先播放进度翻译。seek 后从新位置继续，已翻译的部分保留。
   - 设置页：服务商、密钥（存钥匙串，仓库里不出现任何密钥）、模型、测试按钮、token 用量。
2. **字幕来源**
   - **外挂文字字幕**（srt / ass / vtt）：#309 已经能拿到 Emby 地址，直接下载整个文件，一次性翻完。字幕文件不是媒体字节，可以走 Emby。
   - **内嵌文字字幕**：不能走 Emby 的提取接口。STRM 片源要由 Emby 读取视频文件才能提取，会让 NAS 从 115 拉流，违反硬约束。改由下面的“旁路读取器”在手机上解出字幕包。
   - **图片字幕**（PGS 等）：需要 OCR，不在本任务范围。
3. **旁路读取器（内嵌字幕和语音识别共用）**
   - 用 MPVKit 自带的 FFmpeg 另开一个只解音轨或字幕轨的读取器，数据来自当前播放的同一个 `PlaybackTransportContext` / Session Cache，不新建网络栈。
   - **低优先级消费者**：只读 MPV 已经缓存的字节范围，读不到就等。不能调用 `prioritizeSeek` / `prioritizeOffset` / `confirmConcretePlaybackByte`，也不能把读位置当作播放进度。Aether 接入时踩过这个坑：每次读都触发“播放字节确认”，导致 115/CDN 连接被反复取消重连（见 `aether-multi-engine-comparison.md` 的 Build219 结论）。
   - 字节位置只能来自 FFmpeg 真实的 read / seek 请求，禁止 `时间 / 时长 × 文件大小`。
   - 读取器只解码已选中的那一条流，并且始终跟在播放位置后面向前推进。
4. **本地语音识别**
   - 运行时：sherpa-onnx（ONNX Runtime）。最低系统版本不能高于 iOS 17.0，接入前先核实；sherpa-onnx 不带 FFmpeg，预期不会和 MPVKit 冲突。
   - 首个模型：SenseVoice-Small int8（`sherpa-onnx-sense-voice-zh-en-ja-ko-yue`，约 228 MB）。一个模型覆盖五种语言，能自动识别语种，输出逐字时间戳，官方实时率约 0.1。
   - 音频处理：16 kHz 单声道 PCM，用 VAD 按停顿切句后送识别。
   - **扩展口**：做一个“识别模型清单”，每项写明 id、显示名、支持的语言、文件列表和大小、下载地址、sherpa-onnx 的模型类型（senseVoice / whisper / paraformer 等）。运行时按清单创建识别器。选模型时：优先按 Emby 音轨的 Language 匹配，匹配不到用 SenseVoice 自动识别语种。以后加一种语言 = 在清单里加一项。
   - 模型首次使用时下载到 Application Support，不打进 IPA。设置里显示已下载的模型和占用空间，支持删除。
5. **显示**
   - 字幕菜单加一条“AI 字幕”，可在中文 / 原文 / 双语之间切换。
   - 实现方式二选一，开工后先验证：
     - A：生成本地 `.srt`，用 MPV `sub-add` 挂载，追加内容后 `sub-reload`。可以复用现有的字幕设置（大小、位置、延迟），但要验证 reload 时会不会闪。
     - B：在 MPV 画面上自己画一层字幕。逐句更新方便，但要自己适配字幕设置，画中画里也看不到。
6. **缓存**
   - 按 `itemId + mediaSourceId + 来源（字幕 index 或音轨 index）+ 模型 / 翻译版本` 存在本地，重看时直接加载，不再识别，也不再花 token。
   - 上传回 Emby 放在最后一步。Emby 是否有上传字幕的接口要先验证：Jellyfin 有 `POST /Videos/{id}/Subtitles`，Emby 尚未确认。
7. **生命周期**：旁路读取器、识别和翻译都归 PlayerController / 播放会话所有，不依赖 SwiftUI View。退出播放即停止；内存紧张时先停识别，不能影响播放。

## 阶段与验收
1. **旁路读取器（音频）+ 语音识别验证包**：在 4K 播放时识别接下来 5 分钟的音频，日志记录实时率、内存峰值和领先秒数，同时看 `MPVFrameHealth`。验收：实时率 ≤ 0.3，播放不新增丢帧，不出现内存警告，日志里看不到 Transport 被反复取消重连。不达标就停下来和用户讨论。
2. **语音识别正式版 + 翻译**：
   - 原文字幕领先播放生成，接上 DeepSeek 翻译；
   - 完成设置页、本地缓存、中文 / 原文 / 双语三种显示，以及自动 / 手动入口（自动入口在“没有中文字幕”时触发）。
   - 验收：没有字幕的日语或英语片能出中文和双语字幕；seek 和拖动进度条后，字幕能重新跟上；重看时直接读缓存。
3. **外文字幕翻译**：先做外挂文字字幕（整个文件一次性翻完），再做内嵌文字字幕（复用旁路读取器）。验收：带英文或日文字幕、没有中文的片子能出中文。
4. **上传回 Emby**（最后做，先验证接口）。

## 进展与结论
- **sherpa-onnx 接入（2026-12-06 核实）**：用本地 SwiftPM 包 `Packages/SherpaOnnxKit`，引用官方 v2.0.3 静态 xcframework（对象 minos 13.0）+ 它构建时用的 onnxruntime 1.28.2 静态 xcframework（minos 13.0）。上游 Package.swift 依赖的 onnxruntime-libs 1.28.1 二进制是 minos 15.1，会让 App 超过 iOS 15.0，所以没用上游包。两个库都不含 FFmpeg；与 MPVKit 1.0.0 全部静态库比对导出符号，除 libc++ 模板实例外无重名。Swift 侧直接调 C API（`SherpaOnnxC`），没有拷官方 2700 行的封装。
- **旁路读取器**：`UnifiedMediaTransportSession.readCachedPassively` 只在 Session Cache 的存储上等字节（`readWhenAvailable`），不登记需求、不补洞、不调 prioritize / confirm。FFmpeg AVIO 的 seek 只改游标；开局 seek 用 `av_seek_frame(-1, …)` 走容器索引。播放位置跳变（>5 s）就从新位置重开一轮；播放超过读取器 3 s 视为跟不上，结束并记录。
- Build384 CI 通过（run 47657227181）：sherpa-onnx / onnxruntime 静态链进主程序，MinOS 审计 15.0 通过，IPA 约 28 MB（原 17 MB）。
- **Build384 真机（2026-12-06 14:03，用户和同事看过日志）**：cache-only-passive 正常，识别期间 Transport 没有反复取消重连；解码 + VAD 实时率 0.02。问题：SenseVoice 加载后 footprint 677→1089 MB（+412 MB，模型文件 228 MB），出现 memory-warning；识别启动在默认中文配音轨，4 秒后切到英语原声没有跟随；片头 48 秒都是配乐，segments=0，没有 ASR 实时率数据。14:04 前后的 66 帧丢帧发生在识别停止之后，与识别无关。
- **Build385 调整（用户已确认范围）**：ORT 关 CPU arena 和 memory pattern（经 sherpa-onnx 的 provider 配置文件 `cpu:<path>`，键 `EnableCpuMemArena=0`、`EnableMemPattern=0`）；日志记加载前 / 加载后 / 识别峰值，以及 `os_proc_available_memory()`、footprint、模型是否已加载（memory-warning 时、每句、每 30 秒汇总）；`aid` 变化时丢弃旧窗口在新音轨上重开（模型复用）；设置里可指定起始时间，播放走到该点才开始识别。
- **Build385 真机（14:38）**：memory-warning 时 footprint 1294 MB、availableMB 2081，离上限很远，按警告停止是误判；关 arena / mempattern 后模型成本 412→355 MB；音轨跟随、停止后释放模型正常。两次警告都出现在启动后约 1 秒冲读 120–140 MB 之后，怀疑磁盘读取造成系统级内存压力。seek 后没重启：Build385 窗口一结束（含警告停止）工作线程就退出，只有窗口进行中的跳转会重开。
- **Build386 调整（用户已确认）**：停止条件改为 availableMB < 600，memory-warning 只记日志；窗口结束后（完成、跟不上、打开失败）挂起等下一次 seek 或换音轨再重开；读取器匀速领先：最多领先播放 60 秒，建立领先时最多 3 倍速，日志每 10 秒一行 `mem`（availableMB、footprint、读取器领先、累计读取 MB）。
- **Build386 真机（15:07，续播起点约 884 s）**：pacing 生效，整场没有 memory-warning。缺陷：读取器没 seek 到窗口起点（seek=0 byte=32307624），一直等文件开头的未缓存数据，segments=0。原因（对照 FFmpeg 8.0 源码）：`av_seek_frame(-1)` 用 `av_find_default_stream_index`，它给未 discard 的流加 200 分，于是选中了音轨；MKV Cues 通常只索引视频，`matroska_read_seek` 失败后退回 generic seek，从第一个 Cluster 往后读。另外 modelCost=667 不可信，因为加载期间播放器自身也在涨内存。
- **Build387 调整**：seek 显式用视频流（没有视频才用音轨）的容器索引，日志记 seekTarget、seekStream、indexEntries、seekStatus、landedByte，首段音频记时间和字节；seek 失败就结束窗口，不再从头等。模型改为开局 10 秒、播放稳定后再加载。5.1 等含中置声道的音轨下混为 FC 2/3 + FL/FR 各 1/6，环绕和 LFE 不计入，避免音乐压住对白。识别取的是解码后的原始音轨，与设备音量无关。
- **Build387 真机**：落点错误。landedByte=1,300,871,163，而 MPV 在 1098 s 真实读的是 2,685,475,692；indexEntries=293 只覆盖约 9 分钟（Cues 不全）。另外 FFmpeg 的 MKV 按字节 seek 不重置解析状态，`matroska_resync` 会跳回旧位置，所以按字节 seek 本身也不可靠。
- **Build388 调整（用户指定）**：
  - 起点：`MPVUnifiedStreamBridge` 记录 MPV 真实读过的字节（`PlaybackReadTrace`：每次跳读的首个读、顺序读每 4 MB 一个，最多 512 个），旁路读取器从这些字节往回找 Cluster（1F43B675 + 合法 size + E7 时间戳），取时间不晚于目标的最新一个，再按 Cluster size 逐个前移到目标前最后一个 Cluster；把文件头 [0, 第一个 Cluster) 和该 Cluster 之后的字节拼成一个只顺序读的输入交给 FFmpeg，读到的第一个音频包 pts 做校验（早于目标 >30 s 或晚于目标 >2 s 就停止并记原因）。MKV 不再用 Cues；非 MKV 仍用容器索引。
  - 快速失败：任何缓存等待超过 5 秒（`OnePlayer.AISubtitles.MaxCacheWaitSeconds` 可改）就结束本轮，原因写进 outcome（header-not-cached、seek-landed-outside-cache、no-mpv-read-near-window、cache-wait-timeout 等）。读取器不读过 MPV 最新顺序读的前沿，避免把“MPV 还没读到”误判成超时。
  - 日志：seek 前 `seek begin`、seek 后 `seek end`（方法、候选数、Cluster 字节和时间、首个音频 pts / 字节、误差）；每轮一行 `PlaybackASR summary`（verdict=PASS/FAIL/INTERRUPTED、原因、segments、RTF、asrRTF、平均 / 最小领先、最低 availableMB、memoryWarnings、seek 误差）和一行 `texts`（前 10 句）。
  - CI 自测：`ASR Self-Test` workflow（macOS runner），`say` + ffmpeg 合成 15 分钟 MKV（5.1 AC-3 对白在中置 + 响亮音乐，另一条立体声 AAC 不同对白，前 20 s 无对白，Cues 在尾部），在模拟器里用真实的 PlaybackASRProbe / 旁路读取器 / VAD / SenseVoice 跑 7 个场景；测试装置模拟 MPV 的读取和 Session Cache。workflow 进 main 之前，推送到 `feat/ai-subtitles` 时自动跑（合并时去掉 push 触发）。不通过不出包。
- **CI 自测结果（run 47671393455，commit edcd69d2）**：7/7 通过。落点误差 -0.41～0.84 s，识别文本与 say 原文的词级相似度 0.89–0.95，模拟器 RTF 0.06–0.13；缓存被清掉的场景 4.1 s 内以 seek-landed-outside-cache 放弃，缓存缺口场景等满 5.0 s 以 cache-wait-timeout 结束。第一轮自测（run 47669635676）抓到的缺陷：MPV seek 后的首个读位置前面没有缓存，只往回找 Cluster 会失败，已改为往回找不到时从该位置往后找。
- **Build388 真机（16:53 日志）**：定位失败 no-mpv-read-near-window，退回文件头 Cluster。原因：MPV 的读取前沿比播放位置领先约 90 秒（BufferTimeline forwardPlayable=90），旧逻辑只试最新 24 个锚点，它们对应约 1360–1390 s，全都晚于窗口起点 1298.68。注意 PlaybackByteAuthority 的 mediaPosition 是读取时的播放时钟，不是那段字节的媒体时间，相差约 90 秒，不能拿它当锚点时间。
- **Build389 调整（用户指定）**：
  - 定位：全部锚点按字节排序，用 Cluster 时间戳二分查找“时间不晚于窗口起点”的最近锚点，再按 Cluster 往后走到窗口起点；落点比窗口早 30 s 以上直接失败，不从文件头解码。
  - 失败后 3 秒自动重试（seek / 换音轨立即重试）；窗口识别完从解码终点接着识别下一窗口；模型加载前只等 3 秒。
  - 屏幕调试叠加层（设置 → AI 字幕 → 屏幕调试信息，默认开）：左上角显示阶段、句数和领先秒数，失败时显示红字原因；识别原文直接显示为字幕。
  - 日志回放测试：`extract_replay.py` 从播放日志提取 MPV 读取段、窗口起点和文件几何，生成 `Tests/ASRSelfTest/Replays/*.json`；`ReplayHarness` 合成 Cluster 头，喂给真实的 `PlaybackReadTrace` 和 `locateCluster`。CI 自测里最先跑，不通过不出包。每份暴露新问题的日志都要加一份。用户提到的 14:03 / 14:38 / 15:23 三份日志本会话没有，待补。
- **Build389 真机（17:38 日志）**：阶段 1 基本通过。asrRTF 0.025–0.033，领先均值 44 s、之后稳定在 60 s 上限，无新增丢帧、memoryWarnings=0、minAvailableMB=1590，落点误差 -0.23 s / -0.01 s。问题：英语音轨按 auto 识别出“おら。”“二かみラこれどういう…”等错语种句子和只有标点的句子；17:41:01 拖到 1685 s（在已识别的 1481.9–1694.8 内）仍被作废重开，1685–1694 识别两遍、领先从约 12 s 掉到 4 s；模型释放后 footprint 1315 MB（开始约 622 MB）。代码里 MPV 的 demuxer-max-bytes=512 MiB、back-bytes=128 MiB，合计上限约 640 MB，和这次增长量相当，应是有上限的缓存。
- **Build390 调整（阶段 2，用户指定）**：
  - 语言：音轨有 Language 时 SenseVoice 固定该语言（zh/en/ja/ko/yue），没有才 auto；只有标点或空白的句子丢弃。
  - 已识别区间表（`PlaybackASRTranscript`，每条音轨 × 模型 × 语言一份）：句子、已覆盖的时间段、各翻译版本的译文，按 itemId + mediaSourceId + 音轨 ff-index + 模型 + 语言存到 Application Support/OnePlayer/AISubtitles/。VAD 有句子没结束时覆盖区间不前进，所以区间只包含已识别完的时间。
  - 拖动（`PlaybackASRJumpDecision`）：落在当前一轮已解码的范围内（含往回拖）就继续，不重开读取器；落在别的已覆盖区间就从那个区间的前沿开始；都不在就从新位置开始。读取器跑进较早的覆盖区间时直接跳到它的前沿（outcome=joined-covered）。前沿比播放领先超过 60 s 时只等、不读；缓存覆盖到片尾就不加载模型。
  - 翻译（`AISubtitleTranslator`，OpenAI 兼容，默认 DeepSeek `https://api.deepseek.com`、模型 `deepseek-flash`；DeepSeek 默认开思考模式，请求里关掉）：从播放位置起取未翻译的句子，遇到 20 s 以上的空档算换场景就截断，攒够 20 句、或第一句离播放不到 25 s、或场景结束就发，一批最多 30 句；带前 5 句（含已有译文）和后 3 句作上下文；system prompt 带片名、年份、简介、“演员 饰 角色”表（剧集取剧的演员表）；返回 `{"items":[{"id","zh"}]}` 按 id（句子起点毫秒）回填，模型漏掉的句子记空串、显示原文，不反复重发。译文按“模型|提示词版本”存，换模型不会混用。
  - 入口：设置 → AI 字幕：自动生成开关（片源没有中文字幕轨时自动启动）、显示方式（中文 / 原文 / 双语，默认双语）、翻译地址 / 模型 / API Key（只存钥匙串）、测试按钮、累计 token。播放器字幕菜单新增“AI 字幕”子菜单：中文 / 原文 / 双语 / 关闭（关闭只对本次播放生效）。
  - 显示：默认方案 B（自绘 SwiftUI 层，0.25 s 刷新，读区间表）。方案 A（写 SRT + MPV `sub-add` / `sub-reload`）做成“用 MPV 字幕轨显示（对比测试）”开关，日志 `AISubtitleTrack reload` 记每次重载耗时。选 B 的理由：mpv 的 sub-reload 是卸载再重新加载整条字幕轨，每来一句或一批译文就重载一次，当前那句会断一下，轨道 id 也会变；B 不碰 MPV 字幕轨，也不和用户选的外挂字幕抢轨道。A 是否真的闪还没在真机上看过，留给用户对比。
  - CI：回放加入 17:38 日志（5 个定位用例 + 1 个“拖回旧区间从前沿开始”）和 7 个拖动判定用例（区间内 / 区间外 / 往回拖 / 拖到旧区间 / 拖到所有区间之前 / 切回有缓存的音轨 / 定位中抖动）；模拟器自测加 test8（区间内拖动不重开）、test9（拖回旧区间从前沿接着识别）、test10（分批、解析、上下文、缓存往返）、test11（连续识别 11 分钟 footprint 不再上涨）。
- **Build390 CI（commit b42dde50）**：回放 16/16（9 个定位 + 7 个拖动判定），自测 11/11（run 47686535027）。11 分钟连续识别 footprint 312→318 MB 走平（模拟器里没有 MPV，demuxer 缓存要看真机）。第一轮自测（run 47682703159）抓到：起点在模型加载（约 4 s）之前算好，第一轮一开始就落后播放；已改为加载后重新计算。IPA sha256 2f7857f7…。
- **Build390 真机（12-07 05:29 日志）**：缓存命中（英语轨读回 69 句，从 2598.8 接着识别），10 次快进全部 continue、领先约 50 s，翻译 6 批全成功（1–1.5 s、约 800 tokens/批）。问题：开着方案 A 时用户选外挂字幕，`writeAISubtitleTrack` 重载后读 `sid` 把用户的外挂轨当成 AI 轨去 sub-reload，轨道编号 3→11 一路涨，用户再选失败（succeeded=false），菜单勾选错乱。
- **Build391 调整（用户确认）**：删掉方案 A（定论：只用自绘层，它不碰 MPV 字幕轨，可与自带字幕同时显示）。字幕菜单分两组：自带字幕 / “AI 字幕：<状态>”（关闭 / 中文 / 原文 / 双语）。播放器字幕设置面板加 AI 字幕区：状态“已开启 · 双语”（用户不要句数）、模式按钮、大小、双语原文大小、垂直位置、背景深浅，各自记住。自带字幕显示时（观察 `sid`）AI 字幕自动排在它上方。“识别验证”改名为“每次播放都识别（测试）”放到调试区。翻译提前量 25→45 s。用户同意这次不跑模拟器自测（识别链路没改），只跑回放 + 编译。
- **Build391 真机（12-07 06:22 日志 + EX 录屏）**：英语、韩语准确，日语很差。原因：那部日语片音轨标签是 eng，Build390 起按标签强制 SenseVoice 语言，日语被当英语识别成 “Yeah.” 之类。用户要求：普通字幕和 AI 字幕完全独立（可以重叠，不自动避让）；菜单照 EX：“AI 字幕 · 双语”一行，点开系统二级菜单 原文 / 双语 / 中文 / 关闭；缓存管理里能清理 AI 字幕缓存。
- **Build392 调整**：语言改为“先检测再锁定”——新音轨先用 auto 识别，满 6 句（每句 ≥1 s）后按时长投票：音轨标签语言占一半以上就用标签，否则第一名占 70% 以上（或满 20 句时过半）就锁定，然后按该语言重载模型（outcome=language-detected），检测结果存进字幕缓存，重播不再检测。缓存键里的语言改成 “detect” 或用户手选的语言。字幕设置面板 AI 区加“识别语言”（自动检测 / 日 / 英 / 韩 / 中 / 粤，只对当前这一集生效，改了立即重新开始）。去掉“自带字幕显示时 AI 上移”。缓存管理加“AI 字幕缓存”（大小 + 清除）。回放程序加 4 个语言判定用例。
- **Build392 真机（12-07 06:52 日志）**：日语片 6 句后检测为 ja（标签 en），之后强制 ja；73 批翻译 1 批空。用户反馈部分词翻译不准，日志没记译文无法逐句判断；识别原文本身有不少同音错字（如“沈音”“ちオち音”）。用户否决让用户填“补充要求 / 术语表”（太难用），也不要换 v4-pro。
- **Build393 调整**：提示词 p2（按读音和上下文纠正识别错字、语气词简短、称呼按关系、如实翻译不回避）；自动术语表：模型每批返回 `terms`，存进字幕缓存（每个翻译版本最多 80 条，先定的不改），后续批次带上；前文 5→8 句；元数据加 Emby 类型和标签；日志逐句 `AITranslate line src/zh`。AI 字幕背景默认 0（用户确认现有阴影看得清，不加描边），垂直位置改 0–100（0 贴底边、100 贴顶边，alignmentGuide 实现），键名换新以用新默认。
- **Build395 加“AI 描边”**：用户随后要求在设置里加描边（亮画面防看不清）。字幕设置面板 0–3 pt，默认关，用 8 个偏移的黑色副本实现。Build394 被其他线程占用，故用 395。 同包据 Build393 真机日志：翻译几乎每批 1 句（识别最多领先 60 s，45 s 的提前量形同每句即发，68 句用 4.3 万 tokens），提前量改 20 s；术语表只收人名、称呼、地名（“マイクロコスプレ”被误译后锁定）；提示词 p3；格式错误时日志带返回内容前 160 字。 同包加“边翻边改”（用户同意，替代整段修订）：前文里还没播到的已译句标 revisable，模型可在 revise 里改正，不多发请求。顺带：长按倍速标识移到顶部缩放标识的位置，缩小 20%（用户要求）。
- **Build397 日语专用识别**：用户选 ReazonSpeech（sherpa-onnx-zipformer-ja-reazonspeech-2024-08-01，int8 共约 153 MB，HF csukuangfj/reazonspeech-k2-v2，可选下载）。SenseVoice 先自动检测语言，定为日语且已下载 ReazonSpeech 时换用它，转写和缓存单独存（模型 id 不同），没下载就继续用 SenseVoice。Linux 上用同版本 sherpa-onnx 2.0.3 实测 5 条官方样例全部正确、RTF 约 0.02、无标点。Silero VAD（629 KB）内置进 App（Resources/），不再需要下载。
- **Build398 加 Parakeet 0.6B 日语（可选，高内存）**：Linux 对比 150 句×2（电视对白 / CV 朗读 CER）：SenseVoice 25.5%/9.3%，ReazonSpeech 5.9%/7.5%，Parakeet 9.4%/6.9%；Parakeet 慢约 4 倍、多约 550 MB。已安装时优先 Parakeet（可用内存 ≥1600 MB 才用），否则 ReazonSpeech；每种语言每次播放只选一次，避免来回换。Build397 真机：ReazonSpeech 加载约 180–230 MB、asrRTF 0.006–0.011；“滑りはよくなったかな”被识别成“生理は…”，是识别错。 Build397 模拟器自测 test4/5/9 失败：自 Build392 起首段识别会因“检测到语言”提前结束一次，这几项测拖动和切音轨，改为固定识别语言 en。
- **Build400 设置改版（参照 Rex，用户 08:30 要求并入）**：总开关“启用 AI 字幕”（关掉隐藏字幕菜单入口、不自动生成）；语音转字幕 → 语言列表 → 每种语言的模型（下载/删除，高内存标注）；字幕翻译：使用 AI 翻译开关、服务商预设 DeepSeek / 豆包（方舟 api/v3，thinking 关）/ 自定义（可贴完整 chat/completions 地址），每个服务商单独存 Key，模型从 /models 拉取或手动输入（v4-pro 列出由用户选）；翻译规则：默认 / 贴近原文 / 成人影片 / 简洁 + 自定义（输出格式固定追加，默认规则沿用原缓存版本）；用量按模型统计含次数。
- **发布前自检清单**：从 0 播（含无对白片头）= CI test1；续播 / 从中间开始 = CI test2 + test3（部分缓存）；拖动进度条 = CI test5（中途 seek 重开）+ 代码按播放跳变 >5 s 重开；切音轨 = CI test4；缓存被清掉 / 缓存缺口 = CI test6 / test7（限时放弃并给原因）；4K120 = CI 不覆盖，只靠 pacing + MPV 前沿限制和真机日志的 availableMB / MPVFrameHealth。
- **暂不做，等 Build385 数据由用户决定**：收小 MPV demuxer-max-bytes / back-bytes（涉及 seek 契约）、increased-memory-limit 权限、内存警告后卸载模型稍后重载。备选（未提给用户）：ORT `session.disable_prepacking` 可能进一步降低 int8 权重的加载占用。
- 阶段 1 入口：设置 → AI 字幕 → “播放时运行识别验证”，模型在同页手动下载（hf-mirror 优先，再 huggingface；VAD 走 GitHub Release），下载后校验大小和 SHA-256。日志类别 `PlaybackASR`，每句一行（原文、实时率、领先秒数、内存），每 30 秒和结束各一行汇总。

## 否决过的方案
- 在 Emby 服务器端生成字幕：要先通过 STRM 把整片拉到 NAS，违反硬约束，也做不到实时。
- 每种语言一个识别模型（Rex 的做法）：体积大，SenseVoice 一个模型就能覆盖主要语言。
- 手机本地跑大语言模型做翻译：质量差，还会和 4K 解码抢资源。
- iOS 系统翻译（Translation 框架）：需要 iOS 18，用户设备是 iOS 17.0。
- 云端语音识别：用户要求只做本地识别。
- 用 Emby 接口提取内嵌字幕：STRM 片源会让 NAS 拉流。

## 下一步
Build390 真机验收：在设置里填 DeepSeek Key、点“测试翻译”，然后播一部没有中文字幕的英语片 1–2 分钟，看屏幕上是否出中文 / 双语字幕；拖动一次（区间内 / 区间外各一次）看叠加层领先秒数和日志 `jump ... action=`；连续播 10 分钟以上看 `mem` 行 footprint 是否走平。
- **Build402（0.16.6）**：据 Build398/400 日志（760–798 s 无切句、轻声误听，翻译每批 1 句无上下文）：Silero VAD 阈值 0.5→0.35、最短语音 0.25→0.15 s，每句前补 0.2 s、后补 0.15 s（不与上一句重叠），每轮记录 `vad segments= speechS=`；提示词 p4 规则 2 加“字面与场景对不上就按近音词纠正”。用户要求：进度条上方显示“识别模型 · 翻译模型”；字幕菜单 AI 字幕下加“语音模型”二级菜单（自动 / 已下载模型，全局记住，切换即重启识别）；设置加“缓存 AI 字幕”开关（关 = 不读不写磁盘缓存）。Build401 被旋转线程占用。
- **Build404（0.16.7）**：Build402 真机：切句多了，但 0.3 s 停顿不再断句（753–761 s 三句并一句），误听依旧（今シーズン、靴）。用户选 1+2+3：① 双模型交叉校对（设置开关，默认开）：专用模型识别的每句再用 SenseVoice（锁定语言）听一遍，不同则存为 alt，翻译收到 text+alt（提示词 p5 规则 8）；可用内存需 ≥ 停止线 + 700 MB，否则跳过并记日志。③ VAD 最长 5 s、停顿 0.2 s。② anime-whisper（litagin，MIT）已转成 sherpa whisper int8（编码器 668 MB + 解码器 315 MB），Linux 实测：sherpa 默认只补 10 s 静音时 CV CER 21%（结尾重复、错字），补满 30 s 时 11%（HF 原版 4 句全对）但 RTF 0.96，手机跟不上，暂不接入。
- **Build405（0.16.8）**：Build404 真机：SenseVoice 有时听对（16:39 たらせる、10:51 沈），但 deepseek-flash（不思考）仍照主模型直译，瓶颈转到翻译判断。用户要求：交叉校对改为播放器手动多选（设置开关删除）——“语音模型”分主模型单选 + 校对模型多选（iOS 16+ 勾选不关菜单），每个校对模型按 loadedMB（SenseVoice 390 / Reazon 300 / Parakeet 700）+ 300 MB 余量判断能否加载，放不下的在标识里注明；alt 改为数组（提示词 p6）。翻译“思考”档位：DeepSeek 关/低/高/最高、豆包 关/低/中/高（thinking enabled + reasoning_effort，各服务商分开记），设置页和播放器菜单（AI 字幕与语音模型之间）都能改，译文按档位分开缓存，开思考时请求超时 120 s。豆包模型列表：方舟没有 API Key 可用的 /models，失败时列出内置常用模型。
- **Build407（0.16.9）**：Build405 真机勾选任一校对模型立即闪退（还没开始识别）；去掉校对项的 keepsMenuPresented 和 handler 里改 action.state，菜单每勾一次就关闭。问题说明文档已给用户转给其他工具参考（云端识别、CoreML whisper、语音增强、N-best、热词、两步翻译）。
- **Build409（0.17.0）**：采纳用户与 neon 讨论的零成本项：翻译附带日语假名读音（系统 CFStringTokenizer，提示词 p7 规则 9：意思对不上以读音为准）；DeepSeek 不思考时温度 1.3→0.5；识别前把低于 -26 dBFS 的句子抬到约 -20 dBFS（最多 18 dB，峰值 ≤0.95，日志 gain=）。用户否决云端转写（成本）。下一步：WhisperKit + CoreML（kotoba-whisper 现成，anime-whisper 需在 macOS runner 转换），需把最低系统提到 iOS 16。Build408 被其他线程占用。
- **Build410–414（否决）**：试了 WhisperKit 1.1.1 + Kotoba-Whisper v2.2 CoreML（yslinear 转换，fp16 约 1.5 GB，需 iOS 16）。真机 iPhone 15 Pro Max：神经引擎首次编译 463 s，换 IPA 后又要 630 s；每句编码 52–99 s（解码 <0.5 s），完全跟不上；GPU 加载 16 s 但占内存约 1.3 GB（app 总占用 1.95 GB）。anime-whisper 同结构，macOS runner 转换也失败。用户选择放弃此路线。
- **Build415（0.17.4）**：撤回 WhisperKit / Kotoba / 转换 workflow，最低系统回到 iOS 15。保留：≥50 MB 模型文件下载前对各源取前 4 MB 测速排序（用户在国外 hf-mirror 很慢，日志 `source-rank`）；启动时删掉目录里已不在模型目录表中的模型文件夹（清理 1.5 GB Kotoba）。
- **Build416（0.17.5）**：用户在 10:51 / 第 16 分钟两句上对比多模型多档位：只有 deepseek-v4-pro 思考低档译对口水那句（7 句 49 s，5.4k 思考 token，太慢）；ReazonSpeech 也听成 つま（但听出 垂らせる）。用户选：只做降噪 + 领先 80 s（不做两段式翻译）。新增：GTCRN 降噪（内置 0.5 MB，语音模型菜单“去除背景声”开关，先降噪后增益，结果按 `<模型>+gtcrn` 单独缓存，日志 denoiseMs）；识别最多领先 80 s；DeepSeek 云端语音识别（`/v1/tools/asr`，0.78 元/音频小时，用翻译的 DeepSeek Key，每句一请求，菜单主模型/校对模型可选，不参与自动挑选，语言按文字脚本判定）。
- **Build417（0.17.6）**：收尾。用户结论：识别仍有少量不准，接受现状。设置页三段说明精简（补云端识别 / 降噪，去掉内部数字和“只读缓存不联网”）；“屏幕调试信息”默认关；菜单“去除背景声”；去掉 ASR 自测的临时 push 触发。保留：调试开关、缓存开关、主模型记住上次选择（自动模式日语仍 Parakeet 优先）、进度条上方模型标签（AI 字幕运行时显示）。
