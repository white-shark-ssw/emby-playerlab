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
                sectionTitle("通用")
                appearanceCard {
                    HStack(spacing: 14) {
                        Image(systemName: "paintpalette.fill").foregroundColor(.blue).frame(width: 28)
                        Text("界面风格")
                        Spacer()
                        Picker("界面风格", selection: $interfaceStyleRaw) {
                            ForEach(AppInterfaceStyle.allCases) { style in Text(style.title).tag(style.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .padding(.horizontal, 15)
                    .frame(minHeight: 56)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 30)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("外观设置")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.subheadline).foregroundColor(.secondary).padding(.horizontal, 4)
    }

    @ViewBuilder
    private func appearanceCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct OnePlayerServerSettingsView: View {
    @Environment(\.openServerManagement) private var openServerManagement
    let session: EmbySession

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    V3PageHeader(title: "设置").padding(.horizontal, -16)
                    settingsCard {
                        settingsRow("服务器", value: session.serverName, systemImage: "externaldrive", showsChevron: false)
                        Divider().padding(.leading, 46)
                        settingsRow("用户", value: session.user.name, systemImage: "person", showsChevron: false)
                        Divider().padding(.leading, 46)
                        settingsRow("版本", value: session.serverVersion, systemImage: "info.circle", showsChevron: false)
                        Divider().padding(.leading, 46)
                        Button { openServerManagement() } label: { settingsRow("服务器管理", value: nil, systemImage: "server.rack", showsChevron: true) }
                            .buttonStyle(.plain)
                    }
                    settingsCard {
                        NavigationLink(destination: AppearanceSettingsView()) { settingsRow("外观设置", value: nil, systemImage: "paintpalette", showsChevron: true) }
                        Divider().padding(.leading, 46)
                        NavigationLink(destination: GeneralSettingsView()) { settingsRow("通用", value: nil, systemImage: "slider.horizontal.3", showsChevron: true) }
                        Divider().padding(.leading, 46)
                        NavigationLink(destination: PlayerSettingsView()) { settingsRow("播放设置", value: nil, systemImage: "playpause", showsChevron: true) }
                        Divider().padding(.leading, 46)
                        NavigationLink(destination: CacheSettingsView()) { settingsRow("缓存管理", value: nil, systemImage: "externaldrive", showsChevron: true) }
                        Divider().padding(.leading, 46)
                        NavigationLink(destination: LogSettingsView()) { settingsRow("日志", value: nil, systemImage: "doc.text", showsChevron: true) }
                    }
                    settingsCard {
                        NavigationLink(destination: LocalPlaybackView()) { settingsRow("本地播放", value: nil, systemImage: "folder.fill.badge.play", showsChevron: true) }
                        Divider().padding(.leading, 46)
                        NavigationLink(destination: AboutOnePlayerView()) { settingsRow("关于 OnePlayer", value: nil, systemImage: "info.circle", showsChevron: true) }
                    }
                }
                .padding(.horizontal, 16)
                .serverDockContentPadding()
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .serverDockPage()
            .systemNavigationBarVisible(false)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    @ViewBuilder
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func settingsRow(_ title: String, value: String?, systemImage: String, showsChevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).foregroundColor(.blue).frame(width: 26)
            Text(title).foregroundColor(.primary)
            Spacer()
            if let value { Text(value).foregroundColor(.secondary).lineLimit(1) }
            if showsChevron { Image(systemName: "chevron.right").font(.caption2).foregroundColor(Color(uiColor: .tertiaryLabel)) }
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

private struct GeneralSettingsView: View {
    @AppStorage(DetailPresentationSettingsKey.fullyImmersive) private var fullyImmersiveDetail = true

    var body: some View {
        Form {
            Section(header: Text("详情页")) {
                Toggle("详情页完全沉浸", isOn: $fullyImmersiveDetail)
                Text(fullyImmersiveDetail ? "开启后，详情页和完整选集页使用整屏可视、滚动和操作区域，并隐藏服务器 Dock。" : "关闭后，详情页和完整选集页保留服务器 Dock，方便直接切换首页、收藏、搜索和设置。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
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
        }
        .navigationTitle("关于 OnePlayer")
        .systemNavigationBarVisible(true)
    }
}
