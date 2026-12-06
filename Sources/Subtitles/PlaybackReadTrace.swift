import Foundation

/// Byte positions MPV's demuxer really read through the stream bridge (observation only, nothing is requested).
/// The ASR side reader starts from these instead of a container index: Matroska Cues are often incomplete, and a
/// byte position must never be derived from time / duration × size.
final class PlaybackReadTrace: @unchecked Sendable {
    static let anchorSpacingBytes: Int64 = 4 * 1_048_576
    static let capacity = 512

    private let lock = NSLock()
    private var anchors: [Int64] = []
    private var lastAnchor: Int64?
    private var runEnd: Int64 = -1

    func noteRead(offset: Int64, count: Int) {
        guard count > 0 else { return }
        let end = offset + Int64(count)
        lock.lock()
        defer { lock.unlock() }
        if offset != runEnd {
            // Always keep the first read after a jump: MPV lands there from its own seek.
            append(offset)
        } else if let lastAnchor, offset < lastAnchor || offset - lastAnchor >= Self.anchorSpacingBytes {
            append(offset)
        }
        runEnd = end
    }

    private func append(_ offset: Int64) {
        anchors.append(offset)
        if anchors.count > Self.capacity { anchors.removeFirst(anchors.count - Self.capacity) }
        lastAnchor = offset
    }

    /// Newest first.
    func recentAnchors() -> [Int64] {
        lock.lock(); defer { lock.unlock() }
        return anchors.reversed()
    }

    /// End of MPV's latest read run: beyond it, bytes are only cached once MPV reads them. After a seek this is the
    /// new run at once; a short tail lookup (Cues) briefly reports the file end, which disables the limit, not the reader.
    var frontier: Int64? {
        lock.lock(); defer { lock.unlock() }
        return runEnd >= 0 ? runEnd : nil
    }
}
