# OnePlayer 行为契约

已经过真机验收、不应被无关改动破坏的行为。🔒 表示冻结：改动前先说明原因，用户明确要求即视为授权，改完在同一个 PR 里更新本文件。

每条只写结论。来龙去脉见 `docs/archive/project-2026-10/TECHNICAL_DECISIONS.md`（Dxxx 编号与旧文档对应）。

## 播放核心 🔒

- 媒体链路是客户端直连：Emby / STRM → 302 → 115/CDN → iPhone，NAS 不中转字节。（D001）
- 播放器真实的字节需求 / HTTP Range 是传输层唯一的位置依据。（D002）
- 302、Range/206、缓存、需求调度都放在引擎下层的 UnifiedTransport / Session Cache 里，不按引擎各写一套，也不由 UI 持有。（D003）
- MPV 是默认引擎；MDK、Aether 只能手动选择，不做自动回退。（D005）
- UIKit 可以管宿主视图几何，但不接管 MoltenVK/MPV 的 `CAMetalLayer` delegate、drawable 或 swapchain。（D006）
- 必须保持：Emby 进度 / Resume 同步，异常短片和提前 EOF 的容错，播放诊断日志。
- 起播（Build374–377）：302 解析用 `URLSession.shared`，与 Emby API 共用连接；只在点击播放后解析，不在详情页提前请求 115 直链（用户否决，浪费请求）。首个 slot 启动时空闲 lane 发 1 字节请求预建 CDN 连接；紧急对冲前若目标段已在缓存则不对冲。剩余起播耗时主要是服务器出链（0.03–0.8 s 波动）和 CDN 带宽。
- 高负载渲染（Build356）：渲染量（MPV 实测宽 × 高 × min(container-fps × 倍速, 屏幕刷新率)）超过 4K60 时，scale/dscale/cscale 改 bilinear 并关 correct/linear-downscaling、sigmoid-upscaling，且优先于画质增强；在 file-loaded 和每次换倍速时判断，不依赖 Emby 帧率。iPhone 15 Pro Max 上 VideoToolbox 解 4K HEVC 10bit 约 126 帧/秒封顶，4K120 的 2x 跟不上：长按松手时画面落后声音 > 0.5 秒就按关键帧路径跳到 `audio-pts`。不要在运行时改 `vd-lavc-framedrop`（会重启解码器，切换瞬间出现大量 HEVC 缺参考帧错误）。

## 双击 Seek 与音量手势（Build307–314，用户确认后合并）

- 左右双击立即响应；连续快速双击不能等防抖累计；跳转秒数可配置。
- 连续双击按逻辑目标累加：上一次 seek 未落地时，以上一次目标为基准，不用关键帧落点。
- 设置项“双击跳转精度”：快速 / 智能 / 精确，默认智能。
  - 快速：原有的 `absolute+keyframes` 路径（D004）。
  - 智能：立即跳到离目标最近的关键帧（关键帧表里没有时，先做最多 20ms 的探测），不等待传输层优先级；关键帧离目标超过 1 秒时，落地后再精确 seek 一次，期间有新的双击就放弃校准。
  - 精确：直接 `absolute+exact`。
- 拖动进度条松手的 seek、以及 PiP 中的 seek，仍走原有的关键帧路径。
- 已知限制：在关键帧间隔长的片源上（例如 4K HEVC，间隔可达约 9 秒），智能模式停手后会有 1–3 秒的可见回跳。这是“立即出画面 + 落点准确”的固有代价，换播放引擎也无法消除。`vd-lavc-framedrop=nonref` 在 VideoToolbox 硬解下对校准提速无可见效果，已撤回，不要重试。
- 音量手势松手时上报最后写入的目标值，不读取尚未生效的 `outputVolume`。（Build307 真机通过）

## 双指缩放画面（Build370 真机通过，PR #317 合并版 Build376）

- 缩放 / 拖动只是 SwiftUI `scaleEffect + offset` 显示变换（`PlayerVideoZoomEffect` ViewModifier），不改 surface bounds、不触发 MPV 重新布局、不碰 CAMetalLayer；捏合与双指拖动在 `PlaybackGestureOverlay` 里同时识别，共用 `GestureOwner.zoom`，与单指手势互斥。范围 50%–500%，松手离 100% 不到 4% 吸回。
- 设置“双指”：缩放画面 / 缩放后拖动 / 记住缩放大小（只记倍数，默认关）/ 单击重置画面。顶部“⤡ 百分比”标识只在调整过后出现，随控制层自动隐藏时间消失，点击一键重置。（Build370 真机通过）

## 音轨 / 字幕 🔒（Build344）

- MPV 轨道以 `track-list` + `aid`/`sid` 为准，切换后读回确认；内嵌轨道按 `ff-index` 对应 Emby `MediaStream`，主标题用 `DisplayTitle`，副标题用轨道名。Emby 外挂文字字幕（srt/ass/ssa/vtt）在 `file-loaded` 时 `sub-add auto` 挂载，不默认选中。
- 交互：底栏右侧依次为音轨、字幕、倍速、更多；音轨/字幕是原生 UIMenu（打开时现取轨道，打开期间暂停控制栏自动隐藏），延迟与字幕设置在右侧悬浮面板。延迟只对本次播放生效，字幕大小/位置持久化。UIKit 按钮必须固定高度，否则会撑开底栏。

## AI 字幕（Build384–418，用户真机测试后收尾合并）

- 识别只被动读 MPV 已缓存的字节（从 MPV 真实读取锚点起读，不调用 prioritizeSeek / 不按时间比例推算字节），领先播放最多 80 s；Silero VAD 切句 → sherpa-onnx 本地识别（日语默认 Parakeet，可选 ReazonSpeech / SenseVoice）或 DeepSeek 云端识别（`/v1/tools/asr`，每句一请求），可选 GTCRN 降噪；结果按 片源|音轨|模型(+gtcrn)|语言 缓存在本机。
- 翻译走 OpenAI 兼容接口（DeepSeek / 豆包 / 自定义，Key 只在钥匙串），按场景成批、滚动修订未播句子、附日语假名读音和校对模型的别听；思考档位按服务商分开，译文按版本分开缓存。字幕菜单选“关闭”会被记住，之后不自动识别 / 翻译。
- 已否决：MPV 字幕重载显示（劫持用户字幕）、用户手填术语表、WhisperKit / CoreML Whisper（真机每句 52–99 s，换包重编译）、sherpa 版 anime-whisper（RTF≈1）。悄悄话 / 近音词（唾→妻、沈んだ→シーズン）本地和云端识别都会错，属已知限制。

## PiP 🔒（Build320）

- 保持 Build173 架构：SampleBuffer 视觉桥接，MPV 持有播放、音频和时钟；进 PiP 时设 `vid=no`；PiP 的 X 按钮等于 `pauseAndSuspend`。（D008）单解码器方案（libmpv render API）已否决：render API 只有 OpenGL/SW，且后台不能用 GPU。
- 切回 App：恢复 `vid` 后对音频位置做一次 `absolute+exact` seek，等 playback-restart 再交接；期间桥接画面冻结；MPV 就绪 0.4 秒后 gate 仍未释放就 replay surface 重试。
- PiP 快进：MPV 落到关键帧（前一关键帧更近时也 snap），PiP 不做整 GOP 预解码；关键帧查询预算 150 ms。等待 MPV 落地期间忽略 AVKit 的 setPlaying(false)，其余系统暂停延后 150 ms，被 skip 取消。
- 旋转：`CAMetalLayer.contentsGravity = .resizeAspect`，drawable 滞后时不拉伸。
- 暂停时旋转（PR #325）：MPVKit 的 moltenvk 上下文没有 resize 事件，MPV 只在 VO 重配时读 `drawableSize`。暂停且需重排时先把 drawableSize 设为目标尺寸，临时比例用当前显示比例 ×1.005，等 `dwidth×dheight` 变了（VO 已重配）再切回目标比例。不要用 1:1 临时比例（暂停时会停在屏幕上约 0.7s），也不要在 VO 重配前切回。
- 自动画中画（设置项，默认关）：播放中预备 PiP 会话（采样管线只解一帧后暂停，承载层放在 MPV 画面下方），`canStartPictureInPictureAutomaticallyFromInline` 交给系统在进后台时启动；willStart 时把采样管线 seek 到 MPV 当前位置再放开，didStart 后照常 `vid=no`，不再调 suspend。
- 前后台生命周期：播放页由 UIKit 模态的 UIHostingController 承载，SwiftUI `scenePhase` 不更新，挂起暂停 / 回前台播放必须监听 `UIApplication` 通知。“回到前台自动播放”独立于挂起暂停：进过后台（非 PiP）回来时，手动暂停的也恢复。非 PiP 进后台时关视频轨（`vid=no`），回前台重开视频轨并精确 seek 后再恢复播放，之后展示闸门若仍 hold 就 replay 一次：iOS 后台会作废 VideoToolbox 会话，否则 MPV 会掉到软解。

## 导航 🔒

- push/pop 和侧滑返回归系统所有。沉浸式外观只能适配导航，不能取代它。（D007）
- 详情页 / 选集页 / 库页面在挂载到所属 destination controller 时一次性静态配置透明 `UINavigationBarAppearance`，不做上一页截图覆盖、外观 restore 或 `topViewController` 回退；根页与 push 子页统一通过 `systemNavigationBarVisible(_:)` 声明显隐。（Build313 真机通过）
- 显示导航栏的页与隐藏导航栏的根页之间 push/pop：标题栏跟转场进度渐显 / 原位渐隐（离开时截取导航栏淡出，进入时导航栏 alpha 0→1），由 `systemNavigationBarVisible(_:)` 挂的 `NavigationBarFadeTransition` 统一处理；显隐仍由 SwiftUI 声明，根页不改为显示透明空栏（会多 44pt 安全区并挡住首页顶部点击）。（Build367 真机通过）
- 详情页保持 Build286/288 的静帧查看器顺序；不做“先 dismiss 再清绑定”的顺序。（D007 补充）

## 剧集与选集 🔒

- 选另一集时，替换整个源头持有的播放会话；只有用户明确选择或可信的自然结束才自动下一集。（D010）
- 剧集顺序以 Emby `/Shows/{SeriesId}/Episodes` 的返回为准，客户端不再二次排序。（D011）
- 分季以真实 `SeasonId` 为准；超大集数横排用 `LazyHStack`。（D016）
- 详情页的剧集卡片点击只做选择，不直接播放；默认选中顺序：显式指定的集 → 可续播的集 → 第一集。（D015）
- 范围按钮点击时，先停住正在惯性滚动的剧集横排，再执行选择。（D018）

## 库页面 / 海报 🔒

- 递归的库内容请求，在没有指定类型时默认只取 `Movie,Series,Video`；调用方明确指定的类型优先；文件夹浏览保持非递归，不做限制。（D011A）
- 页面临时挂起（push 离开）时，保留已显示的海报图片和卡片绑定；只有真正的行或单元格复用才释放。（D011B）
- 收藏页和库页面的磁盘快照只用于展示：在线刷新始终是权威数据，刷新失败时保留旧快照；快照不保存播放、进度或 CDN 等实时状态。缓存按 `baseURL + userId + scope (+ library.id)` 区分。排序方式 `sortBy` 与排序方向 `sortOrder` 属于用户偏好，不放在页面快照里。（D017）
- 库内容排序使用复合键防分页重复/漏项：所有库（含混合库）的“加入日期”走 `DateCreated,SortName`，发行日期走 `ProductionYear,PremiereDate,SortName`，其余可并列键追加 `,SortName`；Emby 混合库中 `Movie`/`Video` 的 `DateLastContentAdded` 为空，不得隐式替换 `DateCreated`，仅纯剧集库（`tvshows`）额外提供“剧集更新日期”（`DateLastContentAdded,DateCreated,SortName`）。（Build313 真机通过）
- 首页媒体管理页在用户未手动拖动排过序时完全跟随 Emby `/Views` 顺序（仅切开关不触发自定义排序，拖回与 Emby 一致时自动恢复跟随）；已手动排序时新增库按其在 Emby 中的相对位置插入；列表底部通过 `safeAreaInset` 按 `ServerDockMetrics.contentBottomPadding` 避让 Dock 与 Home 指示条，不动态翻转 `serverDockPage(isVisible:)`；媒体管理打开时用 `serverDockPage(isDockHidden:)` 以透明度隐藏 Dock，宿主保留。（Build322 真机通过；隐藏 Dock 为 visual-polish 用户要求）

- 库页 / 结果页顶部朦胧（library-top-haze，Build372 真机通过）：`OnePlayerHazedPage` 让 UIKit 列表铺满全屏、用 `contentInset.top` 让出顶部，顶部叠私有 `variableBlur` 渐进模糊 + 同页背景色洗色（无页签时按 Rex 实测：遮罩锚点在导航栏底上方 21pt，洗色只盖状态栏，模糊从状态栏下沿渐变到导航栏底下方约 5pt；停在顶部时第一排封面在导航栏底下方约 27pt，完全在遮罩之外）。设置 › 通用「库页完全沉浸」默认开 = 隐藏库页分类页签；关闭时页签用 Dock 同款滑动胶囊，必须放在独立 UIKit 层（`OnePlayerTopmostTouchLayer`），否则点击会被下面的海报墙抢走。适用库页、类别/文件夹子页、演员、标签/类型筛选、搜索结果、收藏分类。
- 库页及其类别/文件夹子页不显示 Dock（`serverDockPage(isVisible: false)`，底部留白 = 安全区 + 20），首页 push 进库页时不再两侧各一个 Dock。（library-top-haze，Build372 真机通过）
- 海报外观（visual-polish，Build342 真机通过）：圆角 12、0.75pt 动态 hairline、标题年份居中；库页三列两侧留白 20（≈122pt），首页横排卡宽 110；设置页统一用 `OnePlayerSettingsRow`（单色线性图标、56pt 行高、20pt 圆角半透明卡片），不放说明文字。
- App 图标（app-icons，Build365 真机通过）：外观设置提供 默认 / 光晕 / 织线 三款，源图在 `scripts/assets/app-icons/`（SVG 与绘制脚本在 `src/`），CI 由 `generate_oneplayer_icons.py` 出各尺寸；光晕的资源名沿用 `OnePlayerAltIcon`（Build IPA 校验依赖它）。切换走私有 `_setAlternateIconName:completionHandler:` 不弹系统提示，缺失时退回公开 API。不支持用户上传图片（iOS 只认编进包里的图标）。
- TrollStore 换图标需要具体的 `application-identifier`：构建后用 `Config/OnePlayer.entitlements` 重签主程序（`TROLLTROLL.com.embyplayerlab.app`），否则 TrollStore 补的是通配 `TROLLTROLL.*`，换图标报 OSStatus -54。keychain 分组保持 `TROLLTROLL.*` 不变，改了会读不到已存的服务器凭据。

## 详情页 🔒

- 高频滚动偏移只放在 Hero 区域的状态里；详情页的持久缓存只保存展示用元数据，不缓存 PlaybackInfo、MediaSource 或临时 CDN URL。（D013）
- 顶部 Logo 取图失败（非 2xx 或解码失败）时退回文字片名，加载中不画占位框；没有 `PrimaryImageTag` 的人物不请求头像，显示首字。图片预取不把非 2xx 响应写入磁盘缓存。（Build352 真机通过）
- 简介下方的“播放资源”横向列出当前条目的全部 MediaSource，点卡片直接选中，播放用选中的版本；默认选中项为第一个可直播的源。“更多”抽屉用 `[.medium, .fraction(0.92)]`，不得用系统 `.large`：`.large` 会把详情页缩到后面逐帧重排，拖动掉帧。抽屉只接收预先算好的文字，不持有详情页 model。（Build347 真机通过）

## 服务器与登录 🔒

- `SessionStore` 持有服务器配置；同一服务器的多条线路必须解析到同一个 Server ID。（D014）
- 图片磁盘缓存与视频持久缓存按 Server ID 区分，不按线路地址：同一服务器的多条线路共用一份。图片 URL 用不会发出的 fragment 携带 Server ID，键只取 `Items/...` 之后的路径和去掉 token 的 query；视频键为 `server:<id>|itemId|mediaSourceId|size|container`，内容是否一致仍由长度/ETag/Last-Modified 校验。（multi-route-cache）
- AccessToken 和密码分开存在 Keychain；密码不进 UserDefaults、明文配置或日志。开启 iCloud 同步时，密码另存一个可同步的 Keychain 项。（D014）
- 自动启动先用缓存的首页内容渲染，线路选择和在线刷新随后进行。（D014A）
- 没有“服务器列表”一级界面：启动直接进入上次使用的服务器（`SessionStore.session`，按设备记在 UserDefaults）；首页左上角菜单可直接切换，Dock 第 3 个页签“服务器”负责增删改与切换（Dock 顺序：首页、收藏、服务器、搜索、设置），切换时整个服务器根视图按 Server ID 重建。不再有“自动启动”开关。服务器卡片显示电影/剧集数（`Items/Counts`，兼作连通检查，绿/红点）；添加/编辑服务器 sheet 用自绘标题栏 + iOS 16 `.fraction(0.92)` 高度（不用系统 .large，避免背后页面逐帧缩放掉帧）。（single-server-launch，Build353 真机通过）

## 首页轮播 / Dock / 搜索 🔒

- 首页轮播：常驻页面，只有一个手势和运行时所有者。（D012、D019–D034，Build293）
- 首页下拉刷新（Build325，用户真机通过）：`EmbyHomeScrollOffsetObserverV3` 始终按实际滚动位置计算位移（扣除刷新控件加的顶部留白），不在刷新期间钉住拉伸，这样大图和下方内容不会错位。首页自有的 `UIRefreshControl` 只负责触发刷新、始终不可见；转圈是一个固定在顶部安全区下方的 `UIActivityIndicatorView`，下拉时逐渐显现，刷新时旋转，结束后淡出。不要再尝试移动或改色系统转圈：沉浸式布局下它会被灵动岛挡住，也会被系统重新排版覆盖（Build319/321/323 已验证无效）。
- Dock：统一的视口宿主负责安全区、键盘和内容避让；页面根视图只声明是否可见。（Build294）
- Dock 外观（visual-polish，Build342 真机通过）：悬浮胶囊，左右留 16pt，底边距 `max(12, 安全区 - 12)`；内容避让一律走 `ServerDockMetrics.contentBottomPadding`；切换页签时高亮胶囊用弹簧动画从上一个页签滑过去（每页各自持有 Dock 实例，靠 `ServerDockHighlightMemory` 记住上一个页签）。
- 首页关闭轮播（visual-polish，Build342 真机通过）：内容同样铺满到状态栏下，顶部是渐隐毛玻璃 + 悬浮的毛玻璃服务器按钮/关闭按钮。关闭轮播时下拉刷新同样走首页自有的固定转圈（系统转圈会落在状态栏和毛玻璃下面看不见），位置在毛玻璃下沿之下（安全区下方 66pt），颜色跟随系统前景色。`UIScrollView.setTopContentInset` 在刷新中不改顶部留白：刷新时系统把自己的高度加进 `contentInset.top`、结束时再减掉，中途覆盖会让刷新后整页被顶上去。（Build382 真机通过）
- 页面背景（visual-polish，Build342 真机通过）：轮播开启时所有页面沿用轮播当前已停稳页的底色（`OnePlayerBackdropTint`，只由轮播停稳时写入、轮播无条目时清空）；关闭轮播时用深/浅两套固定渐变 `OnePlayerBackdrop`。详情页、选集页保留按海报取色。
- 搜索：首次加载 9 条 + 每次增量 6 条随机推荐（用 `ExcludeItemIds` 排除已有项）；搜索状态的生命周期跟随 Dock 页签。（Build256）
- 搜索框 / 历史胶囊（search-glass-placeholder，Build360 真机通过）：与服务器页搜索框同一外观，`onePlayerCard(cornerRadius: 10)`、高 36；历史胶囊同 `cardFill` + `cardStroke`。Dock 同款 `.ultraThinMaterial` 毛玻璃在深色下发灰，已被否。
- 封面占位（search-glass-placeholder，Build359 真机通过）：缺图/加载失败统一用 `OnePlayerArtworkPlaceholder`（UIKit 用 `OnePlayerArtworkPlaceholderView`）：按条目 ID 稳定取色相的半透明斜向渐变 + 细线图标，图片背后不再垫 `secondarySystemBackground` 黑底。
