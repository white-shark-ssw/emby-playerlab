import SwiftUI

struct LogSettingsView: View {
    @AppStorage(DiagnosticsLogChannel.app.enabledKey) private var appLogEnabled = false
    @AppStorage(DiagnosticsLogChannel.playback.enabledKey) private var playbackLogEnabled = false
    @State private var shareURL: URL?
    @State private var clearChannel: DiagnosticsLogChannel?
    @State private var actionError: String?

    var body: some View {
        Form {
            logSection(channel: .app, enabled: $appLogEnabled)
            logSection(channel: .playback, enabled: $playbackLogEnabled)
        }
        .onePlayerFormBackdrop()
        .navigationTitle("日志")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) { if let shareURL { ActivityView(items: [shareURL]) } }
        .alert("清理日志", isPresented: Binding(get: { clearChannel != nil }, set: { if !$0 { clearChannel = nil } })) {
            Button("取消", role: .cancel) { clearChannel = nil }
            Button("清理", role: .destructive) {
                if let channel = clearChannel { DiagnosticsLogger.shared.clear(channel) }
                clearChannel = nil
            }
        } message: {
            Text("将清空当前保存的\(clearChannel?.title ?? "日志")，此操作不可撤销。")
        }
        .alert("日志操作失败", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "未知错误")
        }
    }

    @ViewBuilder
    private func logSection(channel: DiagnosticsLogChannel, enabled: Binding<Bool>) -> some View {
        Section(header: Text(channel.title)) {
            Toggle("记录\(channel.title)", isOn: enabled)
            Button("导出\(channel.title)") { export(channel) }
            Button("清理\(channel.title)", role: .destructive) { clearChannel = channel }
        }
        .onePlayerRowBackground()
    }

    private func export(_ channel: DiagnosticsLogChannel) {
        do { shareURL = try DiagnosticsLogger.shared.export(channel) }
        catch { actionError = error.localizedDescription }
    }
}
