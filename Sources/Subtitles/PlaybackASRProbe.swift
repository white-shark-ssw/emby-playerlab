import Foundation
import QuartzCore
import UIKit

enum AISubtitleSettings {
    static let validationEnabledKey = "OnePlayer.AISubtitles.ValidationEnabled"
    static var validationEnabled: Bool { UserDefaults.standard.bool(forKey: validationEnabledKey) }
}

/// Playback position as MPV reports it, written by the engine's time-pos observer and read by the ASR worker.
final class PlaybackASRClock: @unchecked Sendable {
    private let lock = NSLock()
    private var position: Double = 0
    private var jumps = 0

    func update(_ value: Double) {
        lock.lock()
        // time-pos ticks well under a second apart; a larger step is a seek or a chapter jump.
        if abs(value - position) > 5 { jumps += 1 }
        position = value
        lock.unlock()
    }

    var snapshot: (position: Double, jumps: Int) {
        lock.lock(); defer { lock.unlock() }
        return (position, jumps)
    }
}

/// Phase-1 validation: from the current playback position, recognise the next `windowSeconds` of the selected audio
/// track through the cache-only side reader and log real-time factor, memory peak and lead over playback.
/// Owned by MPVPlayerEngine (one per loaded file); never by a SwiftUI view.
final class PlaybackASRProbe: @unchecked Sendable {
    static let windowSeconds: Double = 300

    private let session: TransportDataSession
    private let contentLength: Int64
    private let audioStreamIndex: Int32?
    private let audioLanguage: String?
    private let clock: PlaybackASRClock
    private let lock = NSLock()
    private var cancelled = false
    private var memoryWarnings = 0
    private var memoryObserver: NSObjectProtocol?

    init(session: TransportDataSession, contentLength: Int64, audioStreamIndex: Int32?, audioLanguage: String?, clock: PlaybackASRClock) {
        self.session = session
        self.contentLength = contentLength
        self.audioStreamIndex = audioStreamIndex
        self.audioLanguage = audioLanguage
        self.clock = clock
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func start() {
        let observer = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self.memoryWarnings += 1
            self.cancelled = true
            self.lock.unlock()
            DiagnosticsLogger.shared.playback("PlaybackASR", "memory-warning footprintMB=\(Self.footprintMB()) action=stop-recognition")
        }
        lock.lock(); memoryObserver = observer; lock.unlock()
        let thread = Thread { [self] in run() }
        thread.name = "OnePlayer.PlaybackASR"
        thread.qualityOfService = .utility
        thread.start()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let observer = memoryObserver
        memoryObserver = nil
        lock.unlock()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    #if canImport(SherpaOnnxKit) && canImport(Libavformat) && canImport(Libswresample)
    private func run() {
        let recognizerModel = SpeechModelCatalog.recognizer(forAudioLanguage: audioLanguage)
        let vadModel = SpeechModelCatalog.sileroVAD
        guard SpeechModelStore.isInstalled(recognizerModel), SpeechModelStore.isInstalled(vadModel) else {
            DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=model-not-downloaded model=\(recognizerModel.id) vad=\(SpeechModelStore.isInstalled(vadModel))")
            return
        }
        let baselineMB = Self.footprintMB()
        let loadStarted = CACurrentMediaTime()
        let recognizer: SherpaOfflineSpeechRecognizer
        do {
            recognizer = try SherpaOfflineSpeechRecognizer(descriptor: recognizerModel, numThreads: 2)
        } catch {
            DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=recognizer-load-failed model=\(recognizerModel.id) error=\(error.localizedDescription)")
            return
        }
        DiagnosticsLogger.shared.playback("PlaybackASR", "model-loaded id=\(recognizerModel.id) loadMs=\(Int((CACurrentMediaTime() - loadStarted) * 1000)) footprintMB=\(baselineMB)->\(Self.footprintMB()) threads=2 qos=utility audioLang=\(audioLanguage ?? "nil")")

        var runNumber = 0
        while !isCancelled {
            runNumber += 1
            let outcome = runWindow(number: runNumber, recognizer: recognizer, vadModel: vadModel, baselineMB: baselineMB)
            // Only a seek restarts the window from the new position; every other ending is a result to report.
            guard outcome == "playback-jumped" else { break }
        }
        cancel()
    }

    private func runWindow(number: Int, recognizer: SherpaOfflineSpeechRecognizer, vadModel: SpeechModelDescriptor, baselineMB: Int) -> String {
        let initial = clock.snapshot
        let windowStart = initial.position
        let windowEnd = windowStart + Self.windowSeconds
        var decodedEnd = windowStart
        var decodingStarted = false

        let abandonCheck: () -> String? = { [self] in
            if isCancelled { return "cancelled" }
            let now = clock.snapshot
            if now.jumps != initial.jumps { return "playback-jumped" }
            // Playback overtook what the reader has decoded: the bytes it needs are behind the playhead and may be evicted.
            if decodingStarted, now.position > decodedEnd + 3 { return "behind-playback" }
            return nil
        }

        let wallStarted = CACurrentMediaTime()
        let reader: CachedAudioSideReader
        do {
            reader = try CachedAudioSideReader(session: session, contentLength: contentLength, preferredStreamIndex: audioStreamIndex, abandonCheck: abandonCheck)
        } catch {
            let reason = error.localizedDescription
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) open-failed reason=\(reason)")
            return reason.hasPrefix("abandoned:playback-jumped") ? "playback-jumped" : "open-failed"
        }
        let openSeconds = CACurrentMediaTime() - wallStarted
        let seekStatus = windowStart > 1 ? reader.seek(to: windowStart) : 0
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) start window=\(String(format: "%.1f", windowStart))-\(String(format: "%.1f", windowEnd)) stream=\(reader.streamIndex) codec=\(reader.codecName) channels=\(reader.channels) rate=\(reader.sourceSampleRate) openMs=\(Int(openSeconds * 1000)) seek=\(seekStatus) byte=\(reader.byteOffset) path=cache-only-passive")

        let vad: SherpaVoiceActivityDetector
        do {
            vad = try SherpaVoiceActivityDetector(descriptor: vadModel, maxSpeechSeconds: 8)
        } catch {
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) vad-load-failed error=\(error.localizedDescription)")
            return "vad-failed"
        }

        var timelineOrigin: Double?
        var pending: [Float] = []
        var audioSeconds = 0.0
        var decodeSeconds = 0.0
        var vadSeconds = 0.0
        var asrSeconds = 0.0
        var peakMB = Self.footprintMB()
        var segments = 0
        var leads: [Double] = []
        var nextProgressAt = 30.0
        var outcome = "window-complete"

        func recognize(_ list: [SpeechSegment]) {
            guard let origin = timelineOrigin else { return }
            for segment in list where !segment.samples.isEmpty {
                let start = origin + Double(segment.startSample) / 16_000
                let duration = Double(segment.samples.count) / 16_000
                let started = CACurrentMediaTime()
                let result = segment.samples.withUnsafeBufferPointer { recognizer.recognize($0) }
                let elapsed = CACurrentMediaTime() - started
                asrSeconds += elapsed
                segments += 1
                let lead = start + duration - clock.snapshot.position
                leads.append(lead)
                let memory = Self.footprintMB()
                peakMB = max(peakMB, memory)
                let text = result.text.replacingOccurrences(of: "\n", with: " ")
                DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) seg=\(segments) t=\(String(format: "%.2f", start))-\(String(format: "%.2f", start + duration)) asrMs=\(Int(elapsed * 1000)) segRTF=\(String(format: "%.3f", elapsed / max(0.001, duration))) lead=\(String(format: "%.1f", lead))s lang=\(result.language) footprintMB=\(memory) text=\"\(text)\"")
            }
        }

        readLoop: while true {
            let decodeStarted = CACurrentMediaTime()
            let waitBefore = reader.ioStats.waitSeconds
            let result = reader.next()
            decodeSeconds += max(0, CACurrentMediaTime() - decodeStarted - (reader.ioStats.waitSeconds - waitBefore))
            switch result {
            case .samples(let samples, let chunkStart):
                if timelineOrigin == nil { timelineOrigin = chunkStart }
                let chunkDuration = Double(samples.count) / 16_000
                decodedEnd = chunkStart + chunkDuration
                decodingStarted = true
                audioSeconds += chunkDuration
                pending.append(contentsOf: samples)
                let vadStarted = CACurrentMediaTime()
                let window = SherpaVoiceActivityDetector.windowSize
                var consumed = 0
                pending.withUnsafeBufferPointer { buffer in
                    while consumed + window <= buffer.count {
                        vad.accept(UnsafeBufferPointer(rebasing: buffer[consumed..<(consumed + window)]))
                        consumed += window
                    }
                }
                pending.removeFirst(consumed)
                let ready = vad.popSegments()
                vadSeconds += CACurrentMediaTime() - vadStarted
                recognize(ready)
                peakMB = max(peakMB, Self.footprintMB())
                if audioSeconds >= nextProgressAt {
                    nextProgressAt += 30
                    logSummary(number: number, phase: "progress", reader: reader, audioSeconds: audioSeconds, wallSeconds: CACurrentMediaTime() - wallStarted, decodeSeconds: decodeSeconds, vadSeconds: vadSeconds, asrSeconds: asrSeconds, segments: segments, leads: leads, decodedEnd: decodedEnd, peakMB: peakMB, baselineMB: baselineMB)
                }
                if decodedEnd >= windowEnd { break readLoop }
                if let reason = abandonCheck() { outcome = reason; break readLoop }
            case .endOfStream:
                outcome = "end-of-stream"
                break readLoop
            case .abandoned(let reason):
                outcome = reason
                break readLoop
            case .failed(let reason):
                outcome = "failed:\(reason)"
                break readLoop
            }
        }
        if outcome == "window-complete" || outcome == "end-of-stream" {
            vad.flush()
            recognize(vad.popSegments())
        }
        logSummary(number: number, phase: "end outcome=\(outcome)", reader: reader, audioSeconds: audioSeconds, wallSeconds: CACurrentMediaTime() - wallStarted, decodeSeconds: decodeSeconds, vadSeconds: vadSeconds, asrSeconds: asrSeconds, segments: segments, leads: leads, decodedEnd: decodedEnd, peakMB: peakMB, baselineMB: baselineMB)
        return outcome
    }

    private func logSummary(number: Int, phase: String, reader: CachedAudioSideReader, audioSeconds: Double, wallSeconds: Double, decodeSeconds: Double, vadSeconds: Double, asrSeconds: Double, segments: Int, leads: [Double], decodedEnd: Double, peakMB: Int, baselineMB: Int) {
        let io = reader.ioStats
        let audio = max(0.001, audioSeconds)
        let compute = decodeSeconds + vadSeconds + asrSeconds
        let readerLead = decodedEnd - clock.snapshot.position
        let leadText = leads.isEmpty ? "none" : String(format: "min=%.1f avg=%.1f last=%.1f", leads.min()!, leads.reduce(0, +) / Double(leads.count), leads.last!)
        lock.lock(); let warnings = memoryWarnings; lock.unlock()
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) \(phase) audio=\(String(format: "%.1f", audioSeconds))s wall=\(String(format: "%.1f", wallSeconds))s RTF=\(String(format: "%.3f", compute / audio)) asrRTF=\(String(format: "%.3f", asrSeconds / audio)) decodeRTF=\(String(format: "%.3f", decodeSeconds / audio)) vadRTF=\(String(format: "%.3f", vadSeconds / audio)) segments=\(segments) lead[\(leadText)] readerLead=\(String(format: "%.1f", readerLead))s cacheWaits=\(io.waits) cacheWaitS=\(String(format: "%.1f", io.waitSeconds)) reads=\(io.reads) readMB=\(io.bytes / 1_048_576) byte=\(reader.byteOffset) footprintMB=\(baselineMB)->peak \(peakMB) memoryWarnings=\(warnings)")
    }
    #else
    private func run() {
        DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=sherpa-onnx-or-ffmpeg-not-linked")
    }
    #endif
}
