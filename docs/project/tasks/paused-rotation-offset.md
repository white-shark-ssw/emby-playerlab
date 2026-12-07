# 暂停后旋转画面偏出屏幕

- 目标：暂停状态下横竖屏切换，停住的画面要按新方向居中显示，不偏到左上角、不出屏。
- 分支 / PR：`fix/paused-rotation-offset` / PR #325
- Build / 版本：0.15.93 / Build396（Build394 真机未通过）
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 原因（Build394 日志确认）
MPVKit 的 `context_moltenvk.m` 的 control 返回 NOTIMPL，没有 resize 事件；MPV 只在视频重配（改 `video-aspect-override`）时读一次 `layer.drawableSize`。drawableSize 由 MoltenVK 在呈现新帧时才更新到新 bounds。暂停时没有新帧，重配读到旧尺寸：日志里横竖屏来回切，osd 始终 2796×1290，drawable 落后一拍，画面贴左上角被裁。

## 方案
`MPVPlayerEngine.applyRendererLayout`：只在暂停且需要强制刷新（drawable 与目标不一致）时，先把 `displayLayer.drawableSize` 设为目标尺寸，再走原有的临时比例→目标比例重配。播放中不变。

## 否决过的方案
- Build394：暂停时每 100ms 再触发一次比例切换重绘。无效：重配读的仍是旧 drawableSize，而且每次比例切换都会让解码器重启，期间不出帧。

## 下一步
真机：暂停后横竖屏来回切，看画面是否居中；日志看 `paused drawable resize` 与 `MPVViewport ... renderer-ack osd=` 是否等于目标。
