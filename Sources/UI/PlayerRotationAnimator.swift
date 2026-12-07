import UIKit

/// Rigid rotation for the player page.
/// iOS animates this overFullScreen page's rotation as a cross-fade between a snapshot of the old layout and the live new one, so the video and controls show twice at different angles (Build406/408 device recordings; switching to fullScreen did not change it).
/// Instead: suppress the system animation, cover the page with the current video frame at its old geometry, and rotate / scale that still into the new aspect-fit rect, like a native video player.
@MainActor
enum PlayerRotationAnimator {
    private static let duration: TimeInterval = 0.3

    static func viewWillTransition(in controller: UIViewController, to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) -> Bool {
        let rotation = coordinator.targetTransform
        guard rotation != .identity, let view = controller.view, let window = view.window,
              let surface = findSurface(in: view), let layer = surface.layer.sublayers?.compactMap({ $0 as? MPVMetalLayer }).first,
              surfaceFillsPage(surface, page: view), let frame = layer.currentFrameProvider?() else { return false }

        let imageSize = CGSize(width: frame.width, height: frame.height)
        let oldSize = view.bounds.size
        let backdrop = UIView(frame: CGRect(x: 0, y: 0, width: max(oldSize.width, oldSize.height) * 2, height: max(oldSize.width, oldSize.height) * 2))
        backdrop.center = CGPoint(x: oldSize.width / 2, y: oldSize.height / 2)
        backdrop.backgroundColor = .black
        backdrop.isUserInteractionEnabled = false
        let still = UIImageView(image: UIImage(cgImage: frame))
        still.contentMode = .scaleToFill
        still.bounds = CGRect(origin: .zero, size: aspectFit(imageSize, in: oldSize))
        still.center = backdrop.center
        view.addSubview(backdrop)
        view.addSubview(still)
        DiagnosticsLogger.shared.playback("PlayerUI", "rigid rotation begin from=\(Int(oldSize.width))x\(Int(oldSize.height)) to=\(Int(size.width))x\(Int(size.height)) frame=\(frame.width)x\(frame.height) window=\(Int(window.bounds.width))x\(Int(window.bounds.height))")

        UIView.setAnimationsEnabled(false)
        coordinator.animate(alongsideTransition: { _ in
            // Already at the new size; place the still where the old picture now appears (counter-rotated).
            backdrop.center = CGPoint(x: size.width / 2, y: size.height / 2)
            still.center = backdrop.center
            still.transform = rotation.inverted()
        }, completion: { _ in
            UIView.setAnimationsEnabled(true)
            view.bringSubviewToFront(backdrop)
            view.bringSubviewToFront(still)
            UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut], animations: {
                still.transform = .identity
                still.bounds = CGRect(origin: .zero, size: aspectFit(imageSize, in: size))
            }, completion: { _ in
                UIView.animate(withDuration: 0.12, animations: {
                    still.alpha = 0
                    backdrop.alpha = 0
                }, completion: { _ in
                    still.removeFromSuperview()
                    backdrop.removeFromSuperview()
                })
            })
        })
        return true
    }

    private static func findSurface(in view: UIView) -> MPVSurfaceUIView? {
        if let surface = view as? MPVSurfaceUIView { return surface }
        for subview in view.subviews { if let surface = findSurface(in: subview) { return surface } }
        return nil
    }

    /// Only plain full-page fit (no pinch zoom), where an aspect-fit still matches what MPV draws.
    private static func surfaceFillsPage(_ surface: MPVSurfaceUIView, page: UIView) -> Bool {
        let rect = surface.convert(surface.bounds, to: page)
        return abs(rect.width - page.bounds.width) < 1.5 && abs(rect.height - page.bounds.height) < 1.5
    }

    private static func aspectFit(_ content: CGSize, in container: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0 else { return container }
        let scale = min(container.width / content.width, container.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }
}
