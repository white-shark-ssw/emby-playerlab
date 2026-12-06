# 返回时顶部标题渐隐

- 目标：从库页等“显示导航栏”的页面返回到隐藏导航栏的根页（首页、搜索、服务器、收藏等）时，标题 / 返回键 / 右侧按钮随侧滑进度渐隐（参照 Rex），而不是第一帧就消失；进入时同样渐显。
- 分支 / PR：`claude/project-thread-ulprgp`
- Build / 版本：0.15.83 / Build367
- 证据等级：CI 通过 / IPA 已出（run 47630347414），待真机
- 负责人 / 工具：Claude

## 方案
- 原因：SwiftUI 在转场开始就把根页的“隐藏导航栏”生效，栏直接消失（录屏逐帧确认：一帧内消失）。
- `systemNavigationBarVisible(_:)` 额外挂一个 UIKit 桥（`NavigationBarFadeTransition.swift`），记录每个栈页声明的显隐。
- 显示栏页 → 隐藏栏页：在离开页 `viewWillDisappear` 截下当前导航栏原位叠放，`transitionCoordinator` 随进度淡出，真栏期间透明，结束/取消后移除并恢复。
- 隐藏栏页 → 显示栏页：进入页 `viewWillAppear` 把导航栏 alpha 0→1 随进度渐显。
- 不改显隐的所有者（仍由 SwiftUI 声明），不改根页布局。日志 `NavigationVisual event=bar-fade-out ... barHidden= snapshot=` 用来确认截图时栏是否已被隐藏。

## 否决过的方案
- 根页改为显示透明空导航栏（Rex 做法）：根页安全区会多 44pt，透明栏还会挡住首页顶部按钮的点击。

## 下一步
真机验收 Build367：库页侧滑 / 点返回回首页，详情页回首页，搜索结果回搜索页。
