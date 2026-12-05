# 详情页多来源（跨服务器 / 多版本）

- 目标：保留现有单服务器首页和左上角的服务器切换。同一部片 C 在服务器 A、B 上都有时，从任一台进入 C 的详情页，都能看到所有服务器上的所有版本（分辨率 / 码率 / HDR / 大小），选哪个就播哪个。验收：在 A 的详情页选 B 的版本能正常播放，进度从当前位置续上，上报到 B。
- 分支 / PR：`feat/detail-multi-source`（PR #305）
- Build / 版本：阶段 1 = 0.15.56 / Build326 → 0.15.57 / Build331 → 0.15.58 / Build335 → 0.15.59 / Build337 → 0.15.60 / Build347
- 证据等级：阶段 1 IPA 已出（Build IPA run 47558807500）
- 负责人 / 工具：Claude（项目线程）
- 替代了早先的“多服务器聚合首页”方案（PR #303 已关闭）：用户决定不做首页聚合，避免多服务器状态管理。

## 现状（main 源码）

- 详情页 `loadMediaMetadata` 只请求当前服务器的 `PlaybackInfo`，`mediaSourceSummarySection` 只展示 `primaryMediaSource`（第一个可直播的源）。即使同一台 Emby 上有多个版本，现在也选不了。
- `play()` 固定取第一个可直播的源；`fullScreenCover` 用详情页自己的 `client` 打开 `PlayerScreen`。
- `SessionStore.sessions` 已有所有登录的服务器，`clientForBestRoute(for:)` 可以随时为任一台拿到 client，不需要新的登录状态。
- `LibraryItem` 请求里带了 `ProviderIds` 但没解码；`MediaSource` 没解码 `Bitrate`，视频流的宽度和 `VideoRange` 已经解码。

## 方案

### 来源列表
- 新增值类型 `DetailPlaybackOption`：所属服务器（session）、该服务器上的 itemId、`MediaSource`、client。
- 详情页先照旧加载当前服务器的 `PlaybackInfo`，立即显示当前服务器的所有版本。默认选中项和现在一样（当前服务器第一个可直播的源），所以不影响现有点击秒开的快路径。
- 然后在后台对其他已登录服务器并发查找同一部片，找到后把它们的版本追加到列表里，按服务器分组。查找失败或服务器离线就不显示，不提示、不重试。
- 每个版本一行：服务器名、分辨率（4K / 1080p）、HDR / DV、编码、码率、大小。展示文案复用现有 `mediaSourceDisplayName` 的思路。

### 同片判定
- 只用 `ProviderIds`（Tmdb / Imdb / Tvdb，同类型）。不用“片名 + 年份”兜底：译名差异大，误匹配会让用户播错片。
- 查询方式：Emby `Users/{id}/Items?AnyProviderIdEquals=tmdb.123,imdb.tt…&IncludeItemTypes=Movie&Recursive=true`。这个参数在 Emby 上能不能用需要实测；不能用的话退回按片名搜索后再比对 ProviderIds。
- 剧集：先按 Series 的 ProviderIds 找到对方的剧，再按季号 + 集号找到对应的单集。第一个包可以只做电影，剧集放第二个包。

### 选择与播放
- 选了别的服务器的版本：用那台的 client 调 `PlaybackInfo` 和 `resolvePlaybackSource`，`PlayerScreen` 也用那台的 client。所以 `fullScreenCover` 要改成用选中项的 client，不能固定用详情页的 client。
- 起播位置沿用详情页当前条目的续播进度（`initialPlaybackPositionTicks` 已支持），所以在 A 看了一半，切 B 的版本也能接着看。
- 进度、停止只上报给实际播放的那台（播放器本身不改）。A 上的进度不会自动更新，这一点放到可选阶段处理。
- 剧集的自动下一集、选集只在实际播放的那台服务器内部进行（守住 D010 / D011）。
- 只做直连播放，不提供 Emby 转码码率选项（NAS 不中转字节）。

## 涉及的冻结契约
| 契约 | 影响 |
|---|---|
| 详情页 🔒 D013 | 来源列表和其他服务器的 PlaybackInfo 只放在内存里，不进详情页的持久缓存 |
| 剧集与选集 🔒 D010 / D011 | 不改规则；明确“只在实际播放的服务器内选集” |
| 服务器与登录 🔒 D014 | 不改，只读 `sessions`，用现有 `clientForBestRoute` |
| 播放核心 🔒、PiP 🔒 | 不碰；播放器仍只拿到一个 client + 一个 source |
| 首页 / 轮播 / Dock / 搜索 | 不碰 |

## 分阶段出包
1. **同服务器多版本**：详情页列出当前服务器的全部 MediaSources，可选；`play()` 播选中的版本。改动最小，可以先验证 UI。
2. **跨服务器电影**：解码 ProviderIds 和 Bitrate，后台查其他服务器，合并进列表，选中后用对方的 client 播放。
3. **跨服务器剧集**：Series 匹配 + 季号 / 集号定位单集。
4. **（可选）进度回写**：在 B 上播放停止后，把进度或已看也写回进入详情时的 A。Emby 写进度的接口要先验证，默认关闭。

## 待用户确认
- 同片判定只用 ProviderIds、不用片名兜底，可以吗？
- 默认选中当前服务器的版本（与现在一致），还是要“优先最高画质”？
- 阶段 4 的进度回写要不要做。

## 否决过的方案
- 多服务器聚合首页（PR #303）：用户否决，首页状态管理太复杂。
- 片名 + 年份做匹配兜底：误匹配风险高。

## 进展与结论
- 2026-12-05 用户确认：只用 ProviderIds 匹配、用所选服务器的 client 播放、起播接当前进度。用户目前只有一台 Emby，跨服务器阶段需要第二个 Emby 容器（同一媒体目录）来测。
- 阶段 1（Build326）：详情页在当前条目有多个 MediaSource 时显示版本胶囊（分辨率 · HDR/DV · 编码 · 码率 · 大小），选中后媒体信息和文件名跟着切换，播放用选中的版本；默认选中项与原来相同。
- Build326 真机反馈：胶囊切换时上方文字抖动变形。Build331 改成参考样式：“播放资源 + 分辨率”标题，一张固定宽度的资源卡（HDR/SDR、大小、码率、服务器名 + 勾），多版本时点卡片弹出“服务器名 (N)”列表，每个版本一张卡（文件名、大小、码率、帧率、分辨率、编码、勾选）。
- Build335：用户要求播放资源放在简介下方；所有版本横向滑动直接点选；右侧“更多”打开抽屉，抽屉两段式（iOS 16+ medium / large）。
- Build335 真机：布局和交互通过，只剩抽屉拖动时抖动掉帧。Build337：抽屉拆成独立视图，只接收预先算好的文字，不持有详情页 model。
- Build337 真机录屏：拖动过程中抖。录屏可见拉向 .large 时系统把详情页缩到后面，详情页（大图、GeometryReader）逐帧重排。Build347：高档改用 `.fraction(0.92)`，详情页不再被缩放。

## 下一步
等 Build347 真机结果；通过后做阶段 2（跨服务器电影）。
