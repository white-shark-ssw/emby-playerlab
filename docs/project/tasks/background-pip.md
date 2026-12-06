# 挂起暂停 / 回前台播放 / 自动画中画

- 目标：“挂起后自动暂停”“回到前台自动播放”真正生效，回前台不再画面卡住；新增“自动画中画”设置，播放中上滑回桌面自动进 PiP。
- 分支 / PR：`claude/project-thread-liyahs`
- Build / 版本：0.15.87 / Build373；0.15.88 / Build379；0.15.89 / Build381
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 方案
- 根因：PR #308 起播放页改由自定义 UIKit 模态（`ResolvedPlaybackFullscreenCover`）呈现，`@Environment(\.scenePhase)` 在独立 UIHostingController 里恒为 active，`handleScenePhase` 从不触发。改为监听 `UIApplication` didEnterBackground / didBecomeActive / willResignActive。
- 回前台卡画面：挂起后 MPV 仍在后台播放并向 Metal 出图，暂停修好后默认路径不再出现；关掉“挂起暂停”时是否仍卡需看真机日志。
- 自动画中画：PiP 协调器新增 `armed` 状态，见 `CONTRACTS.md` PiP 段。

## 进展与结论
- Build373 真机日志：挂起暂停/回前台播放已生效。回前台卡几秒的原因是 iOS 在后台作废 VT 解码会话，回来后 MPV 解码失败约 1 秒再退回软解（-12903/-12909 → hwdec=no）。自动画中画在开播后没有预备（isPlaying 变化没触发），只在回前台后才预备。
- Build379：进后台（非 PiP）关视频轨 vid=no，回前台重开视频轨 + 精确 seek 后再恢复播放；isBuffering 变化也触发自动画中画预备，加 PiPAuto sync 日志。

- Build379 真机：自动画中画正常，回前台不再掉软解。一次黑屏：回前台时渲染器刷新先于视频轨恢复超时，展示闸门不释放（epoch=15 无 release）。用户要求“回到前台自动播放”独立生效（手动暂停也恢复）。
- Build381：视频轨恢复后若闸门仍 hold 就 replay + armRelease；回前台自动播放对进过后台（非 PiP）的手动暂停也生效。

## 下一步
等 Build381 真机结果。
