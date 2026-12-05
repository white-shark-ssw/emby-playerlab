# OnePlayer 协作规则

适用于所有参与本仓库的 AI 工具（Claude、Gemini/Antigravity、ChatGPT、Copilot 等）和人。本文件是唯一的规则入口，保持一页以内。

OnePlayer（仓库名 emby-playerlab）是 TrollStore 自用的原生 iOS Emby 播放器。媒体链路：Emby / STRM → HTTP 302 → 115/CDN → iPhone 直连。主力引擎是 MPV（MPVKit）。没有 Mac，构建全部走 GitHub Actions 出未签名 IPA，由用户在 iPhone 15 Pro Max / iOS 17.0 上真机验收。

## 1. 开工前只读这些

1. 本文件。
2. `docs/project/STATUS.md`：当前基线、进行中任务、已占用的 Build 号。
3. 与任务相关时再读：`docs/project/CONTRACTS.md` 里对应模块那一段、`docs/project/BACKLOG.md` 里对应条目、自己的任务文件 `docs/project/tasks/<slug>.md`。

除非要追溯旧实验，不要读 `docs/archive/` 和 `docs/history/`，它们很大，只会浪费额度。

## 2. 硬约束（任何任务都不能破坏）

- Deployment Target 保持 iOS 15.0；确有依赖要求时可以提高，但不得超过 iOS 17.0。
- NAS 不得中转媒体字节。
- 传输层以播放器的真实字节需求为准，禁止用 `目标时间 / 时长 × 文件大小` 推算 seek 字节位置。
- Player / Transport / Cache / Emby Session 的生命周期不依赖 SwiftUI View。
- 仓库里不写任何密码、Token、Bark Key、私有服务器地址或私有下载直链。

## 3. 改代码的纪律

- 先读真实源码和调用点，再动手；不编造 API、属性或框架行为。
- 只做解决问题所需的最小改动，不顺手重构无关代码，不做纯格式化 diff。
- 不为“以防万一”添加重试、兜底、定时器、看门狗或第二个状态所有者。每一个防御分支都要能说出它处理的是哪个具体失败。
- `CONTRACTS.md` 中标 🔒 的是已验收的行为契约。改动前要说明原因；用户明确提出要改，就视为已授权。契约变了，要在同一个 PR 里更新 `CONTRACTS.md`。
- 短语句保持在一行内。注释只写不显然的原因或契约。

## 4. 任务流程

- 用户说做什么就做什么；只有确实无法判断对应哪个任务时才问。规则修改和功能开发不需要先声明“会话类型”。
- 一个任务对应一个分支（`fix/<slug>`、`feat/<slug>`、`rules/<slug>` 等）、一个任务文件 `docs/project/tasks/<slug>.md`（模板见 `tasks/README.md`）和一个 PR。
- 多人或多工具并行时，开工前先看 `STATUS.md` 的“进行中任务”。要改同一个文件或同一个状态所有者时，先向用户说明冲突风险。
- 文档只改自己的任务文件。`STATUS.md` 只在三个时间点各改一行：开工登记、占用 Build 号、合并更新基线。这三种修改**直接提交到 `main`**（提交前先拉取最新的 `main`），不要放在功能分支里，这样其他人能立刻看到。
- Build 号全局递增。准备出包前先在 `STATUS.md` 占号，避免并行时撞号。版本号和 Build 号要同时写进 `project.yml` 和 `Sources/Core/AppIdentity.swift`。
- 出包：在 GitHub Actions 手动运行 **Build IPA**，`ref` 填自己的分支。命令行写法：`gh api repos/white-shark-ssw/emby-playerlab/actions/workflows/build-ipa.yml/dispatches -f ref=main -f 'inputs[ref]=<分支>'`。产物名为 `OnePlayer-<版本>-build<N>-<分支>`。不要再新建 `ci/buildNNN` 分支或一次性 workflow。
- 任务明确后连续推进到可测 IPA 再交给用户。只有以下情况才中途停下：需要用户决定、需要用户提供信息或权限、需要真机测试、证据不足以支撑下一步改动、遇到外部阻塞。
- 任务文件只在有续接价值的节点更新（分支/PR 确定、方案定了、出 IPA、拿到真机结果），不必每一步都写。

## 5. 证据等级

代码已写 → CI 通过 → IPA 已出 → 真机通过 → 已合并 / 冻结。

各级不得混用。CI 通过不代表运行时问题已解决；没有用户的真机反馈，不得写“已修复”或“稳定”。

## 6. 文档

- 任务文件保持简短：目标、分支/PR、当前状态、下一步、关键结论和否决过的方案。长日志、校验和细节放在 PR 或 CI 里，不要堆进文档。
- 任务完成合并后，把需要长期保留的结论压缩成 1–3 行写进 `CONTRACTS.md`，在 `STATUS.md` 更新基线，然后删除任务文件。
