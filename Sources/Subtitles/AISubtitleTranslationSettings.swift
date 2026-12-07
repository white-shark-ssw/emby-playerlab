import Foundation

/// Translation service presets. Each keeps its own API key in the Keychain; "custom" takes any OpenAI-compatible URL.
enum AISubtitleTranslationProvider: String, CaseIterable, Identifiable {
    case deepSeek
    case doubao
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .doubao: return "豆包（火山方舟）"
        case .custom: return "自定义"
        }
    }

    /// Base URL without `/chat/completions`; nil = user-entered.
    var baseURL: String? {
        switch self {
        case .deepSeek: return "https://api.deepseek.com"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .custom: return nil
        }
    }

    /// Doubao model ids change with each release: the user fetches the list or types one.
    var defaultModel: String {
        switch self {
        case .deepSeek: return "deepseek-flash"
        case .doubao, .custom: return ""
        }
    }

    /// Offered when /models gives no list (Ark has none for API keys; ids from its reasoning_effort model table).
    var knownModels: [String] {
        switch self {
        case .deepSeek: return ["deepseek-flash", "deepseek-v4-pro"]
        case .doubao: return ["doubao-seed-2-1-pro-260915", "doubao-seed-2-1-lite-260915", "doubao-seed-2-1-turbo-260628", "doubao-seed-2-0-pro-260215", "doubao-seed-2-0-lite-260428", "doubao-seed-2-0-mini-260428"]
        case .custom: return []
        }
    }

    /// Thinking levels the service's chat API takes (DeepSeek maps medium to high; Ark takes low / medium / high).
    var thinkingLevels: [AISubtitleThinkingLevel] {
        switch self {
        case .deepSeek: return [.off, .low, .high, .max]
        case .doubao: return [.off, .low, .medium, .high]
        case .custom: return [.off]
        }
    }

    /// DeepSeek's key keeps the account it had before providers existed.
    var keychainAccount: String { self == .deepSeek ? "AISubtitles.TranslationAPIKey" : "AISubtitles.TranslationAPIKey.\(rawValue)" }
}

/// How long the translation model may reason before answering: `thinking` + `reasoning_effort` in the request.
enum AISubtitleThinkingLevel: String, CaseIterable, Identifiable {
    case off, low, medium, high, max

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        case .max: return "最高"
        }
    }
}

/// Built-in translation instructions; the output format (JSON items / terms / revise) is always appended by the
/// translator, so neither a preset nor the user's own text can break parsing.
enum AISubtitlePromptPreset: String, CaseIterable, Identifiable {
    case standard
    case literal
    case adult
    case concise
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "默认（影视口语）"
        case .literal: return "贴近原文"
        case .adult: return "成人影片"
        case .concise: return "简洁短句"
        case .custom: return "自定义"
        }
    }

    var summary: String {
        switch self {
        case .standard: return "自然口语，纠正识别错字，统一人名称呼。"
        case .literal: return "尽量逐句贴近原文措辞，少意译。"
        case .adult: return "成人内容照实翻译，呻吟和语气词保持简短。"
        case .concise: return "字幕尽量短，适合语速快的对白。"
        case .custom: return "在预设基础上自己改写。"
        }
    }

    private static let common = """
    2. 原文来自语音识别，常有同音错字、漏字、断句错误和多余空格：按读音和前后文推断说话人本来的词再翻译。字面意思和场景、前后句明显对不上时（例如亲密场景里冒出“赛季”“鞋子”），就当作听错了，换成读音相近（差一两个假名或音节）且符合场景的词来译；实在判断不了的，只译能确定的部分，不要编造。
    4. 人名、地名、称呼按影片信息和演员角色表统一译法，同一个名字全片保持一致；日语的さん、先生、ちゃん等按人物关系译成自然的中文称呼。
    5. 每句单独翻译，不合并也不拆分；context_before（带已有译文）和 context_after 只用来理解上下文，不要翻译它们，并与已有译文保持用词一致。
    """

    /// Rules for this preset (custom: nil, the user's text is used).
    var rules: String? {
        let head: String
        switch self {
        case .standard:
            head = """
            你是影视字幕翻译。把 items 里的每一句台词翻译成自然、口语化的简体中文字幕。
            规则：
            1. 忠实原意和语气，不增删信息，不美化、弱化或回避任何内容；粗口、俚语、成人内容照实译成对应的中文说法。
            3. 语气词和单字感叹（あ、え、うん、はい、嗯、oh、yeah 等）译成对应的简短中文（啊、诶、嗯、好、哦），不要扩写成句子。
            """
        case .literal:
            head = """
            你是影视字幕翻译。把 items 里的每一句台词翻译成简体中文字幕，尽量贴近原文的措辞和语序，少做意译和润色。
            规则：
            1. 忠实原意，不增删信息，不美化、弱化或回避任何内容；习语无法直译时再用最接近的中文说法。
            3. 语气词和单字感叹照原样译成对应的简短中文，不要扩写。
            """
        case .adult:
            head = """
            你是成人影片的字幕翻译。把 items 里的每一句台词翻译成自然、口语化的简体中文字幕。
            规则：
            1. 这是成人内容：性相关的词语、身体部位、动作和粗口都照实译成中文里自然的说法，不回避、不委婉、不说教，也不要额外加重。
            3. 呻吟、喘息和单字感叹（あ、ん、いく、気持ちいい 等）译成简短的中文（啊、嗯、要去了、好舒服），不要扩写成句子。
            """
        case .concise:
            head = """
            你是影视字幕翻译。把 items 里的每一句台词翻译成简短、口语化的简体中文字幕，便于快速读完。
            规则：
            1. 保留原意和语气，去掉不影响意思的赘词；不美化、弱化或回避任何内容。
            3. 语气词和单字感叹译成一两个字（啊、诶、嗯、好、哦）。
            """
        case .custom:
            return nil
        }
        // Rule numbers interleave so the shared rules keep the numbers the model has seen since p2.
        let lines = (head + "\n" + Self.common).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let intro = lines.prefix { !$0.hasPrefix("1.") }
        let numbered = lines.filter { $0.first?.isNumber == true }.sorted { ($0.prefix(1)) < ($1.prefix(1)) }
        return (intro + numbered).joined(separator: "\n")
    }
}

extension AISubtitleSettings {
    static let enabledKey = "OnePlayer.AISubtitles.Enabled"
    /// Master switch: off hides the subtitle-menu entry and stops auto-generation.
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static let translationEnabledKey = "OnePlayer.AISubtitles.TranslationEnabled"
    /// Off: captions show the recognised text only, no requests are sent.
    static var translationEnabled: Bool { UserDefaults.standard.object(forKey: translationEnabledKey) as? Bool ?? true }

    static let providerKey = "OnePlayer.AISubtitles.TranslationProvider"
    static var provider: AISubtitleTranslationProvider {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: providerKey), let value = AISubtitleTranslationProvider(rawValue: raw) { return value }
        // Before presets existed the URL was free text: a non-DeepSeek URL means a custom service.
        if let base = defaults.string(forKey: translationBaseURLKey), !base.isEmpty, !base.contains("deepseek") { return .custom }
        return .deepSeek
    }

    static func modelListKey(_ provider: AISubtitleTranslationProvider) -> String { "OnePlayer.AISubtitles.ModelList.\(provider.rawValue)" }

    static let promptPresetKey = "OnePlayer.AISubtitles.PromptPreset"
    static let customPromptKey = "OnePlayer.AISubtitles.CustomPrompt"
    static var promptPreset: AISubtitlePromptPreset {
        UserDefaults.standard.string(forKey: promptPresetKey).flatMap(AISubtitlePromptPreset.init(rawValue:)) ?? .standard
    }

    /// Rules text and a stable id for the translation cache version ("standard" keeps the pre-preset cache).
    static var promptRules: (id: String, text: String) {
        let preset = promptPreset
        if let rules = preset.rules { return (preset.rawValue, rules) }
        let text = (UserDefaults.standard.string(forKey: customPromptKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (AISubtitlePromptPreset.standard.rawValue, AISubtitlePromptPreset.standard.rules!) }
        return ("custom-\(String(fnv1a(text), radix: 36))", text)
    }

    /// Stable across launches (String.hashValue is not).
    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return hash
    }

    struct ModelUsage: Equatable {
        var prompt = 0
        var completion = 0
        var calls = 0
        var total: Int { prompt + completion }
    }

    struct ModelUsageEntry: Identifiable {
        let model: String
        let usage: ModelUsage
        var id: String { model }
    }

    static let usageByModelKey = "OnePlayer.AISubtitles.UsageByModel"

    /// Token use per model, largest first. Totals from before per-model counting show as "此前累计".
    static var usageByModel: [ModelUsageEntry] {
        let defaults = UserDefaults.standard
        var map = ((defaults.dictionary(forKey: usageByModelKey) as? [String: [Int]]) ?? [:]).mapValues { ModelUsage(prompt: $0[safe: 0] ?? 0, completion: $0[safe: 1] ?? 0, calls: $0[safe: 2] ?? 0) }
        let legacy = ModelUsage(prompt: defaults.integer(forKey: promptTokensKey), completion: defaults.integer(forKey: completionTokensKey))
        if legacy.total > 0 { map["此前累计", default: ModelUsage()].prompt += legacy.prompt; map["此前累计", default: ModelUsage()].completion += legacy.completion }
        return map.map { ModelUsageEntry(model: $0.key, usage: $0.value) }.sorted { $0.usage.total > $1.usage.total }
    }

    static func addTokenUsage(_ usage: AISubtitleTokenUsage, model: String) {
        let defaults = UserDefaults.standard
        var map = (defaults.dictionary(forKey: usageByModelKey) as? [String: [Int]]) ?? [:]
        let old = map[model] ?? [0, 0, 0]
        map[model] = [(old[safe: 0] ?? 0) + usage.prompt, (old[safe: 1] ?? 0) + usage.completion, (old[safe: 2] ?? 0) + 1]
        defaults.set(map, forKey: usageByModelKey)
    }

    static func resetUsage() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: usageByModelKey)
        defaults.removeObject(forKey: promptTokensKey)
        defaults.removeObject(forKey: completionTokensKey)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
