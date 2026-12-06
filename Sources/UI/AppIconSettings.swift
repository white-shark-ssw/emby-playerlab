import SwiftUI
import UIKit

/// Home-screen icon presets. iOS can only switch to icons compiled into the app, so user images are not possible.
/// Keep alternate names in sync with project.yml ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES and scripts/generate_oneplayer_icons.py.
enum AppIconOption: String, CaseIterable, Identifiable {
    case standard
    case halo
    case weave

    var id: String { rawValue }

    var alternateIconName: String? {
        switch self {
        case .standard: return nil
        case .halo: return "OnePlayerAltIcon"
        case .weave: return "OnePlayerIconWeave"
        }
    }

    var title: String {
        switch self {
        case .standard: return "默认"
        case .halo: return "光晕"
        case .weave: return "织线"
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

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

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
        AppIconSwitcher.set(option.alternateIconName) { error in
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

/// Switches the icon without the system "已更改图标" alert, as the user asked.
/// UIKit's private `_setAlternateIconName:completionHandler:` is the same call minus the alert; the public API is used if it is missing.
enum AppIconSwitcher {
    private typealias Completion = @convention(block) (NSError?) -> Void
    private typealias SetIcon = @convention(c) (AnyObject, Selector, NSString?, Completion?) -> Void

    static func set(_ name: String?, completion: @escaping (Error?) -> Void) {
        let app = UIApplication.shared
        let selector = NSSelectorFromString("_setAlternateIconName:completionHandler:")
        guard app.responds(to: selector), let method = class_getInstanceMethod(type(of: app), selector) else {
            app.setAlternateIconName(name, completionHandler: completion)
            return
        }
        let call = unsafeBitCast(method_getImplementation(method), to: SetIcon.self)
        let block: Completion = { error in completion(error) }
        call(app, selector, name as NSString?, block)
    }
}
