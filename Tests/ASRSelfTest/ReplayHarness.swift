import Foundation

/// Replays MPV's real read pattern from a playback log against the side reader's locator.
/// The media is synthesized: Cluster headers (ID, 8-byte size, Timestamp) every `clusterSpacing` bytes, with
/// timestamps interpolated from the case's byte/time points (test data only). Only bytes inside MPV's logged read runs
/// are "cached"; the trace of those reads is fed to a real PlaybackReadTrace, exactly as MPVUnifiedStreamBridge does.
struct ReplayCase: Decodable {
    let name: String
    let source: String
    let contentLength: Int64
    let headerEnd: Int64
    let target: Double
    let reads: [[Int64]]
    let points: [[Double]]
}

/// A playback jump taken from a log, checked against `PlaybackASRJumpDecision` with the coverage the transcript had then.
struct JumpCase: Decodable {
    let name: String
    let source: String
    /// Covered ranges before the jump (other runs, cache).
    let covered: [[Double]]
    /// The running run's [first audio, decoded end]; nil while it was still locating.
    let run: [Double]?
    let runTarget: Double
    let position: Double
    /// "continue" or "restart@<seconds>".
    let expect: String
}

struct ReplayFile: Decodable {
    let log: String
    let cases: [ReplayCase]
    let jumps: [JumpCase]?
}

struct ReplayOutcome {
    let passed: Bool
    let message: String
}

enum ReplayHarness {
    static func runJump(_ jump: JumpCase) -> ReplayOutcome {
        let transcript = PlaybackASRTranscript(cacheURL: nil)
        for range in jump.covered { transcript.addCovered(from: range[0], to: range[1]) }
        if let run = jump.run { transcript.addCovered(from: run[0], to: run[1]) }
        let decision = PlaybackASRJumpDecision.decide(position: jump.position, transcript: transcript, run: jump.run.map { $0[0]...$0[1] }, runTarget: jump.runTarget)
        let got: String
        switch decision {
        case .continueRun: got = "continue"
        case .restart(let at): got = String(format: "restart@%.1f", at)
        }
        let lead = transcript.lead(at: jump.position).map { String(format: "%.1f", $0) } ?? "nil"
        let passed = got == jump.expect
        return ReplayOutcome(passed: passed, message: "\(passed ? "PASS" : "FAIL") jump \(jump.name) position=\(String(format: "%.1f", jump.position)) expect=\(jump.expect) got=\(got) leadAfter=\(lead)s  [\(jump.source)]")
    }

    static let clusterSpacing: Int64 = 1_500_000
    static let maximumErrorSeconds = 5.0

    static func run(_ replay: ReplayCase) -> ReplayOutcome {
        let cached = replay.reads.map { (start: $0[0], end: min(replay.contentLength, $0[1])) }
        let trace = PlaybackReadTrace()
        for range in cached {
            var offset = range.start
            while offset < range.end {
                let next = min(range.end, offset + 262_144)
                trace.noteRead(offset: offset, count: Int(next - offset))
                offset = next
            }
        }
        let points = replay.points.map { (byte: Int64($0[0]), seconds: $0[1]) }.sorted { $0.byte < $1.byte }
        @Sendable func milliseconds(at offset: Int64) -> UInt64 {
            for (left, right) in zip(points, points.dropFirst()) where offset >= left.byte && offset <= right.byte && right.byte > left.byte {
                let seconds = left.seconds + (right.seconds - left.seconds) * Double(offset - left.byte) / Double(right.byte - left.byte)
                return UInt64(max(0, seconds) * 1000)
            }
            return UInt64(max(0, offset < points[0].byte ? 0 : points[points.count - 1].seconds) * 1000)
        }
        let headerEnd = replay.headerEnd
        let length = replay.contentLength
        let spacing = clusterSpacing
        @Sendable func bytes(offset: Int64, count: Int) -> Data {
            var data = Data(count: count)
            // Every Cluster whose 18-byte header overlaps [offset, offset + count).
            var cluster = headerEnd + max(0, (offset - headerEnd - 18) / spacing) * spacing
            while cluster < offset + Int64(count), cluster + 18 <= length {
                var header: [UInt8] = [0x1F, 0x43, 0xB6, 0x75, 0x01]
                let size = UInt64(max(6, min(spacing, length - cluster) - 12))
                for shift in stride(from: 48, through: 0, by: -8) { header.append(UInt8((size >> UInt64(shift)) & 0xFF)) }
                let timestamp = UInt32(clamping: milliseconds(at: cluster))
                header += [0xE7, 0x84, UInt8(timestamp >> 24), UInt8((timestamp >> 16) & 0xFF), UInt8((timestamp >> 8) & 0xFF), UInt8(timestamp & 0xFF)]
                for (index, byte) in header.enumerated() {
                    let position = cluster + Int64(index) - offset
                    if position >= 0, position < Int64(count) { data[Int(position)] = byte }
                }
                cluster += spacing
            }
            return data
        }
        let reader: PassiveCacheBytes.Reader = { offset, maximumLength, timeout in
            guard offset < length else { return Data() }
            if let range = cached.first(where: { $0.start <= offset && offset < $0.end }) {
                return bytes(offset: offset, count: Int(min(Int64(maximumLength), range.end - offset)))
            }
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            return nil
        }
        let passive = PassiveCacheBytes(reader: reader, contentLength: length, maxWaitSeconds: 5, abandonCheck: { nil })
        let started = Date()
        let location = passive.locateCluster(target: replay.target, anchors: trace.recentAnchors(), headerEnd: headerEnd, probeWait: 0.5, maximumWalk: 2_000, maximumBacklog: 30, maximumLead: 2) { Double($0) / 1000 }
        let elapsed = Date().timeIntervalSince(started)
        let landed = location.clusterSeconds.map { String(format: "%.2f", $0) } ?? "nil"
        var problems: [String] = []
        if let failure = location.failure { problems.append("failure=\(failure)") }
        if let seconds = location.clusterSeconds {
            if seconds > replay.target + 2 { problems.append("landed more than 2 s after target") }
            if replay.target - seconds > maximumErrorSeconds { problems.append("landed \(String(format: "%.1f", replay.target - seconds)) s early") }
        } else {
            problems.append("no cluster")
        }
        if let cluster = location.cluster, !cached.contains(where: { $0.start <= cluster.offset && cluster.offset < $0.end }) { problems.append("cluster outside cache") }
        if let cluster = location.cluster, cluster.offset == headerEnd, replay.target > 30 { problems.append("fell back to file head") }
        if elapsed > 10 { problems.append("took \(Int(elapsed)) s") }
        let message = "\(replay.name) target=\(replay.target) landed=\(landed) clusterByte=\(location.cluster.map { String($0.offset) } ?? "nil") anchors=\(trace.recentAnchors().count) candidates=\(location.candidates) probes=\(location.probes) walked=\(location.walkedClusters) uncached=\(location.uncachedAnchors) ms=\(Int(elapsed * 1000)) \(problems.isEmpty ? "PASS" : "FAIL " + problems.joined(separator: ","))"
        return ReplayOutcome(passed: problems.isEmpty, message: message)
    }
}
