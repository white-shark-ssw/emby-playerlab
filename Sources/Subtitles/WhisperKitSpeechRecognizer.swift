import Foundation
#if canImport(WhisperKit)
import CoreML
import WhisperKit

/// Whisper on CoreML through WhisperKit. WhisperKit is async; the probe's run thread is a plain thread (never a Swift
/// concurrency worker), so it blocks on each call while the work runs in a detached task.
final class WhisperKitSpeechRecognizer: SpeechRecognizing {
    let language: String
    private let pipe: WhisperKit
    private let options: DecodingOptions

    init(descriptor: SpeechModelDescriptor, language: String) throws {
        self.language = language
        let folder = SpeechModelStore.directory(for: descriptor)
        // Neural Engine by default; the first load on a device compiles for the ANE (Build410: 463 s, once).
        let encoderCompute: MLComputeUnits = AISubtitleSettings.whisperEncoderGPU ? .cpuAndGPU : .cpuAndNeuralEngine
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            tokenizerFolder: folder,
            computeOptions: ModelComputeOptions(audioEncoderCompute: encoderCompute, textDecoderCompute: .cpuAndNeuralEngine),
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        )
        pipe = try Self.blocking { try await WhisperKit(config) }
        options = DecodingOptions(
            task: .transcribe,
            language: language == "auto" ? nil : language,
            temperature: 0,
            // Each fallback is a full re-decode; two keep a repeating decode from costing seconds.
            temperatureFallbackCount: 2,
            usePrefillPrompt: true,
            detectLanguage: language == "auto",
            skipSpecialTokens: true,
            withoutTimestamps: true,
            // Silero VAD already decided these samples are speech; whispered lines must not be dropped as silence.
            noSpeechThreshold: nil
        )
        let t = pipe.currentTimings
        DiagnosticsLogger.shared.playback("PlaybackASR", "whisperkit-loaded encoder=\(encoderCompute == .cpuAndGPU ? "gpu" : "ane") total=\(Self.ms(t.modelLoading)) encoderLoad=\(Self.ms(t.encoderLoadTime)) decoderLoad=\(Self.ms(t.decoderLoadTime)) tokenizer=\(Self.ms(t.tokenizerLoadTime))")
    }

    func recognize(_ samples: UnsafeBufferPointer<Float>) -> SpeechRecognitionResult {
        let audio = Array(samples)
        let pipe = pipe
        let options = options
        do {
            let results = try Self.blocking { try await pipe.transcribe(audioArray: audio, decodeOptions: options) }
            let text = results.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            // Build410: 62 s per sentence regardless of length; which stage costs it decides ANE vs GPU vs dropping it.
            if let t = results.first?.timings {
                DiagnosticsLogger.shared.playback("PlaybackASR", "whisperkit-timing total=\(Self.ms(t.fullPipeline)) logmels=\(Self.ms(t.logmels)) encoding=\(Self.ms(t.encoding)) encodings=\(Int(t.totalEncodingRuns)) decodingLoop=\(Self.ms(t.decodingLoop)) predictions=\(Self.ms(t.decodingPredictions)) tokens=\(Int(t.totalDecodingLoops)) fallbacks=\(Int(t.totalDecodingFallbacks)) windows=\(Int(t.totalDecodingWindows))")
            }
            return SpeechRecognitionResult(text: text, language: results.first?.language ?? language)
        } catch {
            DiagnosticsLogger.shared.playback("PlaybackASR", "whisperkit-transcribe-failed error=\(error.localizedDescription)")
            return SpeechRecognitionResult(text: "", language: language)
        }
    }

    private static func ms(_ seconds: TimeInterval) -> String { "\(Int(seconds * 1000))ms" }

    private final class Box<T>: @unchecked Sendable { var result: Result<T, Error>? }

    private static func blocking<T>(_ work: @escaping () async throws -> T) throws -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .utility) {
            do { box.result = .success(try await work()) } catch { box.result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try box.result!.get()
    }
}
#endif
