import SwiftUI

struct AISubtitleSettingsView: View {
    @AppStorage(AISubtitleSettings.validationEnabledKey) private var validationEnabled = false
    @AppStorage(AISubtitleSettings.validationStartSecondsKey) private var startSeconds = 0
    @AppStorage(AISubtitleSettings.overlayEnabledKey) private var overlayEnabled = true
    @AppStorage(AISubtitleSettings.autoGenerateKey) private var autoGenerate = false
    @AppStorage(AISubtitleSettings.displayModeKey) private var modeRaw = AISubtitleSettings.DisplayMode.bilingual.rawValue
    @AppStorage(AISubtitleSettings.translationBaseURLKey) private var baseURL = AISubtitleTranslationEndpoint.deepSeekBaseURL
    @AppStorage(AISubtitleSettings.translationModelKey) private var model = AISubtitleTranslationEndpoint.deepSeekModel
    @AppStorage(AISubtitleSettings.promptTokensKey) private var promptTokens = 0
    @AppStorage(AISubtitleSettings.completionTokensKey) private var completionTokens = 0
    @State private var apiKey = KeychainStore.get(account: AISubtitleSettings.translationKeyAccount) ?? ""
    @State private var testState: String?
    @State private var testing = false
    @ObservedObject private var store = SpeechModelStore.shared

    var body: some View {
        Form {
            Section(header: Text("AI 字幕"), footer: Text("打开“自动生成”后，没有中文字幕的片子开始播放就在本机识别对白并翻译；也可以在播放器的字幕菜单里选“AI 字幕”手动打开或关闭；字幕大小、位置在播放器的“字幕设置”里调。识别结果和译文保存在本机，再次播放同一集直接读取，不再识别也不消耗 tokens。")) {
                Toggle("自动生成 AI 字幕", isOn: $autoGenerate)
                Picker("显示", selection: $modeRaw) {
                    ForEach(AISubtitleSettings.DisplayMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
            }
            .onePlayerRowBackground()
            Section(header: Text("翻译服务"), footer: Text("兼容 OpenAI 接口（默认 DeepSeek）。API Key 只保存在本机钥匙串。")) {
                HStack { Text("地址"); TextField(AISubtitleTranslationEndpoint.deepSeekBaseURL, text: $baseURL).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL) }
                HStack { Text("模型"); TextField(AISubtitleTranslationEndpoint.deepSeekModel, text: $model).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled() }
                HStack {
                    Text("API Key")
                    SecureField("sk-…", text: $apiKey).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: apiKey) { value in
                            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty { KeychainStore.remove(account: AISubtitleSettings.translationKeyAccount) } else { try? KeychainStore.set(trimmed, account: AISubtitleSettings.translationKeyAccount) }
                        }
                }
                Button(testing ? "测试中…" : "测试翻译") { runTest() }.disabled(testing || apiKey.isEmpty)
                if let testState { Text(testState).font(.footnote).foregroundColor(.secondary) }
                HStack {
                    Text("累计用量")
                    Spacer()
                    Text("输入 \(promptTokens) · 输出 \(completionTokens) tokens").foregroundColor(.secondary).font(.footnote)
                }
                Button("清零用量") { promptTokens = 0; completionTokens = 0 }
            }
            .onePlayerRowBackground()
            Section(header: Text("识别模型"), footer: Text("识别模型首次使用前下载到本机；切句模型已内置。检测到日语后换用已下载的日语专用模型：优先 Parakeet（最准但多占约 550 MB 内存，可用内存不足 1.6 GB 时不用它），其次 ReazonSpeech；都没下载则继续用 SenseVoice。")) {
                ForEach(SpeechModelCatalog.all) { model in modelRow(model) }
            }
            .onePlayerRowBackground()
            Section(header: Text("调试"), footer: Text("“每次播放都识别”只用于测试：不管片子有没有中文字幕都会启动，平时请关掉，用上面的自动生成或字幕菜单。识别过程写入播放日志（实时率、内存、领先秒数和识别原文）。打开“屏幕调试信息”时，画面左上角显示当前阶段和失败原因（红字）。音频只从已缓存的数据读取，不额外请求网络。设了起始时间时，播放走到该时间点才开始识别；为 0 时从当前位置开始。拖动进度或切换音轨后在新位置、新音轨上重新开始；定位或读取失败 3 秒后自动重试；可用内存低于 600 MB 时停止识别。")) {
                Toggle("每次播放都识别（测试）", isOn: $validationEnabled)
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
        }
        .onePlayerFormBackdrop()
        .navigationTitle("AI 字幕")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }

    private func runTest() {
        testing = true
        testState = nil
        let endpoint = AISubtitleSettings.translationEndpoint
        Task {
            let result = await AISubtitleTranslator.test(endpoint: endpoint)
            await MainActor.run {
                testing = false
                switch result {
                case .success(let (text, usage)): testState = "成功：Where is Walter? → \(text)（\(usage.prompt + usage.completion) tokens）"
                case .failure(let error): testState = "失败：\((error as? AISubtitleTranslator.TranslationError)?.message ?? error.localizedDescription)"
                }
            }
        }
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
            if model.bundled {
                Label("已内置", systemImage: "checkmark.circle.fill").foregroundColor(.green)
            } else {
                downloadState(model)
            }
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func downloadState(_ model: SpeechModelDescriptor) -> some View {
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
}
