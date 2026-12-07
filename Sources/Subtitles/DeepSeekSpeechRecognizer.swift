import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// DeepSeek speech-to-text (`POST /v1/tools/asr`, multipart WAV, ≤120 s per request) with the translation key.
/// Called on the probe's run thread, which blocks until the response: one request per sentence, in order.
final class DeepSeekSpeechRecognizer: SpeechRecognizing {
    let language: String
    private let apiKey: String
    private static let endpoint = URL(string: "https://api.deepseek.com/v1/tools/asr")!

    init(language: String) throws {
        guard let key = KeychainStore.get(account: AISubtitleTranslationProvider.deepSeek.keychainAccount), !key.isEmpty else {
            throw DeepSeekSpeechError.missingKey
        }
        apiKey = key
        self.language = language
    }

    func recognize(_ samples: UnsafeBufferPointer<Float>) -> SpeechRecognitionResult {
        let boundary = "oneplayer-\(UUID().uuidString)"
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(Self.wav(samples))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let done = DispatchSemaphore(value: 0)
        var outcome: (Data?, URLResponse?, Error?) = (nil, nil, nil)
        URLSession.shared.dataTask(with: request) { data, response, error in
            outcome = (data, response, error)
            done.signal()
        }.resume()
        done.wait()

        let status = (outcome.1 as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200, let data = outcome.0,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let text = object["text"] as? String else {
            let detail = outcome.2?.localizedDescription ?? outcome.0.flatMap { String(data: $0.prefix(200), encoding: .utf8) } ?? ""
            DiagnosticsLogger.shared.playback("PlaybackASR", "deepseek-asr failed status=\(status) error=\(detail)")
            return SpeechRecognitionResult(text: "", language: language)
        }
        return SpeechRecognitionResult(text: text, language: language == "auto" ? Self.scriptLanguage(text) : language)
    }

    /// The API reports no language; the script is enough to lock the transcript to Japanese / Korean / Chinese / other.
    static func scriptLanguage(_ text: String) -> String {
        let scalars = text.unicodeScalars
        if scalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja" }
        if scalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko" }
        if scalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return "zh" }
        return scalars.contains(where: { CharacterSet.letters.contains($0) }) ? "en" : ""
    }

    /// 16 kHz mono 16-bit PCM WAV.
    static func wav(_ samples: UnsafeBufferPointer<Float>) -> Data {
        let dataBytes = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + Int(dataBytes))
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + dataBytes); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(16_000)); append(UInt32(32_000)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(dataBytes)
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}

enum DeepSeekSpeechError: LocalizedError {
    case missingKey

    var errorDescription: String? { "DeepSeek 云端识别需要先在 AI 字幕设置里填 DeepSeek API Key" }
}
