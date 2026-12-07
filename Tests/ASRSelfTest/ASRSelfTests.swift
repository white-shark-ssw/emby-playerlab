import XCTest
@testable import ASRHost

// Drives the real PlaybackASRProbe → CachedAudioSideReader (MPVKit FFmpeg) → Silero VAD → SenseVoice pipeline over a
// synthesized MKV. A harness plays the part of MPV and the Session Cache: it advances the playback clock, "reads"
// ahead of the playhead into a simulated cache and records those reads in a PlaybackReadTrace, exactly the inputs
// the probe gets in the app. Only the harness maps time to bytes (from ffprobe); the code under test never does.

struct Fixture {
    struct Sentence { let start: Double; let end: Double; let text: String }

    let directory: URL
    let media: URL
    let length: Int64
    let cuesOffset: Int64
    /// Ascending by time: the end byte of everything MPV must have read to play up to that time.
    let readEnds: [(time: Double, end: Int64)]
    let keyframes: [(time: Double, pos: Int64)]
    let truth: [Int32: [Sentence]]

    static let shared: Fixture? = try? Fixture.load()

    static func load() throws -> Fixture {
        guard let path = ProcessInfo.processInfo.environment["ASR_FIXTURES"] else { throw NSError(domain: "ASRSelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "ASR_FIXTURES not set"]) }
        let directory = URL(fileURLWithPath: path)
        let packetsJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("packets.json"))) as! [String: Any]
        let packets = (packetsJSON["packets"] as! [[NSNumber]]).map { (stream: $0[0].intValue, time: $0[1].doubleValue, pos: $0[2].int64Value, size: $0[3].int64Value, key: $0[4].intValue == 1) }
        var byTime = packets.map { (time: $0.time, end: $0.pos + $0.size) }.sorted { $0.time < $1.time }
        var maximum: Int64 = 0
        for index in byTime.indices {
            maximum = max(maximum, byTime[index].end)
            byTime[index].end = maximum
        }
        let keyframes = packets.filter { $0.key }.map { (time: $0.time, pos: $0.pos) }.sorted { $0.time < $1.time }
        let truthJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("truth.json"))) as! [String: [[String: Any]]]
        var truth: [Int32: [Sentence]] = [:]
        for (key, list) in truthJSON {
            truth[Int32(key)!] = list.map { Sentence(start: ($0["start"] as! NSNumber).doubleValue, end: ($0["end"] as! NSNumber).doubleValue, text: $0["text"] as! String) }
        }
        return Fixture(directory: directory, media: directory.appendingPathComponent("media.mkv"), length: (packetsJSON["length"] as! NSNumber).int64Value, cuesOffset: (packetsJSON["cuesOffset"] as! NSNumber).int64Value, readEnds: byTime, keyframes: keyframes, truth: truth)
    }

    func readEnd(upTo time: Double) -> Int64 {
        var low = 0, high = readEnds.count
        while low < high {
            let mid = (low + high) / 2
            if readEnds[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? 0 : min(length, readEnds[low - 1].end)
    }

    func keyframePosition(atOrBefore time: Double) -> Int64 {
        keyframes.last { $0.time <= time }?.pos ?? keyframes[0].pos
    }

    /// Sentences fully inside [from, to].
    func sentences(stream: Int32, from: Double, to: Double) -> [Sentence] {
        (truth[stream] ?? []).filter { $0.start >= from && $0.end <= to }
    }
}

final class SimulatedCache: @unchecked Sendable {
    private let lock = NSLock()
    private var ranges: [(start: Int64, end: Int64)] = []

    func add(_ start: Int64, _ end: Int64) {
        guard end > start else { return }
        lock.lock(); defer { lock.unlock() }
        var merged = (start: start, end: end)
        var kept: [(start: Int64, end: Int64)] = []
        for range in ranges {
            if range.end < merged.start || range.start > merged.end { kept.append(range) } else { merged = (min(range.start, merged.start), max(range.end, merged.end)) }
        }
        kept.append(merged)
        ranges = kept.sorted { $0.start < $1.start }
    }

    func remove(_ start: Int64, _ end: Int64) {
        lock.lock(); defer { lock.unlock() }
        var kept: [(start: Int64, end: Int64)] = []
        for range in ranges {
            if range.end <= start || range.start >= end { kept.append(range); continue }
            if range.start < start { kept.append((range.start, start)) }
            if range.end > end { kept.append((end, range.end)) }
        }
        ranges = kept
    }

    func contiguous(from offset: Int64) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        guard let range = ranges.first(where: { $0.start <= offset && offset < $0.end }) else { return 0 }
        return range.end - offset
    }
}

final class MediaFile: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle

    init(_ url: URL) throws { handle = try FileHandle(forReadingFrom: url) }

    func read(offset: Int64, length: Int) -> Data {
        lock.lock(); defer { lock.unlock() }
        try? handle.seek(toOffset: UInt64(offset))
        return (try? handle.read(upToCount: length)) ?? Data()
    }
}

/// Plays the part of MPV + the Session Cache for one scenario.
final class PlaybackHarness: @unchecked Sendable {
    let fixture: Fixture
    let cache = SimulatedCache()
    let clock = PlaybackASRClock()
    let trace = PlaybackReadTrace()
    let file: MediaFile
    let speed: Double
    let readaheadSeconds: Double = 40
    private let lock = NSLock()
    private var position: Double = 0
    private var mpvReadPosition: Int64 = 0
    private var mpvStalled = false
    private var cacheMPVReads = true
    private var running = true
    private var thread: Thread?

    init(fixture: Fixture, speed: Double, fullCache: Bool, cacheMPVReads: Bool = true) throws {
        self.fixture = fixture
        self.speed = speed
        self.cacheMPVReads = cacheMPVReads
        file = try MediaFile(fixture.media)
        if fullCache { cache.add(0, fixture.length) }
    }

    /// MPV's open: header, tail Cues lookup, then reading from the keyframe before the start position.
    func open(at start: Double) {
        mpvRead(0, min(fixture.length, 2 * 1_048_576), cacheIt: true)
        mpvRead(fixture.cuesOffset, fixture.length, cacheIt: true)
        lock.lock()
        position = start
        mpvReadPosition = max(0, fixture.keyframePosition(atOrBefore: start) - 65_536)
        lock.unlock()
        clock.update(start)
        tickMPV()
        let thread = Thread { [self] in
            var last = Date()
            while isRunning {
                Thread.sleep(forTimeInterval: 0.05)
                let now = Date()
                lock.lock()
                position += now.timeIntervalSince(last) * speed
                let current = position
                lock.unlock()
                last = now
                clock.update(current)
                tickMPV()
            }
        }
        self.thread = thread
        thread.start()
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    var playbackPosition: Double { lock.lock(); defer { lock.unlock() }; return position }

    func stop() { lock.lock(); running = false; lock.unlock() }

    func seek(to target: Double) {
        lock.lock()
        position = target
        mpvReadPosition = max(0, fixture.keyframePosition(atOrBefore: target) - 65_536)
        lock.unlock()
        clock.update(target)
        tickMPV()
    }

    func stallMPV() { lock.lock(); mpvStalled = true; lock.unlock() }

    /// Bytes for media time [from, to) disappear from the cache (eviction) while MPV's trace still covers them.
    func evict(from: Double, to: Double) {
        cache.remove(fixture.readEnd(upTo: from), fixture.readEnd(upTo: to))
    }

    func byteFor(time: Double) -> Int64 { fixture.readEnd(upTo: time) }

    private func tickMPV() {
        lock.lock()
        let stalled = mpvStalled
        let start = mpvReadPosition
        let target = fixture.readEnd(upTo: position + readaheadSeconds)
        let cacheIt = cacheMPVReads
        if !stalled, target > start { mpvReadPosition = target }
        lock.unlock()
        guard !stalled, target > start else { return }
        mpvRead(start, target, cacheIt: cacheIt)
    }

    private func mpvRead(_ start: Int64, _ end: Int64, cacheIt: Bool) {
        var offset = start
        while offset < end {
            let next = min(end, offset + 262_144)
            if cacheIt { cache.add(offset, next) }
            trace.noteRead(offset: offset, count: Int(next - offset))
            offset = next
        }
    }

    var reader: PassiveCacheBytes.Reader {
        let cache = cache, file = file, length = fixture.length
        return { offset, maximumLength, timeout in
            guard offset < length else { return Data() }
            let deadline = Date().addingTimeInterval(timeout)
            while true {
                let available = cache.contiguous(from: offset)
                if available > 0 { return file.read(offset: offset, length: Int(min(Int64(maximumLength), available))) }
                if Date() >= deadline { return nil }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }
}

final class RunCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [PlaybackASRRunReport] = []
    private var finished = false
    func add(_ report: PlaybackASRRunReport) { lock.lock(); reports.append(report); lock.unlock() }
    func finish() { lock.lock(); finished = true; lock.unlock() }
    var all: [PlaybackASRRunReport] { lock.lock(); defer { lock.unlock() }; return reports }
    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }
}

final class ASRSelfTests: XCTestCase {
    /// Real time: the reader's lead and the behind-playback check are judged against the same clock as on device.
    static let speed = 1.0
    static let similarityThreshold = 0.6
    static let landingToleranceSeconds = 5.0

    static var configuration: PlaybackASRConfiguration {
        var configuration = PlaybackASRConfiguration()
        configuration.windowSeconds = 90
        configuration.settleSeconds = 0
        configuration.maxCacheWaitSeconds = 5
        configuration.maximumLeadSeconds = 60
        configuration.catchUpSpeed = 30
        // The simulator reports no jetsam headroom (os_proc_available_memory = 0); memory limits are checked on device.
        configuration.lowMemoryThresholdMB = 0
        // Device acceptance is RTF <= 0.3 (checked in the device log). The CI simulator VM is slower and its first
        // inferences are cold, so CI only guards against a pipeline that cannot keep up at all.
        configuration.maximumRTF = 0.5
        return configuration
    }

    private var fixture: Fixture!

    override class func setUp() {
        super.setUp()
        guard let fixture = Fixture.shared else { return }
        // Install the models where SpeechModelStore looks for them, as a first-use download would.
        for descriptor in SpeechModelCatalog.all {
            let destination = SpeechModelStore.directory(for: descriptor)
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for file in descriptor.files {
                let target = destination.appendingPathComponent(file.name)
                try? FileManager.default.removeItem(at: target)
                try? FileManager.default.copyItem(at: fixture.directory.appendingPathComponent("models/\(descriptor.id)/\(file.name)"), to: target)
            }
        }
    }

    override func setUpWithError() throws {
        fixture = try XCTUnwrap(Fixture.shared, "fixtures missing: set TEST_RUNNER_ASR_FIXTURES")
        XCTAssertTrue(SpeechModelStore.isInstalled(SpeechModelCatalog.senseVoiceSmallInt8), "SenseVoice model not installed")
        XCTAssertTrue(SpeechModelStore.isInstalled(SpeechModelCatalog.sileroVAD), "Silero VAD not installed")
    }

    // MARK: - Scenarios

    func test1FromStartIncludingIntro() throws {
        let (harness, probe, runs) = try start(at: 0, stream: 1, fullCache: false)
        defer { finish(harness, probe, runs) }
        let reports = try waitForReports(runs, count: 1, timeout: 150)
        try assertRecognized(reports[0], stream: 1, name: "from-start")
    }

    func test2MiddleTenMinutes() throws {
        let (harness, probe, runs) = try start(at: 600, stream: 1, fullCache: true)
        defer { finish(harness, probe, runs) }
        let reports = try waitForReports(runs, count: 1, timeout: 150)
        try assertRecognized(reports[0], stream: 1, name: "middle-600")
    }

    func test3PartialCacheNearPlayhead() throws {
        // Cache holds only the file head, the tail (Cues) and what MPV read around the playhead.
        let (harness, probe, runs) = try start(at: 330, stream: 1, fullCache: false)
        defer { finish(harness, probe, runs) }
        let reports = try waitForReports(runs, count: 1, timeout: 150)
        try assertRecognized(reports[0], stream: 1, name: "partial-cache-330")
    }

    func test4AudioTrackSwitch() throws {
        let (harness, probe, runs) = try start(at: 120, stream: 1, fullCache: false, language: "en")
        defer { finish(harness, probe, runs) }
        try waitUntil(timeout: 60) { harness.playbackPosition >= 150 }
        probe.updateAudioTrack(streamIndex: 2, language: "eng")
        let reports = try waitForReports(runs, count: 2, timeout: 150)
        XCTAssertEqual(reports[0].outcome, "audio-track-changed", "first run should end on the track switch")
        XCTAssertEqual(reports[0].verdict, "INTERRUPTED")
        XCTAssertEqual(reports[1].streamIndex, 2)
        try assertRecognized(reports[1], stream: 2, name: "track-switch")
        let wrongTrack = similarity(reports[1], stream: 1)
        XCTAssertLessThan(wrongTrack, similarity(reports[1], stream: 2), "switched run must match track 2, not track 1")
    }

    func test5SeekDuringRun() throws {
        let (harness, probe, runs) = try start(at: 200, stream: 1, fullCache: false, language: "en")
        defer { finish(harness, probe, runs) }
        try waitUntil(timeout: 60) { harness.playbackPosition >= 230 }
        harness.seek(to: 700)
        let reports = try waitForReports(runs, count: 2, timeout: 150)
        XCTAssertEqual(reports[0].outcome, "playback-jumped")
        XCTAssertEqual(reports[1].windowStart, 700, accuracy: 3)
        try assertRecognized(reports[1], stream: 1, name: "seek-700")
    }

    func test6EvictedBytesGiveUpQuickly() throws {
        // MPV read around 400 s, but none of it is in the cache any more: the run must stop with a reason, not wait.
        let (harness, probe, runs) = try start(at: 400, stream: 1, fullCache: false, cacheMPVReads: false)
        defer { finish(harness, probe, runs) }
        let reports = try waitForReports(runs, count: 1, timeout: 60)
        print("ASRSelfTest evicted outcome=\(reports[0].outcome) wallS=\(reports[0].wallSeconds)")
        XCTAssertEqual(reports[0].verdict, "FAIL")
        XCTAssertTrue(["seek-landed-outside-cache", "anchor-not-cached"].contains(reports[0].outcome), "unexpected outcome \(reports[0].outcome)")
        XCTAssertLessThan(reports[0].wallSeconds, 30, "giving up must be bounded")
    }

    func test7CacheHoleTimesOut() throws {
        let (harness, probe, runs) = try start(at: 450, stream: 1, fullCache: false)
        defer { finish(harness, probe, runs) }
        // Let MPV read well ahead, then evict 470-480 s from the cache: the reader must time out there after 5 s.
        try waitUntil(timeout: 30) { harness.trace.frontier ?? 0 >= harness.byteFor(time: 485) }
        harness.evict(from: 470, to: 480)
        let reports = try waitForReports(runs, count: 1, timeout: 90)
        print("ASRSelfTest hole outcome=\(reports[0].outcome) detail=\(reports[0].outcomeDetail ?? "nil") longestWait=\(reports[0].longestCacheWaitSeconds)")
        XCTAssertEqual(reports[0].outcome, "cache-wait-timeout")
        XCTAssertEqual(reports[0].verdict, "FAIL")
        XCTAssertLessThan(reports[0].longestCacheWaitSeconds, 7, "cache wait must stop near the 5 s limit")
        XCTAssertNotNil(reports[0].outcomeDetail)
    }

    func test8DragInsideCoveredKeepsRun() throws {
        // 17:41:01 log: a drag inside the recognised range must not restart the reader or recognise anything twice.
        let (harness, probe, runs) = try start(at: 200, stream: 1, fullCache: false)
        defer { finish(harness, probe, runs) }
        try waitUntil(timeout: 60) { harness.playbackPosition >= 235 && (probe.activeTranscript?.lead(at: harness.playbackPosition) ?? 0) > 30 }
        let frontier = try XCTUnwrap(probe.activeTranscript?.coveredRange(containing: harness.playbackPosition)).upperBound
        let target = (harness.playbackPosition + frontier) / 2
        let logStart = DiagnosticsLogger.shared.records().count
        harness.seek(to: target)
        try waitUntil(timeout: 120) { harness.playbackPosition >= target + 60 }
        let reports = runs.all
        let jumps = DiagnosticsLogger.shared.records().dropFirst(logStart).filter { $0.contains("[PlaybackASR]") && $0.contains(" jump position=") }
        print("ASRSelfTest drag-inside target=\(target) frontierBefore=\(frontier) jumpLines=\(jumps) runs=\(reports.map { "\($0.number):\($0.outcome):\(String(format: "%.1f-%.1f", $0.windowStart, $0.decodedEnd))" })")
        XCTAssertTrue(jumps.contains { $0.contains("action=continue") }, "drag inside the covered range must continue the run")
        XCTAssertFalse(jumps.contains { $0.contains("action=restart") }, "no restart for a drag inside the covered range")
        XCTAssertFalse(reports.contains { $0.outcome == "playback-jumped" }, "no run may be restarted by the drag")
        for (previous, next) in zip(reports, reports.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next.windowStart, previous.decodedEnd - 1, "run \(next.number) re-recognises time run \(previous.number) covered")
        }
    }

    func test9DragBackIntoOldCoverageResumesAtItsFrontier() throws {
        let (harness, probe, runs) = try start(at: 200, stream: 1, fullCache: false, language: "en")
        defer { finish(harness, probe, runs) }
        try waitUntil(timeout: 60) { harness.playbackPosition >= 235 && (probe.activeTranscript?.lead(at: harness.playbackPosition) ?? 0) > 30 }
        harness.seek(to: 700)
        _ = try waitForReports(runs, count: 1, timeout: 30)
        try waitUntil(timeout: 60) { probe.activeTranscript?.coveredRange(containing: harness.playbackPosition) != nil }
        let old = try XCTUnwrap(probe.activeTranscript?.coveredRange(containing: 230))
        let kept = probe.activeTranscript?.segments(from: 220, to: old.upperBound).count ?? 0
        let logStart = DiagnosticsLogger.shared.records().count
        harness.seek(to: 220)
        // The next run must locate the old range's frontier (it waits until playback is within the lead limit).
        var begin: String?
        try waitUntil(timeout: 60) {
            begin = DiagnosticsLogger.shared.records().dropFirst(logStart).first { $0.contains(" seek begin target=") }
            return begin != nil
        }
        let target = Double(begin!.components(separatedBy: "seek begin target=")[1].split(separator: " ")[0]) ?? -1
        print("ASRSelfTest drag-back old=\(old) nextTarget=\(target) runs=\(runs.all.map { "\($0.number):\($0.outcome)" }) keptSentences=\(kept)")
        XCTAssertEqual(runs.all.count, 2)
        XCTAssertEqual(runs.all.last?.outcome, "playback-jumped")
        XCTAssertEqual(target, old.upperBound, accuracy: 1.5, "dragging back into old coverage resumes at its frontier, not at the playhead")
        XCTAssertGreaterThan(kept, 0, "old sentences are kept and shown again")
    }

    func test10TranslatorBatchesAndParses() throws {
        let transcript = PlaybackASRTranscript(cacheURL: nil)
        for index in 0..<26 { transcript.add(start: 100 + Double(index) * 3, end: 102 + Double(index) * 3, text: "Line \(index)", language: "en") }
        XCTAssertNil(transcript.add(start: 100.1, end: 101, text: "dup", language: "en"), "same start is one sentence")
        XCTAssertTrue("。".isPunctuationOnly && " . ".isPunctuationOnly && !"You算".isPunctuationOnly)
        let version = "test|p1"
        // 26 pending, first one 100 s ahead: a full batch goes out (not urgent, >= 20).
        let batch = try XCTUnwrap(AISubtitleTranslator.nextBatch(transcript: transcript, version: version, position: 0))
        XCTAssertEqual(batch.items.count, 26)
        // Only 5 pending and far ahead: wait for more.
        let small = PlaybackASRTranscript(cacheURL: nil)
        for index in 0..<5 { small.add(start: 300 + Double(index) * 3, end: 302 + Double(index) * 3, text: "L\(index)", language: "en") }
        XCTAssertNil(AISubtitleTranslator.nextBatch(transcript: small, version: version, position: 0))
        XCTAssertEqual(AISubtitleTranslator.nextBatch(transcript: small, version: version, position: 290)?.items.count, 5, "urgent when close to the playhead")

        let ids = batch.items.map(\.id)
        let content = "{\"items\":[" + ids.dropLast().map { "{\"id\":\($0),\"zh\":\"第\($0)句\"}" }.joined(separator: ",") + ",{\"id\":999,\"zh\":\"多余\"}]}"
        let body: [String: Any] = ["choices": [["message": ["content": content]]], "usage": ["prompt_tokens": 1200, "completion_tokens": 300]]
        let data = try JSONSerialization.data(withJSONObject: body)
        let (map, usage) = try AISubtitleTranslator.parse(data, expectedIDs: Set(ids))
        XCTAssertEqual(map.count, ids.count - 1, "unknown id 999 ignored, the missing last id stays missing")
        XCTAssertEqual(map[ids[0]], "第\(ids[0])句")
        XCTAssertEqual(usage, AISubtitleTokenUsage(prompt: 1200, completion: 300))
        transcript.setTranslations(map, version: version)
        XCTAssertEqual(AISubtitleCaption.text(transcript.allSegments[0], transcript: transcript, version: version, mode: .bilingual), "第\(ids[0])句\nLine 0")
        XCTAssertEqual(AISubtitleCaption.text(transcript.allSegments[25], transcript: transcript, version: version, mode: .chinese), "Line 25", "untranslated falls back to the original")
        // Next batch starts at the first untranslated sentence and carries translated context before it.
        let next = try XCTUnwrap(AISubtitleTranslator.nextBatch(transcript: transcript, version: version, position: 160))
        XCTAssertEqual(next.items.first?.id, ids[25])
        XCTAssertEqual(next.before.count, AISubtitleTranslator.contextBefore)
        XCTAssertNotNil(next.before.last?.1)
        // Context sentences still ahead of the playhead (start > 162) may be revised; a revision for any other id is ignored.
        XCTAssertEqual(next.revisable, Set(ids[21...24]))
        let reviseContent = "{\"items\":[],\"revise\":[{\"id\":\(ids[22]),\"zh\":\"改正\"},{\"id\":\(ids[10]),\"zh\":\"已播过\"}]}"
        let reviseData = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reviseContent]]]])
        XCTAssertEqual(AISubtitleTranslator.parseRevisions(reviseData, allowed: next.revisable), [ids[22]: "改正"])

        // The request is OpenAI-compatible JSON mode; DeepSeek gets thinking disabled.
        let endpoint = AISubtitleTranslationEndpoint(baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "test")
        let translator = AISubtitleTranslator(endpoint: endpoint, clock: PlaybackASRClock(), metadata: { nil })
        let request = try translator.makeRequest(batch: batch, metadata: AISubtitleMetadata(title: "Pilot", seriesName: "Show", year: 2008, overview: "A teacher.", cast: ["Bryan Cranston 饰 Walter White"]))
        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual((sent["response_format"] as? [String: String])?["type"], "json_object")
        XCTAssertEqual((sent["thinking"] as? [String: String])?["type"], "disabled")
        let system = ((sent["messages"] as? [[String: String]])?.first?["content"]) ?? ""
        XCTAssertTrue(system.contains("Walter White") && system.contains("JSON"))
        // Presets keep rules 1-5 in order; the default keeps the pre-preset cache version; a pasted full URL works.
        for preset in AISubtitlePromptPreset.allCases where preset != .custom {
            let rules = try XCTUnwrap(preset.rules)
            let positions = (1...5).compactMap { rules.range(of: "\n\($0). ")?.lowerBound }
            XCTAssertEqual(positions.count, 5, preset.rawValue)
            XCTAssertEqual(positions, positions.sorted(), preset.rawValue)
        }
        XCTAssertEqual(translator.version, "deepseek-flash|\(AISubtitleTranslator.promptVersion)")
        var custom = endpoint
        custom.baseURL = "https://example.com/v1/chat/completions"
        custom.promptRules = "把台词翻成文言文。"
        custom.promptID = "custom-abc"
        XCTAssertEqual(custom.apiBase?.absoluteString, "https://example.com/v1")
        XCTAssertNil(custom.temperature)
        XCTAssertTrue(AISubtitleTranslator(endpoint: custom, clock: PlaybackASRClock(), metadata: { nil }).version.hasSuffix("|custom-abc"))
        XCTAssertTrue(AISubtitleTranslator.systemPrompt(metadata: nil, rules: custom.promptRules).contains("输出要求（必须遵守）"))
        // Thinking: enabled + reasoning_effort, no temperature, and a version of its own (translations cached apart).
        var thinkingEndpoint = AISubtitleTranslationEndpoint(baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "k")
        thinkingEndpoint.thinking = .high
        let thinkingTranslator = AISubtitleTranslator(endpoint: thinkingEndpoint, clock: PlaybackASRClock(), metadata: { nil })
        XCTAssertTrue(thinkingTranslator.version.hasSuffix("|think-high"))
        let thinkingBody = try JSONSerialization.jsonObject(with: try thinkingTranslator.makeRequest(batch: AISubtitleTranslator.Batch(items: [], before: [], after: []), metadata: nil).httpBody ?? Data()) as? [String: Any]
        XCTAssertEqual((thinkingBody?["thinking"] as? [String: String])?["type"], "enabled")
        XCTAssertEqual(thinkingBody?["reasoning_effort"] as? String, "high")
        XCTAssertNil(thinkingBody?["temperature"])
        XCTAssertEqual(AISubtitleTranslationProvider.deepSeek.thinkingLevels, [.off, .low, .high, .max])
        // Reading for the translator: the kana the kanji were written from (靴 = くつ).
        XCTAssertTrue(JapaneseReading.hiragana("じゃあ靴")?.contains("くつ") == true, JapaneseReading.hiragana("じゃあ靴") ?? "nil")
        let withTerms: [String: Any] = ["choices": [["message": ["content": "{\"items\":[],\"terms\":[{\"src\":\"Walter\",\"zh\":\"沃尔特\"}]}"]]]]
        XCTAssertEqual(AISubtitleTranslator.parseTerms(try JSONSerialization.data(withJSONObject: withTerms)), ["Walter": "沃尔特"])
        transcript.mergeGlossary(["Walter": "沃尔特"], version: version)
        transcript.mergeGlossary(["Walter": "华特"], version: version)
        XCTAssertEqual(transcript.glossary(version: version)["Walter"], "沃尔特", "the first rendering stays")
        XCTAssertTrue(AISubtitleTranslator.systemPrompt(metadata: nil, glossary: transcript.glossary(version: version)).contains("Walter = 沃尔特"))

        // Cache round trip: a new transcript on the same file sees sentences, coverage and translations.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("asr-cache-test-\(UUID().uuidString).json")
        let stored = PlaybackASRTranscript(cacheURL: url)
        stored.add(start: 10, end: 12, text: "Hello", language: "en")
        stored.addCovered(from: 5, to: 40)
        stored.setTranslations([10_000: "你好"], version: version)
        stored.saveIfDirty()
        let reloaded = PlaybackASRTranscript(cacheURL: url)
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.lead(at: 20) ?? 0, 20, accuracy: 0.01)
        XCTAssertEqual(reloaded.translation(of: 10_000, version: version), "你好")
    }

    func test11FootprintPlateausOverElevenMinutes() throws {
        // 17:38 log: footprint grew to 1315 MB. Eleven minutes of continuous recognition must level off.
        let (harness, probe, runs) = try start(at: 30, stream: 1, fullCache: false)
        defer { finish(harness, probe, runs) }
        var samples: [(Double, Int)] = []
        let started = Date()
        while Date().timeIntervalSince(started) < 660 {
            Thread.sleep(forTimeInterval: 10)
            samples.append((Date().timeIntervalSince(started), PlaybackASRProbe.footprintMB()))
        }
        print("ASRSelfTest footprint " + samples.map { "\(Int($0.0))s=\($0.1)MB" }.joined(separator: " ") + " \(probe.activeTranscript?.sizeSummary ?? "")")
        let reports = runs.all
        XCTAssertFalse(reports.contains { $0.verdict == "FAIL" }, "runs failed: \(reports.map { "\($0.number):\($0.outcome):\($0.reasons)" })")
        let early = samples.filter { $0.0 >= 120 && $0.0 < 300 }.map(\.1).max() ?? 0
        let late = samples.filter { $0.0 >= 480 }.map(\.1).max() ?? 0
        XCTAssertGreaterThan(early, 0)
        XCTAssertLessThanOrEqual(late - early, 40, "footprint keeps growing: 2-5 min max \(early) MB, 8-11 min max \(late) MB")
        XCTAssertGreaterThan(probe.activeTranscript?.count ?? 0, 50, "recognition kept running")
    }

    // MARK: - Helpers

    /// `language` set = the user picked the recognition language, so no run ends early on "language-detected"
    /// (the one-time reload after auto-detect); tests about seeks and track switches need that.
    private func start(at position: Double, stream: Int32, fullCache: Bool, cacheMPVReads: Bool = true, language: String? = nil) throws -> (PlaybackHarness, PlaybackASRProbe, RunCollector) {
        let harness = try PlaybackHarness(fixture: fixture, speed: Self.speed, fullCache: fullCache, cacheMPVReads: cacheMPVReads)
        harness.open(at: position)
        let runs = RunCollector()
        let probe = PlaybackASRProbe(reader: harness.reader, contentLength: fixture.length, audioStreamIndex: stream, audioLanguage: "eng", clock: harness.clock, readTrace: harness.trace, startAt: 0, languageOverride: language, configuration: Self.configuration)
        probe.onRunFinished = { runs.add($0) }
        probe.onFinished = { runs.finish() }
        probe.start()
        return (harness, probe, runs)
    }

    private func finish(_ harness: PlaybackHarness, _ probe: PlaybackASRProbe, _ runs: RunCollector) {
        probe.cancel()
        try? waitUntil(timeout: 30) { runs.isFinished }
        harness.stop()
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { throw NSError(domain: "ASRSelfTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "timed out after \(timeout) s"]) }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private func waitForReports(_ runs: RunCollector, count: Int, timeout: TimeInterval) throws -> [PlaybackASRRunReport] {
        try waitUntil(timeout: timeout) { runs.all.count >= count || runs.isFinished }
        let reports = runs.all
        XCTAssertGreaterThanOrEqual(reports.count, count, "probe ended before \(count) run(s)")
        guard reports.count >= count else { throw NSError(domain: "ASRSelfTest", code: 3) }
        return reports
    }

    private func assertRecognized(_ report: PlaybackASRRunReport, stream: Int32, name: String) throws {
        let score = similarity(report, stream: stream)
        let error = report.start?.errorSeconds
        print("ASRSelfTest \(name) verdict=\(report.verdict) reasons=\(report.reasons) outcome=\(report.outcome) segments=\(report.segments.count) similarity=\(String(format: "%.3f", score)) seekErrorS=\(error.map { String(format: "%.2f", $0) } ?? "nil") method=\(report.start?.method ?? "nil") RTF=\(String(format: "%.3f", report.rtf)) asrRTF=\(String(format: "%.3f", report.asrRTF))")
        XCTAssertEqual(report.verdict, "PASS", "\(name): \(report.reasons)")
        XCTAssertEqual(report.start?.method, "mkv-mpv-read-anchor", name)
        let landing = try XCTUnwrap(error, "\(name): no landing pts")
        XCTAssertLessThanOrEqual(abs(landing), Self.landingToleranceSeconds, "\(name): first audio pts \(report.start?.firstAudioPTS ?? -1) vs target \(report.windowStart)")
        XCTAssertGreaterThanOrEqual(score, Self.similarityThreshold, "\(name): recognised text does not match the spoken text")
    }

    /// Word-level LCS recall of the spoken sentences that lie fully inside the recognised span.
    private func similarity(_ report: PlaybackASRRunReport, stream: Int32) -> Double {
        guard let first = report.firstAudioSeconds else { return 0 }
        let expected = fixture.sentences(stream: stream, from: first + 0.5, to: report.decodedEnd - 1)
        let truthWords = words(expected.map(\.text).joined(separator: " "))
        let heardWords = words(report.segments.map(\.text).joined(separator: " "))
        guard !truthWords.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: heardWords.count + 1)
        for truthWord in truthWords {
            var current = [Int](repeating: 0, count: heardWords.count + 1)
            for (index, heard) in heardWords.enumerated() {
                current[index + 1] = truthWord == heard ? previous[index] + 1 : max(previous[index + 1], current[index])
            }
            previous = current
        }
        return Double(previous[heardWords.count]) / Double(truthWords.count)
    }

    private func words(_ text: String) -> [String] {
        text.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : " " }.joined().split(separator: " ").map(String.init)
    }
}
