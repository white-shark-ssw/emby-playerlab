import SwiftUI
import UIKit

final class V3HomeScrollOffsetProbeView: UIView {
    var hierarchyDidChange: ((UIView) -> Void)?

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        hierarchyDidChange?(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        hierarchyDidChange?(self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hierarchyDidChange?(self)
    }
}

struct V3HomeScrollOffsetObserver: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeUIView(context: Context) -> V3HomeScrollOffsetProbeView {
        let view = V3HomeScrollOffsetProbeView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.hierarchyDidChange = { [weak coordinator = context.coordinator] probe in coordinator?.attach(from: probe) }
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.attach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: V3HomeScrollOffsetProbeView, context: Context) {
        context.coordinator.onChange = onChange
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak uiView] in
            guard let uiView else { return }
            coordinator?.attach(from: uiView)
        }
    }

    static func dismantleUIView(_ uiView: V3HomeScrollOffsetProbeView, coordinator: Coordinator) {
        uiView.hierarchyDidChange = nil
        coordinator.detach()
    }

    final class Coordinator {
        var onChange: (CGFloat) -> Void
        private weak var scrollView: UIScrollView?
        private var contentOffsetObservation: NSKeyValueObservation?
        private var restingAdjustedTopInset: CGFloat?
        private var lastUserPullDisplacement: CGFloat?

        init(onChange: @escaping (CGFloat) -> Void) { self.onChange = onChange }

        func attach(from probe: UIView) {
            guard let scrollView = ancestorVerticalScrollView(from: probe) else { return }
            if self.scrollView !== scrollView {
                contentOffsetObservation?.invalidate()
                self.scrollView = scrollView
                restingAdjustedTopInset = nil
                lastUserPullDisplacement = nil
                scrollView.alwaysBounceVertical = true
                contentOffsetObservation = scrollView.observe(\.contentOffset, options: [.initial, .new]) { [weak self] scrollView, _ in self?.emit(scrollView) }
            }
            rebaseRestingInsetIfIdle(scrollView)
            emit(scrollView)
        }

        func detach() {
            contentOffsetObservation?.invalidate()
            contentOffsetObservation = nil
            scrollView = nil
            restingAdjustedTopInset = nil
            lastUserPullDisplacement = nil
        }

        private func rebaseRestingInsetIfIdle(_ scrollView: UIScrollView) {
            guard !scrollView.isDragging, !scrollView.isDecelerating, scrollView.refreshControl?.isRefreshing != true else { return }
            restingAdjustedTopInset = scrollView.adjustedContentInset.top
        }

        private func ancestorVerticalScrollView(from probe: UIView) -> UIScrollView? {
            var current: UIView? = probe
            while let view = current {
                if let scrollView = view as? UIScrollView, !scrollView.isPagingEnabled { return scrollView }
                current = view.superview
            }
            return nil
        }

        private func emit(_ scrollView: UIScrollView) {
            let refreshing = scrollView.refreshControl?.isRefreshing == true
            if !scrollView.isDragging, !scrollView.isDecelerating, !refreshing { restingAdjustedTopInset = scrollView.adjustedContentInset.top }
            let topInset = restingAdjustedTopInset ?? scrollView.adjustedContentInset.top
            let rawDisplacement = -(scrollView.contentOffset.y + topInset)
            var output = rawDisplacement

            if scrollView.isDragging {
                // 手指还在拖动时一律跟手：刷新中往上推，大图要跟着收起，不能停在下拉的最大拉伸上（BACKLOG #8）。
                lastUserPullDisplacement = rawDisplacement > 0 ? rawDisplacement : nil
            } else if refreshing, let pinned = lastUserPullDisplacement {
                // 松手后只在内容仍处于刷新转圈的静止位置及以下时保持拉伸；被甩到更上面就改为跟随实际位移。
                let refreshRestDisplacement = max(0, scrollView.adjustedContentInset.top - topInset)
                if rawDisplacement >= refreshRestDisplacement - 1 { output = max(rawDisplacement, pinned) }
                else { lastUserPullDisplacement = nil }
            } else if !refreshing, !scrollView.isDragging {
                lastUserPullDisplacement = nil
            }

            if Thread.isMainThread { onChange(output) }
            else { DispatchQueue.main.async { [weak self] in self?.onChange(output) } }
        }
    }
}
