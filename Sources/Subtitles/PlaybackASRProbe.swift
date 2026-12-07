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
    /// On-screen debug overlay (phase, failure reason, recognised text); default on.
    static let overlayEnabledKey = "OnePlayer.AISubtitles.OverlayEnabled"
    static let maxCacheWaitSecondsKey = "OnePlayer.AISubtitles.MaxCacheWaitSeconds"
    /// A side-reader wait on the Session Cache longer than this ends the run (default 5 s).
    static var maxCacheWaitSeconds: Double {
        let value = UserDefaults.standard.double(forKey: maxCacheWaitSecondsKey)
        return value > 0 ? value : 5
    }

    /// Start recognition + translation automatically on titles without a Chinese subtitle track.
    static let autoGenerateKey = "OnePlayer.AISubtitles.AutoGenerate"
    static var autoGenerate: Bool { UserDefaults.standard.bool(forKey: autoGenerateKey) }

    enum DisplayMode: String, CaseIterable {
        case chinese, original, bilingual
        var title: String {
            switch self {
            case .chinese: return "中文"
            case .original: return "原文"
            case .bilingual: return "双语"
            }
        }
        var needsTranslation: Bool { self != .original }
    }
    /// 字幕菜单选了「关闭」：记住，之后的片子都不自动识别 / 翻译（含“每次播放都识别”），直到再选一种显示方式。
    static let turnedOffKey = "OnePlayer.AISubtitles.TurnedOff"
    static var turnedOff: Bool {
        get { UserDefaults.standard.bool(forKey: turnedOffKey) }
        set { UserDefaults.standard.set(newValue, forKey: turnedOffKey) }
    }

    static let displayModeKey = "OnePlayer.AISubtitles.DisplayMode"
    static var displayMode: DisplayMode {
        get { DisplayMode(rawValue: UserDefaults.standard.string(forKey: displayModeKey) ?? "") ?? .bilingual }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: displayModeKey) }
    }

    /// AI caption style (independent of MPV's own subtitle style).
    static let captionScaleKey = "OnePlayer.AISubtitles.CaptionScale"
    static let originalScaleKey = "OnePlayer.AISubtitles.OriginalScale"
    /// 0 = caption touches the bottom edge, 100 = the top edge.
    static let captionPositionKey = "OnePlayer.AISubtitles.CaptionPosition"
    static let defaultCaptionPosition = 4.0
    static let backgroundOpacityKey = "OnePlayer.AISubtitles.CaptionBackground"
    static let defaultOriginalScale = 0.8
    static let defaultBackgroundOpacity = 0.0
    /// Black outline width in points (0 = only the soft shadow); helps on bright scenes.
    static let outlineWidthKey = "OnePlayer.AISubtitles.OutlineWidth"
    static let defaultOutlineWidth = 0.0

    static let translationBaseURLKey = "OnePlayer.AISubtitles.TranslationBaseURL"
    static let translationModelKey = "OnePlayer.AISubtitles.TranslationModel"
    /// The custom provider's URL lives under `translationBaseURLKey`; presets carry their own.
    static var translationEndpoint: AISubtitleTranslationEndpoint {
        let defaults = UserDefaults.standard
        let provider = provider
        let base = provider.baseURL ?? defaults.string(forKey: translationBaseURLKey) ?? ""
        let model = defaults.string(forKey: translationModelKey).flatMap { $0.isEmpty ? nil : $0 } ?? provider.defaultModel
        let rules = promptRules
        return AISubtitleTranslationEndpoint(baseURL: base, model: model, apiKey: KeychainStore.get(account: provider.keychainAccount) ?? "", promptRules: rules.text, promptID: rules.id, thinking: thinking(for: provider))
    }

    /// Thinking level per provider (each service offers its own levels).
    static func thinkingKey(_ provider: AISubtitleTranslationProvider) -> String { "OnePlayer.AISubtitles.Thinking.\(provider.rawValue)" }
    static func thinking(for provider: AISubtitleTranslationProvider) -> AISubtitleThinkingLevel {
        let level = UserDefaults.standard.string(forKey: thinkingKey(provider)).flatMap(AISubtitleThinkingLevel.init(rawValue:)) ?? .off
        return provider.thinkingLevels.contains(level) ? level : .off
    }
    static func setThinking(_ level: AISubtitleThinkingLevel, for provider: AISubtitleTranslationProvider) {
        UserDefaults.standard.set(level.rawValue, forKey: thinkingKey(provider))
    }

    /// Recognition language the user picked for one item (nil = detect from the speech).
    static let recognitionLanguages: [(code: String, title: String)] = [("ja", "日语"), ("en", "英语"), ("ko", "韩语"), ("zh", "中文"), ("yue", "粤语")]
    private static let recognitionLanguageKey = "OnePlayer.AISubtitles.RecognitionLanguageByItem"
    static func recognitionLanguage(itemId: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: recognitionLanguageKey) as? [String: String])?[itemId]
    }
    static func setRecognitionLanguage(_ code: String?, itemId: String) {
        var map = (UserDefaults.standard.dictionary(forKey: recognitionLanguageKey) as? [String: String]) ?? [:]
        map[itemId] = code
        UserDefaults.standard.set(map, forKey: recognitionLanguageKey)
    }

    /// Recognition model forced from the player menu for every playback (nil = pick by language and memory); kept
    /// until changed so models can be compared on the same scene without deleting downloads.
    static let recognizerOverrideKey = "OnePlayer.AISubtitles.RecognizerOverride"
    static var recognizerOverride: SpeechModelDescriptor? {
        get {
            guard let id = UserDefaults.standard.string(forKey: recognizerOverrideKey) else { return nil }
            return SpeechModelCatalog.selectable.first { $0.id == id && SpeechModelStore.isInstalled($0) }
        }
        set { UserDefaults.standard.set(newValue?.id, forKey: recognizerOverrideKey) }
    }

    /// Cross-check models picked in the player menu: they hear every sentence too, only for the translator.
    /// Player menu 语音模型 → 去除背景声: GTCRN cleans each sentence before recognition (comparison switch, default off).
    static let denoiseKey = "OnePlayer.AISubtitles.Denoise"
    static var denoise: Bool {
        get { UserDefaults.standard.bool(forKey: denoiseKey) }
        set { UserDefaults.standard.set(newValue, forKey: denoiseKey) }
    }

    static let crossCheckModelsKey = "OnePlayer.AISubtitles.CrossCheckModels"
    static var crossCheckModels: [SpeechModelDescriptor] {
        get {
            let ids = UserDefaults.standard.stringArray(forKey: crossCheckModelsKey) ?? []
            return SpeechModelCatalog.selectable.filter { ids.contains($0.id) && SpeechModelStore.isInstalled($0) }
        }
        set { UserDefaults.standard.set(newValue.map(\.id), forKey: crossCheckModelsKey) }
    }

    /// Off: transcripts and translations are neither read from nor written to disk, every playback recognises afresh.
    static let cacheEnabledKey = "OnePlayer.AISubtitles.CacheEnabled"
    static var cacheEnabled: Bool {
        get { UserDefaults.standard.object(forKey: cacheEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: cacheEnabledKey) }
    }

    /// Totals from before per-model counting (read-only now, see `usageByModel`).
    static let promptTokensKey = "OnePlayer.AISubtitles.PromptTokens"
    static let completionTokensKey = "OnePlayer.AISubtitles.CompletionTokens"
}

struct PlaybackASRConfiguration {
    var windowSeconds: Double = 300
    /// Model load waits this long after the file loads (MPV start-up reads first); short, so the on-screen status
    /// tells within about 15 s whether a run works.
    var settleSeconds: Double = 3
    /// After a failed run (no usable MPV read near the window yet, cache wait timeout, …) try again this much later.
    var retrySeconds: Double = 3
    var maxCacheWaitSeconds: Double = 5
    /// The reader keeps about this far ahead of playback and reads on demand instead of draining the whole cache.
    /// 80 s (user, 12-07) gives slow thinking translators time; MPV's own read-ahead (~90 s) is the ceiling.
    var maximumLeadSeconds: Double = 80
    /// While building up the lead, decode at most this many media seconds per wall second.
    var catchUpSpeed: Double = 3
    /// Recognition stops when the app's own headroom (os_proc_available_memory) drops below this.
    var lowMemoryThresholdMB = 600
    var maximumRTF: Double = 0.3
    var numThreads: Int32 = 2
    /// Also run these on every sentence and hand their readings to the translator: models mishear different words
    /// (Build398/402: Parakeet 靴 / 今シーズン, SenseVoice 口 / 沈).
    var crossCheckModels: [SpeechModelDescriptor] = []
    var denoise = false
}

/// What the on-screen debug overlay shows; sent from the worker thread.
enum PlaybackASRStatusEvent {
    case settling
    case loadingModel
    case locating(target: Double)
    case recognizing(segments: Int, lead: Double?)
    case segment(PlaybackASRSegment)
    case failed(reason: String, retryInSeconds: Double?)
    case stopped(reason: String)
    /// The sentence store for the current audio track (from the local cache when it exists).
    case transcript(PlaybackASRTranscript, model: SpeechModelDescriptor)
    /// Cross-check models in use after a model load; skipped = picked but not enough memory.
    case crossCheck(loaded: [SpeechModelDescriptor], skipped: [SpeechModelDescriptor])
    /// Playback is inside already-recognised time; nothing is decoded until it gets within the lead limit of the frontier.
    case covered(lead: Double)
}

/// Which media this probe recognises; keys the on-disk transcript cache.
struct PlaybackASRMediaKey {
    let itemId: String
    let mediaSourceId: String
}

struct PlaybackASRSegment {
    let start: Double
    let end: Double
    let text: String
    let language: String
}

/// One run = one window on one audio track from one start position.
struct PlaybackASRRunReport {
    var number = 0
    var windowStart: Double = 0
    var windowEnd: Double = 0
    var streamIndex: Int32?
    var outcome = "none"
    var outcomeDetail: String?
    var start: SideReaderStartReport?
    var segments: [PlaybackASRSegment] = []
    var firstAudioSeconds: Double?
    var decodedEnd: Double = 0
    var audioSeconds: Double = 0
    var rtf: Double = 0
    var asrRTF: Double = 0
    var averageLead: Double?
    var minimumLead: Double?
    var minimumAvailableMB = Int.max
    var memoryWarnings = 0
    var longestCacheWaitSeconds: Double = 0
    var wallSeconds: Double = 0
    var verdict = "FAIL"
    var reasons: [String] = []

    static let interruptions: Set<String> = ["playback-jumped", "audio-track-changed", "cancelled"]
    static let completions: Set<String> = ["window-complete", "end-of-stream", "joined-covered", "language-detected"]

    mutating func judge(configuration: PlaybackASRConfiguration) {
        reasons = []
        let interrupted = Self.interruptions.contains(outcome)
        if !interrupted, !Self.completions.contains(outcome) { reasons.append("outcome=\(outcome)") }
        if !interrupted, audioSeconds >= 30, segments.isEmpty { reasons.append("no-speech-recognized") }
        if audioSeconds > 0, rtf > configuration.maximumRTF { reasons.append("rtf>\(configuration.maximumRTF)") }
        if memoryWarnings > 0 { reasons.append("memory-warning") }
        if minimumAvailableMB < configuration.lowMemoryThresholdMB { reasons.append("available<\(configuration.lowMemoryThresholdMB)MB") }
        verdict = reasons.isEmpty ? (interrupted ? "INTERRUPTED" : "PASS") : "FAIL"
    }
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
/// track through the cache-only side reader and log real-time factor, memory, lead over playback and a PASS/FAIL line.
/// Owned by MPVPlayerEngine (one per loaded file); never by a SwiftUI view.
final class PlaybackASRProbe: @unchecked Sendable {
    let configuration: PlaybackASRConfiguration
    /// Called on the worker thread after every run (CI self-test).
    var onRunFinished: ((PlaybackASRRunReport) -> Void)?
    /// Called on the worker thread when the worker exits.
    var onFinished: (() -> Void)?
    /// Live status for the on-screen overlay (worker thread).
    var onStatus: ((PlaybackASRStatusEvent) -> Void)?

    private let reader: PassiveCacheBytes.Reader
    private let contentLength: Int64
    private let clock: PlaybackASRClock
    private let readTrace: PlaybackReadTrace?
    private let startAt: Double
    private let mediaKey: PlaybackASRMediaKey?
    /// Recognition language picked by the user for this item; nil = detect from the speech.
    private let languageOverride: String?
    /// Recognition model the user forced from the player menu; nil = pick by language and memory.
    private let modelOverride: SpeechModelDescriptor?
    private var transcripts: [String: PlaybackASRTranscript] = [:]
    private var active: PlaybackASRTranscript?

    /// The transcript of the audio track being recognised now (display and translation read it).
    var activeTranscript: PlaybackASRTranscript? {
        lock.lock(); defer { lock.unlock() }
        return active
    }
    private let lock = NSLock()
    private var audioStreamIndex: Int32?
    private var audioLanguage: String?
    private var trackGeneration = 0
    private var cancelled = false
    private var memoryWarnings = 0
    private var modelLoaded = false
    private var memoryObserver: NSObjectProtocol?

    init(reader: @escaping PassiveCacheBytes.Reader, contentLength: Int64, audioStreamIndex: Int32?, audioLanguage: String?, clock: PlaybackASRClock, readTrace: PlaybackReadTrace?, startAt: Double, mediaKey: PlaybackASRMediaKey? = nil, languageOverride: String? = nil, modelOverride: SpeechModelDescriptor? = nil, configuration: PlaybackASRConfiguration = PlaybackASRConfiguration()) {
        self.mediaKey = mediaKey
        self.languageOverride = languageOverride
        self.modelOverride = modelOverride
        self.reader = reader
        self.contentLength = contentLength
        self.audioStreamIndex = audioStreamIndex
        self.audioLanguage = audioLanguage
        self.clock = clock
        self.readTrace = readTrace
        self.startAt = startAt
        self.configuration = configuration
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

    private var memoryWarningCount: Int {
        lock.lock(); defer { lock.unlock() }
        return memoryWarnings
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
            DiagnosticsLogger.shared.playback("PlaybackASR", "memory-warning \(self.memoryState()) action=log-only stopBelowAvailableMB=\(self.configuration.lowMemoryThresholdMB)")
        }
        lock.lock(); memoryObserver = observer; lock.unlock()
        let thread = Thread { [self] in
            run()
            onFinished?()
        }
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

    /// One transcript per (audio track, model, language), loaded from the local cache when it exists.
    private func transcript(for track: (index: Int32?, language: String?, generation: Int), modelID recognizerID: String, language: String) -> PlaybackASRTranscript {
        // Denoised recognition is cached apart, so switching the comparison does not show the other variant's lines.
        let modelID = configuration.denoise ? "\(recognizerID)+gtcrn" : recognizerID
        let key = "\(track.index ?? -1)|\(modelID)|\(language)"
        if let existing = transcripts[key] { return existing }
        let url = mediaKey.map { PlaybackASRTranscript.cacheURL(itemId: $0.itemId, mediaSourceId: $0.mediaSourceId, audioStreamIndex: track.index ?? -1, modelId: modelID, language: language) }
        let created = PlaybackASRTranscript(cacheURL: url)
        transcripts[key] = created
        let ranges = created.coveredRanges.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) }.joined(separator: ",")
        DiagnosticsLogger.shared.playback("PlaybackASR", "transcript track=\(track.index.map(String.init) ?? "nil") model=\(modelID) lang=\(language) detected=\(created.detectedLanguage ?? "nil") cache=\(url == nil ? "none" : "file") loaded \(created.sizeSummary) covered=[\(ranges)] end=\(created.mediaEnd.map { String(format: "%.1f", $0) } ?? "nil")")
        return created
    }

    private func saveTranscripts() {
        for transcript in transcripts.values { transcript.saveIfDirty() }
    }

    #if canImport(SherpaOnnxKit) && canImport(Libavformat) && canImport(Libswresample)
    private func run() {
        let vadModel = SpeechModelCatalog.sileroVAD
        var recognizer: SpeechRecognizing?
        var recognizerKey: String?
        var crossCheckers: [SpeechRecognizing] = []
        var denoiser: SherpaSpeechDenoiser?
        if configuration.denoise {
            do { denoiser = try SherpaSpeechDenoiser(descriptor: SpeechModelCatalog.gtcrnDenoiser) } catch {
                DiagnosticsLogger.shared.playback("PlaybackASR", "denoiser-load-failed error=\(error.localizedDescription) action=recognize-without")
            }
        }
        var memoryBeforeLoad = Self.footprintMB()
        var memoryAfterLoad = memoryBeforeLoad
        var runNumber = 0
        var continueFrom: Double?
        var shownTranscript: PlaybackASRTranscript?
        var pickedDedicated: [String: SpeechModelDescriptor?] = [:]
        defer {
            recognizer = nil
            crossCheckers = []
            setModelLoaded(false)
            saveTranscripts()
            DiagnosticsLogger.shared.playback("PlaybackASR", "finished model-released \(memoryState())")
            cancel()
        }

        func currentTranscript() -> (PlaybackASRTranscript, SpeechModelDescriptor, String) {
            let track = currentTrack
            // A forced single-language model (Parakeet / ReazonSpeech) runs in its own language from the start.
            if let forced = modelOverride, forced.languages.count == 1, let forcedLanguage = forced.languages.first {
                let transcript = self.transcript(for: track, modelID: forced.id, language: forcedLanguage)
                if shownTranscript !== transcript {
                    shownTranscript = transcript
                    lock.lock(); active = transcript; lock.unlock()
                    onStatus?(.transcript(transcript, model: forced))
                }
                return (transcript, forced, forcedLanguage)
            }
            var model = modelOverride ?? SpeechModelCatalog.recognizer(forAudioLanguage: track.language)
            // Cache key: the user's pick, or "detect". The recognizer runs auto until the transcript has decided the
            // language from the speech itself, then reloads forced to it (track tags lie: Japanese tagged eng).
            let policy = languageOverride ?? "detect"
            var transcript = transcript(for: track, modelID: model.id, language: policy)
            let language = languageOverride ?? transcript.detectedLanguage ?? "auto"
            // A language with its own installed model (Japanese → Parakeet or ReazonSpeech) switches to it, with a
            // transcript and cache of its own, so SenseVoice lines cached earlier do not stand in for it. Picked once per
            // language, so memory going up and down does not flip models between runs.
            if language != "auto", modelOverride == nil {
                if pickedDedicated[language] == nil {
                    let available = Self.availableMB()
                    let installed = SpeechModelCatalog.dedicatedRecognizers(forLanguage: language).filter { SpeechModelStore.isInstalled($0) }
                    let pick = installed.first { available >= $0.minimumAvailableMB }
                    pickedDedicated[language] = .some(pick)
                    DiagnosticsLogger.shared.playback("PlaybackASR", "dedicated-model lang=\(language) pick=\(pick?.id ?? "none") installed=[\(installed.map { "\($0.id)>=\($0.minimumAvailableMB)MB" }.joined(separator: ","))] availableMB=\(available)")
                }
                if let picked = pickedDedicated[language] ?? nil, picked.id != model.id {
                    model = picked
                    transcript = self.transcript(for: track, modelID: picked.id, language: language)
                }
            }
            if shownTranscript !== transcript {
                shownTranscript = transcript
                lock.lock(); active = transcript; lock.unlock()
                onStatus?(.transcript(transcript, model: model))
            }
            return (transcript, model, language)
        }

        // Cached sentences show at once, before the settle wait and without loading the model.
        _ = currentTranscript()
        onStatus?(.settling)
        let settleStarted = CACurrentMediaTime()
        let footprintAtStart = Self.footprintMB()
        while !isCancelled, CACurrentMediaTime() - settleStarted < configuration.settleSeconds { Thread.sleep(forTimeInterval: 0.1) }
        DiagnosticsLogger.shared.playback("PlaybackASR", "settled waitS=\(Int(configuration.settleSeconds)) footprintMB=\(footprintAtStart)->\(Self.footprintMB()) availableMB=\(Self.availableMB()) position=\(String(format: "%.1f", clock.snapshot.position)) maxCacheWaitS=\(configuration.maxCacheWaitSeconds)")

        if startAt > 0 {
            DiagnosticsLogger.shared.playback("PlaybackASR", "waiting-for-start startAt=\(String(format: "%.0f", startAt)) position=\(String(format: "%.1f", clock.snapshot.position))")
            // Purely passive: nothing is read until playback itself reaches the chosen point.
            while !isCancelled, clock.snapshot.position < startAt { Thread.sleep(forTimeInterval: 0.2) }
        }

        while !isCancelled {
            let track = currentTrack
            let (transcript, model, language) = currentTranscript()
            guard SpeechModelStore.isInstalled(model), SpeechModelStore.isInstalled(vadModel) else {
                DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=model-not-downloaded model=\(model.id) vad=\(SpeechModelStore.isInstalled(vadModel))")
                onStatus?(.stopped(reason: "model-not-downloaded"))
                return
            }

            // Where the next run starts: playback (or where the last run stopped), moved to the frontier of the covered
            // range it falls in, so nothing is recognised twice.
            let snapshot = clock.snapshot
            var target = max(snapshot.position, continueFrom ?? 0)
            if let range = transcript.coveredRange(containing: target) { target = max(target, range.upperBound) }
            continueFrom = nil
            let parked = (snapshot.jumps, track.generation)
            if let end = transcript.mediaEnd, target >= end - 1 {
                DiagnosticsLogger.shared.playback("PlaybackASR", "idle reason=covered-to-end position=\(String(format: "%.1f", snapshot.position)) end=\(String(format: "%.1f", end)) \(transcript.sizeSummary)")
                onStatus?(.covered(lead: end - snapshot.position))
                while !isCancelled, clock.snapshot.jumps == parked.0, currentTrack.generation == parked.1 { Thread.sleep(forTimeInterval: 0.2) }
                continue
            }
            if target - snapshot.position > configuration.maximumLeadSeconds {
                // Already recognised far enough ahead (cache or an earlier run): wait until playback gets within the
                // lead limit; the bytes past MPV's read frontier are not in the cache yet anyway.
                DiagnosticsLogger.shared.playback("PlaybackASR", "idle reason=covered-ahead position=\(String(format: "%.1f", snapshot.position)) frontier=\(String(format: "%.1f", target)) lead=\(String(format: "%.1f", target - snapshot.position)) \(transcript.sizeSummary)")
                var nextStatus = 0.0
                while !isCancelled, clock.snapshot.jumps == parked.0, currentTrack.generation == parked.1 {
                    let position = clock.snapshot.position
                    if target - position <= configuration.maximumLeadSeconds { break }
                    if CACurrentMediaTime() >= nextStatus { nextStatus = CACurrentMediaTime() + 1; onStatus?(.covered(lead: target - position)) }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                if clock.snapshot.jumps == parked.0, currentTrack.generation == parked.1 { continueFrom = target }
                continue
            }

            let key = "\(model.id)|\(language)"
            if recognizerKey != key {
                recognizer = nil
                crossCheckers = []
                setModelLoaded(false)
                memoryBeforeLoad = Self.footprintMB()
                let availableBefore = Self.availableMB()
                let loadStarted = CACurrentMediaTime()
                onStatus?(.loadingModel)
                do {
                    recognizer = try SpeechRecognizerFactory.make(descriptor: model, numThreads: configuration.numThreads, language: language)
                } catch {
                    DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=recognizer-load-failed model=\(model.id) error=\(error.localizedDescription)")
                    onStatus?(.stopped(reason: "recognizer-load-failed"))
                    return
                }
                recognizerKey = key
                setModelLoaded(true)
                memoryAfterLoad = Self.footprintMB()
                // Only once the language is known (single-language models are forced to it), and only what fits: each
                // must leave the stop threshold plus room for decoding.
                var loadedCross: [SpeechModelDescriptor] = []
                var skippedCross: [SpeechModelDescriptor] = []
                if language != "auto" {
                    for crossModel in configuration.crossCheckModels where crossModel.id != model.id && SpeechModelStore.isInstalled(crossModel) {
                        guard crossModel.kind == .senseVoice || crossModel.languages.contains(language) else { continue }
                        let available = Self.availableMB()
                        let need = configuration.lowMemoryThresholdMB + crossModel.loadedMB + Self.crossCheckDecodeHeadroomMB
                        if available >= need, let checker = try? SpeechRecognizerFactory.make(descriptor: crossModel, numThreads: configuration.numThreads, language: language) {
                            crossCheckers.append(checker)
                            loadedCross.append(crossModel)
                        } else {
                            skippedCross.append(crossModel)
                        }
                        DiagnosticsLogger.shared.playback("PlaybackASR", "cross-check model=\(crossModel.id) loaded=\(loadedCross.last?.id == crossModel.id) availableMB=\(available)->\(Self.availableMB()) needMB=\(need)")
                    }
                    memoryAfterLoad = Self.footprintMB()
                }
                onStatus?(.crossCheck(loaded: loadedCross, skipped: skippedCross))
                DiagnosticsLogger.shared.playback("PlaybackASR", "model-loaded id=\(model.id) senseVoiceLang=\(language) loadMs=\(Int((CACurrentMediaTime() - loadStarted) * 1000)) memoryBeforeLoadMB=\(memoryBeforeLoad) memoryAfterLoadMB=\(memoryAfterLoad) modelCostMB=\(memoryAfterLoad - memoryBeforeLoad) availableMB=\(availableBefore)->\(Self.availableMB()) ort=\(SherpaOfflineSpeechRecognizer.sessionConfigSummary) threads=\(configuration.numThreads) qos=utility audioLang=\(track.language ?? "nil")")
                // Loading takes seconds while playback moves on: recompute the start from the position and coverage
                // now (CI run 47682703159: a start computed before a 4 s load was already behind playback).
                continue
            }
            guard let recognizer else { return }
            runNumber += 1
            var report = runWindow(number: runNumber, track: track, transcript: transcript, windowStart: target, recognizer: recognizer, crossCheckers: crossCheckers, denoiser: denoiser, vadModel: vadModel, memoryBeforeLoad: memoryBeforeLoad, memoryAfterLoad: memoryAfterLoad)
            transcript.saveIfDirty()
            report.judge(configuration: configuration)
            logVerdict(report)
            onRunFinished?(report)
            let outcome = report.outcome
            if outcome == "cancelled" || outcome == "low-memory" || outcome == "vad-failed" {
                if outcome != "cancelled" { onStatus?(.stopped(reason: outcome)) }
                break
            }
            // A seek outside the covered range or an audio-track switch starts a new run right away (the start is
            // recomputed from the coverage above).
            if outcome == "playback-jumped" || outcome == "audio-track-changed" { continue }
            // A finished window, one that ran into older coverage, or one that just decided the language (the model
            // reloads forced to it) continues where it stopped decoding.
            if outcome == "window-complete" || outcome == "joined-covered" || outcome == "language-detected" {
                continueFrom = report.decodedEnd
                continue
            }
            let parkedAfter = (clock.snapshot.jumps, currentTrack.generation)
            if outcome == "end-of-stream" {
                DiagnosticsLogger.shared.playback("PlaybackASR", "idle after=\(outcome) waiting-for=seek-or-audio-track \(memoryState())")
                onStatus?(.stopped(reason: outcome))
                while !isCancelled, clock.snapshot.jumps == parkedAfter.0, currentTrack.generation == parkedAfter.1 { Thread.sleep(forTimeInterval: 0.2) }
                continue
            }
            // Any failure (no usable MPV read near the window yet, cache wait timeout, fell behind, …) is retried from
            // the current position; a seek or track switch retries at once.
            onStatus?(.failed(reason: outcome, retryInSeconds: configuration.retrySeconds))
            DiagnosticsLogger.shared.playback("PlaybackASR", "retry after=\(outcome) inS=\(configuration.retrySeconds) \(memoryState())")
            let retryAt = CACurrentMediaTime() + configuration.retrySeconds
            while !isCancelled, CACurrentMediaTime() < retryAt, clock.snapshot.jumps == parkedAfter.0, currentTrack.generation == parkedAfter.1 { Thread.sleep(forTimeInterval: 0.1) }
        }
    }

    private func runWindow(number: Int, track: (index: Int32?, language: String?, generation: Int), transcript: PlaybackASRTranscript, windowStart: Double, recognizer: SpeechRecognizing, crossCheckers: [SpeechRecognizing], denoiser: SherpaSpeechDenoiser?, vadModel: SpeechModelDescriptor, memoryBeforeLoad: Int, memoryAfterLoad: Int) -> PlaybackASRRunReport {
        let initial = clock.snapshot
        let windowEnd = windowStart + configuration.windowSeconds
        let warningsAtStart = memoryWarningCount
        var report = PlaybackASRRunReport()
        report.number = number
        report.windowStart = windowStart
        report.windowEnd = windowEnd
        report.streamIndex = track.index
        report.minimumAvailableMB = Self.availableMB()
        var decodedEnd = windowStart
        var decodingStarted = false
        var runStart: Double?
        var acceptedJumps = initial.jumps
        var jumpDetail: String?

        let abandonCheck: () -> String? = { [self] in
            if isCancelled { return "cancelled" }
            if Self.availableMB() < configuration.lowMemoryThresholdMB { return "low-memory" }
            if currentTrack.generation != track.generation { return "audio-track-changed" }
            let now = clock.snapshot
            if now.jumps != acceptedJumps {
                let run = runStart.map { $0...max($0, decodedEnd) }
                let decision = PlaybackASRJumpDecision.decide(position: now.position, transcript: transcript, run: run, runTarget: windowStart)
                let runText = run.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) } ?? "locating"
                switch decision {
                case .continueRun:
                    acceptedJumps = now.jumps
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) jump position=\(String(format: "%.1f", now.position)) run=\(runText) action=continue lead=\(String(format: "%.1f", decodedEnd - now.position))s")
                case .restart(let at):
                    jumpDetail = "position=\(String(format: "%.1f", now.position)) run=\(runText) restartAt=\(String(format: "%.1f", at))"
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) jump \(jumpDetail!) action=restart")
                    return "playback-jumped"
                }
            }
            // Playback overtook what the reader has decoded: the bytes it needs are behind the playhead and may be evicted.
            if decodingStarted, now.position > decodedEnd + 3 { return "behind-playback" }
            return nil
        }

        let wallStarted = CACurrentMediaTime()
        func finish(_ outcome: String, bytes: PassiveCacheBytes) -> PlaybackASRRunReport {
            report.outcome = outcome
            report.outcomeDetail = outcome == "playback-jumped" ? jumpDetail : bytes.abandonDetail
            report.memoryWarnings = memoryWarningCount - warningsAtStart
            report.longestCacheWaitSeconds = bytes.stats.longestWaitSeconds
            report.wallSeconds = CACurrentMediaTime() - wallStarted
            report.decodedEnd = decodedEnd
            report.minimumAvailableMB = min(report.minimumAvailableMB, Self.availableMB())
            return report
        }

        let bytes = PassiveCacheBytes(reader: reader, contentLength: contentLength, maxWaitSeconds: configuration.maxCacheWaitSeconds, abandonCheck: abandonCheck)
        let sideReader: CachedAudioSideReader
        do {
            sideReader = try CachedAudioSideReader(bytes: bytes, preferredStreamIndex: track.index)
        } catch {
            let reason = (error as? SideReaderError)?.reason ?? error.localizedDescription
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) open-failed reason=\(reason) detail=\(bytes.abandonDetail ?? "nil") waitedS=\(String(format: "%.1f", bytes.stats.longestWaitSeconds))")
            return finish(bytes.abandonReason ?? "open-failed:\(reason)", bytes: bytes)
        }
        let openMs = Int((CACurrentMediaTime() - wallStarted) * 1000)
        let anchors = readTrace?.recentAnchors() ?? []
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) seek begin target=\(String(format: "%.2f", windowStart)) format=\(sideReader.formatName) headerEnd=\(sideReader.headerEnd) mpvAnchors=\(anchors.count) newestAnchor=\(anchors.first.map(String.init) ?? "nil") mpvFrontier=\(readTrace?.frontier.map(String.init) ?? "nil") openMs=\(openMs)")
        onStatus?(.locating(target: windowStart))
        let seekStarted = CACurrentMediaTime()
        let startResult = sideReader.start(at: windowStart, anchors: anchors)
        let seekMs = Int((CACurrentMediaTime() - seekStarted) * 1000)
        switch startResult {
        case .failed(let reason, let startReport):
            report.start = startReport
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) seek end result=failed reason=\(reason) \(startReport.summary) seekMs=\(seekMs) detail=\(bytes.abandonDetail ?? "nil") probes=[\(startReport.probeLog.joined(separator: ","))]")
            return finish(reason, bytes: bytes)
        case .ready(let startReport):
            report.start = startReport
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) seek end result=ok \(startReport.summary) seekMs=\(seekMs) probes=[\(startReport.probeLog.joined(separator: ","))]")
            onStatus?(.recognizing(segments: 0, lead: nil))
        }
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) start window=\(String(format: "%.1f", windowStart))-\(String(format: "%.1f", windowEnd)) stream=\(sideReader.streamIndex) codec=\(sideReader.codecName) channels=\(sideReader.channels) rate=\(sideReader.sourceSampleRate) path=cache-only-passive lang=\(track.language ?? "nil") \(memoryState())")

        let vad: SherpaVoiceActivityDetector
        do {
            vad = try SherpaVoiceActivityDetector(descriptor: vadModel, maxSpeechSeconds: 5)
        } catch {
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) vad-load-failed error=\(error.localizedDescription)")
            return finish("vad-failed", bytes: bytes)
        }

        var timelineOrigin: Double?
        var pending: [Float] = []
        // Recent audio by sample index since timelineOrigin, so a segment can be widened by a little padding: the VAD cuts
        // right at its threshold crossings and clips the soft start / tail of a quiet line.
        var history: [Float] = []
        var historyStart: Int64 = 0
        var lastSegmentEnd: Int64 = 0
        var vadSegments = 0
        var vadSpeechSeconds = 0.0
        var audioSeconds = 0.0
        var decodeSeconds = 0.0
        var vadSeconds = 0.0
        var asrSeconds = 0.0
        var peakMB = max(memoryAfterLoad, Self.footprintMB())
        var leads: [Double] = []
        var nextProgressAt = 30.0
        var outcome = "window-complete"
        var pacedSeconds = 0.0
        var frontierPausedSeconds = 0.0
        var paceStarted: Double?
        var nextMemorySampleAt = CACurrentMediaTime()

        func sampleMemoryIfDue() {
            let now = CACurrentMediaTime()
            guard now >= nextMemorySampleAt else { return }
            nextMemorySampleAt = now + 10
            let footprint = Self.footprintMB()
            let available = Self.availableMB()
            peakMB = max(peakMB, footprint)
            report.minimumAvailableMB = min(report.minimumAvailableMB, available)
            DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) mem t=\(String(format: "%.0f", now - wallStarted))s availableMB=\(available) footprintMB=\(footprint) readerLead=\(String(format: "%.1f", decodedEnd - clock.snapshot.position))s readMB=\(sideReader.ioStats.bytes / 1_048_576) pendingSamples=\(pending.count) \(transcript.sizeSummary)")
            transcript.saveIfDirty()
        }

        var languageDecided = false
        let trackTag: String? = {
            let code = SpeechModelCatalog.senseVoiceLanguage(forAudioLanguage: track.language)
            return code == "auto" ? nil : code
        }()
        var nextStatusAt = 0.0
        func sendStatusIfDue() {
            let now = CACurrentMediaTime()
            guard now >= nextStatusAt else { return }
            nextStatusAt = now + 1
            let position = clock.snapshot.position
            onStatus?(.recognizing(segments: transcript.count, lead: transcript.lead(at: position) ?? (decodedEnd - position)))
        }

        /// Coverage only advances to the decoded end while no sentence is open in the VAD, so a stopped run never
        /// claims time whose sentence was not recognised.
        func updateCoverage(vadOpen: Bool) {
            guard let runStart, !vadOpen else { return }
            transcript.addCovered(from: runStart, to: decodedEnd)
        }

        func recognize(_ list: [SpeechSegment]) {
            guard let origin = timelineOrigin else { return }
            for segment in list where !segment.samples.isEmpty {
                vadSegments += 1
                vadSpeechSeconds += Double(segment.samples.count) / 16_000
                let segmentEnd = segment.startSample + Int64(segment.samples.count)
                let historyEnd = historyStart + Int64(history.count)
                var startSample = segment.startSample
                var samples = segment.samples
                if segment.startSample >= historyStart, segmentEnd <= historyEnd {
                    startSample = max(segment.startSample - Self.segmentPadBefore, min(lastSegmentEnd, segment.startSample), historyStart)
                    let end = min(segmentEnd + Self.segmentPadAfter, historyEnd)
                    samples = Array(history[Int(startSample - historyStart)..<Int(end - historyStart)])
                }
                lastSegmentEnd = startSample + Int64(samples.count)
                let start = origin + Double(startSample) / 16_000
                let duration = Double(samples.count) / 16_000
                let started = CACurrentMediaTime()
                // Clean first, then lift: the gain should measure speech, not the music it was buried in.
                let denoiseStarted = CACurrentMediaTime()
                let cleaned = denoiser?.denoise(samples) ?? samples
                let denoiseMs = denoiser == nil ? -1 : Int((CACurrentMediaTime() - denoiseStarted) * 1000)
                let (heard, gain) = Self.liftQuietSpeech(cleaned)
                let result = heard.withUnsafeBufferPointer { recognizer.recognize($0) }
                let crossTexts = crossCheckers.map { checker in heard.withUnsafeBufferPointer { checker.recognize($0) }.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
                let elapsed = CACurrentMediaTime() - started
                asrSeconds += elapsed
                let lead = start + duration - clock.snapshot.position
                leads.append(lead)
                let memory = Self.footprintMB()
                let available = Self.availableMB()
                peakMB = max(peakMB, memory)
                report.minimumAvailableMB = min(report.minimumAvailableMB, available)
                let text = result.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                // "。" / "." alone (17:38 log) is VAD noise, not a sentence.
                guard !text.isPunctuationOnly else {
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) drop t=\(String(format: "%.2f", start)) reason=punctuation-only text=\"\(text)\"")
                    continue
                }
                let recognized = PlaybackASRSegment(start: start, end: start + duration, text: text, language: result.language)
                let alts = crossTexts.filter { !$0.isPunctuationOnly && $0.speechCore != text.speechCore }
                guard transcript.add(start: start, end: start + duration, text: text, language: result.language, alts: alts.isEmpty ? nil : alts) != nil else {
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) drop t=\(String(format: "%.2f", start)) reason=duplicate text=\"\(text)\"")
                    continue
                }
                report.segments.append(recognized)
                onStatus?(.segment(recognized))
                if recognizer.language == "auto", !languageDecided, let decided = transcript.noteDetectedLanguage(result.language, seconds: duration, trackTag: trackTag) {
                    languageDecided = true
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) language-detected lang=\(decided) trackTag=\(trackTag ?? "nil") at=\(String(format: "%.1f", start)) action=reload-forced")
                }
                nextStatusAt = 0
                sendStatusIfDue()
                DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) seg=\(report.segments.count) t=\(String(format: "%.2f", start))-\(String(format: "%.2f", start + duration)) asrMs=\(Int(elapsed * 1000)) segRTF=\(String(format: "%.3f", elapsed / max(0.001, duration))) lead=\(String(format: "%.1f", lead))s lang=\(result.language) gain=\(String(format: "%.1f", gain))\(denoiseMs >= 0 ? " denoiseMs=\(denoiseMs)" : "") footprintMB=\(memory) availableMB=\(available) text=\"\(text)\"\(alts.map { " alt=\"\($0)\"" }.joined())")
            }
        }

        readLoop: while true {
            let decodeStarted = CACurrentMediaTime()
            let waitBefore = sideReader.ioStats.waitSeconds
            let result = sideReader.next()
            decodeSeconds += max(0, CACurrentMediaTime() - decodeStarted - (sideReader.ioStats.waitSeconds - waitBefore))
            switch result {
            case .samples(let samples, let chunkStart):
                if timelineOrigin == nil {
                    timelineOrigin = chunkStart
                    runStart = chunkStart
                    report.firstAudioSeconds = chunkStart
                    DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) first-audio t=\(String(format: "%.2f", chunkStart)) byte=\(sideReader.byteOffset) downmix=\(sideReader.downmix) cacheWaitS=\(String(format: "%.1f", sideReader.ioStats.waitSeconds))")
                }
                let chunkDuration = Double(samples.count) / 16_000
                decodedEnd = chunkStart + chunkDuration
                decodingStarted = true
                audioSeconds += chunkDuration
                pending.append(contentsOf: samples)
                history.append(contentsOf: samples)
                if history.count > Self.historySamples * 2 {
                    let drop = history.count - Self.historySamples
                    history.removeFirst(drop)
                    historyStart += Int64(drop)
                }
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
                updateCoverage(vadOpen: vad.isSpeechDetected)
                if languageDecided { outcome = "language-detected"; break readLoop }
                sendStatusIfDue()
                peakMB = max(peakMB, Self.footprintMB())
                if audioSeconds >= nextProgressAt {
                    nextProgressAt += 30
                    logProgress(number: number, phase: "progress", reader: sideReader, audioSeconds: audioSeconds, wallSeconds: CACurrentMediaTime() - wallStarted, decodeSeconds: decodeSeconds, vadSeconds: vadSeconds, asrSeconds: asrSeconds, segments: report.segments.count, leads: leads, decodedEnd: decodedEnd, peakMB: peakMB, memoryBeforeLoad: memoryBeforeLoad, memoryAfterLoad: memoryAfterLoad)
                }
                if decodedEnd >= windowEnd { break readLoop }
                // Ran into an older covered range (dragged back before it): skip to that range's frontier.
                if !vad.isSpeechDetected, let range = transcript.coveredRange(containing: decodedEnd), range.upperBound > decodedEnd + 5 {
                    outcome = "joined-covered"
                    break readLoop
                }
                if let reason = abandonCheck() { outcome = reason; break readLoop }
                // Pace: stay about maximumLeadSeconds ahead of playback and ramp up at catchUpSpeed, so the reader follows
                // the cache instead of draining 100+ MB at once (Build384/385 warnings came right after such a burst).
                // It also stays behind MPV's own read frontier: bytes past it are only cached once MPV reads them, and
                // waiting for them would end the run as a cache timeout.
                let paceOrigin = paceStarted ?? CACurrentMediaTime()
                paceStarted = paceOrigin
                while true {
                    sampleMemoryIfDue()
                    sendStatusIfDue()
                    let lead = decodedEnd - clock.snapshot.position
                    let rampLimit = windowStart + 5 + (CACurrentMediaTime() - paceOrigin) * configuration.catchUpSpeed
                    let frontier = readTrace?.frontier
                    let pastFrontier = frontier.map { $0 < contentLength && sideReader.byteOffset + Self.frontierMarginBytes > $0 } ?? false
                    if lead <= configuration.maximumLeadSeconds, decodedEnd <= rampLimit, !pastFrontier { break }
                    if let reason = abandonCheck() { outcome = reason; break readLoop }
                    let pauseStarted = CACurrentMediaTime()
                    Thread.sleep(forTimeInterval: 0.1)
                    let paused = CACurrentMediaTime() - pauseStarted
                    pacedSeconds += paused
                    if pastFrontier { frontierPausedSeconds += paused }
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
        // Recognise the sentence still open in the VAD (at most maxSpeechSeconds of audio), so the covered range can
        // end exactly at the decoded end; not when memory is short.
        if timelineOrigin != nil, outcome != "low-memory" {
            vad.flush()
            recognize(vad.popSegments())
            updateCoverage(vadOpen: false)
        }
        if outcome == "end-of-stream" { transcript.setMediaEnd(decodedEnd) }
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) vad segments=\(vadSegments) speechS=\(String(format: "%.1f", vadSpeechSeconds)) audioS=\(String(format: "%.1f", audioSeconds)) recognized=\(report.segments.count)")
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) pacing maxLead=\(Int(configuration.maximumLeadSeconds))s catchUp=\(configuration.catchUpSpeed)x pacedS=\(String(format: "%.1f", pacedSeconds)) behindMPVFrontierS=\(String(format: "%.1f", frontierPausedSeconds))")
        logProgress(number: number, phase: "end outcome=\(outcome)", reader: sideReader, audioSeconds: audioSeconds, wallSeconds: CACurrentMediaTime() - wallStarted, decodeSeconds: decodeSeconds, vadSeconds: vadSeconds, asrSeconds: asrSeconds, segments: report.segments.count, leads: leads, decodedEnd: decodedEnd, peakMB: peakMB, memoryBeforeLoad: memoryBeforeLoad, memoryAfterLoad: memoryAfterLoad)
        let audio = max(0.001, audioSeconds)
        report.audioSeconds = audioSeconds
        report.rtf = (decodeSeconds + vadSeconds + asrSeconds) / audio
        report.asrRTF = asrSeconds / audio
        report.averageLead = leads.isEmpty ? nil : leads.reduce(0, +) / Double(leads.count)
        report.minimumLead = leads.min()
        return finish(outcome, bytes: bytes)
    }

    /// Whispered lines come in far below normal speech: raise a segment quieter than -26 dBFS RMS towards -20 dBFS
    /// (at most 18 dB), never past a 0.95 peak. Models that normalise features per utterance (Parakeet) barely notice;
    /// fbank models (ReazonSpeech) see the louder input.
    static func liftQuietSpeech(_ samples: [Float]) -> ([Float], Float) {
        guard !samples.isEmpty else { return (samples, 1) }
        var sum: Float = 0
        var peak: Float = 0
        for value in samples { sum += value * value; peak = max(peak, abs(value)) }
        let rms = (sum / Float(samples.count)).squareRoot()
        guard rms > 0, rms < 0.05, peak > 0 else { return (samples, 1) }
        let gain = min(0.1 / rms, 8, 0.95 / peak)
        guard gain > 1.05 else { return (samples, 1) }
        return (samples.map { $0 * gain }, gain)
    }

    /// Free memory a cross-check model needs beyond its own size and the stop threshold: decoding peaks.
    static let crossCheckDecodeHeadroomMB = 300

    /// Padding added around each VAD segment (16 kHz samples), never overlapping the previous segment.
    static let segmentPadBefore: Int64 = 3_200
    static let segmentPadAfter: Int64 = 2_400
    /// Audio kept for padding: the VAD holds at most maxSpeechSeconds (5 s) before it emits a segment.
    static let historySamples = 16_000 * 12

    /// The reader stays this far behind MPV's newest read, so one AVIO buffer refill never asks past it.
    static let frontierMarginBytes: Int64 = 512 * 1024

    private func logProgress(number: Int, phase: String, reader: CachedAudioSideReader, audioSeconds: Double, wallSeconds: Double, decodeSeconds: Double, vadSeconds: Double, asrSeconds: Double, segments: Int, leads: [Double], decodedEnd: Double, peakMB: Int, memoryBeforeLoad: Int, memoryAfterLoad: Int) {
        let io = reader.ioStats
        let audio = max(0.001, audioSeconds)
        let compute = decodeSeconds + vadSeconds + asrSeconds
        let readerLead = decodedEnd - clock.snapshot.position
        let leadText = leads.isEmpty ? "none" : String(format: "min=%.1f avg=%.1f last=%.1f", leads.min()!, leads.reduce(0, +) / Double(leads.count), leads.last!)
        DiagnosticsLogger.shared.playback("PlaybackASR", "run=\(number) \(phase) audio=\(String(format: "%.1f", audioSeconds))s wall=\(String(format: "%.1f", wallSeconds))s RTF=\(String(format: "%.3f", compute / audio)) asrRTF=\(String(format: "%.3f", asrSeconds / audio)) decodeRTF=\(String(format: "%.3f", decodeSeconds / audio)) vadRTF=\(String(format: "%.3f", vadSeconds / audio)) segments=\(segments) lead[\(leadText)] readerLead=\(String(format: "%.1f", readerLead))s cacheWaits=\(io.waits) cacheWaitS=\(String(format: "%.1f", io.waitSeconds)) longestCacheWaitS=\(String(format: "%.1f", io.longestWaitSeconds)) reads=\(io.reads) readMB=\(io.bytes / 1_048_576) byte=\(reader.byteOffset) memoryBeforeLoadMB=\(memoryBeforeLoad) memoryAfterLoadMB=\(memoryAfterLoad) recognitionPeakMB=\(peakMB) \(memoryState()) memoryWarnings=\(memoryWarningCount)")
    }

    /// One line per run that decides the run, then the first 10 recognised texts.
    private func logVerdict(_ report: PlaybackASRRunReport) {
        func value(_ number: Double?) -> String { number.map { String(format: "%.1f", $0) } ?? "nil" }
        let seekError = report.start?.errorSeconds.map { String(format: "%.2f", $0) } ?? "nil"
        DiagnosticsLogger.shared.playback("PlaybackASR", "summary run=\(report.number) verdict=\(report.verdict) reasons=\(report.reasons.isEmpty ? "none" : report.reasons.joined(separator: ",")) outcome=\(report.outcome)\(report.outcomeDetail.map { " detail=\($0.replacingOccurrences(of: " ", with: "/"))" } ?? "") window=\(String(format: "%.1f", report.windowStart))-\(String(format: "%.1f", report.decodedEnd)) stream=\(report.streamIndex.map(String.init) ?? "nil") segments=\(report.segments.count) audioS=\(String(format: "%.1f", report.audioSeconds)) asrRTF=\(String(format: "%.3f", report.asrRTF)) RTF=\(String(format: "%.3f", report.rtf)) leadAvg=\(value(report.averageLead)) leadMin=\(value(report.minimumLead)) minAvailableMB=\(report.minimumAvailableMB) memoryWarnings=\(report.memoryWarnings) seekErrorS=\(seekError) seekMethod=\(report.start?.method ?? "nil") longestCacheWaitS=\(String(format: "%.1f", report.longestCacheWaitSeconds)) wallS=\(String(format: "%.1f", report.wallSeconds))")
        let texts = report.segments.prefix(10).enumerated().map { "#\($0.offset + 1)@\(String(format: "%.1f", $0.element.start)) \($0.element.text)" }
        DiagnosticsLogger.shared.playback("PlaybackASR", "texts run=\(report.number) first10=[\(texts.joined(separator: " | "))]")
    }
    #else
    private func run() {
        DiagnosticsLogger.shared.playback("PlaybackASR", "skip reason=sherpa-onnx-or-ffmpeg-not-linked")
    }
    #endif
}
