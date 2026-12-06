import SwiftUI

/// What the AI-subtitle debug overlay shows. Written only on the main queue by MPVPlayerEngine from the probe's status
/// events; the probe and its lifecycle stay with the engine, this only mirrors them for the screen.
final class AISubtitleLiveStatus: ObservableObject {
    static let shared = AISubtitleLiveStatus()

    @Published private(set) var active = false
    @Published private(set) var phase = ""
    @Published private(set) var detail: String?
    @Published private(set) var failure: String?
    @Published private(set) var transcript: PlaybackASRTranscript?
    @Published private(set) var translationVersion: String?
    @Published private(set) var translationDetail: String?
    @Published private(set) var translationFailure: String?
    private(set) var clock: PlaybackASRClock?

    func begin(clock: PlaybackASRClock) {
        self.clock = clock
        active = true
        phase = "AI 字幕：准备中"
        detail = nil
        failure = nil
        transcript = nil
        translationVersion = nil
        translationDetail = nil
        translationFailure = nil
    }

    func end() {
        active = false
        clock = nil
        transcript = nil
    }

    func setTranslation(version: String?, failure: String?) {
        translationVersion = version
        translationFailure = failure
        translationDetail = version == nil ? nil : "翻译：等待句子"
    }

    func applyTranslation(_ event: AISubtitleTranslator.Event) {
        guard active else { return }
        switch event {
        case .translated(_, let total, let usage):
            translationFailure = nil
            translationDetail = "翻译：已译 \(total) 句 · 本次 \(usage.prompt + usage.completion) tokens"
        case .failed(let message):
            translationFailure = "翻译失败：\(message)（稍后自动重试）"
        }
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
        case .segment:
            break
        case .transcript(let value):
            transcript = value
        case .covered(let lead):
            failure = nil
            phase = "AI 字幕：已识别（缓存）"
            detail = "共 \(transcript?.count ?? 0) 句" + String(format: " · 领先 %.0f 秒", lead)
        case .failed(let reason, let retry):
            failure = "\(Self.label(reason))：\(reason)" + (retry.map { String(format: "（%.0f 秒后自动重试）", $0) } ?? "")
        case .stopped(let reason):
            phase = "AI 字幕：已停止"
            detail = nil
            failure = "\(Self.label(reason))：\(reason)"
        }
    }

    /// The sentence on screen at `position` in the chosen mode: (main line, secondary line).
    func caption(at position: Double, mode: AISubtitleSettings.DisplayMode) -> (String, String?)? {
        guard let transcript, let segment = transcript.segment(at: position) else { return nil }
        let zh = translationVersion.flatMap { transcript.translation(of: segment.id, version: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        switch mode {
        case .original: return (segment.text, nil)
        case .chinese: return (zh ?? segment.text, nil)
        case .bilingual: return zh.map { ($0, segment.text) } ?? (segment.text, nil)
        }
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

/// AI subtitles on the player: the captions (self-drawn, option B) and, with 屏幕调试信息 on, the phase line and red
/// failure reasons.
struct AISubtitleOverlay: View {
    @ObservedObject private var status = AISubtitleLiveStatus.shared
    @AppStorage(AISubtitleSettings.overlayEnabledKey) private var overlayEnabled = true
    @AppStorage(AISubtitleSettings.displayModeKey) private var modeRaw = AISubtitleSettings.DisplayMode.bilingual.rawValue
    @AppStorage(AISubtitleSettings.renderThroughMPVKey) private var renderThroughMPV = false

    private var mode: AISubtitleSettings.DisplayMode { AISubtitleSettings.DisplayMode(rawValue: modeRaw) ?? .bilingual }

    var body: some View {
        if status.active {
            ZStack {
                if overlayEnabled {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(status.phase).foregroundColor(.white)
                        if let detail = status.detail { Text(detail).foregroundColor(.white.opacity(0.85)) }
                        if let detail = status.translationDetail { Text(detail).foregroundColor(.white.opacity(0.85)) }
                        if let failure = status.failure {
                            Text(failure).foregroundColor(Color(red: 1, green: 0.35, blue: 0.35))
                        }
                        if let failure = status.translationFailure {
                            Text(failure).foregroundColor(Color(red: 1, green: 0.35, blue: 0.35))
                        }
                        if status.failure != nil || status.translationFailure != nil {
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
                }

                if !renderThroughMPV {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        if let caption = status.clock.flatMap({ status.caption(at: $0.snapshot.position, mode: mode) }) {
                            VStack(spacing: 2) {
                                Text(caption.0)
                                    .font(.system(size: 19, weight: .semibold))
                                if let second = caption.1 {
                                    Text(second)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(.white.opacity(0.85))
                                }
                            }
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
            }
            .allowsHitTesting(false)
        }
    }
}
