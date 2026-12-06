import SwiftUI
import UIKit

final class V3HomeRefreshStyleProbeView: UIView {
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

struct V3HomeRefreshControlStyler: UIViewRepresentable {
    let immersive: Bool

    func makeCoordinator() -> Coordinator { Coordinator(immersive: immersive) }

    func makeUIView(context: Context) -> V3HomeRefreshStyleProbeView {
        let view = V3HomeRefreshStyleProbeView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.hierarchyDidChange = { [weak coordinator = context.coordinator] probe in coordinator?.attach(from: probe) }
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.attach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: V3HomeRefreshStyleProbeView, context: Context) {
        context.coordinator.immersive = immersive
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak uiView] in
            guard let uiView else { return }
            coordinator?.attach(from: uiView)
        }
    }

    static func dismantleUIView(_ uiView: V3HomeRefreshStyleProbeView, coordinator: Coordinator) {
        uiView.hierarchyDidChange = nil
        coordinator.detach()
    }

    final class Coordinator: NSObject {
        var immersive: Bool
        private weak var refreshControl: UIRefreshControl?

        init(immersive: Bool) { self.immersive = immersive }

        func attach(from probe: UIView) {
            guard let scrollView = ancestorVerticalScrollView(from: probe), let refreshControl = scrollView.refreshControl else { return }
            if self.refreshControl !== refreshControl {
                self.refreshControl?.removeTarget(self, action: #selector(refreshTriggered), for: .valueChanged)
                self.refreshControl = refreshControl
                refreshControl.addTarget(self, action: #selector(refreshTriggered), for: .valueChanged)
            }
            refreshControl.tintColor = immersive ? UIColor.white.withAlphaComponent(0.96) : UIColor.label
            refreshControl.backgroundColor = .clear
            refreshControl.alpha = 1
            refreshControl.isHidden = false
            refreshControl.layer.zPosition = 1000
            scrollView.bringSubviewToFront(refreshControl)
        }

        func detach() {
            refreshControl?.removeTarget(self, action: #selector(refreshTriggered), for: .valueChanged)
            refreshControl = nil
        }

        @objc private func refreshTriggered() {
            let feedback = UIImpactFeedbackGenerator(style: .light)
            feedback.prepare()
            feedback.impactOccurred(intensity: 0.55)
        }

        private func ancestorVerticalScrollView(from probe: UIView) -> UIScrollView? {
            var current: UIView? = probe
            while let view = current {
                if let scrollView = view as? UIScrollView, !scrollView.isPagingEnabled { return scrollView }
                current = view.superview
            }
            return nil
        }
    }
}

struct V3HomeOwnedRefreshControl: UIViewRepresentable {
    let onRefresh: (@escaping () -> Void) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRefresh: onRefresh) }

    func makeUIView(context: Context) -> V3HomeRefreshStyleProbeView {
        let view = V3HomeRefreshStyleProbeView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.hierarchyDidChange = { [weak coordinator = context.coordinator] probe in coordinator?.attach(from: probe) }
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.attach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: V3HomeRefreshStyleProbeView, context: Context) {
        context.coordinator.onRefresh = onRefresh
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak uiView] in
            guard let uiView else { return }
            coordinator?.attach(from: uiView)
        }
    }

    static func dismantleUIView(_ uiView: V3HomeRefreshStyleProbeView, coordinator: Coordinator) {
        uiView.hierarchyDidChange = nil
        coordinator.detach()
    }

    final class Coordinator: NSObject {
        var onRefresh: (@escaping () -> Void) -> Void
        private weak var scrollView: UIScrollView?
        private let refreshControl = UIRefreshControl()
        /// 首页沉浸式布局下，系统转圈会落到灵动岛后面，刷新时还会被系统重新排版。
        /// 这里系统控件只负责触发刷新、始终不可见；从下拉到刷新结束都只显示这一个固定在安全区下方的转圈。
        private let indicator = UIActivityIndicatorView(style: .medium)
        private var contentOffsetObservation: NSKeyValueObservation?
        private var restingTopInset: CGFloat = 0
        /// 转圈中心距顶部安全区的距离与颜色：轮播开启时在服务器按钮同一行（白色）；关闭轮播时该行盖着毛玻璃，转圈要放到毛玻璃下沿之下（跟随系统前景色）。
        var indicatorTop: CGFloat = 18
        var indicatorColor: UIColor = UIColor.white.withAlphaComponent(0.96)

        init(onRefresh: @escaping (@escaping () -> Void) -> Void) {
            self.onRefresh = onRefresh
            super.init()
            refreshControl.addTarget(self, action: #selector(refreshTriggered), for: .valueChanged)
            indicator.hidesWhenStopped = false
            indicator.isUserInteractionEnabled = false
            indicator.alpha = 0
        }

        func attach(from probe: UIView) {
            guard let scrollView = ancestorVerticalScrollView(from: probe) else { return }
            if self.scrollView !== scrollView {
                if let old = self.scrollView, old.refreshControl === refreshControl { old.refreshControl = nil }
                self.scrollView = scrollView
                contentOffsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in self?.updatePullProgress(scrollView) }
            }
            if scrollView.refreshControl !== refreshControl { scrollView.refreshControl = refreshControl }
            refreshControl.alpha = 0
            placeIndicator(over: scrollView)
        }

        func detach() {
            contentOffsetObservation?.invalidate()
            contentOffsetObservation = nil
            if let scrollView, scrollView.refreshControl === refreshControl { scrollView.refreshControl = nil }
            self.scrollView = nil
            refreshControl.endRefreshing()
            indicator.stopAnimating()
            indicator.removeFromSuperview()
        }

        @objc private func refreshTriggered() {
            let feedback = UIImpactFeedbackGenerator(style: .light)
            feedback.prepare()
            feedback.impactOccurred(intensity: 0.55)
            indicator.transform = .identity
            indicator.alpha = 1
            indicator.startAnimating()
            DiagnosticsLogger.shared.log("HomeRefresh", "spinner start center=\(indicator.center)")
            onRefresh { [weak self] in
                DispatchQueue.main.async { self?.finishRefresh() }
            }
        }

        private func finishRefresh() {
            refreshControl.endRefreshing()
            UIView.animate(withDuration: 0.25, animations: { self.indicator.alpha = 0 }, completion: { _ in
                guard !self.refreshControl.isRefreshing else { return }
                self.indicator.stopAnimating()
            })
            DiagnosticsLogger.shared.log("HomeRefresh", "spinner finish")
        }

        /// 下拉阶段：转圈随下拉距离逐渐显现并跟着转动，到触发刷新时直接开始旋转，中间不切换控件。
        private func updatePullProgress(_ scrollView: UIScrollView) {
            guard !refreshControl.isRefreshing, !indicator.isAnimating else { return }
            if !scrollView.isDragging, !scrollView.isDecelerating { restingTopInset = scrollView.adjustedContentInset.top }
            let pull = -(scrollView.contentOffset.y + restingTopInset)
            let progress = min(1, max(0, (pull - 10) / 60))
            indicator.alpha = progress
            indicator.transform = CGAffineTransform(rotationAngle: max(0, pull) / 60 * .pi)
        }

        /// 转圈放在滚动视图的父视图里（不随内容滚动），位置在顶部安全区下方 `indicatorTop` 处。
        private func placeIndicator(over scrollView: UIScrollView) {
            guard let host = scrollView.superview else { return }
            if indicator.superview !== host { indicator.removeFromSuperview(); host.addSubview(indicator) }
            let safeTop = host.window?.safeAreaInsets.top ?? host.safeAreaInsets.top
            indicator.color = indicatorColor
            indicator.center = CGPoint(x: scrollView.frame.midX, y: scrollView.frame.minY + safeTop + indicatorTop)
            indicator.layer.zPosition = 1001
            host.bringSubviewToFront(indicator)
        }

        private func ancestorVerticalScrollView(from probe: UIView) -> UIScrollView? {
            var current: UIView? = probe
            while let view = current {
                if let scrollView = view as? UIScrollView, !scrollView.isPagingEnabled { return scrollView }
                current = view.superview
            }
            return nil
        }
    }
}
