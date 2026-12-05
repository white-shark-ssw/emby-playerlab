# 取消服务器列表一级界面（直接进入当前服务器首页）

- 目标：像 EplayerX 一样，启动直接进入上次使用的 Emby 服务器首页，不再有“服务器列表 → 点卡片进入”的一级界面；切换/管理服务器从首页左上角入口进行。只有一个活动服务器，不做聚合（聚合已被用户否决）。验收以真机为准。
- 分支 / PR：`feat/single-server-launch`（PR #308，草稿）
- Build / 版本：0.15.59 / Build328 → 0.15.60 / Build329 → 0.15.61 / Build336 → 0.15.62 / Build339 → 0.15.63 / Build343 → 0.15.64 / Build345 → 0.15.65 / Build346 → 0.15.66 / Build349 → 0.15.67 / Build353
- 证据等级：真机通过（Build353，2026-12-05）
- 负责人 / 工具：Claude（项目线程）

## 现状（main）

- `RootView`：若某服务器开了“自动启动”（`SessionStore.autoStartSessionID`），直接进它的首页（D014A，先用缓存首页）；否则进 `AppShellView`。
- `AppShellView`：系统 TabView，两个页签“服务器”（`ServerListView` 卡片网格）和“设置”（`GlobalSettingsView`）。点卡片以 `fullScreenCover` 打开 `EmbyServerRootViewV3`。
- 服务器内：首页左上角菜单（刷新首页 / 媒体管理 / 当前服务器名），右上角 ✕ 关闭回到列表；收藏、搜索、设置页的 ✕ 也是同一个 `close()`。

## 方案（2026-12-05 用户已确认）

1. `SessionStore` 新增“上次使用的服务器”（`activate` 时写入 UserDefaults）。启动选择顺序：上次使用 → 原自动启动 → 第一个服务器。旧的 `autoStartSessionID` 只做一次迁移读取。
2. `RootView` 去掉 `AppShellView` 分支：有服务器就直接显示 `EmbyServerRootViewV3`（以 session.id 作 identity，切换服务器时整体重建）；一个服务器都没有时显示首次添加页（复用 `ServerEditorView`）。D014A 的“先缓存后线路”保持不变。
3. 首页左上角菜单：保留“刷新首页 / 媒体管理”，新增一组“切换服务器”（直接列出已登录的服务器，打勾标当前）和“服务器管理…”。服务器管理以 sheet 打开现有 `ServerListView`（添加 / 编辑 / 删除，点卡片＝切换并关闭 sheet）。
4. 去掉首页、收藏、搜索、设置页右上角的 ✕（已无上一级可回）。
5. Dock 的“设置”页并入原外层设置里独有的项（通用、本地播放、导出日志、关于），并加“服务器管理”入口；删除 `AppShellView` / `GlobalSettingsView`。
6. 删除当前服务器：自动切到剩下的第一个；删光则回到首次添加页。
7. 启动时线路全部失败且无缓存首页：不再“关闭回列表”，改为显示错误 + 重试 + 服务器管理。
8. 服务器编辑页的“自动启动”开关去掉（总是打开上次用的）。iCloud 同步记录里的 `autoStart` 字段保留读写兼容，不删。

## 涉及的冻结契约

- 服务器与登录 D014 / Build199：Server ID、Keychain 不动；“自动启动”改为“上次使用”，合并时更新 CONTRACTS 该段。D014A 保持。
- 导航 D007、Dock Build294：不改 push/pop 和 Dock 宿主，只是根视图换了。
- 与 `visual-polish` 的重叠：它计划给“服务器列表”页换背景；本任务把该页改为 sheet，仍保留 `ServerListView`，冲突小，后合并者处理。与 `detail-multi-source`（详情页）无文件重叠。

## 进展与结论

- 用户决定：去掉自动启动开关，总是打开上次切换的服务器；切换服务器直接列在首页左上角菜单。
- 实现要点：`RootView` 持有服务器管理 sheet（经 `\.openServerManagement` 环境动作打开），切换时 sheet 不随服务器根视图销毁；每次进入服务器都带存储线路的 client（D014A），线路选择失败不再退出。第 7 条因此不需要单独的错误页。
- 菜单里的服务器列表放在独立子视图里观察 `SessionStore`，避免首页本身因服务器列表变化重绘。

- 2026-12-05 用户反馈：服务器管理要做成独立 Dock 页签，插在第 2、3 之间（首页、收藏、服务器、搜索、设置）。Build329 改为 Dock 页签，去掉 sheet 和设置页入口；左上角菜单保留快速切换，“服务器管理”跳到该页签。
- 2026-12-05 用户反馈 Build329：服务器页顶部太空要收紧、更精致；添加/编辑页加“名称”输入框（存 `EmbyServerConfiguration.displayName`，留空用服务器自身名称）。Build336。
- 服务器卡片（Build343）：毛玻璃底 + 细描边，显示电影/剧集数量（`Items/Counts`），右上角状态点：灰=检测中、绿=可连接、红=连不通。检测在服务器页出现时进行，数量请求本身就是连通性检查。
- 2026-12-05 合入 main 上的 visual-polish（PR #307）：设置页用 `OnePlayerSettingsRow`，通用/关于套 `onePlayerFormBackdrop`，服务器页用 `onePlayerBackdrop`，悬浮 Dock 自动带上 5 个页签；首页顶部保持无 ✕。Build345。
- 添加/编辑服务器页改用设置页样式（单行输入行 + 线条图标 + `onePlayerCard` + 卡片外分组标题），Build346。
- Build346 反馈：编辑页图标/文字/标签列太大，抽屉拖动掉帧。Build349 改用更紧凑的 `EditorMetrics`（行高 46、图标 15pt、标签 subheadline）；sheet 用 iOS 16+ `.fraction(0.92)` 代替系统 .large，避免背后页面逐帧缩放（与 detail-multi-source 同一做法）。
- Build349 反馈：抽屉内容上滑时系统导航栏变成不透明白条；深色模式卡片是灰块 + 实心绿图标很丑。Build353：编辑页去掉 NavigationView，自绘标题栏（取消/标题/连接）；iOS 16.4+ 内容不足一屏时不回弹；深色卡片改 7% 白 + 细描边、无阴影，播放图标改淡绿底绿色图标。

## 下一步

等用户同意后合并 PR #308；合并后按 tasks/README 收尾（STATUS 更新基线、删本文件）。
