# OnePlayer 待办

本文是对 0.15.39 / Build306（`main` `9d39150`）源码的诊断，全部是“代码已读”级别：没有编译，也没有真机验证。开工时把对应条目复制到 `tasks/<slug>.md`，完成后从这里删除。

## #7 媒体管理页：新增的库藏在列表底部之外，顺序也没有跟随 Emby

- 现象（用户反馈，基于 Build311）：在 Emby 新增一个库后，从首页左上角进入“媒体管理”，新库排在列表最后，而且要把列表拉过边界才能看到；它的位置也没有按 Emby 里设置的库顺序排列。
- 代码位置：`Sources/UI/EmbyHomeModelV3.swift` 中的 `reconcilePreferences`，以及 `Sources/UI/EmbyHomeMediaManagementOverlayV3.swift`。
- 根因：
  - 顺序：`reconcilePreferences` 以本地保存的顺序为准，Emby 新出现的库一律追加到末尾，不参考 `/Views` 返回的顺序。
  - 看不到（推测，待确认）：这个覆盖层是挂在首页上的，`List` 底部没有给底部 Dock 和 Home 指示条留出空间，所以排在最后的那一行被遮住，要往上拉过边界才露出来。
- 修法方向：
  - 新出现的库按它在 Emby 顺序里的相对位置插入。如果用户从没在 App 里手动排过序，就完全跟随 Emby 的顺序。
  - 打开覆盖层时隐藏 Dock，或者给 `List` 加上底部避让（Dock 契约见 `CONTRACTS.md`）。
- 负责人：Antigravity。等 `fix/library-ui` 合并之后，再从最新的 `main` 新建分支 `fix/media-management` 开工（两者都改了首页文件，同时做会冲突）。

## #8 首页下拉刷新过程中往上滑，页面底部背景花屏

- 现象（用户反馈，Build314）：首页按住往下拉、触发刷新后，在刷新还没结束时往上滑，整个页面底部的背景出现花屏，看起来像是别的画面“串”了进来；刷新结束后自动恢复。
- 可能相关的代码（尚未定位，下面只是排查起点）：
  - `Sources/UI/EmbyHomeRefreshControlStylerV3.swift`：给首页的 `UIRefreshControl` 设样式，并设了 `zPosition`。
  - `AdaptiveHeroNativeScrollObserver`（`Sources/UI/ImmersiveUIComponents.swift`）：用 `contentOffset.y + adjustedContentInset.top` 计算位移，但只监听 `contentOffset`。刷新时 `UIRefreshControl` 会改变 `adjustedContentInset.top`，这时计算出的位移可能是错的。
  - 首页轮播的底部纯色底和 Hero 拉伸（契约里的首页轮播一节，D030 / Build293）。
- 排查方法：在刷新进行中往上滑，对比位移日志与底部纯色底、Hero 遮罩的位置。
- 首页轮播是 🔒 冻结模块，修改前要在任务文件里说明原因。

## 仓库清理

- README 改为只写现状，历史版本记录移到 `docs/changelog/`。
- `project.mdklab.yml`、`project.kslab.yml` 的版本号仍是旧值，实验版本出包前要对齐。
- 约 500 个历史 `ci/buildNNN` 远端分支可以清理（只删 CI 控制分支，产品分支保留）。
- `docs/history/chat-exports`（12 MB）建议移出仓库；如果仓库是公开的，先检查其中有没有敏感信息。

## 产品方向（之后再做）

- 首页改为多个 Emby 服务器的聚合视图，去掉“服务器列表 → 进入某个服务器”的两级结构。
- 整体视觉设计的提升。
