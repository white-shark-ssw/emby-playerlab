import Foundation
import QuartzCore

struct SideReaderIOStats {
    var reads = 0
    var bytes: Int64 = 0
    var waits = 0
    var waitSeconds: Double = 0
    var longestWaitSeconds: Double = 0
}

private final class SideReaderDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    func store(_ value: Data?) { lock.lock(); data = value; lock.unlock() }
    func load() -> Data? { lock.lock(); defer { lock.unlock() }; return data }
}

/// Synchronous, cache-only byte access for the side reader. It only ever *waits* on the Session Cache
/// (`readCachedPassively`); it never calls read(), prioritizeSeek/prioritizeOffset or confirmConcretePlaybackByte, so
/// the playback demand scheduler cannot see it (the Aether Build219 failure was a side reader steering the transport).
/// A wait longer than `maxWaitSeconds` ends the run with `timeoutReason`: bytes that are not cached by then are not
/// going to be fetched for playback either.
final class PassiveCacheBytes {
    /// (offset, length, timeout) -> cached bytes, empty Data at end of file, nil if not cached within the timeout.
    /// Production: TransportDataSession.readCachedPassively; tests: a file with simulated cached ranges.
    typealias Reader = @Sendable (Int64, Int, TimeInterval) async -> Data?

    enum Fetch {
        case data(Data)
        case endOfFile
        case abandoned(String)
    }

    let reader: Reader
    let contentLength: Int64
    var maxWaitSeconds: Double
    let abandonCheck: () -> String?
    /// Outcome reported when a wait exceeds `maxWaitSeconds`; the caller names the phase (header, seek landing, decoding).
    var timeoutReason = "cache-wait-timeout"
    private(set) var stats = SideReaderIOStats()
    private(set) var abandonReason: String?
    private(set) var abandonDetail: String?

    init(reader: @escaping Reader, contentLength: Int64, maxWaitSeconds: Double, abandonCheck: @escaping () -> String?) {
        self.reader = reader
        self.contentLength = contentLength
        self.maxWaitSeconds = maxWaitSeconds
        self.abandonCheck = abandonCheck
    }

    /// Clears a timeout so a different candidate can be tried; external abandon reasons are kept.
    func clearTimeout() {
        if abandonReason == timeoutReason { abandonReason = nil; abandonDetail = nil }
    }

    func fetch(offset: Int64, length: Int) -> Fetch {
        guard offset < contentLength else { return .endOfFile }
        if let abandonReason { return .abandoned(abandonReason) }
        let requested = min(length, Int(contentLength - offset))
        var waited = 0.0
        while true {
            if let reason = abandonCheck() {
                abandonReason = reason
                return .abandoned(reason)
            }
            if waited >= maxWaitSeconds {
                abandonReason = timeoutReason
                abandonDetail = "byte=\(offset) waitedS=\(String(format: "%.1f", waited))"
                return .abandoned(timeoutReason)
            }
            let started = CACurrentMediaTime()
            let semaphore = DispatchSemaphore(value: 0)
            let box = SideReaderDataBox()
            let slice = min(1.0, max(0.05, maxWaitSeconds - waited))
            Task { [reader] in
                box.store(await reader(offset, requested, slice))
                semaphore.signal()
            }
            semaphore.wait()
            let elapsed = CACurrentMediaTime() - started
            let data = box.load()
            // A call that blocked (nil = timeout, or data that only arrived after blocking) is cache waiting, not compute.
            if data == nil || elapsed > 0.005 {
                if waited == 0 { stats.waits += 1 }
                waited += elapsed
                stats.waitSeconds += elapsed
                stats.longestWaitSeconds = max(stats.longestWaitSeconds, waited)
            }
            guard let data else { continue }
            guard !data.isEmpty else { return .endOfFile }
            stats.reads += 1
            stats.bytes += Int64(data.count)
            return .data(data)
        }
    }

    /// Exactly `length` bytes (fewer only at end of file); nil when abandoned.
    func fetchExact(offset: Int64, length: Int) -> Data? {
        var result = Data()
        while result.count < length {
            switch fetch(offset: offset + Int64(result.count), length: length - result.count) {
            case .data(let data): result.append(data)
            case .endOfFile: return result
            case .abandoned: return nil
            }
        }
        return result
    }

    struct ClusterHead {
        let offset: Int64
        let timestamp: UInt64
        /// Offset of the next element after this Cluster; nil for an unknown-size (live) Cluster.
        let end: Int64?
    }

    /// Resynchronises to the first Matroska Cluster at or after `start`, the way the demuxer does after lost sync:
    /// Cluster ID 1F43B675, a valid EBML size, then (after an optional CRC-32) the Cluster Timestamp element E7.
    /// Only real cached bytes are inspected; nil if none is found within `limit` bytes (4K remux clusters can be tens of MB)
    /// or the bytes are not cached.
    func findCluster(from start: Int64, limit: Int64 = 64 * 1_048_576) -> ClusterHead? {
        let chunk = 1_048_576
        var position = start
        while position < min(contentLength, start + limit) {
            guard let data = fetchExact(offset: position, length: chunk + 3), data.count >= 4 else { return nil }
            let found: Int? = data.withUnsafeBytes { raw -> Int? in
                let bytes = raw.bindMemory(to: UInt8.self)
                var index = 0
                while index + 3 < bytes.count {
                    if bytes[index] == 0x1F, bytes[index + 1] == 0x43, bytes[index + 2] == 0xB6, bytes[index + 3] == 0x75 { return index }
                    index += 1
                }
                return nil
            }
            if let found {
                let offset = position + Int64(found)
                if let head = clusterHead(at: offset) { return head }
                if abandonReason != nil { return nil }
                position = offset + 1
                continue
            }
            if data.count < chunk + 3 { return nil }
            position += Int64(chunk)
        }
        return nil
    }

    /// Parses a Cluster header at `offset`: ID, EBML size, optional CRC-32, Timestamp.
    func clusterHead(at offset: Int64) -> ClusterHead? {
        guard let data = fetchExact(offset: offset, length: 48), data.count >= 8 else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x1F, bytes[1] == 0x43, bytes[2] == 0xB6, bytes[3] == 0x75 else { return nil }
        var cursor = 4
        guard let sizeLength = Self.vintLength(bytes[cursor]), sizeLength <= 8, bytes.count >= cursor + sizeLength + 2 else { return nil }
        var size = UInt64(bytes[cursor]) & ((UInt64(1) << UInt64(8 - sizeLength)) - 1)
        var allOnes = size == (UInt64(1) << UInt64(8 - sizeLength)) - 1
        for index in 1..<sizeLength {
            size = (size << 8) | UInt64(bytes[cursor + index])
            allOnes = allOnes && bytes[cursor + index] == 0xFF
        }
        cursor += sizeLength
        let headerLength = Int64(cursor)
        if cursor < bytes.count, bytes[cursor] == 0xBF { // CRC-32 child: id BF, size 0x84, 4 bytes
            guard cursor + 6 <= bytes.count, bytes[cursor + 1] == 0x84 else { return nil }
            cursor += 6
        }
        guard cursor + 2 <= bytes.count, bytes[cursor] == 0xE7, Self.vintLength(bytes[cursor + 1]) == 1 else { return nil }
        let length = Int(bytes[cursor + 1] & 0x7F)
        cursor += 2
        guard length >= 1, length <= 8, cursor + length <= bytes.count else { return nil }
        let timestamp = bytes[cursor..<(cursor + length)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let end = allOnes || size > UInt64(contentLength) ? nil : offset + headerLength + Int64(size)
        return ClusterHead(offset: offset, timestamp: timestamp, end: end)
    }

    struct ClusterLocation {
        var cluster: ClusterHead?
        var clusterSeconds: Double?
        var anchorByte: Int64?
        var candidates = 0
        var probes = 0
        var uncachedAnchors = 0
        var walkedClusters = 0
        /// "byte@seconds" (or "byte@uncached") for every probed anchor, in probe order.
        var probeLog: [String] = []
        var failure: String?
    }

    /// Finds the Cluster to start decoding from for media time `target`, using only bytes MPV really read.
    /// Cluster timestamps grow with the byte offset, so the anchors (MPV read positions, any order) are sorted by byte
    /// and binary-searched for the last one whose next Cluster starts no later than the target; from there the reader
    /// walks Cluster by Cluster up to the target. The playback clock at read time is not used: MPV reads up to 90 s
    /// ahead of playback (16:53 log), so it is not the media time of the bytes read. `headerEnd` (first Cluster) is a
    /// candidate like any other; landing more than `maximumBacklog` before the target fails instead of decoding from far back.
    func locateCluster(target: Double, anchors: [Int64], headerEnd: Int64, probeWait: Double, maximumWalk: Int, maximumBacklog: Double, maximumLead: Double, seconds: (UInt64) -> Double) -> ClusterLocation {
        var location = ClusterLocation()
        var seen = Set<Int64>()
        var list = ([headerEnd] + anchors.filter { $0 >= headerEnd }.sorted()).filter { seen.insert($0 / 1_048_576).inserted }
        location.candidates = list.count
        let fullWait = maxWaitSeconds
        let phaseReason = timeoutReason
        maxWaitSeconds = min(fullWait, probeWait)
        defer {
            maxWaitSeconds = fullWait
            timeoutReason = phaseReason
        }
        timeoutReason = "anchor-not-cached"
        var best: (anchor: Int64, head: ClusterHead, seconds: Double)?
        // The earliest Cluster seen after the target: used when nothing usable starts before it (MPV's own seek
        // lands on the keyframe Cluster, which can start a fraction of a second after the playback clock).
        var firstAfter: (anchor: Int64, head: ClusterHead, seconds: Double)?
        var low = 0
        var high = list.count - 1
        // Bounded: each evicted anchor costs up to probeWait, so a mostly evicted trace still gives up in seconds.
        while low <= high, location.probes < 40 {
            let middle = (low + high) / 2
            location.probes += 1
            let anchor = list[middle]
            guard let head = findCluster(from: anchor) else {
                if let abandonReason, abandonReason != timeoutReason { location.failure = abandonReason; return location }
                // Evicted since MPV read it (timeout) or no Cluster within reach: drop it and keep searching.
                if abandonReason == timeoutReason { location.uncachedAnchors += 1 }
                if location.probeLog.count < 24 { location.probeLog.append("\(anchor)@\(abandonReason == nil ? "no-cluster" : "uncached")") }
                clearTimeout()
                list.remove(at: middle)
                high -= 1
                continue
            }
            let headSeconds = seconds(head.timestamp)
            if location.probeLog.count < 24 { location.probeLog.append("\(anchor)@\(String(format: "%.2f", headSeconds))") }
            if headSeconds <= target + 0.5 {
                best = (anchor, head, headSeconds)
                low = middle + 1
            } else {
                if headSeconds < (firstAfter?.seconds ?? .infinity) { firstAfter = (anchor, head, headSeconds) }
                high = middle - 1
            }
        }
        func useFirstAfter() -> Bool {
            guard let after = firstAfter, after.seconds <= target + maximumLead else { return false }
            location.anchorByte = after.anchor
            location.cluster = after.head
            location.clusterSeconds = after.seconds
            location.failure = nil
            return true
        }
        guard var current = best else {
            if useFirstAfter() { return location }
            location.failure = location.uncachedAnchors > 0 ? "seek-landed-outside-cache" : "no-mpv-read-near-window"
            return location
        }
        location.anchorByte = current.anchor
        timeoutReason = "seek-landed-outside-cache"
        while let end = current.head.end, location.walkedClusters < maximumWalk, let next = clusterHead(at: end) {
            let nextSeconds = seconds(next.timestamp)
            guard nextSeconds <= target + 0.5 else { break }
            current = (current.anchor, next, nextSeconds)
            location.walkedClusters += 1
        }
        let walkBlocked = abandonReason == timeoutReason
        if walkBlocked { clearTimeout() }
        if let abandonReason { location.failure = abandonReason; return location }
        // The Cluster before the target sits at the end of an older MPV read run and the gap after it is not cached
        // (17:38 log, drag to 1801 s): start from the first Cluster of MPV's new run instead.
        if walkBlocked, target - current.seconds > maximumLead, useFirstAfter() { return location }
        location.cluster = current.head
        location.clusterSeconds = current.seconds
        if target - current.seconds > maximumBacklog {
            location.failure = location.uncachedAnchors > 0 ? "seek-landed-outside-cache" : "no-mpv-read-near-window"
        }
        return location
    }

    private static func vintLength(_ first: UInt8) -> Int? {
        guard first != 0 else { return nil }
        return first.leadingZeroBitCount + 1
    }
}

#if canImport(Libavformat) && canImport(Libavutil) && canImport(Libavcodec) && canImport(Libswresample)
import Libavcodec
import Libavformat
import Libavutil
import Libswresample

private let sideReaderErrorEOF: Int32 = -541_478_725 // AVERROR_EOF
private let sideReaderErrorExit: Int32 = -1_414_092_869 // AVERROR_EXIT
private let sideReaderErrorAgain: Int32 = -35 // AVERROR(EAGAIN) on Darwin
private let sideReaderNoPTS = Int64.min // AV_NOPTS_VALUE

/// AVIO over `PassiveCacheBytes`. Either the plain file (seekable, offsets from FFmpeg's own read/seek calls), or a
/// sequential splice: the real header bytes [0, headerEnd) followed by the real bytes from a Cluster start onward.
/// The splice lets the Matroska demuxer start at a byte MPV really read without seeking (FFmpeg's byte seek keeps the
/// old parser state and resyncs back to the previously parsed cluster).
private final class SideReaderAVIOState {
    let bytes: PassiveCacheBytes
    let splice: (headerEnd: Int64, clusterStart: Int64)?
    private(set) var offset: Int64 = 0

    init(bytes: PassiveCacheBytes, splice: (headerEnd: Int64, clusterStart: Int64)?) {
        self.bytes = bytes
        self.splice = splice
    }

    var size: Int64 {
        guard let splice else { return bytes.contentLength }
        return splice.headerEnd + (bytes.contentLength - splice.clusterStart)
    }

    /// Real file offset behind the current virtual offset.
    var realOffset: Int64 {
        guard let splice, offset >= splice.headerEnd else { return offset }
        return splice.clusterStart + (offset - splice.headerEnd)
    }

    func read(into buffer: UnsafeMutablePointer<UInt8>, maximumLength: Int32) -> Int32 {
        guard maximumLength > 0 else { return 0 }
        var length = Int(maximumLength)
        if let splice, offset < splice.headerEnd { length = min(length, Int(splice.headerEnd - offset)) }
        switch bytes.fetch(offset: realOffset, length: length) {
        case .data(let data):
            data.withUnsafeBytes { raw in
                if let base = raw.baseAddress { memcpy(buffer, base, data.count) }
            }
            offset += Int64(data.count)
            return Int32(data.count)
        case .endOfFile:
            return sideReaderErrorEOF
        case .abandoned:
            return sideReaderErrorExit
        }
    }

    func seek(to requestedOffset: Int64, whence: Int32) -> Int64 {
        let baseWhence = whence & ~Int32(0x20000) // AVSEEK_FORCE
        if baseWhence == Int32(0x10000) { return size } // AVSEEK_SIZE
        let target: Int64
        switch baseWhence {
        case 0: target = requestedOffset
        case 1: target = offset + requestedOffset
        case 2: target = size + requestedOffset
        default: return -1
        }
        guard target >= 0, target <= size else { return -1 }
        offset = target
        return target
    }
}

private let sideReaderReadCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt8>?, Int32) -> Int32 = { opaque, buffer, size in
    guard let opaque, let buffer else { return sideReaderErrorExit }
    return Unmanaged<SideReaderAVIOState>.fromOpaque(opaque).takeUnretainedValue().read(into: buffer, maximumLength: size)
}

private let sideReaderSeekCallback: @convention(c) (UnsafeMutableRawPointer?, Int64, Int32) -> Int64 = { opaque, offset, whence in
    guard let opaque else { return -1 }
    return Unmanaged<SideReaderAVIOState>.fromOpaque(opaque).takeUnretainedValue().seek(to: offset, whence: whence)
}

/// One opened demuxer over a SideReaderAVIOState.
private final class SideDemuxer {
    let state: SideReaderAVIOState
    private var avioContext: UnsafeMutablePointer<AVIOContext>?
    private(set) var formatContext: UnsafeMutablePointer<AVFormatContext>?

    init(bytes: PassiveCacheBytes, splice: (headerEnd: Int64, clusterStart: Int64)?) throws {
        state = SideReaderAVIOState(bytes: bytes, splice: splice)
        let bufferSize: Int32 = 256 * 1024
        guard let rawBuffer = av_malloc(Int(bufferSize)) else { throw SideReaderError.open("av-malloc-failed") }
        // A splice is read strictly sequentially: no seek callback, so the demuxer treats it as non-seekable and
        // does not chase SeekHead/Cues positions, which do not exist in the spliced view.
        avioContext = avio_alloc_context(rawBuffer.assumingMemoryBound(to: UInt8.self), bufferSize, 0, Unmanaged.passUnretained(state).toOpaque(), sideReaderReadCallback, nil, splice == nil ? sideReaderSeekCallback : nil)
        guard let avio = avioContext else {
            av_free(rawBuffer)
            throw SideReaderError.open("avio-alloc-context-failed")
        }
        formatContext = avformat_alloc_context()
        guard formatContext != nil else { throw SideReaderError.open("avformat-alloc-context-failed") }
        formatContext?.pointee.pb = avio
        formatContext?.pointee.flags |= Int32(0x0080) // AVFMT_FLAG_CUSTOM_IO
        let openStatus = avformat_open_input(&formatContext, nil, nil, nil)
        guard openStatus >= 0, formatContext != nil else {
            formatContext = nil
            throw SideReaderError.open(bytes.abandonReason.map { "abandoned:\($0)" } ?? "avformat-open-input=\(openStatus)")
        }
    }

    deinit {
        if formatContext != nil { avformat_close_input(&formatContext) }
        if avioContext != nil {
            av_freep(&avioContext!.pointee.buffer)
            avio_context_free(&avioContext)
        }
    }

    /// Logical input position after the header parse (Matroska: just past the first Cluster's ID and size).
    var tell: Int64 { formatContext.map { avio_tell($0.pointee.pb) } ?? 0 }
}

/// Demuxes and decodes one audio stream of the playing file into 16 kHz mono Float PCM, using MPVKit's FFmpeg.
/// All other streams are discarded. Single-threaded: create, use and release on the same worker thread.
final class CachedAudioSideReader {
    enum ReadResult {
        case samples([Float], startSeconds: Double)
        case endOfStream
        case abandoned(String)
        case failed(String)
    }

    enum StartResult {
        case ready(SideReaderStartReport)
        case failed(String, SideReaderStartReport)
    }

    /// Accepted distance between the window start and the first audio packet the reader lands on.
    static let maximumLandingLeadSeconds: Double = 2
    static let maximumLandingBacklogSeconds: Double = 30
    /// An anchor whose bytes were evicted costs at most this long before the search moves on.
    static let anchorProbeWaitSeconds: Double = 0.5
    static let maximumClusterWalk = 2_000

    // All stored properties start initialised so a throwing init still runs deinit and frees the FFmpeg contexts.
    private(set) var streamIndex: Int32 = -1
    private(set) var codecName = ""
    private(set) var channels: Int32 = 0
    private(set) var sourceSampleRate: Int32 = 0
    private(set) var formatName = ""
    private(set) var downmix = "default"
    /// Matroska: real offset of the first Cluster, i.e. the end of the header kept in every splice.
    private(set) var headerEnd: Int64 = 0

    let bytes: PassiveCacheBytes
    private var indexDemuxer: SideDemuxer?
    private var activeDemuxer: SideDemuxer?
    private var codecContext: UnsafeMutablePointer<AVCodecContext>?
    private var resampler: OpaquePointer?
    private var packet: UnsafeMutablePointer<AVPacket>?
    private var frame: UnsafeMutablePointer<AVFrame>?
    private var pendingPacket = false
    private var timeBase: Double = 0
    private var startOffsetSeconds: Double = 0
    private var discardBefore: Double?

    var ioStats: SideReaderIOStats { bytes.stats }
    /// Real file offset of the active demuxer's input.
    var byteOffset: Int64 { activeDemuxer?.state.realOffset ?? 0 }
    var isMatroska: Bool { formatName.contains("matroska") }

    init(bytes: PassiveCacheBytes, preferredStreamIndex: Int32?) throws {
        self.bytes = bytes
        bytes.timeoutReason = "header-not-cached"
        let demuxer = try SideDemuxer(bytes: bytes, splice: nil)
        indexDemuxer = demuxer
        activeDemuxer = demuxer
        guard let context = demuxer.formatContext else { throw SideReaderError.open("no-format-context") }
        formatName = context.pointee.iformat.map { String(cString: $0.pointee.name) } ?? ""

        func isAudio(_ index: Int32) -> Bool {
            guard index >= 0, index < Int32(context.pointee.nb_streams), let stream = context.pointee.streams[Int(index)] else { return false }
            return stream.pointee.codecpar.pointee.codec_type == AVMEDIA_TYPE_AUDIO
        }
        var selected = preferredStreamIndex.flatMap { isAudio($0) ? $0 : nil } ?? av_find_best_stream(context, AVMEDIA_TYPE_AUDIO, -1, -1, nil, 0)
        if selected >= 0, context.pointee.streams[Int(selected)]!.pointee.codecpar.pointee.sample_rate <= 0 {
            // Containers without codec parameters in the header need probing; it reads ahead through the same cache-only AVIO.
            let probe = avformat_find_stream_info(context, nil)
            guard probe >= 0 else { throw SideReaderError.open(bytes.abandonReason.map { "abandoned:\($0)" } ?? "find-stream-info=\(probe)") }
            selected = preferredStreamIndex.flatMap { isAudio($0) ? $0 : nil } ?? av_find_best_stream(context, AVMEDIA_TYPE_AUDIO, -1, -1, nil, 0)
        }
        guard selected >= 0, let stream = context.pointee.streams[Int(selected)] else { throw SideReaderError.open("no-audio-stream") }
        streamIndex = selected

        let parameters = stream.pointee.codecpar!
        guard let decoder = avcodec_find_decoder(parameters.pointee.codec_id) else { throw SideReaderError.open("no-decoder codec=\(parameters.pointee.codec_id.rawValue)") }
        codecName = String(cString: decoder.pointee.name)
        codecContext = avcodec_alloc_context3(decoder)
        guard let codec = codecContext else { throw SideReaderError.open("codec-alloc-failed") }
        guard avcodec_parameters_to_context(codec, parameters) >= 0 else { throw SideReaderError.open("codec-parameters-failed") }
        codec.pointee.thread_count = 1
        codec.pointee.pkt_timebase = stream.pointee.time_base
        let codecOpen = avcodec_open2(codec, decoder, nil)
        guard codecOpen >= 0 else { throw SideReaderError.open("codec-open=\(codecOpen) codec=\(codecName)") }
        channels = codec.pointee.ch_layout.nb_channels
        sourceSampleRate = codec.pointee.sample_rate

        let base = stream.pointee.time_base
        timeBase = base.den != 0 ? Double(base.num) / Double(base.den) : 0
        // MPV's time-pos is relative to the container start time; match it so reader seconds compare with playback.
        startOffsetSeconds = context.pointee.start_time != sideReaderNoPTS ? Double(context.pointee.start_time) / 1_000_000 : 0
        packet = av_packet_alloc()
        frame = av_frame_alloc()
        guard packet != nil, frame != nil, timeBase > 0 else { throw SideReaderError.open("packet-frame-alloc-or-timebase") }
        applyDiscard(context)

        if isMatroska {
            // The header parse stops right after reading the first Cluster's ID and size; find that Cluster's start.
            let after = demuxer.tell
            guard let cluster = bytes.findCluster(from: max(0, after - 16), limit: 1_048_576) else {
                throw SideReaderError.open(bytes.abandonReason.map { "abandoned:\($0)" } ?? "first-cluster-not-found after=\(after)")
            }
            headerEnd = cluster.offset
        }
    }

    deinit {
        if resampler != nil { swr_free(&resampler) }
        if frame != nil { av_frame_free(&frame) }
        if packet != nil { av_packet_free(&packet) }
        if codecContext != nil { avcodec_free_context(&codecContext) }
    }

    private func applyDiscard(_ context: UnsafeMutablePointer<AVFormatContext>) {
        for index in 0..<Int(context.pointee.nb_streams) where Int32(index) != streamIndex {
            context.pointee.streams[index]?.pointee.discard = AVDISCARD_ALL
        }
    }

    /// Positions the reader at `seconds` (MPV time-pos). Matroska: start from the newest byte MPV really read whose
    /// Cluster Timestamp is not after the target (resynced to that Cluster), then verify with the first audio packet's
    /// pts. Other containers (MP4 sample tables are complete): container-index seek on the video stream, same check.
    /// Never derives a byte offset from time / duration × size.
    func start(at seconds: Double, anchors: [Int64]) -> StartResult {
        var report = SideReaderStartReport()
        report.target = seconds
        if isMatroska {
            report.method = "mkv-mpv-read-anchor"
            let location = bytes.locateCluster(target: seconds, anchors: anchors, headerEnd: headerEnd, probeWait: Self.anchorProbeWaitSeconds, maximumWalk: Self.maximumClusterWalk, maximumBacklog: Self.maximumLandingBacklogSeconds, maximumLead: Self.maximumLandingLeadSeconds) { [timeBase, startOffsetSeconds] in
                Double($0) * timeBase - startOffsetSeconds
            }
            report.candidates = location.candidates
            report.probes = location.probes
            report.uncachedAnchors = location.uncachedAnchors
            report.walkedClusters = location.walkedClusters
            report.anchorByte = location.anchorByte
            report.clusterByte = location.cluster?.offset
            report.clusterSeconds = location.clusterSeconds
            report.probeLog = location.probeLog
            if let failure = location.failure { return .failed(failure, report) }
            guard let chosen = location.cluster else { return .failed("no-mpv-read-near-window", report) }
            bytes.timeoutReason = "seek-landed-outside-cache"
            do {
                let spliced = try SideDemuxer(bytes: bytes, splice: (headerEnd, chosen.offset))
                guard let context = spliced.formatContext else { return .failed("splice-open-failed", report) }
                applyDiscard(context)
                activeDemuxer = spliced
                indexDemuxer = nil
            } catch {
                return .failed(bytes.abandonReason ?? (error as? SideReaderError)?.reason ?? "splice-open-failed", report)
            }
        } else if seconds > 1, let context = activeDemuxer?.formatContext {
            report.method = "container-index"
            bytes.timeoutReason = "seek-landed-outside-cache"
            let video = av_find_best_stream(context, AVMEDIA_TYPE_VIDEO, -1, -1, nil, 0)
            let seekStream = video >= 0 ? video : streamIndex
            guard let stream = context.pointee.streams[Int(seekStream)], stream.pointee.time_base.num > 0 else { return .failed("seek-stream-missing", report) }
            let base = stream.pointee.time_base
            let target = Int64(((seconds + startOffsetSeconds) * Double(base.den) / Double(base.num)).rounded())
            let status = av_seek_frame(context, seekStream, target, Int32(AVSEEK_FLAG_BACKWARD))
            report.indexEntries = avformat_index_get_entries_count(stream)
            guard status >= 0 else { return .failed(bytes.abandonReason ?? "index-seek-failed", report) }
        } else {
            report.method = "from-start"
            bytes.timeoutReason = "seek-landed-outside-cache"
        }
        if let codec = codecContext { avcodec_flush_buffers(codec) }

        // Verify the landing with the first packet of the selected audio stream; it is kept for decoding.
        guard let context = activeDemuxer?.formatContext, let packet else { return .failed("not-open", report) }
        while true {
            let status = av_read_frame(context, packet)
            guard status >= 0 else { return .failed(bytes.abandonReason ?? "landing-read-failed", report) }
            if packet.pointee.stream_index == streamIndex, packet.pointee.pts != sideReaderNoPTS {
                report.firstAudioPTS = Double(packet.pointee.pts) * timeBase - startOffsetSeconds
                report.firstAudioByte = byteOffset
                pendingPacket = true
                break
            }
            av_packet_unref(packet)
        }
        bytes.timeoutReason = "cache-wait-timeout"
        guard let error = report.errorSeconds else { return .failed("landing-without-pts", report) }
        if error < -Self.maximumLandingLeadSeconds { return .failed("seek-landed-after-window", report) }
        if error > Self.maximumLandingBacklogSeconds { return .failed("seek-landed-too-early", report) }
        discardBefore = seconds
        return .ready(report)
    }

    func next() -> ReadResult {
        guard let context = activeDemuxer?.formatContext, let codec = codecContext, let packet, let frame else { return .failed("not-open") }
        while true {
            if pendingPacket {
                pendingPacket = false
            } else {
                let readStatus = av_read_frame(context, packet)
                if readStatus < 0 {
                    if let reason = bytes.abandonReason { return .abandoned(reason) }
                    return readStatus == sideReaderErrorEOF ? .endOfStream : .failed("read-frame=\(readStatus)")
                }
            }
            defer { av_packet_unref(packet) }
            guard packet.pointee.stream_index == streamIndex else { continue }
            let sendStatus = avcodec_send_packet(codec, packet)
            guard sendStatus >= 0 || sendStatus == sideReaderErrorAgain else { continue }
            var output: [Float] = []
            var outputStart: Double?
            while avcodec_receive_frame(codec, frame) >= 0 {
                defer { av_frame_unref(frame) }
                let timestamp = frame.pointee.best_effort_timestamp != sideReaderNoPTS ? frame.pointee.best_effort_timestamp : frame.pointee.pts
                guard timestamp != sideReaderNoPTS else { continue }
                let frameStart = Double(timestamp) * timeBase - startOffsetSeconds
                if let cutoff = discardBefore {
                    let frameEnd = frameStart + Double(frame.pointee.nb_samples) / Double(max(1, frame.pointee.sample_rate))
                    if frameEnd <= cutoff { continue }
                    discardBefore = nil
                }
                guard let samples = convert(frame) else { return .failed("resample-failed") }
                if outputStart == nil { outputStart = frameStart }
                output.append(contentsOf: samples)
            }
            if let outputStart, !output.isEmpty { return .samples(output, startSeconds: outputStart) }
        }
    }

    private func convert(_ frame: UnsafeMutablePointer<AVFrame>) -> [Float]? {
        if resampler == nil {
            var mono = AVChannelLayout()
            av_channel_layout_default(&mono, 1)
            let status = swr_alloc_set_opts2(&resampler, &mono, AV_SAMPLE_FMT_FLT, 16_000, &frame.pointee.ch_layout, AVSampleFormat(rawValue: frame.pointee.format), frame.pointee.sample_rate, 0, nil)
            guard status >= 0, resampler != nil else { return nil }
            // Film mixes carry dialogue in the front centre; the default mono fold adds L/R (music) at 0.707 each, which
            // buries it. With a centre channel: 2/3 centre + 1/6 each front L/R, surrounds and LFE dropped.
            let inputChannels = Int(frame.pointee.ch_layout.nb_channels)
            let center = av_channel_layout_index_from_channel(&frame.pointee.ch_layout, AV_CHAN_FRONT_CENTER)
            if inputChannels > 2, center >= 0 {
                var matrix = [Double](repeating: 0, count: inputChannels)
                matrix[Int(center)] = 2.0 / 3.0
                for side in [AV_CHAN_FRONT_LEFT, AV_CHAN_FRONT_RIGHT] {
                    let index = av_channel_layout_index_from_channel(&frame.pointee.ch_layout, side)
                    if index >= 0 { matrix[Int(index)] = 1.0 / 6.0 }
                }
                guard swr_set_matrix(resampler, matrix, Int32(inputChannels)) >= 0 else { return nil }
                downmix = "center-weighted(FC=0.67,FL=FR=0.17,others=0)"
            }
            guard swr_init(resampler) >= 0 else { return nil }
        }
        let capacity = swr_get_out_samples(resampler, frame.pointee.nb_samples)
        guard capacity > 0 else { return [] }
        var output = [Float](repeating: 0, count: Int(capacity))
        let channelCount = Int(max(1, frame.pointee.ch_layout.nb_channels))
        let converted: Int32 = output.withUnsafeMutableBufferPointer { buffer in
            var outputPlane: UnsafeMutablePointer<UInt8>? = UnsafeMutableRawPointer(buffer.baseAddress!).assumingMemoryBound(to: UInt8.self)
            return withUnsafePointer(to: &outputPlane) { outputPlanes in
                frame.pointee.extended_data.withMemoryRebound(to: UnsafePointer<UInt8>?.self, capacity: channelCount) { inputPlanes in
                    swr_convert(resampler, outputPlanes, capacity, inputPlanes, frame.pointee.nb_samples)
                }
            }
        }
        guard converted >= 0 else { return nil }
        output.removeSubrange(Int(converted)..<output.count)
        return output
    }
}
#endif

struct SideReaderStartReport {
    var method = "none"
    var target: Double = 0
    var candidates = 0
    var probes = 0
    var probeLog: [String] = []
    var walkedClusters = 0
    /// MPV read these bytes, but they are no longer in the Session Cache.
    var uncachedAnchors = 0
    var anchorByte: Int64?
    var clusterByte: Int64?
    var clusterSeconds: Double?
    var firstAudioPTS: Double?
    var firstAudioByte: Int64?
    var indexEntries: Int32?
    /// target - first audio pts: how far before the window the reader lands (decoded and dropped up to the target).
    var errorSeconds: Double? { firstAudioPTS.map { target - $0 } }

    var summary: String {
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "nil" }
        func byte(_ value: Int64?) -> String { value.map(String.init) ?? "nil" }
        return "method=\(method) target=\(String(format: "%.2f", target)) candidates=\(candidates) probes=\(probes) walkedClusters=\(walkedClusters) uncachedAnchors=\(uncachedAnchors) anchorByte=\(byte(anchorByte)) clusterByte=\(byte(clusterByte)) clusterT=\(seconds(clusterSeconds)) firstAudioPTS=\(seconds(firstAudioPTS)) firstAudioByte=\(byte(firstAudioByte)) indexEntries=\(indexEntries.map { String($0) } ?? "nil") seekErrorS=\(seconds(errorSeconds))"
    }
}

enum SideReaderError: LocalizedError {
    case open(String)
    var reason: String {
        switch self { case .open(let reason): return reason }
    }
    var errorDescription: String? { reason }
}
