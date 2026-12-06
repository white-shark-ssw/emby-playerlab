import SwiftUI
import UIKit

enum OnePlayerHazeMetrics {
    /// Full haze behind the bar and header; it starts easing out `fadeAbove` over the content top and is clear `fadeBelow` under it.
    static let fadeAbove: CGFloat = 0
    static let fadeBelow: CGFloat = 14
    /// Kept low: larger radii visibly smear artwork edges instead of reading as frosted glass.
    static let maxBlurRadius: CGFloat = 8
    /// 30pt pill with ~2.5pt above and below, so the haze starts clearing just under the pill.
    static let libraryTabStripHeight: CGFloat = 35
    /// Tucks the strip up into the empty bottom of the navigation bar; kept small because the bar takes touches in its bounds.
    static let libraryTabStripLift: CGFloat = 4
    /// Eased 1 → 0 ramp; a linear ramp leaves a visible seam where the haze meets clear content.
    static func easeOut(_ t: CGFloat) -> CGFloat { let x = min(1, max(0, t)); return 1 - x * x * (3 - 2 * x) }
}

/// Full-bleed scrolling page: content runs under the navigation bar and an optional header, and a progressive haze
/// (variable blur + backdrop wash) softens whatever scrolls beneath them. `content` receives the insets it must keep clear.
struct OnePlayerHazedPage<Header: View, Content: View>: View {
    let headerHeight: CGFloat
    let headerLift: CGFloat
    let header: Header
    let content: (EdgeInsets) -> Content
    @Environment(\.serverDockBottomInset) private var deviceBottomInset

    init(headerHeight: CGFloat = 0, headerLift: CGFloat = 0, @ViewBuilder header: () -> Header, @ViewBuilder content: @escaping (EdgeInsets) -> Content) {
        self.headerHeight = headerHeight
        self.headerLift = headerLift
        self.header = header()
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top + headerHeight - headerLift
            // The server root lays pages out past the bottom safe area, so a page can report 0 here; the root passes the real inset.
            let bottom = max(proxy.safeAreaInsets.bottom, deviceBottomInset)
            ZStack(alignment: .top) {
                content(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0))
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
                OnePlayerTopHaze(contentTop: top)
                header.frame(height: headerHeight).offset(y: -headerLift)
            }
        }
        // Each destination owns a transparent bar, so the haze (not the system bar material) is what content scrolls under.
        .immersiveSystemNavigationAppearance()
    }
}

extension OnePlayerHazedPage where Header == EmptyView {
    init(@ViewBuilder content: @escaping (EdgeInsets) -> Content) {
        self.init(headerHeight: 0, headerLift: 0, header: { EmptyView() }, content: content)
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
                    LinearGradient(stops: Self.washStops(solid: solid), startPoint: .top, endPoint: .bottom)
                        .frame(height: height)
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func washStops(solid: CGFloat) -> [Gradient.Stop] {
        var stops: [Gradient.Stop] = [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.22), location: solid)]
        for step in 1...8 {
            let t = CGFloat(step) / 8
            stops.append(.init(color: .black.opacity(0.22 * OnePlayerHazeMetrics.easeOut(t)), location: solid + (1 - solid) * t))
        }
        return stops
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
        let height = 256
        guard let context = CGContext(data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let solid = min(1, max(0, solidFraction))
        // CG origin is bottom-left: location 0 is the image top, painted at y = height.
        var colors = [UIColor.black.cgColor, UIColor.black.cgColor]
        var locations: [CGFloat] = [0, solid]
        for step in 1...12 {
            let t = CGFloat(step) / 12
            colors.append(UIColor.black.withAlphaComponent(OnePlayerHazeMetrics.easeOut(t)).cgColor)
            locations.append(solid + (1 - solid) * t)
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else { return nil }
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
