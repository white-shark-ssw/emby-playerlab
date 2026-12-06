# 冷启动起播提速

- 目标：点播放到出画面（用户实测 2–4 秒）明显缩短；真机日志里 `StartupTimeline totalMs` 下降即验收。
- 分支 / PR：`claude/project-thread-ko2vbh` / #318
- Build / 版本：0.15.88 / Build377
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 方案
- 旧日志（Build320 期）显示主耗时是点击后的 302 解析：420–4165 ms，其后引擎到首帧 0.1–1.6 s。
- 302 解析改用 `URLSession.shared`（与 Emby API 同一会话），首跳复用已建好的 Emby 连接；原来每次新建 ephemeral 会话，每跳都要重新 DNS/TCP/TLS。
- 日志：`TransportResolve ms=`、每跳 `TransportResolveHop`（dns/connect/tls/wait/reused）。
- Build374 真机日志：302 解析降到 0.1–0.7 s（Emby 两跳都复用连接）；从头播约 1.2–1.4 s 出画；4K 续播 3.5 s，其中 MKV 头部 15 MB 约 0.95 s、尾部索引走冷连接 0.67 s、对冲误取消顺序流多等约 0.6 s。
- Build377：首个 slot 启动时空闲 lane 发 1 字节请求预建 CDN 连接（`UnifiedLaneWarm`）；对冲前检查目标段已在缓存则不对冲。

## 否决过的方案
- 详情页提前解析 302（Build371）：用户否决，每次打开详情页都请求 115 直链，没点播放也消耗。

## 下一步
看 4K 续播日志：尾部读取是否 reused=true、有无 UnifiedHedge 误取消，首帧时间是否下降。
