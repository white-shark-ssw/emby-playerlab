import SwiftUI

struct AISubtitleSettingsView: View {
    @AppStorage(AISubtitleSettings.validationEnabledKey) private var validationEnabled = false
    @AppStorage(AISubtitleSettings.validationStartSecondsKey) private var startSeconds = 0
    @AppStorage(AISubtitleSettings.overlayEnabledKey) private var overlayEnabled = true
    @ObservedObject private var store = SpeechModelStore.shared

    var body: some View {
        Form {
            Section(header: Text("识别验证（实验）"), footer: Text("打开后，播放时在手机本地连续识别对白，结果写入播放日志（实时率、内存、领先秒数和识别原文）。打开“屏幕调试信息”时，画面左上角显示当前阶段和失败原因（红字），识别出的原文直接显示为字幕。音频只从已缓存的数据读取，不额外请求网络。设了起始时间时，播放走到该时间点才开始识别；为 0 时从当前位置开始。拖动进度或切换音轨后在新位置、新音轨上重新开始；定位或读取失败 3 秒后自动重试；可用内存低于 600 MB 时停止识别。")) {
                Toggle("播放时运行识别验证", isOn: $validationEnabled)
                Toggle("屏幕调试信息", isOn: $overlayEnabled)
                HStack {
                    Text("从")
                    TextField("0", text: timeField(minutes: true)).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 52)
                    Text("分")
                    TextField("0", text: timeField(minutes: false)).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 40)
                    Text("秒开始识别")
                    Spacer()
                    if startSeconds > 0 { Button("清除") { startSeconds = 0 } }
                }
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

    private func timeField(minutes: Bool) -> Binding<String> {
        Binding(
            get: {
                let value = minutes ? startSeconds / 60 : startSeconds % 60
                return value == 0 ? "" : String(value)
            },
            set: { text in
                let value = max(0, Int(text.filter(\.isNumber).prefix(4)) ?? 0)
                startSeconds = minutes ? value * 60 + startSeconds % 60 : (startSeconds / 60) * 60 + min(59, value)
            }
        )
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
