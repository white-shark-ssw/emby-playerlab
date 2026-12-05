# 详情页标题图 / 演员头像一直是占位图

- 目标：详情页顶部 Logo 取不到时显示文字片名，不再显示灰色占位框；没有头像的演员显示首字。
- 分支 / PR：`fix/detail-logo-fallback`
- Build / 版本：0.15.71 / Build352
- 证据等级：代码已写
- 负责人 / 工具：Claude（项目线程）

## 结论
- 不是近期合并引入的回归：图片加载链路（`EmbyImagePreparation` / `EmbyCachedRemoteImage`）最近没有改动。Emby 的 ImageInfos 列出了 Logo，但取图失败；加载失败时组件一直停在占位图，没有回退。
- `EmbyImagePreparation.prepare` 不检查 HTTP 状态码，会把 404 / 500 的错误正文写进图片磁盘缓存；现在非 2xx 直接返回 nil。
- 人物没有 `PrimaryImageTag` 时原来仍会请求图片（必然失败），现在不请求，直接显示首字。
- 首页轮播的 Logo 用同一组件，但属于 🔒 首页轮播，本任务不改。

## 下一步
等 Build352 真机结果。
