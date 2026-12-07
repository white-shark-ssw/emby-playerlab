import Foundation

/// Offline model families. Adding a family means one `case` here plus its branch in `SpeechRecognizerFactory` /
/// `SherpaOfflineSpeechRecognizer`; adding a model of an existing family is only a new catalog entry.
enum SpeechModelKind: String, Codable {
    case senseVoice
    case whisper
    case paraformer
    /// Zipformer transducer (encoder / decoder / joiner), e.g. ReazonSpeech for Japanese.
    case transducer
    /// NeMo CTC (single model file), e.g. Parakeet TDT-CTC 0.6B Japanese.
    case nemoCtc
    /// Whisper compiled to CoreML in WhisperKit's layout (MelSpectrogram / AudioEncoder / TextDecoder .mlmodelc plus
    /// tokenizer.json); runs through WhisperKit on the Neural Engine instead of sherpa-onnx.
    case coreMLWhisper
}

struct SpeechModelFile: Hashable {
    let name: String
    let bytes: Int64
    let sha256: String
    /// Tried in order: hf-mirror first because huggingface.co is not reachable from mainland China.
    let urls: [URL]
}

struct SpeechModelDescriptor: Identifiable, Hashable {
    enum Role: String { case recognizer, voiceActivity }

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

    /// kotoba-whisper v2.2 (Whisper large-v3 distilled for Japanese: 32 encoder / 2 decoder layers) compiled for
    /// WhisperKit by yslinear; tokenizer from the original repo. Experimental: picked from the player's 语音模型 menu.
    static let kotobaWhisperJaCoreML: SpeechModelDescriptor = {
        let coreMLRepo = "yslinear/kotoba-whisper-v2.2-coreml"
        return SpeechModelDescriptor(
            id: "kotoba-whisper-v2.2-coreml",
            displayName: "Kotoba-Whisper（日语 · CoreML 实验）",
            role: .recognizer,
            kind: .coreMLWhisper,
            languages: ["ja"],
            files: [
                SpeechModelFile(name: "AudioEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "0cddae0687043dc13981c39da4f4e4178fca8501b1b90ef7a66379957fe48bdc", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/AudioEncoder.mlmodelc/analytics/coremldata.bin")),
                SpeechModelFile(name: "AudioEncoder.mlmodelc/coremldata.bin", bytes: 409, sha256: "4414511af03c520fa9ee747ef81519b58f994eabd26b687ca77694a8a29a98ee", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/AudioEncoder.mlmodelc/coremldata.bin")),
                SpeechModelFile(name: "AudioEncoder.mlmodelc/metadata.json", bytes: 1_923, sha256: "274151b1f9808f1a767de062da4ad19dbdd752bbd25dc5195f42e2f533697169", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/AudioEncoder.mlmodelc/metadata.json")),
                SpeechModelFile(name: "AudioEncoder.mlmodelc/model.mil", bytes: 9_747_080, sha256: "d20deac390c13c79ab1c3b94f02b75b38ce3cf748f5a690a35ae5163ba492b52", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/AudioEncoder.mlmodelc/model.mil")),
                SpeechModelFile(name: "AudioEncoder.mlmodelc/weights/weight.bin", bytes: 1_273_974_400, sha256: "7a0ff408e6551962dccda6b40d528f3dff8369a681c83a213413bd5ca2f07651", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/AudioEncoder.mlmodelc/weights/weight.bin")),
                SpeechModelFile(name: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "7b2bfd28358ec771f9ccb9bf7449a15b6378b9056eab1de630b8b4d236c8e1c5", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/MelSpectrogram.mlmodelc/analytics/coremldata.bin")),
                SpeechModelFile(name: "MelSpectrogram.mlmodelc/coremldata.bin", bytes: 390, sha256: "3dd87bbe41ed1e9e86ade891646a2071fab849bea8d3874b5e6806ffb4d4c89e", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/MelSpectrogram.mlmodelc/coremldata.bin")),
                SpeechModelFile(name: "MelSpectrogram.mlmodelc/metadata.json", bytes: 1_949, sha256: "8009cb1d00549a12c6a4c564f401ce37e753ac7b4a3151feba6179574ca79e3d", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/MelSpectrogram.mlmodelc/metadata.json")),
                SpeechModelFile(name: "MelSpectrogram.mlmodelc/model.mil", bytes: 10_144, sha256: "c45f71d9b473953d7fff4a909637de4710a287b93538613fad3a0e39ce3d854f", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/MelSpectrogram.mlmodelc/model.mil")),
                SpeechModelFile(name: "MelSpectrogram.mlmodelc/weights/weight.bin", bytes: 373_376, sha256: "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/MelSpectrogram.mlmodelc/weights/weight.bin")),
                SpeechModelFile(name: "TextDecoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "b6f3ce7de3045964113fed0fbf2b8256086c3fdfa4ea76994d8377b03ee05abe", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/TextDecoder.mlmodelc/analytics/coremldata.bin")),
                SpeechModelFile(name: "TextDecoder.mlmodelc/coremldata.bin", bytes: 654, sha256: "f1716cc3d10081f339786c091041eecb99ddc3f640622c09f7e8c35437af93a3", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/TextDecoder.mlmodelc/coremldata.bin")),
                SpeechModelFile(name: "TextDecoder.mlmodelc/metadata.json", bytes: 4_483, sha256: "c50086d91ab0306d783113bb3d13f3184e913ea74253bf84611550ffe9563906", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/TextDecoder.mlmodelc/metadata.json")),
                SpeechModelFile(name: "TextDecoder.mlmodelc/model.mil", bytes: 65_435, sha256: "5e7b644d37e0da76777d172cb58087a471c09268385bed3b79b5933c1548343b", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/TextDecoder.mlmodelc/model.mil")),
                SpeechModelFile(name: "TextDecoder.mlmodelc/weights/weight.bin", bytes: 238_986_036, sha256: "465d6c1c5abd02e73ddd8c2a0a38f3238bee0a9cc5622a8449546a958a15e679", urls: huggingFace(coreMLRepo, "kotoba-tech_kotoba-whisper-v2.2/TextDecoder.mlmodelc/weights/weight.bin")),
                SpeechModelFile(name: "tokenizer.json", bytes: 3_931_381, sha256: "615928f5a25409279b47b47d87a4ca2aaee3bd09f65e1a3df6c9d23c718cfdb0", urls: huggingFace("kotoba-tech/kotoba-whisper-v2.2", "tokenizer.json")),
                SpeechModelFile(name: "tokenizer_config.json", bytes: 282_863, sha256: "c86c7398ba7f81f784569ea0ae165e252c4a006acc56906f04e5ee3300cf043e", urls: huggingFace("kotoba-tech/kotoba-whisper-v2.2", "tokenizer_config.json")),
            ],
            modelFileName: "AudioEncoder.mlmodelc",
            tokensFileName: nil,
            // fp16 weights ~1.5 GB; how much stays resident with the Neural Engine is unmeasured, so ask for a lot.
            minimumAvailableMB: 2000,
            loadedMB: 1500,
            summary: "Whisper 日语蒸馏版，跑在神经引擎上；首次加载要编译，可能需要几分钟"
        )
    }()

    /// Single-language models come best first: the first installed one whose memory need is met is used.
    static let recognizers: [SpeechModelDescriptor] = [senseVoiceSmallInt8, parakeetJaInt8, reazonSpeechJaInt8, kotobaWhisperJaCoreML]
    static let all: [SpeechModelDescriptor] = recognizers + [sileroVAD]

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
