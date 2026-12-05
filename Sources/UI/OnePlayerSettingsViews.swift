import SwiftUI
import UIKit

enum AppAppearanceSettings {
    static let interfaceStyleKey = "OnePlayer.Appearance.InterfaceStyle"
}

enum AppInterfaceStyle: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct AppearanceSettingsView: View {
    @AppStorage(AppAppearanceSettings.interfaceStyleKey) private var interfaceStyleRaw = AppInterfaceStyle.system.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                OnePlayerSettingsSectionTitle(title: "通用")
                appearanceCard {
                    OnePlayerSettingsRow("界面风格", systemImage: "circle.lefthalf.filled", tint: .pink) {
                        Picker("界面风格", selection: $interfaceStyleRaw) {
                            ForEach(AppInterfaceStyle.allCases) { style in Text(style.title).tag(style.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 30)
        }
        .onePlayerBackdrop()
        .navigationTitle("外观设置")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }

    @ViewBuilder
    private func appearanceCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .onePlayerCard(cornerRadius: 14)
    }
}

struct OnePlayerServerSettingsView: View {
    let session: EmbySession
    let onClose: () -> Void

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    V3PageHeader(title: "设置", onClose: onClose).padding(.horizontal, -16)
                    settingsCard {
                        OnePlayerSettingsRow("服务器", systemImage: "server.rack", tint: .indigo, value: session.serverName, chevron: false)
                        OnePlayerSettingsDivider()
                        OnePlayerSettingsRow("用户", systemImage: "person.fill", tint: .blue, value: session.user.name, chevron: false)
                        OnePlayerSettingsDivider()
                        OnePlayerSettingsRow("版本", systemImage: "info", tint: .gray, value: session.serverVersion, chevron: false)
                    }
                    settingsCard {
                        NavigationLink(destination: AppearanceSettingsView()) { OnePlayerSettingsRow("外观设置", systemImage: "paintbrush.fill", tint: .pink) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: PlayerSettingsView()) { OnePlayerSettingsRow("播放设置", systemImage: "play.fill", tint: .orange) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: CacheSettingsView()) { OnePlayerSettingsRow("缓存管理", systemImage: "internaldrive.fill", tint: .teal) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: LogSettingsView()) { OnePlayerSettingsRow("日志", systemImage: "doc.text.fill", tint: .purple) }
                    }
                }
                .padding(.horizontal, 16)
                .serverDockContentPadding()
            }
            .onePlayerBackdrop()
            .serverDockPage()
            .systemNavigationBarVisible(false)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    @ViewBuilder
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .onePlayerCard(cornerRadius: 14)
    }
}
