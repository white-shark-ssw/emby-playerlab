import Foundation

/// What the translation prompt knows about the title, so names and terms stay consistent.
struct AISubtitleMetadata: Equatable {
    var title: String
    var seriesName: String?
    var year: Int?
    var overview: String?
    /// "Name 饰 Role" lines (cast first).
    var cast: [String]

    var promptText: String {
        var lines = ["片名：\(seriesName.map { "\($0) / " } ?? "")\(title)\(year.map { "（\($0)）" } ?? "")"]
        if let overview, !overview.isEmpty { lines.append("简介：\(overview.prefix(600))") }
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

/// OpenAI-compatible chat endpoint settings (DeepSeek by default). The key lives in the Keychain only.
struct AISubtitleTranslationEndpoint: Equatable {
    var baseURL: String
    var model: String
    var apiKey: String

    static let deepSeekBaseURL = "https://api.deepseek.com"
    static let deepSeekModel = "deepseek-flash"

    var isConfigured: Bool { !apiKey.isEmpty && URL(string: baseURL) != nil && !model.isEmpty }
    /// DeepSeek defaults to thinking mode; translation needs none of it (latency and tokens).
    var disablesThinking: Bool { (URL(string: baseURL)?.host ?? "").contains("deepseek") }
}

struct AISubtitleTokenUsage: Equatable {
    var prompt = 0
    var completion = 0
}

/// Translates a transcript's sentences ahead of playback in scene batches. Owned by MPVPlayerEngine next to the probe;
/// the transcript stores results per translator version, so seeks and replays never translate a sentence twice.
final class AISubtitleTranslator: @unchecked Sendable {
    typealias Send = (URLRequest) async throws -> (Data, URLResponse)

    static let promptVersion = "p1"
    static let batchMinimum = 20
    static let batchMaximum = 30
    /// A batch goes out early when its first sentence is this close to the playhead.
    static let urgentLeadSeconds = 25.0
    static let contextBefore = 5
    static let contextAfter = 3
    /// A gap longer than this ends a scene: a batch does not cross it.
    static let sceneGapSeconds = 20.0

    enum Event {
        case translated(count: Int, total: Int, usage: AISubtitleTokenUsage)
        case failed(String)
    }

    let endpoint: AISubtitleTranslationEndpoint
    var version: String { "\(endpoint.model)|\(Self.promptVersion)" }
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
                let (map, used) = try await translate(batch: batch, metadata: info)
                // Sentences the model skipped get an empty entry (shown as the original) instead of being re-sent forever.
                var stored = map
                if !map.isEmpty { for item in batch.items where stored[item.id] == nil { stored[item.id] = "" } }
                transcript.setTranslations(stored, version: version)
                transcript.saveIfDirty()
                lock.lock(); usage.prompt += used.prompt; usage.completion += used.completion; let total = usage; lock.unlock()
                AISubtitleSettings.addTokenUsage(used)
                failures = 0
                let missing = batch.items.count - map.count
                DiagnosticsLogger.shared.playback("AITranslate", "batch items=\(batch.items.count) translated=\(map.count) missing=\(missing) first=\(String(format: "%.1f", batch.items.first!.start)) last=\(String(format: "%.1f", batch.items.last!.start)) lead=\(String(format: "%.1f", batch.items.first!.start - clock.snapshot.position))s ms=\(Int(Date().timeIntervalSince(started) * 1000)) promptTokens=\(used.prompt) completionTokens=\(used.completion)")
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
    }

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
        return Batch(items: items, before: before, after: after)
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

    static func systemPrompt(metadata: AISubtitleMetadata?) -> String {
        var text = """
        你是影视字幕翻译。把 items 里的每一句台词翻译成自然、口语化的简体中文字幕，保持原意和语气，不增删信息。
        人名、地名按下面的影片信息和演员角色表统一译法；同一个名字全片保持同一个译法。
        context_before 和 context_after 只用来理解上下文，不要翻译它们。
        每句单独翻译，不要合并或拆分；原文是识别结果，可能有错字，按上下文理解。
        只输出 JSON：{"items":[{"id":<原 id>,"zh":"<译文>"}]}，id 与输入一一对应。
        """
        if let metadata { text += "\n\n影片信息：\n\(metadata.promptText)" }
        return text
    }

    static func userPayload(batch: Batch) -> String {
        func entry(_ segment: PlaybackASRTranscript.Segment, zh: String? = nil) -> [String: Any] {
            var value: [String: Any] = ["id": segment.id, "text": segment.text]
            if let zh { value["zh"] = zh }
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

    func makeRequest(batch: Batch, metadata: AISubtitleMetadata?) throws -> URLRequest {
        guard let base = URL(string: endpoint.baseURL) else { throw TranslationError.badResponse("base URL") }
        var request = URLRequest(url: base.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(endpoint.apiKey)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [
            "model": endpoint.model,
            "messages": [
                ["role": "system", "content": Self.systemPrompt(metadata: metadata)],
                ["role": "user", "content": Self.userPayload(batch: batch)],
            ],
            "response_format": ["type": "json_object"],
            "temperature": 1.3,
            "stream": false,
        ]
        if endpoint.disablesThinking { body["thinking"] = ["type": "disabled"] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func translate(batch: Batch, metadata: AISubtitleMetadata?) async throws -> ([Int: String], AISubtitleTokenUsage) {
        let request = try makeRequest(batch: batch, metadata: metadata)
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw TranslationError.http(status, String(decoding: data.prefix(300), as: UTF8.self)) }
        return try Self.parse(data, expectedIDs: Set(batch.items.map(\.id)))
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
        guard let inner = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any], let items = inner["items"] as? [[String: Any]] else { throw TranslationError.badResponse("content is not {items:[…]}") }
        var map: [Int: String] = [:]
        for item in items {
            let id = (item["id"] as? Int) ?? (item["id"] as? String).flatMap(Int.init)
            guard let id, expectedIDs.contains(id), let zh = item["zh"] as? String else { continue }
            let text = zh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { map[id] = text }
        }
        return (map, usage)
    }

    /// One tiny request for the settings page's test button.
    static func test(endpoint: AISubtitleTranslationEndpoint, send: @escaping Send = { try await URLSession.shared.data(for: $0) }) async -> Result<(String, AISubtitleTokenUsage), Error> {
        let transcript = PlaybackASRTranscript(cacheURL: nil)
        guard let segment = transcript.add(start: 1, end: 2, text: "Where is Walter?", language: "en") else { return .failure(TranslationError.emptyResult) }
        let translator = AISubtitleTranslator(endpoint: endpoint, clock: PlaybackASRClock(), metadata: { nil }, send: send)
        let batch = Batch(items: [segment], before: [], after: [])
        do {
            let (map, usage) = try await translator.translate(batch: batch, metadata: nil)
            guard let text = map[segment.id] else { return .failure(TranslationError.emptyResult) }
            AISubtitleSettings.addTokenUsage(usage)
            return .success((text, usage))
        } catch {
            return .failure(error)
        }
    }
}

/// Caption text for a sentence in the chosen display mode; shared by the overlay and the MPV SRT path.
enum AISubtitleCaption {
    static func text(_ segment: PlaybackASRTranscript.Segment, transcript: PlaybackASRTranscript, version: String?, mode: AISubtitleSettings.DisplayMode) -> String {
        let zh = version.flatMap { transcript.translation(of: segment.id, version: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        switch mode {
        case .original: return segment.text
        case .chinese: return zh ?? segment.text
        case .bilingual: return zh.map { "\($0)\n\(segment.text)" } ?? segment.text
        }
    }

    static func srt(transcript: PlaybackASRTranscript, version: String?, mode: AISubtitleSettings.DisplayMode) -> String {
        func stamp(_ seconds: Double) -> String {
            let ms = Int((max(0, seconds) * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        var lines: [String] = []
        for (index, segment) in transcript.allSegments.enumerated() {
            lines.append("\(index + 1)\n\(stamp(segment.start)) --> \(stamp(segment.end + 0.5))\n\(text(segment, transcript: transcript, version: version, mode: mode))\n")
        }
        return lines.joined(separator: "\n")
    }
}
