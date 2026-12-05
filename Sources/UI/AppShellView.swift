import SwiftUI

struct AppShellView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection = 0
    @State private var selectedSession: EmbySession?

    var body: some View {
        TabView(selection: $selection) {
            ServerListView { stored in
                DiagnosticsLogger.shared.log("NavigationRace", "event=open-server server=\(stored.serverName)")
                sessionStore.activate(stored)
                selectedSession = stored
            }
            .tabItem { Label("服务器", systemImage: "externaldrive.connected.to.line.below") }
            .tag(0)

            GlobalSettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(1)
        }
        .accentColor(.blue)
        .fullScreenCover(item: $selectedSession, onDismiss: {
            DiagnosticsLogger.shared.log("NavigationRace", "event=server-cover-dismissed")
            sessionStore.leaveServer()
        }) { stored in
            EmbyServerRootViewV3(session: stored)
                .environmentObject(sessionStore)
                .nativeInteractivePop()
        }
        .onChange(of: scenePhase) { phase in
            DiagnosticsLogger.shared.log("SceneLifecycle", "phase=\(scenePhaseName(phase)) serverOpen=\(selectedSession != nil) outerTab=\(selection)")
        }
    }

    private func scenePhaseName(_ phase: ScenePhase) -> String {
        switch phase {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }
}

struct GlobalSettingsView: View {
    @State private var shareURL: URL?

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("设置")
                        .font(.largeTitle.weight(.bold))
                        .padding(.top, 14)

                    settingsGroup {
                        NavigationLink(destination: AppearanceSettingsView()) { OnePlayerSettingsRow("外观", systemImage: "paintbrush.fill", tint: .pink) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: GeneralSettingsView()) { OnePlayerSettingsRow("通用", systemImage: "gearshape.fill", tint: .gray) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: PlayerSettingsView()) { OnePlayerSettingsRow("播放", systemImage: "play.fill", tint: .orange) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: PlaceholderSettingsView(title: "音频")) { OnePlayerSettingsRow("音频", systemImage: "waveform", tint: .red) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: PlaceholderSettingsView(title: "字幕")) { OnePlayerSettingsRow("字幕", systemImage: "captions.bubble.fill", tint: .green) }
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: CacheSettingsView()) { OnePlayerSettingsRow("缓存", systemImage: "internaldrive.fill", tint: .teal) }
                    }

                    settingsGroup {
                        NavigationLink(destination: LocalPlaybackView()) { OnePlayerSettingsRow("本地播放", systemImage: "folder.fill", tint: .blue) }
                        OnePlayerSettingsDivider()
                        Button {
                            do { shareURL = try DiagnosticsLogger.shared.export() } catch {}
                        } label: {
                            OnePlayerSettingsRow("导出播放日志", systemImage: "square.and.arrow.up", tint: .purple, chevron: false)
                        }
                        .buttonStyle(.plain)
                        OnePlayerSettingsDivider()
                        NavigationLink(destination: AboutOnePlayerView()) { OnePlayerSettingsRow("关于 OnePlayer", systemImage: "info", tint: .gray) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .onePlayerBackdrop()
            .systemNavigationBarVisible(false)
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL { ActivityView(items: [shareURL]) }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    @ViewBuilder
    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .onePlayerCard(cornerRadius: 14)
    }
}

private struct GeneralSettingsView: View {
    @AppStorage(DetailPresentationSettingsKey.fullyImmersive) private var fullyImmersiveDetail = true

    var body: some View {
        Form {
            Section(header: Text("详情页")) {
                Toggle("详情页完全沉浸", isOn: $fullyImmersiveDetail)
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle("通用")
        .systemNavigationBarVisible(true)
    }
}

private struct PlaceholderSettingsView: View {
    let title: String

    var body: some View {
        List {
            Section {
                Text("暂无设置项").foregroundColor(.secondary)
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle(title)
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
