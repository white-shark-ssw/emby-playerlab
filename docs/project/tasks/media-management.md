# 媒体管理页：顺序跟随 Emby 与底部避让（BACKLOG #7）

- 目标：在 Emby 新增或调整媒体库顺序后，媒体管理页按用户是否手动排过序分别跟随 Emby `/Views` 顺序或按相对位置插入新库；同时列表底部避开 Dock 与 Home 指示条，最后一行无需拉过边界即可看到和操作。
- 分支 / PR：`fix/media-management` / PR #300
- Build / 版本：Build322 / 0.15.55
- 证据等级：IPA 已出
- 负责人 / 工具：Antigravity

## 方案

1. **库顺序对账（`Sources/UI/EmbyHomeModelV3.swift`）**
   - 抽出纯函数 `V3HomeLibraryPreference.reconcile(views:saved:hasCustomOrder:defaultCarousel:)`。
   - 新增持久化标记 `osplayer.home.library-custom-order.<serverId>.<userId>`（默认 `false`）：
     - 未手动拖动排序（`hasCustomOrder == false`）：完全跟随 Emby `/Views` 顺序，保留每个已存在库的 `showOnHome` / `includeInCarousel` 开关并刷新名称与封面 tag。
     - 仅切换“首页 / 轮播”开关不改变 `hasCustomOrder`；只有库 ID 顺序真正变化时才更新该标记（若拖回与 Emby 当前 `/Views` 一致的顺序则复位为 `false`）。
     - 已手动排序（`hasCustomOrder == true`）：保留存续库的自定义顺序；Emby 新出现的库按它在 `/Views` 中的相对位置插入（紧跟其前方最近的已放置库，若位于最前则插在后方最近的已放置库之前，连续多个新库保持相对顺序）。
2. **底部 Dock 与 Home 指示条避让（`Sources/UI/EmbyHomeMediaManagementOverlayV3.swift`）**
   - 读取 `@Environment(\.serverDockBottomInset)`，在 `libraryPreferences`（`List`）上增加 `.safeAreaInset(edge: .bottom, spacing: 0)`，高度使用 `ServerDockMetrics.contentBottomPadding(bottomInset:)`（40pt Dock + 底部安全区 + 12pt 间距）且关闭命中测试，保持背景贯通并让最后一行滚到底时完整露出于 Dock 之上。
   - 不改动 `EmbyHomeCoreV3.swift` 与 `ServerDock.swift`（不触碰首页轮播 / Dock 冻结契约）。
3. **回归测试（`Tests/PosterWallRegression/`）**
   - 覆盖未自定义排序跟随 Emby、自定义排序按相对位置插入新库（含头部连续新增、中间新增、全替换）、以及 `V3MediaManagementOverlayView` 挂载于 `ServerDockHost` 时底部 `adjustedContentInset.bottom` 避让 Dock 的单测。

## 进展与结论

- 2026-12-05：Build322 (`0.15.55`) GitHub Actions `Build IPA`（run `47552019769`）通过：
  - `PosterWallRegression.xctest` 59/59 通过（含新增 3 项媒体管理回归测试）；`DetailLoadingRegression.xctest` 10/10 通过。
  - 产物：`OnePlayer-0.15.55-build322-media-management`（`OnePlayer-0.15.55-build322-media-management-unsigned.ipa`，SHA-256：`3f615f3935896312bc85a0d6bba9c4a34ac351700e96016681c542014a2331cc`）。

## 否决过的方案

- 打开媒体管理覆盖层时把 `V3EmbyHomeView` 上的 `.serverDockPage(isVisible:)` 动态切为 `false`：`ServerDockPageModifier` 用 `if isVisible` 切换容器结构，运行时翻转会重建 `V3EmbyHomeView` 子树并丢失首页滚动位置与轮播运行态。

## 下一步

- 等待用户在真机（iPhone 15 Pro Max / iOS 17.0）验证 Build322 IPA；验收通过后更新 `CONTRACTS.md`、`BACKLOG.md`、`STATUS.md` 并合并 PR #300。
