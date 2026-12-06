# 挂起暂停 / 回前台播放 / 自动画中画

- 目标：“挂起后自动暂停”“回到前台自动播放”真正生效，回前台不再画面卡住；新增“自动画中画”设置，播放中上滑回桌面自动进 PiP。
- 分支 / PR：`claude/project-thread-liyahs`
- Build / 版本：0.15.87 / Build373
- 证据等级：代码已写
- 负责人 / 工具：Claude

## 方案
- 根因：PR #308 起播放页改由自定义 UIKit 模态（`ResolvedPlaybackFullscreenCover`）呈现，`@Environment(\.scenePhase)` 在独立 UIHostingController 里恒为 active，`handleScenePhase` 从不触发。改为监听 `UIApplication` didEnterBackground / didBecomeActive / willResignActive。
- 回前台卡画面：挂起后 MPV 仍在后台播放并向 Metal 出图，暂停修好后默认路径不再出现；关掉“挂起暂停”时是否仍卡需看真机日志。
- 自动画中画：PiP 协调器新增 `armed` 状态，见 `CONTRACTS.md` PiP 段。

## 下一步
出 Build373，等真机日志（关键字 `Lifecycle`、`PiPAuto`、`PiPState`）。
