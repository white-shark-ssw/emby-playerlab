import SwiftUI

/// What the AI-subtitle debug overlay shows. Written only on the main queue by MPVPlayerEngine from the probe's status
/// events; the probe and its lifecycle stay with the engine, this only mirrors them for the screen.
final class AISubtitleLiveStatus: ObservableObject {
    static let shared = AISubtitleLiveStatus()

    @Published private(set) var active = false
    @Published private(set) var phase = ""
    @Published private(set) var detail: String?
    @Published private(set) var failure: String?
    @Published private(set) var segments: [PlaybackASRSegment] = []
    private(set) var clock: PlaybackASRClock?

    func begin(clock: PlaybackASRClock) {
        self.clock = clock
        active = true
        phase = "AI 字幕：准备中"
        detail = nil
        failure = nil
        segments = []
    }

    func end() {
        active = false
        clock = nil
        segments = []
    }

    func apply(_ event: PlaybackASRStatusEvent) {
        guard active else { return }
        switch event {
        case .settling:
            phase = "AI 字幕：等待播放稳定"
            detail = nil
        case .loadingModel:
            phase = "AI 字幕：加载识别模型"
            detail = nil
        case .locating(let target):
            phase = "AI 字幕：定位到 \(Self.clockText(target))"
            detail = nil
        case .recognizing(let count, let lead):
            failure = nil
            phase = "AI 字幕：识别中"
            detail = "已识别 \(count) 句" + (lead.map { String(format: " · 领先 %.0f 秒", $0) } ?? "")
        case .segment(let segment):
            segments.append(segment)
            if segments.count > 40 { segments.removeFirst(segments.count - 40) }
        case .failed(let reason, let retry):
            failure = "\(Self.label(reason))：\(reason)" + (retry.map { String(format: "（%.0f 秒后自动重试）", $0) } ?? "")
        case .stopped(let reason):
            phase = "AI 字幕：已停止"
            detail = nil
            failure = "\(Self.label(reason))：\(reason)"
        }
    }

    /// The recognised sentence that covers `position`, kept on screen a little past its end.
    func caption(at position: Double) -> String? {
        segments.last { $0.start - 0.2 <= position && position <= $0.end + 1.5 && !$0.text.isEmpty }?.text
    }

    static func clockText(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) : String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func label(_ reason: String) -> String {
        switch reason {
        case "no-mpv-read-near-window", "seek-landed-outside-cache", "seek-landed-after-window", "seek-landed-too-early", "anchor-not-cached", "no-cached-anchor-before-window", "splice-open-failed", "landing-read-failed", "landing-without-pts":
            return "定位失败"
        case "cache-wait-timeout": return "读取缓存超时"
        case "behind-playback": return "识别跟不上播放"
        case "low-memory": return "内存不足"
        case "model-not-downloaded": return "模型未下载"
        case "recognizer-load-failed", "vad-failed": return "模型加载失败"
        case "end-of-stream": return "已到片尾"
        default: return reason.hasPrefix("open-failed") || reason == "header-not-cached" ? "打开失败" : "失败"
        }
    }
}

/// Debug overlay on the player: phase line, red failure reason, and the recognised text as a subtitle.
struct AISubtitleOverlay: View {
    @ObservedObject private var status = AISubtitleLiveStatus.shared
    @AppStorage(AISubtitleSettings.validationEnabledKey) private var validationEnabled = false
    @AppStorage(AISubtitleSettings.overlayEnabledKey) private var overlayEnabled = true

    var body: some View {
        if validationEnabled, overlayEnabled, status.active {
            ZStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.phase).foregroundColor(.white)
                    if let detail = status.detail { Text(detail).foregroundColor(.white.opacity(0.85)) }
                    if let failure = status.failure {
                        Text(failure).foregroundColor(Color(red: 1, green: 0.35, blue: 0.35))
                        Text("可以停止测试，导出播放日志发给我").foregroundColor(.white.opacity(0.75))
                    }
                }
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.55))
                .cornerRadius(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 56)
                .padding(.leading, 12)

                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    if let text = status.clock.flatMap({ status.caption(at: $0.snapshot.position) }) {
                        Text(text)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .shadow(color: .black, radius: 2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.35))
                            .cornerRadius(4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 64)
                            .padding(.horizontal, 24)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}
