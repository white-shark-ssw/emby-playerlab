# OnePlayer 待办

本文是对 0.15.39 / Build306（`main` `9d39150`）源码的诊断，全部是“代码已读”级别：没有编译，也没有真机验证。开工时把对应条目复制到 `tasks/<slug>.md`，完成后从这里删除。

## 产品方向（之后再做）

- 首页改为多个 Emby 服务器的聚合视图，去掉“服务器列表 → 进入某个服务器”的两级结构。
- 整体视觉设计的提升。

## 已知缺口

- **MPV 不支持切换音轨和字幕，也不加载 Emby 的外挂字幕。** `PlayerCapabilities` 对 `.mpv` 设置了 `supportsAudioTrackSelection: false`、`supportsSubtitleSelection: false`；`MPVPlayerEngine` 只设置了 `sub-auto=fuzzy`，播放器面板对 MPV 只能显示 Emby 返回的轨道列表。2026-12-06 讨论字幕翻译时发现，尚未排期。

## 已否决的方向

- **语音识别 + 大模型生成翻译字幕（无字幕视频）**：2026-12-06 讨论后放弃。在 Emby 服务器端生成字幕需要先通过 STRM 链接把整片拉到 NAS，再做识别和翻译，每部片都要预先处理，做不到用户要求的实时。

