# 播放器双指缩放画面

- 目标：播放设置“双指”分组 4 个开关（缩放画面 / 缩放后拖动 / 记住缩放大小 / 单击重置画面）；缩放后顶部出现“⤡ 69%”悬浮标识，随控制层自动隐藏时间消失，点击一键重置。真机手感通过即验收。
- 分支 / PR：`claude/project-thread-7x852i` / PR #317（draft）
- Build / 版本：0.15.86 / Build370
- 证据等级：IPA 已出（Build370，run 47633699972）
- 负责人 / 工具：Claude

## 方案
- 缩放只是显示变换：`PlayerVideoZoomEffect`（ViewModifier）给播放 surface 加 `scaleEffect + offset`，不改 surface bounds，不触发 MPV 重新布局，不碰 CAMetalLayer；PiP 桥接不受影响。
- 手势在 `PlaybackGestureOverlay`：`UIPinchGestureRecognizer` + 双指 `UIPanGestureRecognizer` 同时识别，共用 `GestureOwner.zoom`；以双指中心为锚点；范围 50%–500%，松手离 100% 不到 4% 吸附回原样。
- 记住缩放大小只记倍数，不记位置；新视频打开时套用。

## 下一步
等 Build370 真机反馈（捏合流畅度、标识位置、与单指手势是否误触）。
