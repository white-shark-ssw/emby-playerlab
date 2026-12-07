# 暂停后旋转画面偏出屏幕

- 目标：暂停状态下横竖屏切换，停住的画面要按新方向居中显示，不偏到左上角、不出屏。
- 分支 / PR：`fix/paused-rotation-offset` / PR #325
- Build / 版本：0.15.100 / Build413（回退到 Build401 做法的确认包）
- 证据等级：Build401 真机：最终显示正确；Build413 待确认
- 负责人 / 工具：Claude

## 原因（Build394 / 396 日志确认）
MPVKit 的 `context_moltenvk.m` 的 control 返回 NOTIMPL，没有 resize 事件；MPV 只在 VO 重配时读一次 `layer.drawableSize`，而 drawableSize 要等 MoltenVK 呈现新帧才更新。暂停时没有新帧，重配读到旧尺寸，画面贴左上角被裁（osd 始终 2796×1290）。
另外 VO 只在“参数变了的解码帧”到达时才重配；暂停时要等解码器重启出帧，原流程 80ms 就切回目标比例，VO 跳过重配。

## 方案
`MPVPlayerEngine.applyRendererLayout`，只在暂停且需要强制刷新时：先把 `displayLayer.drawableSize` 设为目标尺寸；临时比例用当前显示比例 ×1.005（看不出来）；等 `dwidth×dheight` 真的变了再切回目标比例，兜底 1.5s。播放中不变。

## 否决过的方案
- Build394：暂停时反复切比例重绘。重配读的仍是旧 drawableSize，且每次切比例都让解码器重启。
- Build396：只设 drawableSize，80ms 后切回目标比例。VO 没有重配。
- Build399：临时比例 1:1。能归位，但会先压扁一次。
- Build403 / 406 / 411：追 EX 式旋转动画（暂停静图遮罩、Metal 层跟随视图动画、关掉系统动画用静图刚性旋转）。效果不好且有副作用（播放中画面冻结、状态栏不同步），已全部撤回，旋转动画另开任务先取证。
- Build408：播放页改 fullScreen 模态。旋转交叉淡入不变，首次返回首页会重新加载。
- 给 MPVKit 打补丁让它感知尺寸：用户否决，改动太大。

## 下一步
Build413 真机确认暂停旋转归位后合并；合并时把结论写进 CONTRACTS 旋转那一行。
