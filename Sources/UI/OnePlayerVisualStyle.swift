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
    static let cardFill = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.07) : UIColor(white: 1, alpha: 0.62) }
    /// Hairline around posters and cards; gives artwork an edge against the tinted backdrop.
    static let hairline = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.08) }
    static let posterCornerRadius: CGFloat = 12
}

extension View {
    func onePlayerBackdrop() -> some View { background(OnePlayerBackdrop().ignoresSafeArea()) }

    func onePlayerCard(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(Color(uiColor: OnePlayerSurface.cardFill))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(uiColor: OnePlayerSurface.hairline), lineWidth: 0.5))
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

// One settings look for every settings page: same icon tile, type sizes, row height and divider inset.
enum OnePlayerSettingsMetrics {
    static let rowHeight: CGFloat = 52
    static let iconSize: CGFloat = 30
    static let horizontalPadding: CGFloat = 14
    static let dividerInset: CGFloat = horizontalPadding + iconSize + 12
}

struct OnePlayerSettingsIcon: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: OnePlayerSettingsMetrics.iconSize, height: OnePlayerSettingsMetrics.iconSize)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint))
    }
}

struct OnePlayerSettingsRow<Accessory: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    let accessory: Accessory

    init(_ title: String, systemImage: String, tint: Color, @ViewBuilder accessory: () -> Accessory) {
        self.title = title; self.systemImage = systemImage; self.tint = tint; self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 12) {
            OnePlayerSettingsIcon(systemName: systemImage, tint: tint)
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
    init(_ title: String, systemImage: String, tint: Color, value: String? = nil, chevron: Bool = true) {
        self.init(title, systemImage: systemImage, tint: tint) { OnePlayerSettingsValue(value: value, chevron: chevron) }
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
    var body: some View { Text(title).font(.footnote.weight(.semibold)).foregroundColor(.secondary).padding(.horizontal, 6) }
}

extension View {
    /// Translucent Form/List row surface, matching `onePlayerCard`.
    func onePlayerRowBackground() -> some View { listRowBackground(Color(uiColor: OnePlayerSurface.cardFill)) }
}
