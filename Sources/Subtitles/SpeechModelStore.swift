import CryptoKit
import Foundation

/// Owns downloaded speech models under Application Support. App-lifetime singleton; settings UI only observes it.
@MainActor
final class SpeechModelStore: NSObject, ObservableObject {
    static let shared = SpeechModelStore()

    enum State: Equatable {
        case notDownloaded
        case downloading(fraction: Double)
        case ready
        case failed(String)
    }

    @Published private(set) var states: [String: State] = [:]

    nonisolated static let rootDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OnePlayer/SpeechModels", isDirectory: true)
    }()

    private var tasks: [String: Task<Void, Never>] = [:]

    private override init() {
        super.init()
        for descriptor in SpeechModelCatalog.all { states[descriptor.id] = Self.isInstalled(descriptor) ? .ready : .notDownloaded }
        Self.removeRetiredModels()
    }

    /// Model folders no longer in the catalog cannot be deleted from the model page (Build410's 1.5 GB Kotoba-Whisper).
    private static func removeRetiredModels() {
        let known = Set(SpeechModelCatalog.all.map(\.id))
        let entries = (try? FileManager.default.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in entries where (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !known.contains(entry.lastPathComponent) {
            try? FileManager.default.removeItem(at: entry)
            DiagnosticsLogger.shared.playback("PlaybackASRModel", "deleted retired id=\(entry.lastPathComponent)")
        }
    }

    nonisolated static func directory(for descriptor: SpeechModelDescriptor) -> URL {
        if descriptor.bundled, let resources = Bundle.main.resourceURL { return resources }
        return rootDirectory.appendingPathComponent(descriptor.id, isDirectory: true)
    }

    /// Size check only; the full SHA-256 is verified once, right after download.
    nonisolated static func isInstalled(_ descriptor: SpeechModelDescriptor) -> Bool {
        let directory = directory(for: descriptor)
        return descriptor.files.allSatisfy { file in
            let size = (try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(file.name).path)[.size] as? NSNumber)?.int64Value
            return size == file.bytes
        }
    }

    func state(_ descriptor: SpeechModelDescriptor) -> State { states[descriptor.id] ?? .notDownloaded }

    func installedBytes(_ descriptor: SpeechModelDescriptor) -> Int64 {
        Self.isInstalled(descriptor) ? descriptor.totalBytes : 0
    }

    func download(_ descriptor: SpeechModelDescriptor) {
        guard tasks[descriptor.id] == nil, !Self.isInstalled(descriptor) else { return }
        states[descriptor.id] = .downloading(fraction: 0)
        tasks[descriptor.id] = Task { [weak self] in
            let result = await Self.downloadFiles(descriptor) { fraction in
                Task { @MainActor in SpeechModelStore.shared.updateProgress(descriptor.id, fraction: fraction) }
            }
            guard let self else { return }
            self.tasks[descriptor.id] = nil
            switch result {
            case .success:
                self.states[descriptor.id] = .ready
                DiagnosticsLogger.shared.playback("PlaybackASRModel", "download ready id=\(descriptor.id) bytes=\(descriptor.totalBytes)")
            case .failure(let error):
                self.states[descriptor.id] = Task.isCancelled ? .notDownloaded : .failed(error.localizedDescription)
                DiagnosticsLogger.shared.playback("PlaybackASRModel", "download failed id=\(descriptor.id) error=\(error.localizedDescription)")
            }
        }
    }

    private func updateProgress(_ id: String, fraction: Double) {
        guard case .downloading = states[id] else { return }
        states[id] = .downloading(fraction: fraction)
    }

    func cancelDownload(_ descriptor: SpeechModelDescriptor) {
        tasks[descriptor.id]?.cancel()
    }

    func delete(_ descriptor: SpeechModelDescriptor) {
        guard !descriptor.bundled else { return }
        tasks[descriptor.id]?.cancel()
        try? FileManager.default.removeItem(at: Self.directory(for: descriptor))
        states[descriptor.id] = .notDownloaded
        DiagnosticsLogger.shared.playback("PlaybackASRModel", "deleted id=\(descriptor.id)")
    }

    private nonisolated static func downloadFiles(_ descriptor: SpeechModelDescriptor, progress: @escaping @Sendable (Double) -> Void) async -> Result<Void, Error> {
        let directory = directory(for: descriptor)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var completedBytes: Int64 = 0
            let total = Double(max(1, descriptor.totalBytes))
            for file in descriptor.files {
                let destination = directory.appendingPathComponent(file.name)
                let existing = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value
                if existing != file.bytes {
                    let before = completedBytes
                    try await downloadOne(file, to: destination) { written in progress(Double(before + written) / total) }
                }
                completedBytes += file.bytes
                progress(Double(completedBytes) / total)
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func downloadOne(_ file: SpeechModelFile, to destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        var lastError: Error = SpeechModelError.noSource(file.name)
        let urls = file.bytes >= rankingMinimumBytes ? await fastestFirst(file.urls, name: file.name) : file.urls
        for url in urls {
            try Task.checkCancellation()
            do {
                let temporary = try await SpeechModelDownloader.download(url, progress: progress)
                defer { try? FileManager.default.removeItem(at: temporary) }
                let size = (try FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber)?.int64Value ?? -1
                guard size == file.bytes else { throw SpeechModelError.sizeMismatch(file.name, expected: file.bytes, actual: size) }
                let digest = try sha256(of: temporary)
                guard digest == file.sha256 else { throw SpeechModelError.checksumMismatch(file.name) }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temporary, to: destination)
                DiagnosticsLogger.shared.playback("PlaybackASRModel", "file ready name=\(file.name) host=\(url.host ?? "?") bytes=\(size)")
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                DiagnosticsLogger.shared.playback("PlaybackASRModel", "file source failed name=\(file.name) host=\(url.host ?? "?") error=\(error.localizedDescription)")
            }
        }
        throw lastError
    }

    /// Large files only: a fixed order is slow wherever the first mirror is far away (hf-mirror.com is for mainland
    /// China; from abroad it crawled at Build410). Each source serves the same first 4 MB; the quickest goes first.
    private nonisolated static let rankingMinimumBytes: Int64 = 50 * 1_048_576
    private nonisolated static let probeBytes = 4 * 1_048_576

    private nonisolated static func fastestFirst(_ urls: [URL], name: String) async -> [URL] {
        guard urls.count > 1 else { return urls }
        let timings: [(URL, Double?)] = await withTaskGroup(of: (URL, Double?).self) { group in
            for url in urls {
                group.addTask {
                    var request = URLRequest(url: url, timeoutInterval: 10)
                    request.setValue("bytes=0-\(probeBytes - 1)", forHTTPHeaderField: "Range")
                    let started = Date()
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                          let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count >= probeBytes / 2 else { return (url, nil) }
                    return (url, Date().timeIntervalSince(started))
                }
            }
            var results: [(URL, Double?)] = []
            for await result in group { results.append(result) }
            return results
        }
        let ranked = timings.sorted { ($0.1 ?? .infinity) < ($1.1 ?? .infinity) }.map(\.0)
        DiagnosticsLogger.shared.playback("PlaybackASRModel", "source-rank name=\(name) \(timings.map { "\($0.0.host ?? "?")=\($0.1.map { String(format: "%.2fs", $0) } ?? "failed")" }.joined(separator: " ")) pick=\(ranked.first?.host ?? "?")")
        return ranked
    }

    private nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = autoreleasepool { handle.readData(ofLength: 4 * 1_048_576) }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum SpeechModelError: LocalizedError {
    case noSource(String)
    case sizeMismatch(String, expected: Int64, actual: Int64)
    case checksumMismatch(String)
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .noSource(let name): return "\(name) 没有可用的下载地址"
        case .sizeMismatch(let name, let expected, let actual): return "\(name) 大小不符（应为 \(expected)，实际 \(actual)）"
        case .checksumMismatch(let name): return "\(name) 校验失败"
        case .httpStatus(let code): return "下载失败（HTTP \(code)）"
        }
    }
}

/// One URLSessionDownloadTask with byte progress; the finished file is moved out of URLSession's temporary location.
private final class SpeechModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private let lock = NSLock()

    private init(progress: @escaping @Sendable (Int64) -> Void) {
        self.progress = progress
    }

    static func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = SpeechModelDownloader(progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.lock.lock(); delegate.continuation = continuation; delegate.lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(SpeechModelError.httpStatus(http.statusCode)))
            return
        }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("speech-model-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: kept)
            finish(.success(kept))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error)) }
    }
}
