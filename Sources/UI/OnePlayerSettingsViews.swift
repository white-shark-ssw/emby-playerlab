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
                    OnePlayerSettingsRow("界面风格", systemImage: "circle.lefthalf.filled") {
                        Picker("界面风格", selection: $interfaceStyleRaw) {
                            ForEach(AppInterfaceStyle.allCases) { style in Text(style.title).tag(style.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
                OnePlayerSettingsSectionTitle(title: "App 图标")
                appearanceCard { AppIconPicker() }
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
            .onePlayerCard(cornerRadius: OnePlayerSettingsMetrics.cardCornerRadius)
    }
}

struct OnePlayerServerSettingsView: View {
    let session: EmbySession

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    V3PageHeader(title: "设置").padding(.horizontal, -16)
                    settingsCard {
                        OnePlayerSettingsRow("服务器", systemImage: "server.rack", value: session.serverName, chevron: false)
                        OnePlayerSettingsDivider()
                        OnePlayerSettingsRow("用户", systemImage: "person.crop.circle", value: session.user.name, chevron: false)
                        OnePlayerSettingsDivider()
                        OnePlayerSettingsRow("版本", systemImage: "info.circle", value: session.serverVersion, chevron: false)
                    }
                    settingsCard {
                        NavigationLink(destination: AppearanceSettingsView()) { OnePlayerSettingsRow("外观设置", systemImage: "paintbrush") }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: GeneralSettingsView()) { OnePlayerSettingsRow("通用", systemImage: "gearshape") }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: PlayerSettingsView()) { OnePlayerSettingsRow("播放设置", systemImage: "play.rectangle") }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: AISubtitleSettingsView()) { OnePlayerSettingsRow("AI 字幕", systemImage: "captions.bubble") }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: CacheSettingsView()) { OnePlayerSettingsRow("缓存管理", systemImage: "internaldrive") }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: LogSettingsView()) { OnePlayerSettingsRow("日志", systemImage: "doc.text") }
                    }
                    settingsCard {
                        NavigationLink(destination: LocalPlaybackView()) { OnePlayerSettingsRow("本地播放", systemImage: "folder") }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: AboutOnePlayerView()) { OnePlayerSettingsRow("关于 OnePlayer", systemImage: "info.circle") }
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
            .onePlayerCard(cornerRadius: OnePlayerSettingsMetrics.cardCornerRadius)
    }
}

private struct GeneralSettingsView: View {
    @AppStorage(DetailPresentationSettingsKey.fullyImmersive) private var fullyImmersiveDetail = true
    @AppStorage(LibraryPresentationSettingsKey.fullyImmersive) private var fullyImmersiveLibrary = true

    var body: some View {
        Form {
            Section(header: Text("详情页")) {
                Toggle("详情页完全沉浸", isOn: $fullyImmersiveDetail)
            }
            .onePlayerRowBackground()
            Section(header: Text("媒体库")) {
                Toggle("库页完全沉浸", isOn: $fullyImmersiveLibrary)
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle("通用")
        .systemNavigationBarVisible(true)
    }
}

private struct AboutOnePlayerView: View {
    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("版本")
                    Spacer()
                    Text("\(AppIdentity.version) (\(buildNumber))")
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("最低系统")
                    Spacer()
                    Text("iOS 15.0")
                        .foregroundColor(.secondary)
                }
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle("关于 OnePlayer")
        .systemNavigationBarVisible(true)
    }
}
