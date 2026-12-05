# 库排序、顶部栏异常与死代码清理（library-ui）

- 目标：修复混合/剧集库排序（BACKLOG #1）、修复详情页/库页面顶部栏偶发异常（BACKLOG #2），并删除未引用的旧视图死代码；交付可测 IPA 与 PR，待真机验收。
- 分支 / PR：`fix/library-ui` / PR #298
- Build / 版本：0.15.42 / Build309（已在 STATUS.md 占号）
- 证据等级：IPA 已出（待真机验收）
- 负责人 / 工具：Antigravity (Gemini)

## 方案
- **BACKLOG #1（库排序）**：
  - `V3LibraryBrowserViewModel` 增加 `sortOrder`（`Ascending` / `Descending`），并在排序菜单中提供升序/降序切换；切换排序键时自动应用默认方向（`SortName` 升序，其余降序）。
  - 改为复合排序键：`DateCreated,SortName`（剧集库和混合库在内容/收藏页使用 `DateLastContentAdded,SortName`），发行日期使用 `ProductionYear,PremiereDate,SortName`，其余可并列键追加 `,SortName` 防止分页重复/漏项。
  - 按契约 D017，将 `sortBy` 和 `sortOrder` 作为用户偏好按 `baseURL + userId + library.id` 持久化到 `UserDefaults`，磁盘快照恢复不再覆盖用户排序偏好（同步更新 `CONTRACTS.md` D017）。
- **BACKLOG #2（顶部栏偶发异常）**：
  - 删除 `ImmersiveNavigationAppearanceViewController` 的上一页截图覆盖逻辑、外观 restore 竞争、每次 `updateUIViewController` 的异步刷新，以及 `topViewController` 回退（避免跨页面污染库页面 `navigationItem`）。
  - 详情页/选集页在挂载到所属 destination controller 时一次性静态配置透明 `UINavigationBarAppearance`。
  - 通过 `systemNavigationBarVisible(_:)`（iOS 16+ 使用 `.toolbar(_:for: .navigationBar)`，iOS 15 回退 `.navigationBarHidden`）统一根页面与所有 push 子页面的导航栏显示/隐藏声明，侧滑返回仍完全归系统所有（契约 D007）。
- **死代码清理**：
  - 删除 `Sources/UI/EmbyServerRootView.swift`、`Sources/UI/EmbyServerRootViewV2.swift` 及 `EmbyServerBrowseV3.swift` 中的 `V3EmbySearchView`（含 `V3SearchDefaults`、`V3SearchViewModel`），并同步更新 `Tests/PosterWallRegression/prepare.py`。

## 进展与结论
- 2026-12-05：代码提交至 `fix/library-ui`（PR #298），在 `main` 的 `STATUS.md` 占号 `0.15.42 / Build309`。
- 2026-12-05：GitHub Actions `Build IPA`（run `47540435188`）通过：`PosterWallRegression` 56/56、`DetailLoadingRegression` 10/10 全部通过，已产出未签名 IPA `OnePlayer-0.15.42-build309-library-ui`（commit `bc7b9c2`）。

## 否决过的方案
- 将根页面改为始终显示透明 44pt 导航栏：会增加顶部安全区 44pt 并遮挡首页轮播/自定义顶部栏按钮，破坏首页（Build293）与 Dock（Build294）已验收布局。

## 下一步
- 等待用户在真机（iPhone 15 Pro Max / iOS 17.0）上验收 `OnePlayer-0.15.42-build309-library-ui`：混合/剧集库排序与升降序偏好记忆、详情页/库页面反复 push/pop 与取消侧滑返回后的顶部栏表现。
