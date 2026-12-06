# 库页 / 结果页顶部朦胧遮罩

- 目标：库页铺满屏幕，封面滑到页签与导航栏下方时呈渐进朦胧（参考 EX）；页签融入遮罩；标签/演员等结果页同款；库页不显示 Dock（首页 push 到库页不再两侧都有 Dock）。
- 分支 / PR：`claude/project-thread-tccwfl`
- Build / 版本：0.15.86 / Build372（Build369：沉浸开通过；关闭后页签难点中→页签放进独立 UIHostingController 层；Build368：要求按 Rex 1:1 复刻高度/强度/起始位置；Build366：过渡线要像 Rex 那样上移到标题中线；Build364：上移后点击又出问题→改为设置开关“库页完全沉浸”，默认开=隐藏页签；关=Build363 位置页签；Build363：胶囊下朦胧太厚、页签需上移；Build361：下沿太硬；Build362：模糊太强变形、过渡起得太早、页签难点）
- 证据等级：IPA 已出（Build361）
- 负责人 / 工具：Claude

## 方案
- `OnePlayerHazedPage`（`OnePlayerTopHaze.swift`）：内容忽略上下安全区铺满，UIKit 列表用 `contentInset.top` 让出导航栏 + 页签；顶部叠加系统 `variableBlur` 渐进模糊 + 同页背景色渐变洗色，在内容顶边上下各 14pt 内淡出。
- 页签：去掉蓝色下划线，选中项用与 Dock 一致的半透明胶囊并弹簧滑动；排序图标改为主色。
- 适用页：库页（全部页签）、类别/文件夹子页、演员作品、标签/类型筛选、搜索结果网格、收藏分类网格。
- 库页及其类别/文件夹子页 `serverDockPage(isVisible: false)`，底部留白 = 安全区 + 20。

## 下一步
出包后等真机反馈：遮罩浓度、模糊半径、页签样式。
