import Foundation

/// Test stand-in for the app logger: every line goes to stdout (CI log) and is kept for assertions.
final class DiagnosticsLogger {
    static let shared = DiagnosticsLogger()
    private let lock = NSLock()
    private var lines: [String] = []

    func log(_ category: String, _ message: String) { record(category, message) }
    func app(_ category: String, _ message: String) { record(category, message) }
    func playback(_ category: String, _ message: String) { record(category, message) }

    private func record(_ category: String, _ message: String) {
        let line = "[\(category)] \(message)"
        lock.lock(); lines.append(line); lock.unlock()
        print(line)
    }

    func records() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }
}
