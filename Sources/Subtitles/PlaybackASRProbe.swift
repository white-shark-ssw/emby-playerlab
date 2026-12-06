import Foundation
import os
import QuartzCore
import UIKit

enum AISubtitleSettings {
    static let validationEnabledKey = "OnePlayer.AISubtitles.ValidationEnabled"
    static let validationStartSecondsKey = "OnePlayer.AISubtitles.ValidationStartSeconds"
    static var validationEnabled: Bool { UserDefaults.standard.bool(forKey: validationEnabledKey) }
    /// 0 = start at the current playback position.
    static var validationStartSeconds: Double { Double(max(0, UserDefaults.standard.integer(forKey: validationStartSecondsKey))) }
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
    /// Recognition stops when the app's own headroom (os_proc_available_memory) drops below this.
    static let lowMemoryThresholdMB = 600
    /// The reader keeps about this far ahead of playback and reads on demand instead of draining the whole cache.
    static let maximumLeadSeconds: Double = 60
    /// While building up the lead, decode at most this many media seconds per wall second.
    static let catchUpSpeed: Double = 3

    private let session: TransportDataSession
    private let contentLength: Int64
    private let clock: PlaybackASRClock
    private let startAt: Double
    private let lock = NSLock()
    private var audioStreamIndex: Int32?
    private var audioLanguage: String?
    private var trackGeneration = 0
    private var cancelled = false
    private var memoryWarnings = 0
    private var modelLoaded = false
    private var memoryObserver: NSObjectProtocol?

    init(session: TransportDataSession, contentLength: Int64, audioStreamIndex: Int32?, audioLanguage: String?, clock: PlaybackASRClock, startAt: Double) {
        self.session = session
        self.contentLength = contentLength
        self.audioStreamIndex = audioStreamIndex
        self.audioLanguage = audioLanguage
        self.clock = clock
        self.startAt = startAt
    }

    /// Called on every `aid` change. A different stream ends the current window; the next one starts on the new track.
    func updateAudioTrack(streamIndex: Int32?, language: String?) {
        lock.lock()
        let changed = streamIndex != audioStreamIndex
        if changed {
            audioStreamIndex = streamIndex
            audioLanguage = language
            trackGeneration += 1
        }
        lock.unlock()
        if changed { DiagnosticsLogger.shared.playback("PlaybackASR", "audio-track-changed ffIndex=\(streamIndex.map(String.init) ?? "nil") lang=\(language ?? "nil") action=restart-window \(memoryState())") }
    }

    private var currentTrack: (index: Int32?, language: String?, generation: Int) {
        lock.lock(); defer { lock.unlock() }
        return (audioStreamIndex, audioLanguage, trackGeneration)
    }

    private func setModelLoaded(_ loaded: Bool) {
        lock.lock(); modelLoaded = loaded; lock.unlock()
    }

    /// footprint = what jetsam charges to the app; available = os_proc_available_memory(), headroom before the app is killed.
    func memoryState() -> String {
        lock.lock(); let loaded = modelLoaded; lock.unlock()
        return "footprintMB=\(Self.footprintMB()) availableMB=\(Self.availableMB()) modelLoaded=\(loaded)"
    }

    static func availableMB() -> Int {
        Int(os_proc_available_memory() / 1_048_576)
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
            self.lock.unlock()
            // Build385: the warning arrived with 2 GB of headroom left, so it is logged only; the stop condition is availableMB.
            DiagnosticsLogger.shared.playback("PlaybackASR", "memory-warning \(self.memoryState()) action=log-only stopBelowAvailableMB=\(Self.lowMemoryThresholdMB)")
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
        let vadModel = SpeechModelCatalog.sileroVAD
        var recognizer: SherpaOfflineSpeechRecognizer?
        var recognizerModelID: String?
        var memoryBeforeLoad = Self.footprintMB()
        var memoryAfterLoad = memoryBeforeLoad
        var runNumber = 0
        defer {
            recognizer = nil
            setModelLoaded(false)
            DiagnosticsLogger.shared.playback("PlaybackASR", "finished model-released \(memoryState())")
            cancel()
        }

        // Load the model only once playback has settled, so before/after footprint is not mixed with MPV's start-up growth.
        let settleStarted = CACurrentMediaTime()
        let footprintAtStart = Self.footprintMB()
        while !isCancelled, CACurrentMediaTime() - settleStarted < 10 { Thread.sleep(forTimeInterval: 0.5) }
        DiagnosticsLogger.shared.playback("PlaybackASR", "settled waitS=10 footprintMB=\(footprintAtStart)->\(Self.footprintMB()) availableMB=\(Self.availableMB()) position=\(String(format: "%.1f", clock.snapshot.position))")

        if startAt > 0 {
            DiagnosticsLogger.shared.playback("PlaybackASR", "waiting-for-start startAt=\(String(format: "%.0f", startAt)) position=\(String(format: "%.1f", clock.snapshot.position))")
            // Purely passive: nothing is read until playback itself reaches the chosen point.
            while !isCancelled, clock.snapshot.position < startAt { Thread.sleep(forTimeInterval: 0.5) }
        }

        while !isCancelled {
            let track = currentTrack
            let model = SpeechModelCatalog.recognizer(forAudioLanguage: track.language)
            guard SpeechModelStore.isInstalled(model), SpeechModelStore.isInstalled(vadModel) else {
                DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=model-not-downloaded model=\(model.id) vad=\(SpeechModelStore.isInstalled(vadModel))")
                return
            }
            if recognizerModelID != model.id {
                recognizer = nil
                setModelLoaded(false)
                memoryBeforeLoad = Self.footprintMB()
                let availableBefore = Self.availableMB()
                let loadStarted = CACurrentMediaTime()
                do {
                    recognizer = try SherpaOfflineSpeechRecognizer(descriptor: model, numThreads: 2)
                } catch {
                    DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=recognizer-load-failed model=\(model.id) error=\(error.localizedDescription)")
                    return
                }
                recognizerModelID = model.id
                setModelLoaded(true)
                memoryAfterLoad = Self.footprintMB()
                DiagnosticsLogger.shared.playback("PlaybackASR", "model-loaded id=\(model.id) loadMs=\(Int((CACurrentMediaTime() - loadStarted) * 1000)) memoryBeforeLoadMB=\(memoryBeforeLoad) memoryAfterLoadMB=\(memoryAfterLoad) modelCostMB=\(memoryAfterLoad - memoryBeforeLoad) availableMB=\(availableBefore)->\(Self.availableMB()) ort=\(SherpaOfflineSpeechRecognizer.sessionConfigSummary) threads=2 qos=utility audioLang=\(track.language ?? "nil")")
            }
            guard let recognizer else { return }
            runNumber += 1
            let outcome = runWindow(number: runNumber, track: track, recognizer: recognizer, vadModel: vadModel, memoryBeforeLoad: memoryBeforeLoad, memoryAfterLoad: memoryAfterLoad)
            if outcome == "cancelled" || outcome == "low-memory" || outcome == "vad-failed" { break }
            // A seek or an audio-track switch starts a new window right away.
            if outcome == "playback-jumped" || outcome == "audio-track-changed" { continue }
            // Any other ending (window done, fell behind, open failed) waits for the next seek or track switch.
            let parked = (clock.snapshot.jumps, currentTrack.generation)
            DiagnosticsLogger.shared.playback("PlaybackASR", "idle after=\(outcome) waiting-for=seek-or-audio-track \(memoryState())")
            while !isCancelled, clock.snapshot.jumps == parked.0, currentTrack.generation == parked.1 { Thread.sleep(forTimeInterval: 0.5) }
        }
    }

    private func runWindow(number: Int, track: (index: Int32?, language: String?, generation: Int), recognizer: SherpaOfflineSpeechRecognizer, vadModel: SpeechModelDescriptor, memoryBeforeLoad: Int, memoryAfterLoad: Int) -> String {
        let initial = clock.snapshot
        let windowStart = initial.position
        let windowEnd = windowStart + Self.windowSeconds
        var decodedEnd = windowStart
        var decodingStarted = false

        let abandonCheck: () -> String? = { [self] in
            if isCancelled { return "cancelled" }
            if Self.availableMB() < Self.lowMemoryThresholdMB { return "low-memory" }
            if currentTrack.generation != track.generation { return "audio-track-changed" }
            let now = clock.snapshot
            if now.jumps != initial.jumps { return "playback-jumped" }
            // Playback overtook what the reader has decoded: the bytes it needs are behind the playhead and may be evicted.
            if decodingStarted, now.position > decodedEnd + 3 { return "behind-playback" }
            return nil
        }

        let wallStarted = CACurrentMediaTime()
        let reader: CachedAudioSideReader
        do {
            reader = try CachedAudioSideReader(session: session, contentLength: contentLength, preferredStreamIndex: track.index, abandonCheck: abandonCheck)
        } catch {
            let reason = error.localizedDescription
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) open-failed reason=\(reason)")
            for passthrough in ["playback-jumped", "audio-track-changed", "low-memory", "cancelled"] where reason == "abandoned:\(passthrough)" { return passthrough }
            return "open-failed"
        }
        let openSeconds = CACurrentMediaTime() - wallStarted
        let headerByte = reader.byteOffset
        let seek = windowStart > 1 ? reader.seek(to: windowStart) : (status: 0, indexEntries: 0)
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) start window=\(String(format: "%.1f", windowStart))-\(String(format: "%.1f", windowEnd)) stream=\(reader.streamIndex) codec=\(reader.codecName) channels=\(reader.channels) rate=\(reader.sourceSampleRate) openMs=\(Int(openSeconds * 1000)) seekTarget=\(String(format: "%.1f", windowStart)) seekStream=\(reader.seekStreamIndex) indexEntries=\(seek.indexEntries) seekStatus=\(seek.status) headerByte=\(headerByte) landedByte=\(reader.byteOffset) path=cache-only-passive lang=\(track.language ?? "nil") \(memoryState())")
        // A failed index seek would leave the reader at the first cluster, waiting forever for bytes nobody will cache.
        guard seek.status >= 0 else { return "seek-failed" }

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
        var peakMB = max(memoryAfterLoad, Self.footprintMB())
        var segments = 0
        var leads: [Double] = []
        var nextProgressAt = 30.0
        var outcome = "window-complete"
        var pacedSeconds = 0.0
        var paceStarted: Double?
        var nextMemorySampleAt = CACurrentMediaTime()

        func sampleMemoryIfDue() {
            let now = CACurrentMediaTime()
            guard now >= nextMemorySampleAt else { return }
            nextMemorySampleAt = now + 10
            let footprint = Self.footprintMB()
            peakMB = max(peakMB, footprint)
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) mem t=\(String(format: "%.0f", now - wallStarted))s availableMB=\(Self.availableMB()) footprintMB=\(footprint) readerLead=\(String(format: "%.1f", decodedEnd - clock.snapshot.position))s readMB=\(reader.ioStats.bytes / 1_048_576)")
        }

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
                DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) seg=\(segments) t=\(String(format: "%.2f", start))-\(String(format: "%.2f", start + duration)) asrMs=\(Int(elapsed * 1000)) segRTF=\(String(format: "%.3f", elapsed / max(0.001, duration))) lead=\(String(format: "%.1f", lead))s lang=\(result.language) footprintMB=\(memory) availableMB=\(Self.availableMB()) text=\"\(text)\"")
            }
        }

        readLoop: while true {
            let decodeStarted = CACurrentMediaTime()
            let waitBefore = reader.ioStats.waitSeconds
            let result = reader.next()
            decodeSeconds += max(0, CACurrentMediaTime() - decodeStarted - (reader.ioStats.waitSeconds - waitBefore))
            switch result {
            case .samples(let samples, let chunkStart):
                if timelineOrigin == nil {
                    timelineOrigin = chunkStart
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) first-audio t=\(String(format: "%.2f", chunkStart)) byte=\(reader.byteOffset) downmix=\(reader.downmix) cacheWaitS=\(String(format: "%.1f", reader.ioStats.waitSeconds))")
                }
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
                    logSummary(number: number, phase: "progress", reader: reader, audioSeconds: audioSeconds, wallSeconds: CACurrentMediaTime() - wallStarted, decodeSeconds: decodeSeconds, vadSeconds: vadSeconds, asrSeconds: asrSeconds, segments: segments, leads: leads, decodedEnd: decodedEnd, peakMB: peakMB, memoryBeforeLoad: memoryBeforeLoad, memoryAfterLoad: memoryAfterLoad)
                }
                if decodedEnd >= windowEnd { break readLoop }
                if let reason = abandonCheck() { outcome = reason; break readLoop }
                // Pace: stay ~60 s ahead of playback and ramp up at 3x, so the reader follows the cache instead of
                // draining 100+ MB in its first second (Build384/385 warnings came right after such a burst).
                let paceOrigin = paceStarted ?? CACurrentMediaTime()
                paceStarted = paceOrigin
                while true {
                    sampleMemoryIfDue()
                    let lead = decodedEnd - clock.snapshot.position
                    let rampLimit = windowStart + 5 + (CACurrentMediaTime() - paceOrigin) * Self.catchUpSpeed
                    if lead <= Self.maximumLeadSeconds, decodedEnd <= rampLimit { break }
                    if let reason = abandonCheck() { outcome = reason; break readLoop }
                    let pauseStarted = CACurrentMediaTime()
                    Thread.sleep(forTimeInterval: 0.2)
                    pacedSeconds += CACurrentMediaTime() - pauseStarted
                }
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
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) pacing maxLead=\(Int(Self.maximumLeadSeconds))s catchUp=\(Int(Self.catchUpSpeed))x pacedS=\(String(format: "%.1f", pacedSeconds))")
        logSummary(number: number, phase: "end outcome=\(outcome)", reader: reader, audioSeconds: audioSeconds, wallSeconds: CACurrentMediaTime() - wallStarted, decodeSeconds: decodeSeconds, vadSeconds: vadSeconds, asrSeconds: asrSeconds, segments: segments, leads: leads, decodedEnd: decodedEnd, peakMB: peakMB, memoryBeforeLoad: memoryBeforeLoad, memoryAfterLoad: memoryAfterLoad)
        return outcome
    }

    private func logSummary(number: Int, phase: String, reader: CachedAudioSideReader, audioSeconds: Double, wallSeconds: Double, decodeSeconds: Double, vadSeconds: Double, asrSeconds: Double, segments: Int, leads: [Double], decodedEnd: Double, peakMB: Int, memoryBeforeLoad: Int, memoryAfterLoad: Int) {
        let io = reader.ioStats
        let audio = max(0.001, audioSeconds)
        let compute = decodeSeconds + vadSeconds + asrSeconds
        let readerLead = decodedEnd - clock.snapshot.position
        let leadText = leads.isEmpty ? "none" : String(format: "min=%.1f avg=%.1f last=%.1f", leads.min()!, leads.reduce(0, +) / Double(leads.count), leads.last!)
        lock.lock(); let warnings = memoryWarnings; lock.unlock()
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) \(phase) audio=\(String(format: "%.1f", audioSeconds))s wall=\(String(format: "%.1f", wallSeconds))s RTF=\(String(format: "%.3f", compute / audio)) asrRTF=\(String(format: "%.3f", asrSeconds / audio)) decodeRTF=\(String(format: "%.3f", decodeSeconds / audio)) vadRTF=\(String(format: "%.3f", vadSeconds / audio)) segments=\(segments) lead[\(leadText)] readerLead=\(String(format: "%.1f", readerLead))s cacheWaits=\(io.waits) cacheWaitS=\(String(format: "%.1f", io.waitSeconds)) reads=\(io.reads) readMB=\(io.bytes / 1_048_576) byte=\(reader.byteOffset) memoryBeforeLoadMB=\(memoryBeforeLoad) memoryAfterLoadMB=\(memoryAfterLoad) recognitionPeakMB=\(peakMB) \(memoryState()) memoryWarnings=\(warnings)")
    }
    #else
    private func run() {
        DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=sherpa-onnx-or-ffmpeg-not-linked")
    }
    #endif
}
