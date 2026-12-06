import SwiftUI

struct AISubtitleSettingsView: View {
    @AppStorage(AISubtitleSettings.validationEnabledKey) private var validationEnabled = false
    @ObservedObject private var store = SpeechModelStore.shared

    var body: some View {
        Form {
            Section(header: Text("识别验证（实验）"), footer: Text("打开后，每次播放会在手机本地识别当前位置起 5 分钟的对白，只写入播放日志（实时率、内存、领先秒数和识别原文），不显示字幕。音频只从已缓存的数据读取，不额外请求网络。")) {
                Toggle("播放时运行识别验证", isOn: $validationEnabled)
            }
            .onePlayerRowBackground()
            Section(header: Text("识别模型"), footer: Text("模型首次使用前下载到本机，不随 App 安装。")) {
                ForEach(SpeechModelCatalog.all) { model in modelRow(model) }
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle("AI 字幕")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }

    @ViewBuilder
    private func modelRow(_ model: SpeechModelDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.displayName)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: model.totalBytes, countStyle: .file)).foregroundColor(.secondary)
            }
            switch store.state(model) {
            case .notDownloaded:
                Button("下载") { store.download(model) }
            case .downloading(let fraction):
                ProgressView(value: fraction)
                Button("取消下载", role: .destructive) { store.cancelDownload(model) }
            case .ready:
                HStack {
                    Label("已下载", systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    Spacer()
                    Button("删除", role: .destructive) { store.delete(model) }
                }
            case .failed(let message):
                Text(message).font(.footnote).foregroundColor(.red)
                Button("重新下载") { store.download(model) }
            }
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }
}
