# 冷启动起播提速

- 目标：点播放到出画面（用户实测 2–4 秒）明显缩短；真机日志里 `StartupTimeline totalMs` 下降即验收。
- 分支 / PR：`claude/project-thread-ko2vbh`
- Build / 版本：0.15.86 / Build371
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 方案
- 旧日志（Build320 期）显示主耗时是点击后的 302 解析：420–4165 ms，其后引擎到首帧 0.1–1.6 s。
- 详情页拿到 PlaybackInfo（及切换版本时）就提前解析 302，存进 `PlaybackClickResolveRegistry`，TTL 由 10 s 改为 60 s，与 PlaybackInfo 60 s 复用窗口对齐；点击时 key 相同直接接上。
- 接上的提前解析若失败，重新解析一次，不把旧失败带进播放。
- 新日志：`TransportResolve ms=`、每跳 `TransportResolveHop`（dns/connect/tls/wait）、`StartupTimeline first-playing totalMs/beforeEngineMs/engineMs`。

## 下一步
真机：冷启动 App → 进详情页停 2 秒以上 → 播放，导出播放日志，看 totalMs 和每跳耗时。
