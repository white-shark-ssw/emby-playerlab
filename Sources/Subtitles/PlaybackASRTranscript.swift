import Foundation

/// Everything recognised (and translated) for one audio track of one media source: sentences, the media-time ranges
/// already decoded ("coverage"), and translations per translator version. Survives seeks and is the on-disk cache.
/// Thread-safe: the ASR worker, the translator and the overlay all use it.
final class PlaybackASRTranscript: @unchecked Sendable {
    struct Segment: Codable, Equatable {
        /// Start in milliseconds; stable across runs and cache reloads.
        let id: Int
        let start: Double
        let end: Double
        let text: String
        let language: String
        /// Other recognizers' readings of the same audio where they differ (cross-check for the translator).
        var alts: [String]? = nil
    }

    private struct Stored: Codable {
        var version = 1
        var segments: [Segment]
        var covered: [[Double]]
        var translations: [String: [String: String]]
        var endSeconds: Double?
        var detectedLanguage: String?
        var glossaries: [String: [String: String]]?
    }

    /// Two decoded ranges closer than this are one covered range (VAD/packet edges are not exact).
    static let joinToleranceSeconds = 1.0

    let cacheURL: URL?
    private let lock = NSLock()
    private var segments: [Segment] = []
    private var covered: [ClosedRange<Double>] = []
    private var translations: [String: [Int: String]] = [:]
    private var dirty = false
    private var endSeconds: Double?
    private var detected: String?
    private var glossaries: [String: [String: String]] = [:]
    private var languageSeconds: [String: Double] = [:]
    private var languageVotes = 0
    private var revisionValue = 0

    init(cacheURL: URL?) {
        self.cacheURL = cacheURL
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL), let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        segments = stored.segments.sorted { $0.start < $1.start }
        endSeconds = stored.endSeconds
        detected = stored.detectedLanguage
        glossaries = stored.glossaries ?? [:]
        covered = stored.covered.compactMap { $0.count == 2 && $0[0] <= $0[1] ? $0[0]...$0[1] : nil }
        for (version, map) in stored.translations {
            translations[version] = Dictionary(uniqueKeysWithValues: map.compactMap { key, value in Int(key).map { ($0, value) } })
        }
    }

    // MARK: Coverage

    func addCovered(from start: Double, to end: Double) {
        guard end > start else { return }
        lock.lock(); defer { lock.unlock() }
        var merged = start...end
        var kept: [ClosedRange<Double>] = []
        for range in covered {
            if range.upperBound + Self.joinToleranceSeconds < merged.lowerBound || range.lowerBound > merged.upperBound + Self.joinToleranceSeconds {
                kept.append(range)
            } else {
                merged = min(range.lowerBound, merged.lowerBound)...max(range.upperBound, merged.upperBound)
            }
        }
        kept.append(merged)
        covered = kept.sorted { $0.lowerBound < $1.lowerBound }
        dirty = true
    }

    /// Media time where the audio track ended (end of stream reached once).
    var mediaEnd: Double? {
        lock.lock(); defer { lock.unlock() }
        return endSeconds
    }

    func setMediaEnd(_ seconds: Double) {
        lock.lock(); endSeconds = seconds; dirty = true; lock.unlock()
    }

    // MARK: Language

    /// The spoken language decided from auto-detected sentences (kept in the cache, so a replay skips detection).
    var detectedLanguage: String? {
        lock.lock(); defer { lock.unlock() }
        return detected
    }

    /// Sentences needed before the language is decided, and the share of speech time the winner needs.
    static let detectionMinimumVotes = 6
    static let detectionShare = 0.7

    /// Feeds one auto-detected sentence; returns the language once it is decided. Track tags are often wrong
    /// (12-07 log: a Japanese film tagged eng, forced to English → nonsense), so the tag only breaks a near tie.
    func noteDetectedLanguage(_ raw: String, seconds: Double, trackTag: String?) -> String? {
        let code = raw.trimmingCharacters(in: CharacterSet(charactersIn: "<|>")).lowercased()
        guard ["zh", "en", "ja", "ko", "yue"].contains(code), seconds >= 1 else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let detected { return detected }
        languageSeconds[code, default: 0] += seconds
        languageVotes += 1
        guard languageVotes >= Self.detectionMinimumVotes else { return nil }
        let total = languageSeconds.values.reduce(0, +)
        let ranked = languageSeconds.sorted { $0.value > $1.value }
        if let tag = trackTag, (languageSeconds[tag] ?? 0) / total >= 0.5 {
            detected = tag
        } else if ranked[0].value / total >= Self.detectionShare || languageVotes >= 20 && ranked[0].value / total >= 0.5 {
            detected = ranked[0].key
        }
        if detected != nil { dirty = true }
        return detected
    }

    /// Bumped on every new sentence or translation; display paths compare it to skip work.
    var revision: Int {
        lock.lock(); defer { lock.unlock() }
        return revisionValue
    }

    /// The covered range that contains `time` (with the join tolerance at its end).
    func coveredRange(containing time: Double) -> ClosedRange<Double>? {
        lock.lock(); defer { lock.unlock() }
        return covered.first { $0.lowerBound - 0.01 <= time && time <= $0.upperBound + Self.joinToleranceSeconds }
    }

    var coveredRanges: [ClosedRange<Double>] {
        lock.lock(); defer { lock.unlock() }
        return covered
    }

    /// Recognised-ahead seconds at `position`: end of the covered range that contains it, minus the position.
    func lead(at position: Double) -> Double? {
        coveredRange(containing: position).map { $0.upperBound - position }
    }

    // MARK: Sentences

    /// Adds a recognised sentence; a sentence already present at the same start (re-decoded edge) is kept once.
    @discardableResult
    func add(start: Double, end: Double, text: String, language: String, alts: [String]? = nil) -> Segment? {
        let segment = Segment(id: Int((start * 1000).rounded()), start: start, end: end, text: text, language: language, alts: alts)
        lock.lock(); defer { lock.unlock() }
        if segments.contains(where: { abs($0.start - start) < 0.3 || ($0.start <= start && end <= $0.end) }) { return nil }
        let index = segments.firstIndex { $0.start > start } ?? segments.count
        segments.insert(segment, at: index)
        dirty = true
        revisionValue += 1
        return segment
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return segments.count
    }

    /// All sentences in time order.
    var allSegments: [Segment] {
        lock.lock(); defer { lock.unlock() }
        return segments
    }

    /// Sentences overlapping [from, to], in time order.
    func segments(from: Double, to: Double) -> [Segment] {
        lock.lock(); defer { lock.unlock() }
        return segments.filter { $0.end >= from && $0.start <= to }
    }

    /// The sentence on screen at `position` (kept a little past its end).
    func segment(at position: Double) -> Segment? {
        lock.lock(); defer { lock.unlock() }
        return segments.last { $0.start - 0.2 <= position && position <= $0.end + 1.5 }
    }

    // MARK: Translations

    func translation(of id: Int, version: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return translations[version]?[id]
    }

    func setTranslations(_ map: [Int: String], version: String) {
        guard !map.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        translations[version, default: [:]].merge(map) { _, new in new }
        dirty = true
        revisionValue += 1
    }

    /// Names and terms the translator settled on for this title (source spelling → Chinese), per translator version.
    static let glossaryLimit = 80

    func glossary(version: String) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return glossaries[version] ?? [:]
    }

    func mergeGlossary(_ terms: [String: String], version: String) {
        lock.lock(); defer { lock.unlock() }
        var current = glossaries[version] ?? [:]
        // Earlier choices win: the point is a stable rendering across the film.
        for (source, zh) in terms where current[source] == nil && current.count < Self.glossaryLimit { current[source] = zh }
        glossaries[version] = current
        dirty = true
    }

    func translatedCount(version: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return translations[version]?.count ?? 0
    }

    // MARK: Cache

    /// Writes the cache file if anything changed since the last save.
    func saveIfDirty() {
        guard let cacheURL else { return }
        lock.lock()
        guard dirty else { lock.unlock(); return }
        let stored = Stored(segments: segments, covered: covered.map { [$0.lowerBound, $0.upperBound] }, translations: translations.mapValues { Dictionary(uniqueKeysWithValues: $0.map { (String($0.key), $0.value) }) }, endSeconds: endSeconds, detectedLanguage: detected, glossaries: glossaries)
        dirty = false
        lock.unlock()
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(stored).write(to: cacheURL, options: .atomic)
        } catch {
            DiagnosticsLogger.shared.playback("PlaybackASR", "cache-save-failed error=\(error.localizedDescription)")
        }
    }

    /// Sizes for the periodic memory log (to confirm nothing here grows without bound).
    var sizeSummary: String {
        lock.lock(); defer { lock.unlock() }
        return "segments=\(segments.count) covered=\(covered.count) translated=\(translations.values.reduce(0) { $0 + $1.count })"
    }

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("OnePlayer/AISubtitles", isDirectory: true)
    }

    static func cacheURL(itemId: String, mediaSourceId: String, audioStreamIndex: Int32, modelId: String, language: String) -> URL {
        let key = "\(itemId)|\(mediaSourceId)|a\(audioStreamIndex)|\(modelId)|\(language)"
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? String($0) : "_" }.joined()
        return cacheDirectory.appendingPathComponent("\(safe).json")
    }

    /// Total size of the on-disk transcript cache (cache management page).
    static func cacheUsageBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Deletes every cached transcript; a transcript open in a running player keeps its sentences in memory.
    static func clearCache() throws {
        guard FileManager.default.fileExists(atPath: cacheDirectory.path) else { return }
        try FileManager.default.removeItem(at: cacheDirectory)
    }
}

/// What to do when playback jumps while a run is decoding (user drag, chapter skip).
enum PlaybackASRJumpDecision: Equatable {
    /// The new position is inside the range the current run is extending: keep decoding, nothing is lost.
    case continueRun
    /// Start a new run at this media time (the new position, or the end of an older covered range it falls into).
    case restart(at: Double)

    /// - Parameters:
    ///   - run: media range the running run has decoded (first audio ... decoded end); nil before its first audio.
    ///   - runTarget: where the running run is locating to (used before its first audio).
    static func decide(position: Double, transcript: PlaybackASRTranscript, run: ClosedRange<Double>?, runTarget: Double) -> PlaybackASRJumpDecision {
        let tolerance = PlaybackASRTranscript.joinToleranceSeconds
        // Inside what this run decoded (forwards or backwards): the run keeps going; lead = its frontier - position.
        if let run, run.lowerBound - tolerance <= position, position <= run.upperBound + tolerance { return .continueRun }
        if let range = transcript.coveredRange(containing: position) {
            // An older range this run continues (it started at that range's frontier): same as inside the run.
            if let run, range.lowerBound - tolerance <= run.lowerBound, run.lowerBound <= range.upperBound + tolerance { return .continueRun }
            let next = max(position, range.upperBound)
            if run == nil, abs(next - runTarget) <= 2 { return .continueRun }
            return .restart(at: next)
        }
        if run == nil, abs(position - runTarget) <= 2 { return .continueRun }
        return .restart(at: position)
    }
}

extension String {
    /// True when the text has no letters or digits (only punctuation, symbols or whitespace), e.g. "。" or ".".
    var isPunctuationOnly: Bool {
        !unicodeScalars.contains { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
    }

    /// Letters and digits only: two recognizers' readings compare equal when they differ only in punctuation/spacing.
    var speechCore: String {
        String(String.UnicodeScalarView(unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }))
    }
}
