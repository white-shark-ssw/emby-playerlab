import Foundation
import QuartzCore

struct SideReaderIOStats {
    var reads = 0
    var bytes: Int64 = 0
    var waits = 0
    var waitSeconds: Double = 0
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

private final class SideReaderDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    func store(_ value: Data?) { lock.lock(); data = value; lock.unlock() }
    func load() -> Data? { lock.lock(); defer { lock.unlock() }; return data }
}

/// AVIO over the playback Session Cache that only ever *waits* for bytes. Offsets come solely from FFmpeg's own
/// read/seek calls; it never calls read(), prioritizeSeek/prioritizeOffset or confirmConcretePlaybackByte, so the
/// playback demand scheduler cannot see it (the Aether Build219 failure was a side reader steering the transport).
private final class SideReaderAVIOState: @unchecked Sendable {
    let session: TransportDataSession
    let contentLength: Int64
    /// Polled while waiting: returns a reason when the wait must end (stop, playback jumped or overtook the reader).
    let abandonCheck: () -> String?
    private(set) var offset: Int64 = 0
    private(set) var stats = SideReaderIOStats()
    private(set) var abandonReason: String?

    init(session: TransportDataSession, contentLength: Int64, abandonCheck: @escaping () -> String?) {
        self.session = session
        self.contentLength = contentLength
        self.abandonCheck = abandonCheck
    }

    func read(into buffer: UnsafeMutablePointer<UInt8>, maximumLength: Int32) -> Int32 {
        guard maximumLength > 0 else { return 0 }
        guard offset < contentLength else { return sideReaderErrorEOF }
        let requested = min(Int(maximumLength), Int(contentLength - offset))
        var waited = false
        while true {
            if let reason = abandonCheck() {
                abandonReason = reason
                return sideReaderErrorExit
            }
            let started = CACurrentMediaTime()
            let semaphore = DispatchSemaphore(value: 0)
            let box = SideReaderDataBox()
            let current = offset
            Task { [session] in
                box.store(await session.readCachedPassively(offset: current, length: requested, timeout: 1.0))
                semaphore.signal()
            }
            semaphore.wait()
            let elapsed = CACurrentMediaTime() - started
            let data = box.load()
            // A call that blocked (nil = 1 s timeout, or data that only arrived after blocking) is cache waiting, not compute.
            if data == nil || elapsed > 0.005 {
                stats.waitSeconds += elapsed
                if !waited { stats.waits += 1; waited = true }
            }
            guard let data else { continue }
            guard !data.isEmpty else { return sideReaderErrorEOF }
            data.withUnsafeBytes { raw in
                if let base = raw.baseAddress { memcpy(buffer, base, data.count) }
            }
            offset += Int64(data.count)
            stats.reads += 1
            stats.bytes += Int64(data.count)
            return Int32(data.count)
        }
    }

    func seek(to requestedOffset: Int64, whence: Int32) -> Int64 {
        let baseWhence = whence & ~Int32(0x20000) // AVSEEK_FORCE
        if baseWhence == Int32(0x10000) { return contentLength } // AVSEEK_SIZE
        let target: Int64
        switch baseWhence {
        case 0: target = requestedOffset
        case 1: target = offset + requestedOffset
        case 2: target = contentLength + requestedOffset
        default: return -1
        }
        guard target >= 0, target <= contentLength else { return -1 }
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

/// Demuxes and decodes one audio stream of the playing file into 16 kHz mono Float PCM, using MPVKit's FFmpeg.
/// All other streams are discarded. Single-threaded: create, use and release on the same worker thread.
final class CachedAudioSideReader {
    enum ReadResult {
        case samples([Float], startSeconds: Double)
        case endOfStream
        case abandoned(String)
        case failed(String)
    }

    // All stored properties start initialised so a throwing init still runs deinit and frees the FFmpeg contexts.
    private(set) var streamIndex: Int32 = -1
    private(set) var codecName = ""
    private(set) var channels: Int32 = 0
    private(set) var sourceSampleRate: Int32 = 0
    /// Stream whose container index drives seeks: the video track (MKV Cues usually index only video), else the audio track.
    private(set) var seekStreamIndex: Int32 = -1
    private(set) var downmix = "default"

    private let state: SideReaderAVIOState
    private var avioContext: UnsafeMutablePointer<AVIOContext>?
    private var formatContext: UnsafeMutablePointer<AVFormatContext>?
    private var codecContext: UnsafeMutablePointer<AVCodecContext>?
    private var resampler: OpaquePointer?
    private var packet: UnsafeMutablePointer<AVPacket>?
    private var frame: UnsafeMutablePointer<AVFrame>?
    private var timeBase: Double = 0
    private var startOffsetSeconds: Double = 0
    private var discardBefore: Double?

    var ioStats: SideReaderIOStats { state.stats }
    var byteOffset: Int64 { state.offset }

    init(session: TransportDataSession, contentLength: Int64, preferredStreamIndex: Int32?, abandonCheck: @escaping () -> String?) throws {
        guard contentLength > 0 else { throw SideReaderError.open("invalid-content-length") }
        state = SideReaderAVIOState(session: session, contentLength: contentLength, abandonCheck: abandonCheck)
        let bufferSize: Int32 = 256 * 1024
        guard let rawBuffer = av_malloc(Int(bufferSize)) else { throw SideReaderError.open("av-malloc-failed") }
        avioContext = avio_alloc_context(rawBuffer.assumingMemoryBound(to: UInt8.self), bufferSize, 0, Unmanaged.passUnretained(state).toOpaque(), sideReaderReadCallback, nil, sideReaderSeekCallback)
        guard let avio = avioContext else {
            av_free(rawBuffer)
            throw SideReaderError.open("avio-alloc-context-failed")
        }
        formatContext = avformat_alloc_context()
        guard formatContext != nil else { throw SideReaderError.open("avformat-alloc-context-failed") }
        formatContext?.pointee.pb = avio
        formatContext?.pointee.flags |= Int32(0x0080) // AVFMT_FLAG_CUSTOM_IO
        let openStatus = avformat_open_input(&formatContext, nil, nil, nil)
        guard openStatus >= 0, let context = formatContext else {
            formatContext = nil
            throw SideReaderError.open(state.abandonReason.map { "abandoned:\($0)" } ?? "avformat-open-input=\(openStatus)")
        }

        func isAudio(_ index: Int32) -> Bool {
            guard index >= 0, index < Int32(context.pointee.nb_streams), let stream = context.pointee.streams[Int(index)] else { return false }
            return stream.pointee.codecpar.pointee.codec_type == AVMEDIA_TYPE_AUDIO
        }
        var selected = preferredStreamIndex.flatMap { isAudio($0) ? $0 : nil } ?? av_find_best_stream(context, AVMEDIA_TYPE_AUDIO, -1, -1, nil, 0)
        if selected >= 0, context.pointee.streams[Int(selected)]!.pointee.codecpar.pointee.sample_rate <= 0 {
            // Containers without codec parameters in the header need probing; it reads ahead through the same cache-only AVIO.
            let probe = avformat_find_stream_info(context, nil)
            guard probe >= 0 else { throw SideReaderError.open(state.abandonReason.map { "abandoned:\($0)" } ?? "find-stream-info=\(probe)") }
            selected = preferredStreamIndex.flatMap { isAudio($0) ? $0 : nil } ?? av_find_best_stream(context, AVMEDIA_TYPE_AUDIO, -1, -1, nil, 0)
        }
        guard selected >= 0, let stream = context.pointee.streams[Int(selected)] else { throw SideReaderError.open("no-audio-stream") }
        streamIndex = selected
        let video = av_find_best_stream(context, AVMEDIA_TYPE_VIDEO, -1, -1, nil, 0)
        seekStreamIndex = video >= 0 ? video : selected
        for index in 0..<Int(context.pointee.nb_streams) where Int32(index) != selected {
            context.pointee.streams[index]?.pointee.discard = AVDISCARD_ALL
        }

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
    }

    deinit {
        if resampler != nil { swr_free(&resampler) }
        if frame != nil { av_frame_free(&frame) }
        if packet != nil { av_packet_free(&packet) }
        if codecContext != nil { avcodec_free_context(&codecContext) }
        if formatContext != nil { avformat_close_input(&formatContext) }
        if avioContext != nil {
            av_freep(&avioContext!.pointee.buffer)
            avio_context_free(&avioContext)
        }
    }

    /// Seeks through the container index of `seekStreamIndex`; FFmpeg derives the byte offset (MKV: Cues read from the
    /// cached file tail). Never `-1`/default stream: with every other stream discarded FFmpeg picks the audio track,
    /// which MKV Cues usually do not index, and falls back to reading forward from the first cluster (Build386 bug).
    func seek(to seconds: Double) -> (status: Int32, indexEntries: Int32) {
        guard let context = formatContext, let codec = codecContext, let stream = context.pointee.streams[Int(seekStreamIndex)] else { return (-1, 0) }
        let base = stream.pointee.time_base
        guard base.num > 0, base.den > 0 else { return (-1, 0) }
        let target = Int64(((seconds + startOffsetSeconds) * Double(base.den) / Double(base.num)).rounded())
        let status = av_seek_frame(context, seekStreamIndex, target, Int32(AVSEEK_FLAG_BACKWARD))
        avcodec_flush_buffers(codec)
        if status >= 0 { discardBefore = seconds }
        return (status, avformat_index_get_entries_count(stream))
    }

    func next() -> ReadResult {
        guard let context = formatContext, let codec = codecContext, let packet, let frame else { return .failed("not-open") }
        while true {
            let readStatus = av_read_frame(context, packet)
            if readStatus < 0 {
                if let reason = state.abandonReason { return .abandoned(reason) }
                return readStatus == sideReaderErrorEOF ? .endOfStream : .failed("read-frame=\(readStatus)")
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

enum SideReaderError: LocalizedError {
    case open(String)
    var errorDescription: String? {
        switch self { case .open(let reason): return reason }
    }
}
#endif
