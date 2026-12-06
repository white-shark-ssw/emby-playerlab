import SwiftUI
import UIKit

/// Home-screen icon presets. iOS can only switch to icons compiled into the app, so user images are not possible.
/// Keep alternate names in sync with project.yml ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES and scripts/generate_oneplayer_icons.py.
enum AppIconOption: String, CaseIterable, Identifiable {
    case standard
    case midnight
    case aurora
    case sunset
    case ocean
    case frost
    case mono

    var id: String { rawValue }

    var alternateIconName: String? {
        switch self {
        case .standard: return nil
        case .midnight: return "OnePlayerAltIcon"
        case .aurora: return "OnePlayerIconAurora"
        case .sunset: return "OnePlayerIconSunset"
        case .ocean: return "OnePlayerIconOcean"
        case .frost: return "OnePlayerIconFrost"
        case .mono: return "OnePlayerIconMono"
        }
    }

    var title: String {
        switch self {
        case .standard: return "默认"
        case .midnight: return "午夜"
        case .aurora: return "极光"
        case .sunset: return "日落"
        case .ocean: return "海洋"
        case .frost: return "霜白"
        case .mono: return "墨黑"
        }
    }

    var previewImageName: String { alternateIconName.map { "\($0)Preview" } ?? "OnePlayerDefaultPreview" }

    static var current: AppIconOption {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateIconName == name } ?? .standard
    }
}

struct AppIconPicker: View {
    @State private var selected = AppIconOption.current
    @State private var failure: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(AppIconOption.allCases) { option in
                Button { select(option) } label: { tile(option) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, OnePlayerSettingsMetrics.horizontalPadding - 4)
        .padding(.vertical, 16)
        if let failure {
            Text(failure).font(.footnote).foregroundColor(.secondary).padding(.horizontal, OnePlayerSettingsMetrics.horizontalPadding).padding(.bottom, 14)
        }
    }

    private func tile(_ option: AppIconOption) -> some View {
        let isSelected = option == selected
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return VStack(spacing: 8) {
            Image(option.previewImageName)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .frame(width: 58, height: 58)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color(uiColor: OnePlayerSurface.hairline), lineWidth: 0.75))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.accentColor, lineWidth: isSelected ? 2.5 : 0))
            Text(option.title)
                .font(.footnote)
                .foregroundColor(isSelected ? .primary : .secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    private func select(_ option: AppIconOption) {
        let supported = UIApplication.shared.supportsAlternateIcons
        DiagnosticsLogger.shared.app("AppIcon", "tap option=\(option.rawValue) current=\(UIApplication.shared.alternateIconName ?? "primary") supports=\(supported)")
        guard option != selected else { return }
        guard supported else { failure = "系统不支持切换图标（supportsAlternateIcons=false）"; return }
        UIApplication.shared.setAlternateIconName(option.alternateIconName) { error in
            if let error = error as NSError? { DiagnosticsLogger.shared.app("AppIcon", "set failed option=\(option.rawValue) domain=\(error.domain) code=\(error.code) \(error.localizedDescription)") }
            else { DiagnosticsLogger.shared.app("AppIcon", "set ok option=\(option.rawValue)") }
            // On failure keep showing the icon that is really set, and say why.
            DispatchQueue.main.async {
                selected = error == nil ? option : AppIconOption.current
                failure = error.map { "切换失败：\($0.localizedDescription)" }
            }
        }
    }
}
