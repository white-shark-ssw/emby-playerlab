# 历史 ci/ 分支清理清单

2026-12-06 生成。共 121 个 `ci/` 开头的远端分支，都是以前每次出包临时建的控制分支，现在出包统一走 Build IPA，已经用不到。Claude 会话没有删除远端分支和推送标签的权限，所以由有用户 GitHub 写权限的工具（例如 Antigravity）在本地执行。

## A. 可以直接删除（92 个）

和 main 比对过：其中 37 个的提交 main 上全都有，另外 55 个只多了 workflow 或文档改动，没有源码。

```bash
git push origin --delete \
  ci/build-ipa-workflow \
  ci/build135-residual-run \
  ci/build269-carousel-20260831 \
  ci/build270-carousel-20260831 \
  ci/build286-doc-index-sync-20260904 \
  ci/build286-home-progress-scope-20260904 \
  ci/build287-detail-immersive-20261005 \
  ci/build288-detail-nav-diagnostics-20261005 \
  ci/build289-compiler-fix-20261005 \
  ci/build289-doc-sync-20261005 \
  ci/build289-home-carousel-native-20261005 \
  ci/build290-home-dock-fix-20261005 \
  ci/build291-home-carousel-geometry-20261005 \
  ci/build292-home-carousel-rapid-fade-20261005 \
  ci/build293-home-carousel-handoff-20261005 \
  ci/build294-server-dock-20261006 \
  ci/build295-poster-wall-library-20261006 \
  ci/build302-poster-search-landing-20261008 \
  ci/build303-poster-sections-20261008 \
  ci/build304-meaningless-detail-routing-20261009 \
  ci/build306-home-return-poster-retention-20261009 \
  ci/finalize-home-carousel-build241 \
  ci/finish-build261-long-frame-20260830 \
  ci/lab-workflows-manual \
  ci/local-file-playback-0.13.32-base \
  ci/local-file-playback-0.13.32-run \
  ci/local-file-playback-0.13.32-run2 \
  ci/mdk-0136-preflight-base \
  ci/mdk-avio-request-toggle-0.13.45 \
  ci/mdk-build104-pr-base \
  ci/mdk-build104-validation-base \
  ci/mdk-complete-cache-ab-0.13.34 \
  ci/mdk-false-buffer-haptics-0.13.37 \
  ci/mdk-file-http-trace-0.13.34 \
  ci/mdk-first-frame-grace-0.13.39 \
  ci/mdk-ignored-seek-settle-0.13.41 \
  ci/mdk-ignored-seek-settle-0.13.41-final \
  ci/mdk-ignored-seek-settle-0.13.41-v2 \
  ci/mdk-mpv-style-two-stage-seek-0.13.42 \
  ci/mdk-native-latest-wins-0.13.40 \
  ci/mdk-online-input-diagnostics-0.13.33 \
  ci/mdk-precise-seek-truehd-0.13.36 \
  ci/mdk-precise-seek-truehd-0.13.36-coldresume \
  ci/mdk-precise-seek-truehd-0.13.36-coldresume2 \
  ci/mdk-request-size-0.13.35 \
  ci/mdk-seek-audio-ui-0.13.51 \
  ci/mdk-seek-fast-first-0.13.47 \
  ci/mdk-seek-fast-only-0.13.48 \
  ci/mdk-seek-frame-landing-fix-0.13.49 \
  ci/mdk-seek-stabilize-0.13.52 \
  ci/mdk-seek-transport-tail-0.13.44 \
  ci/mdk-seek-watchdog-ui-0.13.50 \
  ci/mpv-compare-0.13.7-base \
  ci/playback-architecture-0.13.8-base \
  ci/playback-architecture-0.13.8-work \
  ci/playback-buffer-ranges-0.13.12-validate \
  ci/playback-buffer-stability-0.13.11-base \
  ci/playback-buffer-stability-0.13.11-build \
  ci/playback-buffer-stability-0.13.11-final \
  ci/playback-buffer-stability-0.13.11-prbase \
  ci/playback-buffer-stability-0.13.11-prhead \
  ci/playback-buffer-stability-0.13.11-validate \
  ci/playback-buffer-stability-0.13.11-work \
  ci/player-idle-timer-0.13.46 \
  ci/player-ui-buffer-0.13.9-base \
  ci/player-ui-buffer-0.13.9-prbase \
  ci/player-ui-buffer-0.13.9-prhead \
  ci/player-ui-buffer-0.13.9-validate \
  ci/player-ui-buffer-0.13.9-work \
  ci/poster-final-integration-build285 \
  ci/sync-build265-carousel-docs-20260830 \
  ci/sync-build267-device-build268-evidence-20260831 \
  ci/trigger-build159-final \
  ci/trigger-build159-final-2 \
  ci/trigger-build159-final-3 \
  ci/trigger-build159-final-4 \
  ci/trigger-build159-main-final \
  ci/trigger-build161-release \
  ci/trigger-build161-release2 \
  ci/trigger-build162-release \
  ci/trigger-build163-release \
  ci/trigger-build164-release \
  ci/trigger-build165-release \
  ci/trigger-build166-release \
  ci/trigger-build167-release \
  ci/trigger-build168-release \
  ci/trigger-build169-release \
  ci/trigger-build170-release \
  ci/trigger-build171-release \
  ci/trigger-build172-release \
  ci/trigger-build173-release \
  ci/verify-build303-artifact-20261008
```

## B. 先打存档标签，再删除（29 个）

这些分支里有 main 上没有的源码改动，大多是早期的诊断实验版本（例如首页轮播 Build262–284）。先给每个分支打一个 `archive/<分支名>` 标签保留代码快照，再删分支。

```bash
for b in \
  ci/apply-build263-severe-attribution-20260830 \
  ci/apply-build263-severe-attribution-20260830-v2 \
  ci/build262-carousel-20260830 \
  ci/build264-carousel-20260830 \
  ci/build265-carousel-20260830 \
  ci/build271-frame-pipeline-20260831 \
  ci/build273-carousel-tree120-20260831 \
  ci/build274-carousel-tree120-20260831 \
  ci/build275-carousel-tree-scope-20260831 \
  ci/build277-carousel-input-pipeline-20260831 \
  ci/build279-carousel-real-pan-20260831 \
  ci/build281-carousel-pan-latch-20260831 \
  ci/build282-carousel-tree-panload-20260831 \
  ci/build284-home-crossover-20260902 \
  ci/build296-poster-wall-motion-20261006 \
  ci/build297-poster-wall-return-20261007 \
  ci/build298-detail-loading-20261007 \
  ci/build299-poster-demand-url-20261008 \
  ci/build300-poster-library-adapters-20261008 \
  ci/build301-poster-results-adapters-20261008 \
  ci/build305-meaningless-detail-routing-20261009 \
  ci/fix-build281-probe-source-20260831 \
  ci/player-episode-queue-build174 \
  ci/poster-build283-navigation \
  ci/publish-build271-frame-pipeline-20260831 \
  ci/trigger-build159-final-5 \
  ci/trigger-build159-main-final2 \
  ci/trigger-build160-main \
  ci/trigger-build160-native-pip
; do
  git fetch origin "refs/heads/$b:refs/tmp-archive/$b" && git push origin "refs/tmp-archive/$b:refs/tags/archive/$b" && git push origin --delete "$b"
done
```

执行完成后，删除本文件，并从 `BACKLOG.md` 的“仓库清理”里去掉这一条。
