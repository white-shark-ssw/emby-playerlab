import Foundation

/// sherpa-onnx offline model families. Adding a family means one `case` here plus its config branch in
/// `SherpaOfflineSpeechRecognizer`; adding a model of an existing family is only a new catalog entry.
enum SpeechModelKind: String, Codable {
    case senseVoice
    case whisper
    case paraformer
    /// Zipformer transducer (encoder / decoder / joiner), e.g. ReazonSpeech for Japanese.
    case transducer
    /// NeMo CTC (single model file), e.g. Parakeet TDT-CTC 0.6B Japanese.
    case nemoCtc
    /// DeepSeek's speech-to-text API (/v1/tools/asr): each sentence is uploaded as WAV; nothing to download.
    case cloudDeepSeek
}

struct SpeechModelFile: Hashable {
    let name: String
    let bytes: Int64
    let sha256: String
    /// Tried in order: hf-mirror first because huggingface.co is not reachable from mainland China.
    let urls: [URL]
}

struct SpeechModelDescriptor: Identifiable, Hashable {
    enum Role: String { case recognizer, voiceActivity, enhancement }

    let id: String
    let displayName: String
    let role: Role
    let kind: SpeechModelKind?
    /// ISO 639-1 codes; matched against the Emby audio stream Language before falling back to auto-detect.
    let languages: [String]
    let files: [SpeechModelFile]
    /// The model file; for a transducer, its encoder.
    let modelFileName: String
    let tokensFileName: String?
    var decoderFileName: String?
    var joinerFileName: String?
    /// Shipped inside the app bundle instead of downloaded.
    var bundled = false
    /// Only loaded when at least this much memory is available; otherwise the next model for the language is used.
    var minimumAvailableMB = 0
    /// Approximate memory the loaded model takes (device logs); gates extra cross-check models.
    var loadedMB = 400
    /// One line for the model page.
    var summary = ""

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

enum SpeechModelCatalog {
    private static func huggingFace(_ repo: String, _ file: String) -> [URL] {
        ["https://hf-mirror.com", "https://huggingface.co"].compactMap { URL(string: "\($0)/\(repo)/resolve/main/\(file)") }
    }

    static let senseVoiceSmallInt8 = SpeechModelDescriptor(
        id: "sense-voice-zh-en-ja-ko-yue-int8-2024-07-17",
        displayName: "SenseVoice Small（中 / 粤 / 英 / 日 / 韩）",
        role: .recognizer,
        kind: .senseVoice,
        languages: ["zh", "yue", "en", "ja", "ko"],
        files: [
            SpeechModelFile(name: "model.int8.onnx", bytes: 239_233_841, sha256: "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51", urls: huggingFace("csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17", "model.int8.onnx")),
            SpeechModelFile(name: "tokens.txt", bytes: 315_894, sha256: "f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc", urls: huggingFace("csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17", "tokens.txt")),
        ],
        modelFileName: "model.int8.onnx",
        tokensFileName: "tokens.txt",
        loadedMB: 390,
        summary: "多语言通用，自动检测语言（自动检测需要它）"
    )

    static let sileroVAD = SpeechModelDescriptor(
        id: "silero-vad",
        displayName: "Silero VAD（切句）",
        role: .voiceActivity,
        kind: nil,
        languages: [],
        files: [
            SpeechModelFile(name: "silero_vad.onnx", bytes: 643_854, sha256: "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6", urls: [URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx")!]),
        ],
        modelFileName: "silero_vad.onnx",
        tokensFileName: nil,
        bundled: true
    )

    /// GTCRN speech enhancement (~0.5 MB): strips music / room noise from a sentence before recognition. Optional,
    /// toggled in the player's 语音模型 menu to compare.
    static let gtcrnDenoiser = SpeechModelDescriptor(
        id: "gtcrn-simple",
        displayName: "GTCRN（去除背景声）",
        role: .enhancement,
        kind: nil,
        languages: [],
        files: [
            SpeechModelFile(name: "gtcrn_simple.onnx", bytes: 535_638, sha256: "e77603ac0c23dac3227dd2d7135b3a585cbee2679048aecfa886657d3ae1b534", urls: [URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speech-enhancement-models/gtcrn_simple.onnx")!]),
        ],
        modelFileName: "gtcrn_simple.onnx",
        tokensFileName: nil,
        bundled: true
    )

    /// Japanese-only transducer trained on ReazonSpeech v2 (35k h of Japanese TV); far fewer homophone errors on
    /// Japanese than SenseVoice (Build393 log: 研修→研襲, 善は急げ→禅は急げ). Outputs no punctuation.
    static let reazonSpeechJaInt8 = SpeechModelDescriptor(
        id: "zipformer-ja-reazonspeech-int8-2024-08-01",
        displayName: "ReazonSpeech（日语专用）",
        role: .recognizer,
        kind: .transducer,
        languages: ["ja"],
        files: [
            SpeechModelFile(name: "encoder-epoch-99-avg-1.int8.onnx", bytes: 154_670_139, sha256: "2c7bd08a8a99f9ddd0d9e458456577b1f6279214e51426f114f9eced44c54e1d", urls: huggingFace("csukuangfj/reazonspeech-k2-v2", "encoder-epoch-99-avg-1.int8.onnx")),
            SpeechModelFile(name: "decoder-epoch-99-avg-1.int8.onnx", bytes: 2_959_337, sha256: "8f0bff94d38797b03b762634ed03211a8e303d06cc4603cdd0cf4199d6eb1485", urls: huggingFace("csukuangfj/reazonspeech-k2-v2", "decoder-epoch-99-avg-1.int8.onnx")),
            SpeechModelFile(name: "joiner-epoch-99-avg-1.int8.onnx", bytes: 2_696_970, sha256: "49cc7ea1d3d35a40a27442db5e89996da64bf0e683a903dce76e99e57a12e4de", urls: huggingFace("csukuangfj/reazonspeech-k2-v2", "joiner-epoch-99-avg-1.int8.onnx")),
            SpeechModelFile(name: "tokens.txt", bytes: 45_754, sha256: "2c3ac659818a48a0c04010e0593bbc4d7c8a24a054340b01131499c05fd52def", urls: huggingFace("csukuangfj/reazonspeech-k2-v2", "tokens.txt")),
        ],
        modelFileName: "encoder-epoch-99-avg-1.int8.onnx",
        tokensFileName: "tokens.txt",
        decoderFileName: "decoder-epoch-99-avg-1.int8.onnx",
        joinerFileName: "joiner-epoch-99-avg-1.int8.onnx",
        loadedMB: 300,
        summary: "日语专用，速度快、内存小，输出不带标点"
    )

    /// Larger Japanese model (600M params, punctuated output). Linux bench, 150 clips each: CER 9.4% TV dialogue /
    /// 6.9% read speech vs ReazonSpeech 5.9% / 7.5%; ~4x slower and ~550 MB more memory. Optional, user's choice.
    static let parakeetJaInt8 = SpeechModelDescriptor(
        id: "nemo-parakeet-tdt-ctc-0.6b-ja-int8",
        displayName: "Parakeet 0.6B（日语最高质量 · 高内存）",
        role: .recognizer,
        kind: .nemoCtc,
        languages: ["ja"],
        files: [
            SpeechModelFile(name: "model.int8.onnx", bytes: 655_542_604, sha256: "3addd00ef5bd1742078389e540b77394e4a508bdf2f4c9ad1b4a76d93e76598e", urls: huggingFace("csukuangfj/sherpa-onnx-nemo-parakeet-tdt_ctc-0.6b-ja-35000-int8", "model.int8.onnx")),
            SpeechModelFile(name: "tokens.txt", bytes: 28_557, sha256: "732f64c53909f2620c713f4106b487d92e6f54a6915b3cd3d1dbd32f9f4f392a", urls: huggingFace("csukuangfj/sherpa-onnx-nemo-parakeet-tdt_ctc-0.6b-ja-35000-int8", "tokens.txt")),
        ],
        modelFileName: "model.int8.onnx",
        tokensFileName: "tokens.txt",
        // Load costs ~550 MB more than ReazonSpeech; the probe stops below 600 MB available, so keep ~1 GB headroom.
        minimumAvailableMB: 1600,
        loadedMB: 700,
        summary: "识别效果优先，带标点，需要更多内存"
    )

    /// Cloud recognition with the DeepSeek translation key (0.78 元 per audio hour, 12-07 docs). Only the speech the
    /// VAD cut is sent. Picked from the player's 语音模型 menu; never chosen automatically.
    static let deepSeekCloud = SpeechModelDescriptor(
        id: "deepseek-asr",
        displayName: "DeepSeek 云端识别（需联网）",
        role: .recognizer,
        kind: .cloudDeepSeek,
        languages: ["zh", "yue", "en", "ja", "ko", "de", "fr", "es", "pt", "it", "ru"],
        files: [],
        modelFileName: "",
        tokensFileName: nil,
        loadedMB: 10
    )

    /// Single-language models come best first: the first installed one whose memory need is met is used.
    static let recognizers: [SpeechModelDescriptor] = [senseVoiceSmallInt8, parakeetJaInt8, reazonSpeechJaInt8]
    static let all: [SpeechModelDescriptor] = recognizers + [sileroVAD, gtcrnDenoiser]
    /// What the player's 语音模型 menu offers: downloaded models plus cloud recognition.
    static let selectable: [SpeechModelDescriptor] = recognizers + [deepSeekCloud]

    /// Picks a recognizer for an Emby audio Language (ISO 639-2 like "jpn" or 639-1 like "ja"); nil language or no
    /// match falls back to the first multilingual model, which auto-detects the language.
    static func recognizer(forAudioLanguage language: String?) -> SpeechModelDescriptor {
        let code = language.map(normalizedLanguageCode)
        if let code, let match = recognizers.first(where: { $0.languages.contains(code) }) { return match }
        return senseVoiceSmallInt8
    }

    /// Every recognizer for a language, as the model page lists them: dedicated ones first (best first), then
    /// multilingual ones.
    static func recognizers(forLanguage language: String) -> [SpeechModelDescriptor] {
        dedicatedRecognizers(forLanguage: language) + recognizers.filter { $0.languages.count > 1 && $0.languages.contains(language) }
    }

    /// Single-language models for a language decided from the speech (or picked by the user), best first.
    static func dedicatedRecognizers(forLanguage language: String) -> [SpeechModelDescriptor] {
        recognizers.filter { $0.languages == [language] }
    }

    /// SenseVoice's `language` setting for an audio track: the track's language when SenseVoice supports it, otherwise
    /// "auto". Forcing it avoids auto-detect misfires (17:38 log: English lines decoded as <|ja|>/<|zh|> gibberish).
    static func senseVoiceLanguage(forAudioLanguage language: String?) -> String {
        guard let language, !language.isEmpty else { return "auto" }
        let code = normalizedLanguageCode(language)
        return ["zh", "en", "ja", "ko", "yue"].contains(code) ? code : "auto"
    }

    static func normalizedLanguageCode(_ raw: String) -> String {
        let value = raw.lowercased()
        let iso639_2: [String: String] = ["chi": "zh", "zho": "zh", "cmn": "zh", "yue": "yue", "eng": "en", "jpn": "ja", "kor": "ko"]
        return iso639_2[value] ?? value
    }
}

extension SpeechModelDescriptor {
    /// Name without the parenthesised note, for the player's model label and menu: "Parakeet 0.6B".
    var shortName: String {
        String(displayName.prefix { $0 != "（" }).trimmingCharacters(in: .whitespaces)
    }
}
