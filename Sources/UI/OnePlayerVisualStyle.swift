import SwiftUI
import UIKit

/// Settled home-carousel base color. While the carousel is on, every page backdrop reuses it so tabs don't jump between palettes.
/// Written only by the carousel presentation (settle) and cleared when the carousel has no items.
final class OnePlayerBackdropTint: ObservableObject {
    static let shared = OnePlayerBackdropTint()
    @Published private(set) var color: UIColor?
    func update(_ value: UIColor?) { if color != value { color = value } }
}

// Shared page backdrop and card surfaces. Static, so it costs one composite per page and nothing while scrolling.
struct OnePlayerBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var tint = OnePlayerBackdropTint.shared

    var body: some View {
        ZStack {
            if let color = tint.color { Color(uiColor: color) } else { fixedGradient }
        }
        .animation(.easeInOut(duration: 0.6), value: tint.color)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var fixedGradient: some View {
        let dark = colorScheme == .dark
        return GeometryReader { geometry in
            let span = max(geometry.size.width, geometry.size.height)
            ZStack {
                dark ? Color(red: 0.09, green: 0.08, blue: 0.11) : Color(red: 0.96, green: 0.95, blue: 0.98)
                glow(dark ? Color(red: 0.36, green: 0.25, blue: 0.52) : Color(red: 0.82, green: 0.74, blue: 0.97), opacity: dark ? 0.75 : 0.70, at: UnitPoint(x: 0.80, y: 0.55), radius: span * 0.70)
                glow(dark ? Color(red: 0.46, green: 0.19, blue: 0.30) : Color(red: 0.99, green: 0.79, blue: 0.85), opacity: dark ? 0.70 : 0.65, at: UnitPoint(x: 0.15, y: 1.00), radius: span * 0.60)
                glow(dark ? Color(red: 0.20, green: 0.21, blue: 0.44) : Color(red: 0.76, green: 0.84, blue: 0.99), opacity: dark ? 0.60 : 0.60, at: UnitPoint(x: 0.00, y: 0.12), radius: span * 0.55)
            }
        }
        .drawingGroup()
    }

    private func glow(_ color: Color, opacity: Double, at center: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: center, startRadius: 0, endRadius: radius)
    }
}

enum OnePlayerSurface {
    /// Translucent card fill so the page backdrop shows through settings / list cards.
    static let cardFill = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.06) : UIColor(white: 1, alpha: 0.55) }
    /// Hairline around posters and cards; gives artwork an edge against the tinted backdrop.
    static let hairline = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.08) }
    /// Softer edge for cards so they read as part of the backdrop rather than boxes on top of it.
    static let cardStroke = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 1, alpha: 0.70) }
    static let posterCornerRadius: CGFloat = 12
}

extension View {
    func onePlayerBackdrop() -> some View { background(OnePlayerBackdrop().ignoresSafeArea()) }

    /// Same frosted capsule as the floating Dock, for inputs and chips.
    func onePlayerGlassCapsule() -> some View {
        background(Capsule().fill(.ultraThinMaterial))
            .overlay(Capsule().strokeBorder(Color(uiColor: OnePlayerSurface.hairline), lineWidth: 0.5))
    }

    func onePlayerCard(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(Color(uiColor: OnePlayerSurface.cardFill))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(uiColor: OnePlayerSurface.cardStroke), lineWidth: 0.75))
    }
}

/// Missing-cover look shared by UIKit cells and SwiftUI images: a soft per-item hue gradient that lets the page backdrop show through.
enum OnePlayerArtworkPlaceholderStyle {
    /// Stable across launches (unlike `hashValue`), so an item keeps its hue.
    static func hue(for seed: String) -> CGFloat {
        var hash: UInt32 = 2_166_136_261
        for byte in seed.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return CGFloat(hash % 360) / 360
    }

    static func colors(seed: String, dark: Bool) -> [UIColor] {
        let base = hue(for: seed), shifted = (base + 0.08).truncatingRemainder(dividingBy: 1)
        return dark
            ? [UIColor(hue: base, saturation: 0.42, brightness: 0.62, alpha: 0.34), UIColor(hue: shifted, saturation: 0.30, brightness: 0.40, alpha: 0.16)]
            : [UIColor(hue: base, saturation: 0.22, brightness: 0.98, alpha: 0.80), UIColor(hue: shifted, saturation: 0.10, brightness: 1.00, alpha: 0.50)]
    }

    static func symbolColor(dark: Bool) -> UIColor { dark ? UIColor(white: 1, alpha: 0.50) : UIColor(white: 0, alpha: 0.26) }

    /// Emby image URLs are `/Items/{id}/Images/...`; the item id keeps SwiftUI and UIKit placeholders on the same hue.
    static func seed(for url: URL?) -> String {
        guard let parts = url?.pathComponents, let index = parts.lastIndex(where: { $0.caseInsensitiveCompare("Items") == .orderedSame }), index + 1 < parts.count else { return url?.path ?? "" }
        return parts[index + 1]
    }
}

struct OnePlayerArtworkPlaceholder: View {
    let systemImage: String?
    let seed: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: OnePlayerArtworkPlaceholderStyle.colors(seed: seed, dark: dark).map { Color(uiColor: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: min(34, max(16, geometry.size.width * 0.22)), weight: .light))
                        .foregroundColor(Color(uiColor: OnePlayerArtworkPlaceholderStyle.symbolColor(dark: dark)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

final class OnePlayerArtworkPlaceholderView: UIView {
    private let gradient = CAGradientLayer()
    private let symbol = UIImageView()
    private var seed = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false; clipsToBounds = true
        layer.cornerRadius = OnePlayerSurface.posterCornerRadius; layer.cornerCurve = .continuous
        gradient.startPoint = CGPoint(x: 0, y: 0); gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient)
        symbol.contentMode = .scaleAspectFit; addSubview(symbol)
        applyColors()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(systemImage: String, seed: String) {
        symbol.image = UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(weight: .light))
        guard seed != self.seed else { return }
        self.seed = seed; applyColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true); gradient.frame = bounds; CATransaction.commit()
        let side = min(34, max(18, bounds.width * 0.24))
        symbol.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle { applyColors() }
    }

    private func applyColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.colors = OnePlayerArtworkPlaceholderStyle.colors(seed: seed, dark: dark).map(\.cgColor)
        CATransaction.commit()
        symbol.tintColor = OnePlayerArtworkPlaceholderStyle.symbolColor(dark: dark)
    }
}

extension UIView {
    /// CALayer border colors are not dynamic; call again from traitCollectionDidChange.
    func applyPosterHairline() {
        layer.borderWidth = 0.75
        layer.borderColor = OnePlayerSurface.hairline.resolvedColor(with: traitCollection).cgColor
    }
}

extension View {
    /// Form / List pages: hide the grouped table background so the page backdrop shows (iOS 16+; iOS 15 keeps the system background).
    @ViewBuilder
    func onePlayerFormBackdrop() -> some View {
        if #available(iOS 16.0, *) { scrollContentBackground(.hidden).onePlayerBackdrop() } else { self }
    }
}

// One settings look for every settings page: line icons in the text color, same type sizes, row height and divider inset.
enum OnePlayerSettingsMetrics {
    static let rowHeight: CGFloat = 56
    static let iconSize: CGFloat = 26
    static let horizontalPadding: CGFloat = 18
    static let iconSpacing: CGFloat = 14
    static let cardCornerRadius: CGFloat = 20
    static let dividerInset: CGFloat = horizontalPadding + iconSize + iconSpacing
}

struct OnePlayerSettingsIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .regular))
            .foregroundColor(.primary)
            .frame(width: OnePlayerSettingsMetrics.iconSize, height: OnePlayerSettingsMetrics.iconSize)
    }
}

struct OnePlayerSettingsRow<Accessory: View>: View {
    let title: String
    let systemImage: String
    let accessory: Accessory

    init(_ title: String, systemImage: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title; self.systemImage = systemImage; self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: OnePlayerSettingsMetrics.iconSpacing) {
            OnePlayerSettingsIcon(systemName: systemImage)
            Text(title).font(.body).foregroundColor(.primary).lineLimit(1)
            Spacer(minLength: 8)
            accessory
        }
        .padding(.horizontal, OnePlayerSettingsMetrics.horizontalPadding)
        .frame(minHeight: OnePlayerSettingsMetrics.rowHeight)
        .contentShape(Rectangle())
    }
}

extension OnePlayerSettingsRow where Accessory == OnePlayerSettingsValue {
    init(_ title: String, systemImage: String, value: String? = nil, chevron: Bool = true) {
        self.init(title, systemImage: systemImage) { OnePlayerSettingsValue(value: value, chevron: chevron) }
    }
}

struct OnePlayerSettingsValue: View {
    let value: String?
    let chevron: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let value { Text(value).font(.subheadline).foregroundColor(.secondary).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(Color(uiColor: .tertiaryLabel)) }
        }
    }
}

struct OnePlayerSettingsDivider: View {
    var body: some View { Divider().padding(.leading, OnePlayerSettingsMetrics.dividerInset) }
}

struct OnePlayerSettingsSectionTitle: View {
    let title: String
    var body: some View { Text(title).font(.subheadline).foregroundColor(.secondary).padding(.horizontal, 6) }
}

extension View {
    /// Translucent Form/List row surface, matching `onePlayerCard`.
    func onePlayerRowBackground() -> some View { listRowBackground(Color(uiColor: OnePlayerSurface.cardFill)) }
}
