# OnePlayer 待办

本文是对 0.15.39 / Build306（`main` `9d39150`）源码的诊断，全部是“代码已读”级别：没有编译，也没有真机验证。开工时把对应条目复制到 `tasks/<slug>.md`，完成后从这里删除。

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
- 清理 121 个历史 `ci/` 远端分支，用户已同意。清单和命令见 `docs/project/ci-branch-cleanup.md`，需要由有 GitHub 写权限的工具在本地执行。
- `docs/history/chat-exports`（12 MB）建议移出仓库；如果仓库是公开的，先检查其中有没有敏感信息。

## 产品方向（之后再做）

- 首页改为多个 Emby 服务器的聚合视图，去掉“服务器列表 → 进入某个服务器”的两级结构。
- 整体视觉设计的提升。
