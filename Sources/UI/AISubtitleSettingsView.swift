import SwiftUI

/// 设置 → AI 字幕：总开关、语音转字幕（按语言管理模型）、字幕翻译（服务商 / 模型 / 规则 / 测试）、用量、调试。
struct AISubtitleSettingsView: View {
    @AppStorage(AISubtitleSettings.enabledKey) private var enabled = true
    @AppStorage(AISubtitleSettings.autoGenerateKey) private var autoGenerate = false
    @AppStorage(AISubtitleSettings.displayModeKey) private var modeRaw = AISubtitleSettings.DisplayMode.bilingual.rawValue
    @AppStorage(AISubtitleSettings.cacheEnabledKey) private var cacheEnabled = true
    @AppStorage(AISubtitleSettings.translationEnabledKey) private var translationEnabled = true
    @AppStorage(AISubtitleSettings.providerKey) private var providerRaw = AISubtitleSettings.provider.rawValue
    @AppStorage(AISubtitleSettings.translationBaseURLKey) private var customBaseURL = ""
    @AppStorage(AISubtitleSettings.translationModelKey) private var model = AISubtitleSettings.translationEndpoint.model
    @AppStorage(AISubtitleSettings.promptPresetKey) private var presetRaw = AISubtitlePromptPreset.standard.rawValue
    @AppStorage(AISubtitleSettings.validationEnabledKey) private var validationEnabled = false
    @AppStorage(AISubtitleSettings.validationStartSecondsKey) private var startSeconds = 0
    @AppStorage(AISubtitleSettings.overlayEnabledKey) private var overlayEnabled = true
    @AppStorage(AISubtitleSettings.whisperEncoderGPUKey) private var whisperEncoderGPU = false
    @State private var apiKey = ""
    @State private var models: [String] = []
    @State private var thinkingRaw = AISubtitleThinkingLevel.off.rawValue
    @State private var fetchState: String?
    @State private var fetching = false
    @State private var manualModel = false
    @State private var testState: String?
    @State private var testing = false
    @State private var usage: [AISubtitleSettings.ModelUsageEntry] = []
    @ObservedObject private var store = SpeechModelStore.shared

    private var provider: AISubtitleTranslationProvider { AISubtitleTranslationProvider(rawValue: providerRaw) ?? .deepSeek }

    var body: some View {
        Form {
            Section(footer: Text("打开“没有中文字幕时自动生成”后，这类片子开始播放就在本机识别对白并翻译；也可以随时在播放器字幕菜单的“AI 字幕”里手动开关。字幕大小、位置在播放器的“字幕设置”里调。打开“缓存 AI 字幕”时，识别结果和译文保存在本机，再次播放直接读取；关掉后每次播放都重新识别和翻译，方便对比不同模型。")) {
                Toggle("启用 AI 字幕", isOn: $enabled)
                if enabled {
                    Toggle("没有中文字幕时自动生成", isOn: $autoGenerate)
                    Picker("显示", selection: $modeRaw) {
                        ForEach(AISubtitleSettings.DisplayMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    Toggle("缓存 AI 字幕", isOn: $cacheEnabled)
                }
            }
            .onePlayerRowBackground()

            Section(header: betaHeader, footer: Text("识别在本机运行，会占用额外内存。内存不足时改用同语言的小模型；仍不够时停止识别并提示。播放时可以在字幕菜单的“语音模型”里选主模型，并多选校对模型：校对模型的识别结果只交给翻译参考，用来纠正听错的词，每个多占 300–700 MB 内存，内存不够时自动跳过。")) {
                NavigationLink(destination: SpeechModelLanguagesView()) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("识别音轨中的语音，生成字幕。")
                            Text("模型：\(installedLanguagesText)").font(.footnote).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(recognitionReady ? "可用" : "未下载").foregroundColor(recognitionReady ? .green : .secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .onePlayerRowBackground()

            Section(header: Text("字幕翻译"), footer: Text("API Key 只保存在本机钥匙串，每个服务商分开保存。模型列表从服务商接口获取，取不到时可以手动输入。")) {
                Toggle("使用 AI 翻译", isOn: $translationEnabled)
                if translationEnabled {
                    Picker("服务商", selection: $providerRaw) {
                        ForEach(AISubtitleTranslationProvider.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                    if provider == .custom {
                        TextField("https://…/v1", text: $customBaseURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    }
                    HStack {
                        Text("API Key")
                        SecureField("sk-…", text: $apiKey).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onChange(of: apiKey) { saveKey($0) }
                    }
                    modelRow
                    if provider.thinkingLevels.count > 1 {
                        Picker("思考", selection: $thinkingRaw) {
                            ForEach(provider.thinkingLevels) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: thinkingRaw) { raw in
                            AISubtitleSettings.setThinking(AISubtitleThinkingLevel(rawValue: raw) ?? .off, for: provider)
                        }
                    }
                    NavigationLink(destination: AISubtitlePromptRulesView()) {
                        HStack {
                            Text("翻译规则")
                            Spacer()
                            Text((AISubtitlePromptPreset(rawValue: presetRaw) ?? .standard).title).foregroundColor(.secondary)
                        }
                    }
                    Button { runTest() } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(testing ? "测试中…" : "测试翻译服务")
                                Text("发送一句测试字幕，确认当前配置可以完成翻译。").font(.footnote).foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "globe").foregroundColor(.secondary)
                        }
                    }
                    .disabled(testing || apiKey.isEmpty)
                    if let testState { Text(testState).font(.footnote).foregroundColor(.secondary) }
                }
            }
            .onePlayerRowBackground()

            Section(header: Text("翻译用量")) {
                if usage.isEmpty {
                    Text("还没有翻译记录").foregroundColor(.secondary)
                } else {
                    ForEach(usage) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.model)
                                Text("输入 \(entry.usage.prompt.formatted()) · 输出 \(entry.usage.completion.formatted())\(entry.usage.calls > 0 ? " · \(entry.usage.calls) 次" : "")").font(.footnote).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text("\(entry.usage.total.formatted()) tokens").foregroundColor(.secondary)
                        }
                    }
                    Button("清零用量", role: .destructive) { AISubtitleSettings.resetUsage(); usage = [] }
                }
            }
            .onePlayerRowBackground()

            Section(header: Text("调试"), footer: Text("“每次播放都识别”只用于测试：不管片子有没有中文字幕都会启动，平时请关掉。识别过程写入播放日志（实时率、内存、领先秒数和识别原文）。打开“屏幕调试信息”时，画面左上角显示当前阶段和失败原因（红字）。音频只从已缓存的数据读取，不额外请求网络。设了起始时间时，播放走到该时间点才开始识别；为 0 时从当前位置开始。可用内存低于 600 MB 时停止识别。Kotoba-Whisper 默认跑在神经引擎上，打开 GPU 对比后下次加载模型生效。")) {
                Toggle("每次播放都识别（测试）", isOn: $validationEnabled)
                Toggle("屏幕调试信息", isOn: $overlayEnabled)
                Toggle("Kotoba-Whisper 编码器改用 GPU（对比）", isOn: $whisperEncoderGPU)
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
        .onAppear {
            loadProvider()
            usage = AISubtitleSettings.usageByModel
        }
        .onChange(of: providerRaw) { _ in
            model = provider.defaultModel
            loadProvider()
        }
    }

    private var betaHeader: some View {
        HStack(spacing: 6) {
            Text("语音转字幕")
            Text("Beta").font(.caption2.weight(.semibold)).foregroundColor(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.orange))
        }
    }

    @ViewBuilder
    private var modelRow: some View {
        HStack {
            Text("模型")
            Spacer()
            Menu {
                ForEach(models, id: \.self) { name in
                    Button { model = name; manualModel = false } label: {
                        if name == model { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
                if !models.isEmpty { Divider() }
                Button("刷新模型列表") { fetchModels() }
                Button("手动输入") { manualModel = true }
            } label: {
                HStack(spacing: 4) {
                    Text(model.isEmpty ? "未选择" : model).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
                .foregroundColor(.secondary)
            }
        }
        if manualModel || (model.isEmpty && models.isEmpty) {
            TextField("模型名称，例如 \(provider == .doubao ? "doubao-seed-…" : "deepseek-flash")", text: $model)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        if fetching {
            Text("正在获取模型列表…").font(.footnote).foregroundColor(.secondary)
        } else if let fetchState {
            Text(fetchState).font(.footnote).foregroundColor(.secondary)
        }
    }

    private var installedRecognizers: [SpeechModelDescriptor] {
        SpeechModelCatalog.recognizers.filter { store.state($0) == .ready }
    }

    private var installedLanguagesText: String {
        let codes = Set(installedRecognizers.flatMap(\.languages))
        let names = AISubtitleSettings.recognitionLanguages.filter { codes.contains($0.code) }.map(\.title)
        return names.isEmpty ? "未下载" : names.joined(separator: "、")
    }

    /// Auto-detect needs the multilingual model; a dedicated one alone works with a language picked per item.
    private var recognitionReady: Bool { store.state(SpeechModelCatalog.senseVoiceSmallInt8) == .ready }

    private func loadProvider() {
        apiKey = KeychainStore.get(account: provider.keychainAccount) ?? ""
        let fetched = UserDefaults.standard.stringArray(forKey: AISubtitleSettings.modelListKey(provider)) ?? []
        models = fetched.isEmpty ? provider.knownModels : fetched
        fetchState = fetched.isEmpty ? nil : "已获取 \(fetched.count) 个模型"
        thinkingRaw = AISubtitleSettings.thinking(for: provider).rawValue
        manualModel = false
        testState = nil
    }

    private func saveKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { KeychainStore.remove(account: provider.keychainAccount) } else { try? KeychainStore.set(trimmed, account: provider.keychainAccount) }
    }

    private func fetchModels() {
        let endpoint = AISubtitleSettings.translationEndpoint
        let target = provider
        guard !endpoint.apiKey.isEmpty else { fetchState = "先填写 API Key"; return }
        fetching = true
        Task {
            let result: Result<[String], Error>
            do { result = .success(try await AISubtitleTranslator.listModels(endpoint: endpoint)) } catch { result = .failure(error) }
            await MainActor.run {
                fetching = false
                guard target == provider else { return }
                switch result {
                case .success(let list):
                    models = list
                    UserDefaults.standard.set(list, forKey: AISubtitleSettings.modelListKey(target))
                    fetchState = "已获取 \(list.count) 个模型"
                    if model.isEmpty, let first = list.first { model = first }
                case .failure(let error):
                    let reason = (error as? AISubtitleTranslator.TranslationError)?.message ?? error.localizedDescription
                    if target.knownModels.isEmpty {
                        fetchState = "获取失败：\(reason)。可以手动输入模型名称。"
                        manualModel = true
                    } else {
                        models = target.knownModels
                        fetchState = "服务商没有返回模型列表（\(reason)），已列出常用模型，也可以手动输入。"
                    }
                }
            }
        }
    }

    private func runTest() {
        testing = true
        testState = nil
        let endpoint = AISubtitleSettings.translationEndpoint
        Task {
            let result = await AISubtitleTranslator.test(endpoint: endpoint)
            await MainActor.run {
                testing = false
                usage = AISubtitleSettings.usageByModel
                switch result {
                case .success(let (text, used)): testState = "成功：Where is Walter? → \(text)（\(used.prompt + used.completion) tokens）"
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
}

/// 语音识别模型：顶部汇总，下面按语言列出，点进去管理这个语言能用的模型。
struct SpeechModelLanguagesView: View {
    @ObservedObject private var store = SpeechModelStore.shared

    var body: some View {
        let installed = SpeechModelCatalog.recognizers.filter { store.state($0) == .ready }
        Form {
            Section {
                HStack { Text("模型数量"); Spacer(); Text("\(installed.count)").foregroundColor(.secondary) }
                HStack { Text("空间占用"); Spacer(); Text(ByteCountFormatter.string(fromByteCount: installed.reduce(0) { $0 + $1.totalBytes }, countStyle: .file)).foregroundColor(.secondary) }
            }
            .onePlayerRowBackground()
            Section(footer: Text("播放器会按检测到的语言和可用内存自动选用已下载的模型。同一模型支持多种语言时只需下载一次；内存不足时退回同语言的小模型。切句模型已内置。")) {
                ForEach(AISubtitleSettings.recognitionLanguages, id: \.code) { language in
                    let ready = SpeechModelCatalog.recognizers(forLanguage: language.code).contains { store.state($0) == .ready }
                    NavigationLink(destination: SpeechModelLanguageView(code: language.code, title: language.title)) {
                        HStack {
                            Text(language.title)
                            Spacer()
                            Text(ready ? "已下载" : "未下载").foregroundColor(ready ? .green : .secondary)
                        }
                    }
                }
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle("语音识别模型")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }
}

/// One language's models, best first, each with download / delete.
struct SpeechModelLanguageView: View {
    let code: String
    let title: String
    @ObservedObject private var store = SpeechModelStore.shared

    var body: some View {
        Form {
            Section(footer: Text(footer)) {
                ForEach(SpeechModelCatalog.recognizers(forLanguage: code)) { model in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.displayName)
                                Text(detail(model)).font(.footnote).foregroundColor(.secondary)
                            }
                            Spacer()
                            action(model)
                        }
                        if let fraction = downloadFraction(model) { ProgressView(value: fraction) }
                        if let message = failure(model) { Text(message).font(.footnote).foregroundColor(.red) }
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 2)
                }
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }

    private var footer: String {
        "按音轨语言、模型大小和可用内存自动选择已下载的模型，排在前面的优先。标“高内存”的模型在可用内存不足时不使用。"
    }

    private func downloadFraction(_ model: SpeechModelDescriptor) -> Double? {
        if case .downloading(let fraction) = store.state(model) { return fraction }
        return nil
    }

    private func failure(_ model: SpeechModelDescriptor) -> String? {
        if case .failed(let message) = store.state(model) { return message }
        return nil
    }

    private func detail(_ model: SpeechModelDescriptor) -> String {
        var parts = [model.summary, ByteCountFormatter.string(fromByteCount: model.totalBytes, countStyle: .file)].filter { !$0.isEmpty }
        if model.minimumAvailableMB > 0 { parts.append("高内存") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func action(_ model: SpeechModelDescriptor) -> some View {
        switch store.state(model) {
        case .notDownloaded, .failed:
            Button("下载") { store.download(model) }
        case .downloading:
            Button("取消", role: .destructive) { store.cancelDownload(model) }
        case .ready:
            Button("删除", role: .destructive) { store.delete(model) }
        }
    }
}

/// 翻译规则：内置几套提示词，也可以自己改写；输出格式由 App 固定附加。
struct AISubtitlePromptRulesView: View {
    @AppStorage(AISubtitleSettings.promptPresetKey) private var presetRaw = AISubtitlePromptPreset.standard.rawValue
    @AppStorage(AISubtitleSettings.customPromptKey) private var customPrompt = ""

    var body: some View {
        Form {
            Section(footer: Text("改了规则后，之前翻译过的片子会按新规则重新翻译（各规则的译文分开缓存）。")) {
                ForEach(AISubtitlePromptPreset.allCases) { preset in
                    Button {
                        presetRaw = preset.rawValue
                        if preset == .custom, customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { customPrompt = AISubtitlePromptPreset.standard.rules ?? "" }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.title).foregroundColor(.primary)
                                Text(preset.summary).font(.footnote).foregroundColor(.secondary)
                            }
                            Spacer()
                            if preset.rawValue == presetRaw { Image(systemName: "checkmark").foregroundColor(.accentColor) }
                        }
                    }
                }
            }
            .onePlayerRowBackground()
            if presetRaw == AISubtitlePromptPreset.custom.rawValue {
                Section(header: Text("自定义提示词"), footer: Text("这里只写翻译风格和规则。JSON 输出格式、术语表和修订要求由 App 固定加在最后，改这里不会让翻译出错。留空时按“默认”翻译。")) {
                    TextEditor(text: $customPrompt).frame(minHeight: 280).font(.callout)
                    Menu("用预设内容替换") {
                        ForEach(AISubtitlePromptPreset.allCases.filter { $0 != .custom }) { preset in
                            Button(preset.title) { customPrompt = preset.rules ?? "" }
                        }
                    }
                }
                .onePlayerRowBackground()
            }
        }
        .onePlayerFormBackdrop()
        .navigationTitle("翻译规则")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
    }
}
