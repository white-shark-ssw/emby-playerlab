import SwiftUI

struct RootView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var startupResolved = false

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
