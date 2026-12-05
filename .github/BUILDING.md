# 出包说明

- 唯一的出包 workflow 是 `.github/workflows/build-ipa.yml`（名称 **Build IPA**），只能手动触发。
- 触发方法：GitHub 网页或手机 App → Actions → Build IPA → Run workflow，`ref` 填要打包的分支；也可以用 `AGENTS.md` 里给出的 `gh api` 命令。
- 版本号和 Build 号从 `project.yml` 读取，并且必须与 `Sources/Core/AppIdentity.swift` 的 `sourceVersion` 一致，否则构建直接失败。出包前先在 `docs/project/STATUS.md` 占 Build 号。
- `run_tests` 默认关闭，出包约 7–8 分钟。改到海报墙、详情页相关代码时再打开，会运行 PosterWallRegression 和 DetailLoadingRegression 两组回归测试，多花约 6 分钟。
- 构建环境：macOS 15 + Xcode 16.4。构建完成后会校验 bundle id、版本、Build 号和 MinOS（15.0，上限 17.0），然后打包未签名 IPA。
- MDK 和 KSPlayer 实验版本使用各自的 `build-mdk-lab.yml`、`build-ksplayer-lab.yml`，只能手动触发，不会随 PR 或推送自动运行。
