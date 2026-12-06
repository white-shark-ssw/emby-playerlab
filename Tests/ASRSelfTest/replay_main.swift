import Foundation
let file = try! JSONDecoder().decode(ReplayFile.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var failed = 0
for c in file.cases { let r = ReplayHarness.run(c); print(r.message); if !r.passed { failed += 1 } }
for j in file.jumps ?? [] { let r = ReplayHarness.runJump(j); print(r.message); if !r.passed { failed += 1 } }
exit(failed == 0 ? 0 : 1)

/// The replay binary links the transcript, which logs cache-save failures.
final class DiagnosticsLogger {
    static let shared = DiagnosticsLogger()
    func playback(_ category: String, _ message: String) { print("[\(category)] \(message)") }
}
