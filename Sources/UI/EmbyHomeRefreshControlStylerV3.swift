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
        /// 首页沉浸式布局下系统转圈在刷新时会落到灵动岛后面；刷新期间改用固定在安全区下方的转圈，系统转圈只负责下拉阶段。
        private let refreshingIndicator = UIActivityIndicatorView(style: .medium)

        init(onRefresh: @escaping (@escaping () -> Void) -> Void) {
            self.onRefresh = onRefresh
            super.init()
            refreshControl.addTarget(self, action: #selector(refreshTriggered), for: .valueChanged)
        }

        func attach(from probe: UIView) {
            guard let scrollView = ancestorVerticalScrollView(from: probe) else { return }
            if self.scrollView !== scrollView {
                if let old = self.scrollView, old.refreshControl === refreshControl { old.refreshControl = nil }
                self.scrollView = scrollView
            }
            if scrollView.refreshControl !== refreshControl { scrollView.refreshControl = refreshControl }
            refreshControl.tintColor = UIColor.white.withAlphaComponent(0.96)
            refreshControl.backgroundColor = .clear
            refreshControl.alpha = refreshingIndicator.isAnimating ? 0 : 1
            refreshControl.isHidden = false
            refreshControl.layer.zPosition = 1000
            scrollView.bringSubviewToFront(refreshControl)
            placeRefreshingIndicator(over: scrollView)
        }

        func detach() {
            if let scrollView, scrollView.refreshControl === refreshControl { scrollView.refreshControl = nil }
            self.scrollView = nil
            refreshControl.endRefreshing()
            hideRefreshingIndicator()
            refreshingIndicator.removeFromSuperview()
        }

        @objc private func refreshTriggered() {
            let feedback = UIImpactFeedbackGenerator(style: .light)
            feedback.prepare()
            feedback.impactOccurred(intensity: 0.55)
            showRefreshingIndicator()
            onRefresh { [weak self] in
                DispatchQueue.main.async {
                    self?.refreshControl.endRefreshing()
                    self?.hideRefreshingIndicator()
                }
            }
        }

        /// 转圈放在滚动视图的父视图里（不随内容滚动），垂直位置在顶部安全区下方、与服务器按钮那一行对齐。
        private func placeRefreshingIndicator(over scrollView: UIScrollView) {
            guard let host = scrollView.superview else { return }
            if refreshingIndicator.superview !== host {
                refreshingIndicator.removeFromSuperview()
                refreshingIndicator.color = UIColor.white.withAlphaComponent(0.96)
                refreshingIndicator.hidesWhenStopped = true
                refreshingIndicator.isUserInteractionEnabled = false
                host.addSubview(refreshingIndicator)
            }
            let safeTop = host.window?.safeAreaInsets.top ?? host.safeAreaInsets.top
            refreshingIndicator.center = CGPoint(x: scrollView.frame.midX, y: scrollView.frame.minY + safeTop + 18)
            refreshingIndicator.layer.zPosition = 1001
            host.bringSubviewToFront(refreshingIndicator)
        }

        private func showRefreshingIndicator() {
            if let scrollView { placeRefreshingIndicator(over: scrollView) }
            // 转圈正在转动时修改 tintColor 不生效（Build323 录屏），所以直接隐藏整个系统控件。
            refreshControl.alpha = 0
            refreshingIndicator.startAnimating()
            DiagnosticsLogger.shared.log("HomeRefresh", "spinner show center=\(refreshingIndicator.center) host=\(refreshingIndicator.superview.map { String(describing: type(of: $0)) } ?? "none")")
        }

        private func hideRefreshingIndicator() {
            guard refreshingIndicator.isAnimating else { return }
            refreshingIndicator.stopAnimating()
            // 系统控件收起的动画（约 0.3 秒）结束后再恢复显示，免得收起途中的系统转圈又出现在灵动岛附近。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, !self.refreshingIndicator.isAnimating else { return }
                self.refreshControl.alpha = 1
            }
            DiagnosticsLogger.shared.log("HomeRefresh", "spinner hide")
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
