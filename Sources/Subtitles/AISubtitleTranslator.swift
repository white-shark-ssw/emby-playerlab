import Foundation

/// What the translation prompt knows about the title, so names and terms stay consistent.
struct AISubtitleMetadata: Equatable {
    var title: String
    var seriesName: String?
    var year: Int?
    var overview: String?
    /// "Name 饰 Role" lines (cast first).
    var cast: [String]
    /// Emby genres and tags: set the register (comedy, crime, adult, …).
    var genres: [String] = []

    var promptText: String {
        var lines = ["片名：\(seriesName.map { "\($0) / " } ?? "")\(title)\(year.map { "（\($0)）" } ?? "")"]
        if let overview, !overview.isEmpty { lines.append("简介：\(overview.prefix(600))") }
        if !genres.isEmpty { lines.append("类型与标签：\(genres.prefix(12).joined(separator: "、"))") }
        if !cast.isEmpty { lines.append("演员与角色：\(cast.prefix(20).joined(separator: "；"))") }
        return lines.joined(separator: "\n")
    }
}

/// Playback-scoped facts the AI-subtitle path needs; built by PlayerController from the resolved source.
struct AISubtitleContext {
    let itemId: String
    let mediaSourceId: String
    let title: String
    /// The media already carries a Chinese subtitle track (embedded or external): auto mode does not start.
    let hasChineseSubtitles: Bool
    let loadMetadata: () async -> AISubtitleMetadata?

    static func isChineseSubtitle(language: String?, title: String?) -> Bool {
        let code = SpeechModelCatalog.normalizedLanguageCode(language ?? "")
        if ["zh", "yue", "chs", "cht", "zho", "chi", "zh-cn", "zh-tw", "zh-hans", "zh-hant"].contains(code) || code.hasPrefix("zh") { return true }
        let text = (title ?? "").lowercased()
        return ["中文", "简", "繁", "chinese", "chs", "cht", "简体", "繁體"].contains { text.contains($0) }
    }
}

/// OpenAI-compatible chat endpoint settings plus the translation rules in use. The key lives in the Keychain only.
struct AISubtitleTranslationEndpoint: Equatable {
    var baseURL: String
    var model: String
    var apiKey: String
    /// Preset or user-written instructions; the output format is appended by the translator.
    var promptRules: String = AISubtitlePromptPreset.standard.rules!
    var promptID: String = AISubtitlePromptPreset.standard.rawValue
    var thinking: AISubtitleThinkingLevel = .off

    static let deepSeekBaseURL = "https://api.deepseek.com"
    static let deepSeekModel = "deepseek-flash"

    var isConfigured: Bool { !apiKey.isEmpty && apiBase != nil && !model.isEmpty }
    private var host: String { apiBase?.host ?? "" }
    /// DeepSeek and Doubao (Ark) default to thinking mode; translation needs none of it (latency and tokens).
    var disablesThinking: Bool { host.contains("deepseek") || host.contains("volces.com") }
    /// DeepSeek suggests 1.3 for free translation; repairing misheard words needs steadier picks (Build404/405 logs).
    var temperature: Double? { host.contains("deepseek") ? 0.5 : nil }

    /// Base URL; a pasted full ".../chat/completions" URL is accepted too.
    var apiBase: URL? {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/chat/completions") { text.removeLast("/chat/completions".count) }
        guard let url = URL(string: text), url.scheme?.hasPrefix("http") == true, url.host != nil else { return nil }
        return url
    }
}

struct AISubtitleTokenUsage: Equatable {
    var prompt = 0
    var completion = 0
}

/// Translates a transcript's sentences ahead of playback in scene batches. Owned by MPVPlayerEngine next to the probe;
/// the transcript stores results per translator version, so seeks and replays never translate a sentence twice.
final class AISubtitleTranslator: @unchecked Sendable {
    typealias Send = (URLRequest) async throws -> (Data, URLResponse)

    static let promptVersion = "p7"
    static let batchMinimum = 20
    static let batchMaximum = 30
    /// A batch goes out early when its first sentence is this close to the playhead.
    /// Recognition runs at most 60 s ahead, so 45 s sent nearly every sentence alone (Build393 log: 68 sentences,
    /// mostly 1-sentence batches, ~900 prompt tokens each); 20 s leaves room to gather a few sentences per request.
    static let urgentLeadSeconds = 20.0
    static let contextBefore = 8
    static let contextAfter = 3
    /// A gap longer than this ends a scene: a batch does not cross it.
    static let sceneGapSeconds = 20.0

    enum Event {
        case translated(count: Int, total: Int, usage: AISubtitleTokenUsage)
        case failed(String)
    }

    let endpoint: AISubtitleTranslationEndpoint
    /// Cache key of the translations: the default rules keep the version they had before presets existed.
    var version: String {
        let base = "\(endpoint.model)|\(Self.promptVersion)"
        let withRules = endpoint.promptID == AISubtitlePromptPreset.standard.rawValue ? base : "\(base)|\(endpoint.promptID)"
        return endpoint.thinking == .off ? withRules : "\(withRules)|think-\(endpoint.thinking.rawValue)"
    }
    var onEvent: ((Event) -> Void)?

    private let clock: PlaybackASRClock
    private let metadata: () async -> AISubtitleMetadata?
    private let send: Send
    private let lock = NSLock()
    private var transcript: PlaybackASRTranscript?
    private var task: Task<Void, Never>?
    private var usage = AISubtitleTokenUsage()

    init(endpoint: AISubtitleTranslationEndpoint, clock: PlaybackASRClock, metadata: @escaping () async -> AISubtitleMetadata?, send: @escaping Send = { try await URLSession.shared.data(for: $0) }) {
        self.endpoint = endpoint
        self.clock = clock
        self.metadata = metadata
        self.send = send
    }

    func setTranscript(_ transcript: PlaybackASRTranscript) {
        lock.lock(); self.transcript = transcript; lock.unlock()
    }

    private var currentTranscript: PlaybackASRTranscript? {
        lock.lock(); defer { lock.unlock() }
        return transcript
    }

    func start() {
        task = Task.detached(priority: .utility) { [weak self] in await self?.loop() }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func loop() async {
        let info = await metadata()
        DiagnosticsLogger.shared.playback("AITranslate", "start model=\(endpoint.model) host=\(URL(string: endpoint.baseURL)?.host ?? "nil") version=\(version) metadata=\(info == nil ? "none" : "title+\(info!.cast.count)cast")")
        var failures = 0
        while !Task.isCancelled {
            guard let transcript = currentTranscript, let batch = Self.nextBatch(transcript: transcript, version: version, position: clock.snapshot.position) else {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            }
            let started = Date()
            do {
                let (map, used, terms, revisions) = try await translate(batch: batch, metadata: info, glossary: transcript.glossary(version: version))
                if !terms.isEmpty {
                    transcript.mergeGlossary(terms, version: version)
                    DiagnosticsLogger.shared.playback("AITranslate", "terms added=\(terms.map { "\($0.key)=\($0.value)" }.joined(separator: ",")) total=\(transcript.glossary(version: version).count)")
                }
                // Sentences the model skipped get an empty entry (shown as the original) instead of being re-sent forever.
                var stored = map
                if !map.isEmpty { for item in batch.items where stored[item.id] == nil { stored[item.id] = "" } }
                // Corrections of context sentences that have not played yet; unchanged ones are not rewritten.
                let changed = revisions.filter { transcript.translation(of: $0.key, version: version) != $0.value }
                for (id, zh) in changed.sorted(by: { $0.key < $1.key }) {
                    DiagnosticsLogger.shared.playback("AITranslate", "revise t=\(String(format: "%.1f", Double(id) / 1000)) old=\"\(transcript.translation(of: id, version: version) ?? "")\" new=\"\(zh)\"")
                }
                stored.merge(changed) { _, revised in revised }
                transcript.setTranslations(stored, version: version)
                transcript.saveIfDirty()
                lock.lock(); usage.prompt += used.prompt; usage.completion += used.completion; let total = usage; lock.unlock()
                AISubtitleSettings.addTokenUsage(used, model: endpoint.model)
                failures = 0
                let missing = batch.items.count - map.count
                DiagnosticsLogger.shared.playback("AITranslate", "batch items=\(batch.items.count) translated=\(map.count) missing=\(missing) first=\(String(format: "%.1f", batch.items.first!.start)) last=\(String(format: "%.1f", batch.items.last!.start)) lead=\(String(format: "%.1f", batch.items.first!.start - clock.snapshot.position))s ms=\(Int(Date().timeIntervalSince(started) * 1000)) promptTokens=\(used.prompt) completionTokens=\(used.completion)")
                for item in batch.items { DiagnosticsLogger.shared.playback("AITranslate", "line t=\(String(format: "%.1f", item.start)) src=\"\(item.text)\" zh=\"\(map[item.id] ?? "")\"") }
                onEvent?(.translated(count: map.count, total: transcript.translatedCount(version: version), usage: total))
                if missing > 0, map.isEmpty { throw TranslationError.emptyResult }
            } catch {
                if Task.isCancelled { break }
                failures += 1
                let message = (error as? TranslationError)?.message ?? error.localizedDescription
                DiagnosticsLogger.shared.playback("AITranslate", "batch-failed items=\(batch.items.count) attempt=\(failures) error=\(message)")
                onEvent?(.failed(message))
                // 401/402 and similar will not fix themselves: back off longer each time.
                try? await Task.sleep(nanoseconds: UInt64(min(60, 5 * failures)) * 1_000_000_000)
            }
        }
    }

    struct Batch {
        let items: [PlaybackASRTranscript.Segment]
        let before: [(PlaybackASRTranscript.Segment, String?)]
        let after: [PlaybackASRTranscript.Segment]
        /// Translated context sentences not shown yet: the model may correct them in `revise` with the new lines in view.
        var revisable: Set<Int> = []
    }

    /// A context sentence is still revisable while it starts at least this far past the playhead.
    static let revisableLeadSeconds = 2.0

    /// The next untranslated run of sentences from the playhead on, cut at a scene gap; nil until it is worth a request
    /// (enough sentences, or the first one is about to be shown, or the scene ended).
    static func nextBatch(transcript: PlaybackASRTranscript, version: String, position: Double) -> Batch? {
        let all = transcript.allSegments
        guard let firstIndex = all.firstIndex(where: { $0.end >= position - 2 && transcript.translation(of: $0.id, version: version) == nil }) else { return nil }
        var items = [all[firstIndex]]
        var index = firstIndex + 1
        var sceneEnded = false
        while index < all.count, items.count < batchMaximum {
            let segment = all[index]
            if segment.start - items.last!.end > sceneGapSeconds { sceneEnded = true; break }
            if transcript.translation(of: segment.id, version: version) != nil { sceneEnded = true; break }
            items.append(segment)
            index += 1
        }
        let urgent = items[0].start - position < urgentLeadSeconds
        guard items.count >= batchMinimum || urgent || sceneEnded else { return nil }
        let before = all[max(0, firstIndex - contextBefore)..<firstIndex].map { ($0, transcript.translation(of: $0.id, version: version)) }
        let after = Array(all[index..<min(all.count, index + contextAfter)])
        let revisable = Set(before.filter { $0.1?.isEmpty == false && $0.0.start > position + revisableLeadSeconds }.map(\.0.id))
        return Batch(items: items, before: before, after: after, revisable: revisable)
    }

    enum TranslationError: Error {
        case http(Int, String)
        case emptyResult
        case badResponse(String)

        var message: String {
            switch self {
            case .http(let code, let body): return "HTTP \(code) \(body.prefix(120))"
            case .emptyResult: return "翻译结果为空"
            case .badResponse(let detail): return "返回格式不对：\(detail)"
            }
        }
    }

    /// The rules (preset or the user's), then the fixed output format, glossary and title facts.
    static func systemPrompt(metadata: AISubtitleMetadata?, glossary: [String: String] = [:], rules: String = AISubtitlePromptPreset.standard.rules!) -> String {
        // Presets number their rules 1-5; the user's own text gets the format under a heading of its own.
        let separator = rules.contains("\n5. ") ? "\n" : "\n\n输出要求（必须遵守）：\n"
        var text = rules + separator + """
        6. 只输出 JSON：{"items":[{"id":<原 id>,"zh":"<译文>"}],"terms":[{"src":"<原文写法>","zh":"<译法>"}]}，items 的 id 与输入一一对应；terms 只列这批里新出现的人名、称呼和地名及你定下的译法，普通词语不要列，拿不准的也不要列（没有就给空数组），后面的批次会沿用。
        7. context_before 里标了 "revisable":true 的句子还没播出：如果结合本批台词发现它的已有译文译错了（理解错、识别错字没纠正、称呼不一致，不是措辞偏好），在 JSON 里加 "revise":[{"id":<原 id>,"zh":"<改正后的译文>"}]；没有要改的就给空数组。
        8. 带 "alt" 的句子：alt 里是其他识别模型对同一段语音的识别结果。text 和 alt 不一致时，每一份都可能听错，结合读音、场景和前后句判断说话人的原话再翻译；几份都一致的部分可信度更高。
        9. 带 "reading" 的句子：reading 是 text 按识别出的汉字推出的假名读音。听错时汉字是套在错音上的（くち 听成 くつ 写成“靴”，つば 听成 つま 写成“妻”）：意思和场景对不上时以读音为准，考虑差一两个音的词。
        """
        if !glossary.isEmpty {
            text += "\n\n本片已定译法（出现时照此翻译，保持全片一致）：\n" + glossary.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: "\n")
        }
        if let metadata { text += "\n\n影片信息：\n\(metadata.promptText)" }
        return text
    }

    static func userPayload(batch: Batch) -> String {
        func entry(_ segment: PlaybackASRTranscript.Segment, zh: String? = nil) -> [String: Any] {
            var value: [String: Any] = ["id": segment.id, "text": segment.text]
            if let alts = segment.alts, !alts.isEmpty { value["alt"] = alts }
            if segment.language.contains("ja"), let reading = JapaneseReading.hiragana(segment.text), reading != segment.text { value["reading"] = reading }
            if let zh { value["zh"] = zh }
            if batch.revisable.contains(segment.id) { value["revisable"] = true }
            return value
        }
        let object: [String: Any] = [
            "context_before": batch.before.map { entry($0.0, zh: $0.1) },
            "items": batch.items.map { entry($0) },
            "context_after": batch.after.map { entry($0) },
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func makeRequest(batch: Batch, metadata: AISubtitleMetadata?, glossary: [String: String] = [:]) throws -> URLRequest {
        guard let base = endpoint.apiBase else { throw TranslationError.badResponse("base URL") }
        var request = URLRequest(url: base.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        // Reasoning adds tens of seconds at the higher levels.
        request.timeoutInterval = endpoint.thinking == .off ? 60 : 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(endpoint.apiKey)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [
            "model": endpoint.model,
            "messages": [
                ["role": "system", "content": Self.systemPrompt(metadata: metadata, glossary: glossary, rules: endpoint.promptRules)],
                ["role": "user", "content": Self.userPayload(batch: batch)],
            ],
            "response_format": ["type": "json_object"],
            "stream": false,
        ]
        if endpoint.thinking != .off {
            // Thinking mode ignores temperature (DeepSeek docs).
            body["thinking"] = ["type": "enabled"]
            body["reasoning_effort"] = endpoint.thinking.rawValue
        } else {
            if let temperature = endpoint.temperature { body["temperature"] = temperature }
            if endpoint.disablesThinking { body["thinking"] = ["type": "disabled"] }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func translate(batch: Batch, metadata: AISubtitleMetadata?, glossary: [String: String] = [:]) async throws -> (map: [Int: String], usage: AISubtitleTokenUsage, terms: [String: String], revisions: [Int: String]) {
        let request = try makeRequest(batch: batch, metadata: metadata, glossary: glossary)
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw TranslationError.http(status, String(decoding: data.prefix(300), as: UTF8.self)) }
        let (map, usage) = try Self.parse(data, expectedIDs: Set(batch.items.map(\.id)))
        return (map, usage, Self.parseTerms(data), Self.parseRevisions(data, allowed: batch.revisable))
    }

    /// The optional `revise` list: corrected translations of revisable context sentences; other ids are ignored.
    static func parseRevisions(_ data: Data, allowed: Set<Int>) -> [Int: String] {
        guard !allowed.isEmpty, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let choices = root["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any], let content = message["content"] as? String,
              let inner = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any], let revisions = inner["revise"] as? [[String: Any]] else { return [:] }
        var map: [Int: String] = [:]
        for revision in revisions {
            let id = (revision["id"] as? Int) ?? (revision["id"] as? String).flatMap(Int.init)
            guard let id, allowed.contains(id), let zh = (revision["zh"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty else { continue }
            map[id] = zh
        }
        return map
    }

    /// The optional `terms` list of the model's JSON: names and terms it settled on, carried into later batches.
    static func parseTerms(_ data: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let choices = root["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any], let content = message["content"] as? String,
              let inner = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any], let terms = inner["terms"] as? [[String: Any]] else { return [:] }
        var map: [String: String] = [:]
        for term in terms {
            guard let source = (term["src"] as? String)?.trimmingCharacters(in: .whitespaces), let zh = (term["zh"] as? String)?.trimmingCharacters(in: .whitespaces), !source.isEmpty, !zh.isEmpty, source.count <= 30 else { continue }
            map[source] = zh
        }
        return map
    }

    /// Parses an OpenAI-style completion whose message content is `{"items":[{"id":…,"zh":…}]}`; ids not in the batch
    /// are ignored.
    static func parse(_ data: Data, expectedIDs: Set<Int>) throws -> ([Int: String], AISubtitleTokenUsage) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TranslationError.badResponse("not an object") }
        var usage = AISubtitleTokenUsage()
        if let used = root["usage"] as? [String: Any] {
            usage.prompt = (used["prompt_tokens"] as? Int) ?? 0
            usage.completion = (used["completion_tokens"] as? Int) ?? 0
        }
        guard let choices = root["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any], let content = message["content"] as? String else { throw TranslationError.badResponse("no message content") }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslationError.emptyResult }
        guard let inner = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any], let items = inner["items"] as? [[String: Any]] else { throw TranslationError.badResponse("content is not {items:[…]}: \(trimmed.prefix(160))") }
        var map: [Int: String] = [:]
        for item in items {
            let id = (item["id"] as? Int) ?? (item["id"] as? String).flatMap(Int.init)
            guard let id, expectedIDs.contains(id), let zh = item["zh"] as? String else { continue }
            let text = zh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { map[id] = text }
        }
        return (map, usage)
    }

    /// Model ids from the service's OpenAI-style `GET {base}/models` (DeepSeek supports it; others may not).
    static func listModels(endpoint: AISubtitleTranslationEndpoint, send: @escaping Send = { try await URLSession.shared.data(for: $0) }) async throws -> [String] {
        guard let base = endpoint.apiBase else { throw TranslationError.badResponse("base URL") }
        var request = URLRequest(url: base.appendingPathComponent("models"))
        request.timeoutInterval = 20
        request.setValue("Bearer \(endpoint.apiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw TranslationError.http(status, String(decoding: data.prefix(300), as: UTF8.self)) }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["data"] as? [[String: Any]] else { throw TranslationError.badResponse("no data[] in /models") }
        return list.compactMap { $0["id"] as? String }.sorted()
    }

    /// One tiny request for the settings page's test button.
    static func test(endpoint: AISubtitleTranslationEndpoint, send: @escaping Send = { try await URLSession.shared.data(for: $0) }) async -> Result<(String, AISubtitleTokenUsage), Error> {
        let transcript = PlaybackASRTranscript(cacheURL: nil)
        guard let segment = transcript.add(start: 1, end: 2, text: "Where is Walter?", language: "en") else { return .failure(TranslationError.emptyResult) }
        let translator = AISubtitleTranslator(endpoint: endpoint, clock: PlaybackASRClock(), metadata: { nil }, send: send)
        let batch = Batch(items: [segment], before: [], after: [])
        do {
            let (map, usage, _, _) = try await translator.translate(batch: batch, metadata: nil)
            guard let text = map[segment.id] else { return .failure(TranslationError.emptyResult) }
            AISubtitleSettings.addTokenUsage(usage, model: endpoint.model)
            return .success((text, usage))
        } catch {
            return .failure(error)
        }
    }
}

/// Caption text for a sentence in the chosen display mode.
enum AISubtitleCaption {
    static func text(_ segment: PlaybackASRTranscript.Segment, transcript: PlaybackASRTranscript, version: String?, mode: AISubtitleSettings.DisplayMode) -> String {
        let zh = version.flatMap { transcript.translation(of: segment.id, version: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        switch mode {
        case .original: return segment.text
        case .chinese: return zh ?? segment.text
        case .bilingual: return zh.map { "\($0)\n\(segment.text)" } ?? segment.text
        }
    }

}
