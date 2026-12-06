# 可切换的 App 图标

- 目标：外观设置里可以在几款预设图标间切换桌面图标；切换后桌面图标立即变化、重启后保持。
- 分支 / PR：`claude/project-thread-d5snbe` / PR #312
- Build / 版本：0.15.76 / Build358 → 0.15.78 / Build360 → 0.15.79 / Build365
- 证据等级：Build360 真机可切换；Build365 出包中
- 负责人 / 工具：Claude

## 方案
- 用 iOS 备用图标 `setAlternateIconName`。图标必须编进包里，所以不支持用户上传任意图片当桌面图标。
- 预设（用户定稿，源图来自 `design/app-icon-sources`）：默认 `OnePlayerIconDefault.png`（主图标）、光晕 Halo（资源名沿用 `OnePlayerAltIcon`，因为 main 上的 Build IPA 校验写死了它）、织线 Weave。CI 由 `generate_oneplayer_icons.py` 生成各尺寸和设置页预览图。
- 切换走 UIKit 私有 `_setAlternateIconName:completionHandler:`，不弹系统提示（用户要求）；没有该方法时退回公开 API。

## 进展与结论
- Build358/359 真机：切换报 OSStatus -54（TrollStore 的 System / User 注册都一样）。
- 原因判断：包里没有 entitlements，TrollStore 会补上 `application-identifier = TROLLTROLL.*`（通配符），LaunchServices 因此拒绝换图标。
- Build360：构建后给主程序签入同样的 entitlements，但 app id 写成具体的 `TROLLTROLL.com.embyplayerlab.app`；keychain 分组不变，已存的服务器密码不受影响。

- Build360 真机：切换成功。用户反馈切换后背景炫彩消失；判断可能由系统提示弹窗引起，Build365 去掉弹窗后复测。

## 下一步
真机验收：外观设置 → App 图标，逐个切换看桌面图标。
