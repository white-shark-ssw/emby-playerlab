# 冷启动起播提速

- 目标：点播放到出画面（用户实测 2–4 秒）明显缩短；真机日志里 `StartupTimeline totalMs` 下降即验收。
- 分支 / PR：`claude/project-thread-ko2vbh` / #318
- Build / 版本：0.15.87 / Build374
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 方案
- 旧日志（Build320 期）显示主耗时是点击后的 302 解析：420–4165 ms，其后引擎到首帧 0.1–1.6 s。
- 302 解析改用 `URLSession.shared`（与 Emby API 同一会话），首跳复用已建好的 Emby 连接；原来每次新建 ephemeral 会话，每跳都要重新 DNS/TCP/TLS。
- 新日志：`TransportResolve ms=`、每跳 `TransportResolveHop`（dns/connect/tls/wait/reused）、`StartupTimeline first-playing totalMs/beforeEngineMs/engineMs`。

## 否决过的方案
- 详情页提前解析 302（Build371）：用户否决，每次打开详情页都请求 115 直链，没点播放也消耗。

## 下一步
看真机日志的每跳耗时：慢在 wait（服务器生成直链）还是建连；引擎段慢则看首个 CDN 数据连接。
