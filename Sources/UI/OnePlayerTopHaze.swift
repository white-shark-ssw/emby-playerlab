import SwiftUI
import UIKit

enum OnePlayerHazeMetrics {
    /// The haze eases out across the content top: from `fadeAbove` over it to `fadeBelow` under it, so resting posters stay crisp.
    static let fadeAbove: CGFloat = 14
    static let fadeBelow: CGFloat = 14
    static let maxBlurRadius: CGFloat = 18
    static let libraryTabStripHeight: CGFloat = 46
}

/// Full-bleed scrolling page: content runs under the navigation bar and an optional header, and a progressive haze
/// (variable blur + backdrop wash) softens whatever scrolls beneath them. `content` receives the insets it must keep clear.
struct OnePlayerHazedPage<Header: View, Content: View>: View {
    let headerHeight: CGFloat
    let header: Header
    let content: (EdgeInsets) -> Content
    @Environment(\.serverDockBottomInset) private var deviceBottomInset

    init(headerHeight: CGFloat = 0, @ViewBuilder header: () -> Header, @ViewBuilder content: @escaping (EdgeInsets) -> Content) {
        self.headerHeight = headerHeight
        self.header = header()
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top + headerHeight
            // The server root lays pages out past the bottom safe area, so a page can report 0 here; the root passes the real inset.
            let bottom = max(proxy.safeAreaInsets.bottom, deviceBottomInset)
            ZStack(alignment: .top) {
                content(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0))
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
                OnePlayerTopHaze(contentTop: top)
                header.frame(height: headerHeight)
            }
        }
        // Each destination owns a transparent bar, so the haze (not the system bar material) is what content scrolls under.
        .immersiveSystemNavigationAppearance()
    }
}

extension OnePlayerHazedPage where Header == EmptyView {
    init(@ViewBuilder content: @escaping (EdgeInsets) -> Content) {
        self.init(headerHeight: 0, header: { EmptyView() }, content: content)
    }
}

/// Strong blur and a backdrop-coloured wash behind the bar and header, easing to clear just below `contentTop`.
struct OnePlayerTopHaze: View {
    let contentTop: CGFloat

    var body: some View {
        let height = contentTop + OnePlayerHazeMetrics.fadeBelow
        let solid = height > 0 ? max(0, contentTop - OnePlayerHazeMetrics.fadeAbove) / height : 0
        ZStack(alignment: .top) {
            OnePlayerVariableBlur(maxRadius: OnePlayerHazeMetrics.maxBlurRadius, solidFraction: solid)
                .frame(height: height)
            // Full-page backdrop masked to the top band, so the wash matches the page gradient pixel for pixel.
            OnePlayerBackdrop()
                .mask(alignment: .top) {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.72), location: 0),
                        .init(color: .black.opacity(0.5), location: solid * 0.55),
                        .init(color: .black.opacity(0.3), location: solid),
                        .init(color: .black.opacity(0), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Progressive blur: radius is `maxRadius` down to `solidFraction` of the height, then eases to zero at the bottom.
struct OnePlayerVariableBlur: UIViewRepresentable {
    let maxRadius: CGFloat
    let solidFraction: CGFloat

    func makeUIView(context: Context) -> OnePlayerVariableBlurView { OnePlayerVariableBlurView() }
    func updateUIView(_ view: OnePlayerVariableBlurView, context: Context) { view.configure(maxRadius: maxRadius, solidFraction: solidFraction) }
}

/// Uses the system `variableBlur` CAFilter on the effect view's backdrop layer (private API; app is TrollStore-only).
final class OnePlayerVariableBlurView: UIVisualEffectView {
    private var filter: NSObject?
    private var configured: (CGFloat, CGFloat)?

    init() {
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        let className = String("retliFAC".reversed())
        let selector = NSSelectorFromString(String(":epyThtiWretlif".reversed()))
        guard let filterClass = NSClassFromString(className) as AnyObject as? NSObjectProtocol,
              let filter = filterClass.perform(selector, with: "variableBlur")?.takeUnretainedValue() as? NSObject else { return }
        filter.setValue(true, forKey: "inputNormalizeEdges")
        self.filter = filter
        // Keep only the backdrop; the stock tint and grain layers would add a flat grey band.
        for subview in subviews.dropFirst() { subview.alpha = 0 }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(maxRadius: CGFloat, solidFraction: CGFloat) {
        guard let filter, configured.map({ $0 != (maxRadius, solidFraction) }) ?? true else { return }
        configured = (maxRadius, solidFraction)
        filter.setValue(maxRadius, forKey: "inputRadius")
        filter.setValue(Self.maskImage(solidFraction: solidFraction), forKey: "inputMaskImage")
        subviews.first?.layer.filters = [filter]
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window, let backdrop = subviews.first?.layer else { return }
        backdrop.setValue(window.screen.scale, forKey: "scale")
    }

    // UIVisualEffectView rebuilds its backdrop filters on trait changes, which would drop the variable blur.
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {}

    private static func maskImage(solidFraction: CGFloat) -> CGImage? {
        let height = 128
        guard let context = CGContext(data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let solid = min(1, max(0, solidFraction))
        // CG origin is bottom-left: location 0 is the image top, painted at y = height.
        let colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.35).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
        let locations: [CGFloat] = [0, solid, solid + (1 - solid) * 0.5, 1]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return nil }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: .zero, options: [])
        return context.makeImage()
    }
}

extension UIScrollView {
    /// Moves the content top below a floating header; a list resting at the old top stays resting at the new one.
    func setTopContentInset(_ inset: CGFloat) {
        guard contentInset.top != inset else { return }
        let resting = !isDragging && !isDecelerating && refreshControl?.isRefreshing != true && contentOffset.y <= -adjustedContentInset.top + 1
        contentInset.top = inset
        verticalScrollIndicatorInsets.top = inset
        if resting { contentOffset.y = -adjustedContentInset.top }
    }
}
