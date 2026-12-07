import Foundation
let file = try! JSONDecoder().decode(ReplayFile.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var failed = 0
for c in file.cases { let r = ReplayHarness.run(c); print(r.message); if !r.passed { failed += 1 } }
for j in file.jumps ?? [] { let r = ReplayHarness.runJump(j); print(r.message); if !r.passed { failed += 1 } }
// Language detection (12-07 log: a Japanese film whose audio track is tagged eng was forced to English).
func detect(_ langs: [String], tag: String?) -> String? {
    let transcript = PlaybackASRTranscript(cacheURL: nil)
    var result: String?
    for lang in langs { result = transcript.noteDetectedLanguage(lang, seconds: 2, trackTag: tag) ?? result }
    return result
}
let languageCases: [(String, [String], String?, String?)] = [
    ("japanese-tagged-eng", Array(repeating: "<|ja|>", count: 5) + ["<|en|>"], "en", "ja"),
    ("english-with-auto-misfires", ["<|en|>", "<|ja|>", "<|en|>", "<|zh|>", "<|en|>", "<|en|>"], "en", "en"),
    ("too-few-sentences", ["<|ja|>", "<|ja|>", "<|ja|>"], nil, nil),
    ("untagged-korean", Array(repeating: "<|ko|>", count: 6), nil, "ko"),
]
for (name, langs, tag, expect) in languageCases {
    let got = detect(langs, tag: tag)
    let passed = got == expect
    print("\(passed ? "PASS" : "FAIL") language \(name) tag=\(tag ?? "nil") expect=\(expect ?? "nil") got=\(got ?? "nil")")
    if !passed { failed += 1 }
}
exit(failed == 0 ? 0 : 1)

/// The replay binary links the transcript, which logs cache-save failures.
final class DiagnosticsLogger {
    static let shared = DiagnosticsLogger()
    func playback(_ category: String, _ message: String) { print("[\(category)] \(message)") }
}
