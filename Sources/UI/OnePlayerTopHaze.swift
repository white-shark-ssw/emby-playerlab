import SwiftUI
import UIKit

enum OnePlayerHazeMetrics {
    /// 30pt pill with ~2.5pt above and below, so the haze starts clearing just under the pill.
    static let libraryTabStripHeight: CGFloat = 35
    /// Without a header, the haze profile is anchored this far above the navigation bar bottom (measured against Rex on iPhone 15 Pro Max).
    static let navigationBarOverlap: CGFloat = 21
    /// Without a header, the list's top inset sits this far below the navigation bar bottom, so the resting first row
    /// (plus the list's own 8pt top padding) starts ~49pt under the title centre like Rex, fully below the haze.
    static let navigationBarRestingInset: CGFloat = 19
    /// Eased 1 → 0 ramp; a linear ramp leaves a visible seam where the haze meets clear content.
    static func easeOut(_ t: CGFloat) -> CGFloat { let x = min(1, max(0, t)); return 1 - x * x * (3 - 2 * x) }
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
            let hazeTop = headerHeight > 0 ? proxy.safeAreaInsets.top + headerHeight : proxy.safeAreaInsets.top - OnePlayerHazeMetrics.navigationBarOverlap
            let top = headerHeight > 0 ? hazeTop : proxy.safeAreaInsets.top + OnePlayerHazeMetrics.navigationBarRestingInset
            // The server root lays pages out past the bottom safe area, so a page can report 0 here; the root passes the real inset.
            let bottom = max(proxy.safeAreaInsets.bottom, deviceBottomInset)
            ZStack(alignment: .top) {
                content(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0))
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
                OnePlayerTopHaze(profile: headerHeight > 0 ? .header(contentTop: hazeTop) : .navigationBar(contentTop: hazeTop))
                if headerHeight > 0 { OnePlayerTopmostTouchLayer(content: header).frame(height: headerHeight) }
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

/// Hosts SwiftUI in its own UIKit view so it sits above the UIKit lists in the hosting view's subviews.
/// Drawn over the full-bleed poster wall as plain SwiftUI, the tab pills were hard to hit on device: the list underneath took many taps (Build369).
struct OnePlayerTopmostTouchLayer<Content: View>: UIViewControllerRepresentable {
    let content: Content

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let controller = UIHostingController(rootView: content)
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) { controller.rootView = content }
}

/// Where the haze is solid, where it is clear, and how the backdrop wash runs, in points from the screen top.
struct OnePlayerHazeProfile: Equatable {
    /// Kept low: larger radii visibly smear artwork edges instead of reading as frosted glass.
    let maxBlurRadius: CGFloat
    let blurSolidEnd: CGFloat
    let blurClear: CGFloat
    let washTop: Double
    let washAtSolidEnd: Double
    let washClear: CGFloat

    /// Tab strip pages: full haze behind the pills, clear 14pt under them.
    static func header(contentTop: CGFloat) -> Self {
        Self(maxBlurRadius: 8, blurSolidEnd: contentTop, blurClear: contentTop + 14, washTop: 0.55, washAtSolidEnd: 0.22, washClear: contentTop + 14)
    }

    /// Rex-style: the wash covers the status bar, the blur ramps from the status bar bottom to just under the title,
    /// so artwork behind the title stays visible but soft.
    static func navigationBar(contentTop: CGFloat) -> Self {
        Self(maxBlurRadius: 12, blurSolidEnd: contentTop - 28, blurClear: contentTop + 26, washTop: 0.85, washAtSolidEnd: 0.15, washClear: contentTop - 10)
    }
}

/// Variable blur plus a backdrop-coloured wash at the top of the page, both easing out to clear content.
struct OnePlayerTopHaze: View {
    let profile: OnePlayerHazeProfile

    var body: some View {
        let height = max(1, profile.blurClear, profile.washClear)
        ZStack(alignment: .top) {
            OnePlayerVariableBlur(maxRadius: profile.maxBlurRadius, solidFraction: max(0, profile.blurSolidEnd) / profile.blurClear)
                .frame(height: profile.blurClear)
            // Full-page backdrop masked to the top band, so the wash matches the page gradient pixel for pixel.
            OnePlayerBackdrop()
                .mask(alignment: .top) {
                    LinearGradient(stops: Self.washStops(profile, height: height), startPoint: .top, endPoint: .bottom)
                        .frame(height: height)
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func washStops(_ profile: OnePlayerHazeProfile, height: CGFloat) -> [Gradient.Stop] {
        let solid = min(max(0, profile.blurSolidEnd), profile.washClear) / height
        let clear = profile.washClear / height
        var stops: [Gradient.Stop] = [.init(color: .black.opacity(profile.washTop), location: 0)]
        // Ease from the top value to the solid-end value, then out to zero, so neither end shows a seam.
        for step in 1...6 {
            let t = CGFloat(step) / 6
            let value = profile.washAtSolidEnd + (profile.washTop - profile.washAtSolidEnd) * Double(OnePlayerHazeMetrics.easeOut(t))
            stops.append(.init(color: .black.opacity(value), location: solid * t))
        }
        for step in 1...8 {
            let t = CGFloat(step) / 8
            stops.append(.init(color: .black.opacity(profile.washAtSolidEnd * Double(OnePlayerHazeMetrics.easeOut(t))), location: solid + (clear - solid) * t))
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
    /// 刷新期间 UIRefreshControl 会把自己的高度加进 contentInset.top，结束时再减掉；这时覆盖它，结束后内容会被整体顶上去，所以刷新中不改。
    func setTopContentInset(_ inset: CGFloat) {
        guard contentInset.top != inset, refreshControl?.isRefreshing != true else { return }
        let resting = !isDragging && !isDecelerating && refreshControl?.isRefreshing != true && contentOffset.y <= -adjustedContentInset.top + 1
        contentInset.top = inset
        verticalScrollIndicatorInsets.top = inset
        if resting { contentOffset.y = -adjustedContentInset.top }
    }
}
