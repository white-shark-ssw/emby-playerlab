# 多线路共享图片 / 视频缓存

- 目标：同一 Emby 服务器加了多条线路后，A 线路缓存的图片和视频，B 线路直接命中，不重新下载。
- 分支 / PR：`claude/project-thread-hc3qba`
- Build / 版本：0.15.88 / Build375
- 证据等级：IPA 已出（Build375，PR #320）
- 负责人 / 工具：Claude

## 方案
- 原因：图片磁盘缓存键是完整 URL（只去掉 token），视频持久缓存键含 `scheme://host:port`，都带线路地址。
- `EmbyAPIClient` 增加 `serverId`（SessionStore 构造时传入）。
- 图片：`imageURL` 加 fragment `oneplayer-server=<id>`（不随请求发出），磁盘缓存键改为 `emby-server:<id>/Items/...?<query>`。
- 视频：`ResolvedPlaybackSource.serverId`，键改为 `unified-v3|server:<id>|...`。
- 旧缓存键失效一次，由 LRU 自然淘汰。

## 未覆盖
- 首页/库页/详情页快照仍按 `baseURL` 区分（D017），换线路后首屏快照不命中；如需要可另做。

## 下一步
出 Build375，真机验证：A 线路看过的海报 / 上次播放的视频，切到 B 线路后不再下载。
