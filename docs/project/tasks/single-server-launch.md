# 取消服务器列表一级界面（直接进入当前服务器首页）

- 目标：像 EplayerX 一样，启动直接进入上次使用的 Emby 服务器首页，不再有“服务器列表 → 点卡片进入”的一级界面；切换/管理服务器从首页左上角入口进行。只有一个活动服务器，不做聚合（聚合已被用户否决）。验收以真机为准。
- 分支 / PR：`feat/single-server-launch`（PR 待开）
- Build / 版本：未占号
- 证据等级：方案阶段，未写代码
- 负责人 / 工具：Claude（项目线程）

## 现状（main）

- `RootView`：若某服务器开了“自动启动”（`SessionStore.autoStartSessionID`），直接进它的首页（D014A，先用缓存首页）；否则进 `AppShellView`。
- `AppShellView`：系统 TabView，两个页签“服务器”（`ServerListView` 卡片网格）和“设置”（`GlobalSettingsView`）。点卡片以 `fullScreenCover` 打开 `EmbyServerRootViewV3`。
- 服务器内：首页左上角菜单（刷新首页 / 媒体管理 / 当前服务器名），右上角 ✕ 关闭回到列表；收藏、搜索、设置页的 ✕ 也是同一个 `close()`。

## 方案（待用户确认）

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

## 待用户决定

- 第 8 条：自动启动开关直接去掉，还是保留成“固定启动某个服务器”的选项。
- 第 3 条：切换服务器直接列在左上角菜单里，还是只给“服务器管理…”一个入口。

## 下一步

用户确认方案后，在 STATUS 占 Build 号，按 1→8 实现并出 IPA。
