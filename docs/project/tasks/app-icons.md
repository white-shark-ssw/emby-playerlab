# 可切换的 App 图标

- 目标：外观设置里可以在几款预设图标间切换桌面图标；切换后桌面图标立即变化、重启后保持。
- 分支 / PR：`claude/project-thread-d5snbe` / PR #312
- Build / 版本：0.15.76 / Build358 → 0.15.78 / Build360
- 证据等级：Build360 出包中
- 负责人 / 工具：Claude

## 方案
- 用 iOS 备用图标 `setAlternateIconName`。图标必须编进包里，所以不支持用户上传任意图片当桌面图标。
- 预设：默认 + 午夜 / 极光 / 日落 / 海洋 / 霜白 / 墨黑。1024 源图在 `scripts/assets/app-icons/`（`scripts/draw_preset_app_icons.py` 绘制），CI 由 `generate_oneplayer_icons.py` 生成各尺寸和设置页预览图。
- 原 `OnePlayerAltIcon` 源图已损坏（解码全黑）且无入口，改作“午夜”。保留这个名字，因为 main 上的 Build IPA 校验写死了它。

## 进展与结论
- Build358/359 真机：切换报 OSStatus -54（TrollStore 的 System / User 注册都一样）。
- 原因判断：包里没有 entitlements，TrollStore 会补上 `application-identifier = TROLLTROLL.*`（通配符），LaunchServices 因此拒绝换图标。
- Build360：构建后给主程序签入同样的 entitlements，但 app id 写成具体的 `TROLLTROLL.com.embyplayerlab.app`；keychain 分组不变，已存的服务器密码不受影响。

## 下一步
真机验收：外观设置 → App 图标，逐个切换看桌面图标。
