import SwiftUI
import UIKit

/// Fades the shared system bar across push/pop between a page that hides it and one that shows it.
/// SwiftUI flips the bar's hidden state at the start of the transition (recorded on device: the library title vanished in one frame when swiping back to Home), so the bar itself cannot be faded on the way out.
private final class NavigationBarFadeTransitionViewController: UIViewController {
    // Declared visibility per stack entry; read only by the other side of a transition.
    private static let declaredVisibility = NSMapTable<UIViewController, NSNumber>.weakToStrongObjects()

    var isBarVisible = true {
        didSet { register() }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        register()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        register()
        guard isBarVisible, let navigationController, let coordinator = owningDestinationController()?.transitionCoordinator,
              let from = coordinator.viewController(forKey: .from), Self.declaresHidden(from) else { return }
        // Hidden page → this page: bring the bar in with the transition progress instead of popping it in.
        let bar = navigationController.navigationBar
        bar.alpha = 0
        coordinator.animate(alongsideTransition: { _ in bar.alpha = 1 }, completion: { _ in bar.alpha = 1 })
        DiagnosticsLogger.shared.log("NavigationVisual", "event=bar-fade-in interactive=\(coordinator.isInteractive) barHidden=\(navigationController.isNavigationBarHidden)")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBarVisible, let navigationController, let coordinator = owningDestinationController()?.transitionCoordinator,
              let to = coordinator.viewController(forKey: .to), Self.declaresHidden(to) else { return }
        // This page → hidden page: fade a still of the outgoing bar in place, tracking the swipe; the real bar stays transparent until the transition ends.
        let bar = navigationController.navigationBar
        let snapshot = bar.isHidden ? nil : bar.snapshotView(afterScreenUpdates: false)
        if let snapshot {
            snapshot.frame = bar.frame
            snapshot.isUserInteractionEnabled = false
            navigationController.view.insertSubview(snapshot, aboveSubview: bar)
        }
        bar.alpha = 0
        coordinator.animate(alongsideTransition: { _ in snapshot?.alpha = 0 }, completion: { _ in
            snapshot?.removeFromSuperview()
            bar.alpha = 1
        })
        DiagnosticsLogger.shared.log("NavigationVisual", "event=bar-fade-out interactive=\(coordinator.isInteractive) barHidden=\(bar.isHidden) snapshot=\(snapshot != nil)")
    }

    private static func declaresHidden(_ controller: UIViewController) -> Bool {
        declaredVisibility.object(forKey: controller)?.boolValue == false
    }

    private func register() {
        guard let owner = owningDestinationController() else { return }
        Self.declaredVisibility.setObject(NSNumber(value: isBarVisible), forKey: owner)
    }

    private func owningDestinationController() -> UIViewController? {
        guard let navigationController else { return nil }
        var current: UIViewController = self
        while let next = current.parent, next !== navigationController { current = next }
        return current.parent === navigationController ? current : nil
    }
}

struct NavigationBarFadeTransitionBridge: UIViewControllerRepresentable {
    let isBarVisible: Bool

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = NavigationBarFadeTransitionViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        controller.isBarVisible = isBarVisible
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        (uiViewController as? NavigationBarFadeTransitionViewController)?.isBarVisible = isBarVisible
    }
}
