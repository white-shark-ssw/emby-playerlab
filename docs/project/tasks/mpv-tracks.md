# MPV 播放界面音轨 / 字幕切换 + Emby 外挂字幕

- 目标：用 MPV 播放时，能在播放界面的“音轨字幕”面板切换音轨和字幕（包括关闭字幕），并能选到 Emby 上与视频同目录的外挂字幕。
- 分支 / PR：`feat/mpv-tracks`
- Build / 版本：0.15.65 / 332
- 证据等级：IPA 已出（PR #309），待真机
- 负责人 / 工具：用户本人的 Claude

## 方案
- MPV 读 `track-list` 列出音轨和字幕；选中状态以 `aid` / `sid` 为准。切换时设置 `aid` / `sid`，然后读回确认。
- 内嵌轨道按 `ff-index` 对应 Emby 的 `MediaStream.Index`，优先显示 Emby 的 `DisplayTitle`。
- 外挂字幕：在 `resolvePlaybackSource` 中，从 `MediaStreams` 里筛选 `IsExternal` 的文字字幕（srt / ass / ssa / vtt），拼出 Emby 接口 `Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/Stream.{fmt}`，地址带 `api_key`（日志中会被脱敏）。MPV 在 `file-loaded` 时用 `sub-add <url> auto` 挂载，不会自动选中。
- 图片字幕（PGS 等）的外挂文件暂不支持。
- 详情页的“音轨”按钮与 #305 改的是同一个文件，等 #305 合并后再接（播放前预选）。

## 下一步
出 Build332，请用户真机测：多音轨片源切换音轨；内嵌字幕切换和关闭；有外挂 .srt / .ass 的片子能否选到外挂字幕并正常显示。
