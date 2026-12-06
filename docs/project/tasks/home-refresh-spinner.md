# 关闭轮播后首页下拉刷新看不到转圈

- 目标：关闭轮播图后，首页下拉刷新时能看到圆形进度转圈。
- 分支：`claude/project-thread-ghsc5o`
- 原因：关闭轮播时首页用的是普通系统 `UIRefreshControl`，滚动视图铺满到状态栏下且顶部留白为 0，系统转圈落在状态栏/灵动岛区域，又被顶部渐隐毛玻璃和服务器按钮盖住。
- 方案：关闭轮播时也走首页自有的固定转圈（`V3HomeOwnedRefreshControl`），只是位置下移到毛玻璃下沿之下、颜色改为 `.label`。
- Build380 真机：转圈可见，但刷新结束后整页被顶上去约 60pt。原因：刷新中 UIRefreshControl 把自身高度加进 `contentInset.top`，首页刷新带来的重绘调用 `setTopContentInset(0)`（#314 引入）把它清掉，结束时系统再减一次。修法：刷新中不改顶部留白。
- 状态：Build382 出包，等真机。
