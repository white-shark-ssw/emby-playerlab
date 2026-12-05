import SwiftUI
import UIKit

// Shared page backdrop and card surfaces. Static, so it costs one composite per page and nothing while scrolling.
struct OnePlayerBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        GeometryReader { geometry in
            let span = max(geometry.size.width, geometry.size.height)
            ZStack {
                dark ? Color(red: 0.09, green: 0.08, blue: 0.11) : Color(red: 0.96, green: 0.95, blue: 0.98)
                glow(dark ? Color(red: 0.36, green: 0.25, blue: 0.52) : Color(red: 0.82, green: 0.74, blue: 0.97), opacity: dark ? 0.75 : 0.70, at: UnitPoint(x: 0.80, y: 0.55), radius: span * 0.70)
                glow(dark ? Color(red: 0.46, green: 0.19, blue: 0.30) : Color(red: 0.99, green: 0.79, blue: 0.85), opacity: dark ? 0.70 : 0.65, at: UnitPoint(x: 0.15, y: 1.00), radius: span * 0.60)
                glow(dark ? Color(red: 0.20, green: 0.21, blue: 0.44) : Color(red: 0.76, green: 0.84, blue: 0.99), opacity: dark ? 0.60 : 0.60, at: UnitPoint(x: 0.00, y: 0.12), radius: span * 0.55)
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
