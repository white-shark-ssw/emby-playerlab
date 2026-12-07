import Foundation

struct SpeechRecognitionResult {
    let text: String
    let language: String
}

/// One loaded recognizer, called synchronously from the probe's run thread. Not thread-safe.
protocol SpeechRecognizing: AnyObject {
    /// The language it was loaded for, or "auto".
    var language: String { get }
    func recognize(_ samples: UnsafeBufferPointer<Float>) -> SpeechRecognitionResult
}

#if canImport(SherpaOnnxKit)
import SherpaOnnxKit

enum SpeechRecognizerFactory {
    static func make(descriptor: SpeechModelDescriptor, numThreads: Int32, language: String) throws -> SpeechRecognizing {
        if descriptor.kind == .cloudDeepSeek { return try DeepSeekSpeechRecognizer(language: language) }
        return try SherpaOfflineSpeechRecognizer(descriptor: descriptor, numThreads: numThreads, language: language)
    }
}

/// Copies Swift strings into C strings that stay valid until `release()`; sherpa-onnx copies config strings on create.
private final class CStringArena {
    private var pointers: [UnsafeMutablePointer<CChar>] = []

    func make(_ value: String) -> UnsafePointer<CChar> {
        let pointer = strdup(value)!
        pointers.append(pointer)
        return UnsafePointer(pointer)
    }

    func release() {
        pointers.forEach { free($0) }
        pointers.removeAll()
    }

    deinit { release() }
}

/// sherpa-onnx offline recognizer built from a catalog entry. Not thread-safe: one instance per side-reader run.
final class SherpaOfflineSpeechRecognizer: SpeechRecognizing {
    private let recognizer: OpaquePointer
    /// SenseVoice language setting: a code from `SpeechModelCatalog.senseVoiceLanguage` or "auto"; for a
    /// single-language model, its language.
    let language: String
    private let reportsLanguage: Bool

    /// ONNX Runtime session options, passed as sherpa-onnx's provider config file ("cpu:<path>", key=value lines).
    /// The CPU arena keeps freed activation buffers mapped for reuse and memory patterns pre-plan them per input shape;
    /// both inflate the footprint after load and across variable-length segments.
    private static let sessionConfig = ["EnableCpuMemArena": "0", "EnableMemPattern": "0"]
    static var sessionConfigSummary: String { sessionConfig.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") }

    private static func providerString() -> String {
        let url = SpeechModelStore.rootDirectory.appendingPathComponent("ort-session.cfg")
        let text = sessionConfig.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n") + "\n"
        do {
            try FileManager.default.createDirectory(at: SpeechModelStore.rootDirectory, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return "cpu:\(url.path)"
        } catch {
            DiagnosticsLogger.shared.playback("PlaybackASR", "ort-config-write-failed error=\(error.localizedDescription) action=default-session-options")
            return "cpu"
        }
    }

    init(descriptor: SpeechModelDescriptor, numThreads: Int32, language: String = "auto") throws {
        self.language = language
        reportsLanguage = descriptor.kind == .senseVoice
        guard let kind = descriptor.kind, let tokens = descriptor.tokensFileName else { throw SherpaSpeechError.unsupported(descriptor.id) }
        let directory = SpeechModelStore.directory(for: descriptor)
        let arena = CStringArena()
        defer { arena.release() }

        var config = SherpaOnnxOfflineRecognizerConfig()
        config.feat_config.sample_rate = 16_000
        config.feat_config.feature_dim = 80
        config.decoding_method = arena.make("greedy_search")
        config.model_config.tokens = arena.make(directory.appendingPathComponent(tokens).path)
        config.model_config.num_threads = numThreads
        config.model_config.provider = arena.make(Self.providerString())
        switch kind {
        case .senseVoice:
            config.model_config.sense_voice.model = arena.make(directory.appendingPathComponent(descriptor.modelFileName).path)
            config.model_config.sense_voice.language = arena.make(language)
            config.model_config.sense_voice.use_itn = 1
        case .transducer:
            guard let decoder = descriptor.decoderFileName, let joiner = descriptor.joinerFileName else { throw SherpaSpeechError.unsupported(descriptor.id) }
            config.model_config.transducer.encoder = arena.make(directory.appendingPathComponent(descriptor.modelFileName).path)
            config.model_config.transducer.decoder = arena.make(directory.appendingPathComponent(decoder).path)
            config.model_config.transducer.joiner = arena.make(directory.appendingPathComponent(joiner).path)
        case .nemoCtc:
            config.model_config.nemo_ctc.model = arena.make(directory.appendingPathComponent(descriptor.modelFileName).path)
        case .whisper, .paraformer, .cloudDeepSeek:
            throw SherpaSpeechError.unsupported(descriptor.id)
        }
        guard let created = SherpaOnnxCreateOfflineRecognizer(&config) else { throw SherpaSpeechError.createFailed(descriptor.id) }
        recognizer = created
    }

    deinit { SherpaOnnxDestroyOfflineRecognizer(recognizer) }

    func recognize(_ samples: UnsafeBufferPointer<Float>) -> SpeechRecognitionResult {
        guard let stream = SherpaOnnxCreateOfflineStream(recognizer) else { return SpeechRecognitionResult(text: "", language: "") }
        defer { SherpaOnnxDestroyOfflineStream(stream) }
        SherpaOnnxAcceptWaveformOffline(stream, 16_000, samples.baseAddress, Int32(samples.count))
        SherpaOnnxDecodeOfflineStream(recognizer, stream)
        guard let result = SherpaOnnxGetOfflineStreamResult(stream) else { return SpeechRecognitionResult(text: "", language: "") }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
        let text = result.pointee.text.map { String(cString: $0) } ?? ""
        // A transducer reports no language: it only speaks the one it was trained on.
        let language = reportsLanguage ? (result.pointee.lang.map { String(cString: $0) } ?? "") : self.language
        return SpeechRecognitionResult(text: text, language: language)
    }
}

struct SpeechSegment {
    /// Sample index (16 kHz) since the detector was created.
    let startSample: Int64
    let samples: [Float]
}

/// Silero VAD: splits a continuous 16 kHz mono stream at pauses into sentence-sized segments.
final class SherpaVoiceActivityDetector {
    static let windowSize = 512
    private let detector: OpaquePointer

    init(descriptor: SpeechModelDescriptor, maxSpeechSeconds: Float) throws {
        let arena = CStringArena()
        defer { arena.release() }
        var config = SherpaOnnxVadModelConfig()
        config.silero_vad.model = arena.make(SpeechModelStore.directory(for: descriptor).appendingPathComponent(descriptor.modelFileName).path)
        // Build398/400 logs: soft, quick lines (760–798 s) never became segments at 0.5 / 0.25 s.
        // Build402: at 0.35 a 0.3 s pause no longer split lines (753–761 s came out as three sentences in one).
        config.silero_vad.threshold = 0.35
        config.silero_vad.min_silence_duration = 0.2
        config.silero_vad.min_speech_duration = 0.15
        config.silero_vad.window_size = Int32(Self.windowSize)
        config.silero_vad.max_speech_duration = maxSpeechSeconds
        config.sample_rate = 16_000
        config.num_threads = 1
        config.provider = arena.make("cpu")
        guard let created = SherpaOnnxCreateVoiceActivityDetector(&config, 60) else { throw SherpaSpeechError.createFailed(descriptor.id) }
        detector = created
    }

    deinit { SherpaOnnxDestroyVoiceActivityDetector(detector) }

    /// `samples.count` must be `windowSize`.
    func accept(_ samples: UnsafeBufferPointer<Float>) {
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(detector, samples.baseAddress, Int32(samples.count))
    }

    func flush() { SherpaOnnxVoiceActivityDetectorFlush(detector) }

    /// True while a speech segment is open (not yet returned by `popSegments`).
    var isSpeechDetected: Bool { SherpaOnnxVoiceActivityDetectorDetected(detector) != 0 }

    func popSegments() -> [SpeechSegment] {
        var segments: [SpeechSegment] = []
        while SherpaOnnxVoiceActivityDetectorEmpty(detector) == 0 {
            if let segment = SherpaOnnxVoiceActivityDetectorFront(detector) {
                let count = Int(segment.pointee.n)
                let samples = count > 0 && segment.pointee.samples != nil ? Array(UnsafeBufferPointer(start: segment.pointee.samples, count: count)) : []
                segments.append(SpeechSegment(startSample: Int64(segment.pointee.start), samples: samples))
                SherpaOnnxDestroySpeechSegment(segment)
            }
            SherpaOnnxVoiceActivityDetectorPop(detector)
        }
        return segments
    }
}

/// GTCRN offline denoiser: one sentence in, the same length out (16 kHz mono).
final class SherpaSpeechDenoiser {
    private let denoiser: OpaquePointer

    init(descriptor: SpeechModelDescriptor) throws {
        let arena = CStringArena()
        defer { arena.release() }
        var config = SherpaOnnxOfflineSpeechDenoiserConfig()
        config.model.gtcrn.model = arena.make(SpeechModelStore.directory(for: descriptor).appendingPathComponent(descriptor.modelFileName).path)
        config.model.num_threads = 1
        config.model.provider = arena.make("cpu")
        guard let created = SherpaOnnxCreateOfflineSpeechDenoiser(&config) else { throw SherpaSpeechError.createFailed(descriptor.id) }
        denoiser = created
    }

    deinit { SherpaOnnxDestroyOfflineSpeechDenoiser(denoiser) }

    /// The input unchanged when the denoiser returns nothing.
    func denoise(_ samples: [Float]) -> [Float] {
        let output = samples.withUnsafeBufferPointer { SherpaOnnxOfflineSpeechDenoiserRun(denoiser, $0.baseAddress, Int32($0.count), 16_000) }
        guard let output else { return samples }
        defer { SherpaOnnxDestroyDenoisedAudio(output) }
        let count = Int(output.pointee.n)
        guard count > 0, let pointer = output.pointee.samples, output.pointee.sample_rate == 16_000 else { return samples }
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }
}

enum SherpaSpeechError: LocalizedError {
    case unsupported(String)
    case createFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let id): return "暂不支持的识别模型：\(id)"
        case .createFailed(let id): return "识别模型加载失败：\(id)"
        }
    }
}
#endif
