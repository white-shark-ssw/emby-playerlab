# 可切换的 App 图标

- 目标：外观设置里可以在几款预设图标间切换桌面图标；切换后桌面图标立即变化、重启后保持。
- 分支 / PR：`claude/project-thread-d5snbe` / PR #312
- Build / 版本：0.15.76 / Build358
- 证据等级：代码已写，Build IPA run 47620871130 进行中
- 负责人 / 工具：Claude

## 方案
- 用 iOS 备用图标 `setAlternateIconName`。图标必须编进包里，所以不支持用户上传任意图片当桌面图标。
- 预设：默认 + 午夜 / 极光 / 日落 / 海洋 / 霜白 / 墨黑。1024 源图在 `scripts/assets/app-icons/`（`scripts/draw_preset_app_icons.py` 绘制），CI 由 `generate_oneplayer_icons.py` 生成各尺寸和设置页预览图。
- 原 `OnePlayerAltIcon` 源图已损坏（解码全黑）且无入口，改作“午夜”。保留这个名字，因为 main 上的 Build IPA 校验写死了它。

## 下一步
真机验收：外观设置 → App 图标，逐个切换看桌面图标。
