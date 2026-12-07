# 暂停后旋转画面偏出屏幕

- 目标：暂停状态下横竖屏切换，停住的画面要按新方向居中显示，不偏到左上角、不出屏。
- 分支 / PR：`fix/paused-rotation-offset` / PR #325
- Build / 版本：0.15.99 / Build411（Build406 / 408 真机：旋转时整页两份画面、两份控件交叉）
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 原因（Build394 日志确认）
MPVKit 的 `context_moltenvk.m` 的 control 返回 NOTIMPL，没有 resize 事件；MPV 只在视频重配（改 `video-aspect-override`）时读一次 `layer.drawableSize`。drawableSize 由 MoltenVK 在呈现新帧时才更新到新 bounds。暂停时没有新帧，重配读到旧尺寸：日志里横竖屏来回切，osd 始终 2796×1290，drawable 落后一拍，画面贴左上角被裁。

另外 VO 只在“参数变了的解码帧”到达时才重配。暂停时这要等解码器重启出帧（约 200ms），原流程 80ms 内就切回目标比例，帧到时参数和旋转前一样，VO 跳过重配（Build396 日志：暂停时 display 从未变成 1920×1920，播放时会）。

## 方案
`MPVPlayerEngine.applyRendererLayout`，只在暂停且需要强制刷新时：先把 `displayLayer.drawableSize` 设为目标尺寸；切临时比例后等 `dwidth×dheight` 真的变了（VO 已按临时比例重配，读到新 drawable）再切回目标比例，兜底 1.5s。暂停时临时比例用当前显示比例 ×1.005（看不出来），不用 1:1：暂停时临时比例会在屏幕上停约 0.7s（Build399 日志）。播放中不变。
- 暂停遮罩（Build403）：暂停且 surface 尺寸变化时，在 `MPVMetalLayer` 上盖一张 `screenshot-raw` 当前帧（aspect-fit、黑底），暂停重排 ack 后淡出；仅普通适应模式（panscan=0、无比例覆盖）。播放 / 2s 兜底也会撤掉。目标是像 EX 一样整帧随旋转，不露出中间变形。
- 旋转动画跟随（Build406）：Metal 层是普通 sublayer，原来用 disableActions 直接跳到终态尺寸，而视图本身在 UIKit 旋转动画里渐变，导致旋转途中画面裁切 / 黑。现在 `layoutSubviews` 读视图 layer 的 `bounds.size` 动画，用同样时长和曲线让 Metal 层（及暂停遮罩）跟着变。播放中也生效。
- 暂停判断改用主线程可读的锁保护标志，播放中旋转不再 `queue.sync` 等 MPV 队列。
- 刚性旋转（Build411）：系统对这个 overFullScreen 播放页的旋转是“旧截图 + 新布局”交叉淡入，画面和控件各出现两份。`PlayerRotationAnimator` 在 `viewWillTransition` 关掉系统旋转动画，用当前帧静图（`screenshot-raw`）盖住页面，从旧方向反向旋转的位置转到新的 aspect-fit 位置，再淡出。只在适应模式且未双指缩放时启用。

## 否决过的方案
- Build394：暂停时每 100ms 再触发一次比例切换重绘。无效：重配读的仍是旧 drawableSize，而且每次比例切换都会让解码器重启，期间不出帧。

- Build396：只设 drawableSize，仍在 80ms 后切回目标比例。无效：VO 没有重配。

- Build399：暂停时临时比例用 1:1，能归位但用户看到两次尺寸调整（先压扁）。
- 彻底瞬切需要给 MPVKit 的 context_moltenvk 加尺寸感知并自编 MPVKit，改动大，先不做。

- Build408：播放页改 fullScreen 模态。无效（仍交叉淡入），且首次返回首页会重新加载，已撤回。

## 下一步
真机：暂停后横竖屏来回切，看画面是否居中；日志看 `paused drawable resize` 与 `MPVViewport ... renderer-ack osd=` 是否等于目标。
