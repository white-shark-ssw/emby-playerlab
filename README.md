# OnePlayer

面向 TrollStore 自用的原生 iOS Emby 播放器（仓库名 `emby-playerlab`）。媒体链路为 `Emby / STRM → HTTP 302 → 115 / CDN → iPhone` 直连，NAS 不中转媒体字节。

- Deployment Target：`iOS 15.0`（上限 `iOS 17.0`）
- 真机验收目标：iPhone 15 Pro Max / iOS 17.0
- 协作规范与当前基线见 [AGENTS.md](AGENTS.md)、[docs/project/STATUS.md](docs/project/STATUS.md) 与 [docs/project/CONTRACTS.md](docs/project/CONTRACTS.md)

## 当前功能

### 播放与传输
- **直连统一传输层**：`UnifiedTransport` 与会话稀疏缓存统一处理 302 解析、Range/206、重试与预取，严格按播放器真实字节需求驱动，不做“目标时间 / 时长 × 文件大小”的字节位置推算。
- **主力引擎 MPV（MPVKit）**：基于 Metal / MoltenVK 与 VideoToolbox 硬件解码；支持横竖屏旋转防出屏、画中画（PiP，支持快进关键帧对齐与返回音画重同步）、音轨与字幕切换、Emby 播放进度 / Resume 同步及播放诊断日志。
- **交互手势**：左右双击 Seek（支持快速 / 智能 / 精确三种精度，默认智能）、音量与亮度滑动手势（松手不回弹）、真实缓冲区间进度条。
- **实验引擎**：MDK、Aether 与 KSPlayer 仅作为实验选项保留，需手动选择，不做自动回退。

### Emby 浏览与管理
- **服务器与登录**：支持同一服务器多线路自动择优、Keychain（含可选 iCloud 同步）凭证隔离，冷启动优先展示首页缓存并随后在线刷新。
- **首页与底部 Dock**：首页沉浸轮播、统一视口宿主管理的底部 Dock；媒体管理页支持默认跟随 Emby `/Views` 顺序、手动拖动自定义排序（新增库按 Emby 相对位置插入）及底部 Dock 避让。
- **媒体库、详情与搜索**：电影 / 剧集 / 混合库复合排序与海报墙（磁盘快照 + 页面返回状态保留）、静态透明沉浸式顶部栏、选集与自动下一集、全局搜索与随机推荐。

## 构建方式（Build IPA）

本仓库无本地 Mac 依赖，所有正式包均通过 GitHub Actions（`macOS 15` + `Xcode 16.4`）生成未签名 IPA，再用 TrollStore 安装。详见 [.github/BUILDING.md](.github/BUILDING.md)。

1. **版本与 Build 号**：出包前先在 `main` 的 [docs/project/STATUS.md](docs/project/STATUS.md) 占用全局递增 Build 号，并将版本号和 Build 号同步写入 `project.yml` 与 `Sources/Core/AppIdentity.swift`（构建时会强制校验一致性和 `MinimumOSVersion`）。
2. **手动触发 `Build IPA`**：
   - 网页 / GitHub App：进入 **Actions → Build IPA → Run workflow**，`ref` 填目标分支、tag 或 commit；如修改了海报墙或详情页相关代码，可勾选 `run_tests`（运行 `PosterWallRegression` 与 `DetailLoadingRegression` 两组模拟器回归测试）。
   - 命令行：
     ```bash
     gh api repos/white-shark-ssw/emby-playerlab/actions/workflows/build-ipa.yml/dispatches \
       -f ref=main \
       -f 'inputs[ref]=<分支名>'
     ```
     需要附带回归测试时追加 `-f 'inputs[run_tests]=true'`。
3. **产物下载**：工作流完成后下载名为 `OnePlayer-<版本>-build<N>-<分支>` 的 Artifact，解压其中的 `*-unsigned.ipa` 并使用 TrollStore 安装。
4. **实验引擎构建**：`build-mdk-lab.yml`（使用 `project.mdklab.yml`）与 `build-ksplayer-lab.yml`（使用 `project.kslab.yml`）同样仅手动触发，不随 PR 或推送自动运行。

## 目录结构

```text
.
├── AGENTS.md                  # 协作规则入口（人机通用）
├── project.yml                # 正式版 XcodeGen 工程配置（MPVKit）
├── project.mdklab.yml         # MDK 实验版工程配置
├── project.kslab.yml          # KSPlayer 实验版工程配置
├── Podfile                    # CocoaPods 依赖配置
├── Config/                    # Info.plist 与 ObjC 桥接头文件
├── Resources/                 # App 图标与资源文件
├── Sources/
│   ├── App/                   # 应用入口与生命周期
│   ├── Core/                  # AppIdentity、全局设置与基础工具
│   ├── Session/               # Emby 会话管理、多线路择优、Keychain
│   ├── Models/                # Emby 与媒体数据模型
│   ├── Networking/            # Emby REST API 与媒体库接口
│   ├── Transport/             # UnifiedTransport、302/Range 调度
│   ├── Cache/                 # 会话稀疏缓存与图片磁盘缓存
│   ├── Player/                # MPV 主力引擎、PiP 协调与实验引擎适配
│   ├── AVIO/                  # 实验性 AVIO 桥接代码
│   ├── UI/                    # 首页、海报墙、详情页、搜索、播放器界面
│   └── Diagnostics/           # 播放与网络诊断日志
├── Tests/
│   ├── PosterWallRegression/  # 海报墙、库排序、媒体管理与导航回归测试
│   ├── DetailLoadingRegression/ # 详情页加载回归测试
│   └── ServerDockRegression/  # 底部 Dock 布局回归测试
├── MDKLab/                    # MDK 实验引擎本地代码与包依赖
├── scripts/                   # 图标生成、MinOS / 身份校验等 CI 脚本
├── .github/
│   ├── BUILDING.md            # 构建说明
│   └── workflows/             # Build IPA 及实验版手动 workflow
└── docs/
    ├── project/               # 当前权威文档（STATUS / CONTRACTS / BACKLOG / tasks）
    ├── changelog/             # 历史版本更新记录（含旧 README 归档）
    ├── review/                # 代码评审记录
    ├── archive/               # 历史项目决策与验收归档
    └── history/               # 历史会话导出归档
```

## 历史版本记录

- 早期 `0.2.1 – 0.9.4` 的 README 版本记录已归档至 [docs/changelog/README_HISTORY_0.2_to_0.9.md](docs/changelog/README_HISTORY_0.2_to_0.9.md)。
- 其余各版本变更记录见 [docs/changelog/](docs/changelog/)，近期已合并基线见 [docs/project/STATUS.md](docs/project/STATUS.md)。
