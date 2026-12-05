import SwiftUI

struct RootView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var startupResolved = false
    @State private var showsServerManagement = false

    var body: some View {
        Group {
            if !startupResolved {
                ZStack {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                    ProgressView()
                }
            } else if let active = sessionStore.session {
                // D014A: start from the stored route so the cached home renders before route selection.
                EmbyServerRootViewV3(session: active, initialClient: try? sessionStore.client(for: active))
                    .id(active.id)
            } else {
                ServerEditorView(allowsCancel: false)
            }
        }
        .environment(\.openServerManagement, OpenServerManagementAction { showsServerManagement = true })
        .sheet(isPresented: $showsServerManagement) {
            ServerListView(onOpenServer: { stored in
                DiagnosticsLogger.shared.log("NavigationRace", "event=switch-server server=\(stored.serverName)")
                sessionStore.activate(stored)
                showsServerManagement = false
            }, onDone: { showsServerManagement = false })
            .environmentObject(sessionStore)
        }
        .onAppear {
            guard !startupResolved else { return }
            sessionStore.restore()
            startupResolved = true
        }
        .onChange(of: scenePhase) { phase in
            DiagnosticsLogger.shared.log("SceneLifecycle", "phase=\(scenePhaseName(phase)) server=\(sessionStore.session?.serverName ?? "none")")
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

struct OpenServerManagementAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

private struct OpenServerManagementKey: EnvironmentKey {
    static let defaultValue = OpenServerManagementAction {}
}

extension EnvironmentValues {
    var openServerManagement: OpenServerManagementAction {
        get { self[OpenServerManagementKey.self] }
        set { self[OpenServerManagementKey.self] = newValue }
    }
}
