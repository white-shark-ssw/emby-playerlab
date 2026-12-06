# 搜索页毛玻璃 + 全局封面占位图

- 目标：深色模式下搜索框、搜索历史胶囊改成与悬浮 Dock 一致的毛玻璃胶囊；封面加载失败/缺失时的黑色占位图全局换成现代化的半透明渐变占位。用户真机看过认可即验收。
- 分支 / PR：`claude/project-thread-8nvz0o`
- Build / 版本：0.15.78 / Build360
- 证据等级：Build359 真机：占位图通过；毛玻璃胶囊被否。改为 Build360（代码已写）
- 负责人 / 工具：Claude

## 方案
- 搜索框与服务器页搜索框完全一致：`onePlayerCard(cornerRadius: 10)`，高 36、subheadline。历史胶囊用同一 `cardFill` + `cardStroke`，胶囊圆角，高 28、字号 13。
- 占位图：`OnePlayerArtworkPlaceholderStyle` 按条目 ID 稳定取色相（FNV 哈希），半透明对角渐变 + 细线 SF Symbol（film / folder / rectangle.stack）。UIKit 海报墙/横排卡片用 `OnePlayerArtworkPlaceholderView` 垫在海报下方，SwiftUI 的 `EmbyCachedRemoteImage` 用 `OnePlayerArtworkPlaceholder`；去掉了图片背后的 `secondarySystemBackground` 黑底。

## 否决过的方案
- Dock 同款 `.ultraThinMaterial` 毛玻璃胶囊（Build359）：深色下发灰发闷，用户认为仍丑。

## 下一步
等用户真机反馈（重点看深色模式搜索页、无封面海报）。
