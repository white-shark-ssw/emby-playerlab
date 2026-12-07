import Foundation
import SwiftUI
import UIKit

struct PlayerFloatingPanelOverlay: View {
    let panel: PlayerControlPanel
    let source: ResolvedPlaybackSource
    let currentRate: Double
    let onRateSelected: (Double) -> Void
    let adjustmentValue: (MPVAdjustableProperty) -> Double?
    let onAdjustmentChanged: (MPVAdjustableProperty, Double) -> Void
    let aiActions: AISubtitlePanelActions?
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismiss)

                switch panel {
                case .info:
                    PlayerPlaybackInfoFloatingPanel(source: source)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, floatingHorizontalInset(width: geometry.size.width))
                        .padding(.bottom, 40)
                case .speed:
                    PlayerSpeedFloatingPanel(currentRate: currentRate, onSelect: { rate in
                        onRateSelected(rate)
                        onDismiss()
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, Self.trailingPanelInset)
                    .padding(.bottom, 40)
                case .audioDelay:
                    PlayerAudioDelayFloatingPanel(read: adjustmentValue, write: onAdjustmentChanged)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .padding(.trailing, Self.trailingPanelInset)
                case .subtitleSettings:
                    PlayerSubtitleSettingsFloatingPanel(read: adjustmentValue, write: onAdjustmentChanged, aiActions: aiActions, maxHeight: geometry.size.height - 24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .padding(.trailing, Self.trailingPanelInset)
                case .episodes:
                    EmptyView()
                }
            }
        }
    }

    // 右侧弹窗贴近屏幕边缘（安全区内），少挡画面。
    private static let trailingPanelInset: CGFloat = 12

    private func floatingHorizontalInset(width: CGFloat) -> CGFloat {
        min(116, max(72, width * 0.10))
    }
}

extension View {
    @ViewBuilder
    func playerFloatingPanelPresentation() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(.clear)
        } else {
            self.background(PlayerClearPresentationBackground())
        }
    }
}

private struct PlayerClearPresentationBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        DispatchQueue.main.async { clearPresentationBackground(from: view) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { clearPresentationBackground(from: uiView) }
    }

    private func clearPresentationBackground(from view: UIView) {
        var current = view.superview
        var remaining = 4
        while let container = current, remaining > 0 {
            container.backgroundColor = .clear
            current = container.superview
            remaining -= 1
        }
    }
}

private struct PlayerFrostedGlassBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        view.backgroundColor = UIColor.black.withAlphaComponent(0.08)
        return view
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {}
}

private struct PlayerFloatingPanelChrome<Content: View>: View {
    let width: CGFloat
    let height: CGFloat?
    let content: Content

    init(width: CGFloat, height: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.width = width
        self.height = height
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: width)
            .frame(height: height)
            .background(
                ZStack {
                    PlayerFrostedGlassBackground()
                    Color.black.opacity(0.12)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.34), radius: 18, x: 0, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .onTapGesture { }
    }
}

private struct PlayerSpeedFloatingPanel: View {
    let currentRate: Double
    let onSelect: (Double) -> Void
    private let rates = [8.0, 6.0, 5.0, 4.0, 3.0, 2.5, 2.0, 1.5, 1.25, 1.0, 0.75, 0.5, 0.15]

    var body: some View {
        PlayerFloatingPanelChrome(width: 250, height: 380) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: true) {
                    VStack(spacing: 0) {
                        ForEach(Array(rates.enumerated()), id: \.element) { index, rate in
                            Button { onSelect(rate) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .opacity(abs(currentRate - rate) < 0.001 ? 1 : 0)
                                        .frame(width: 18)

                                    Text(rateTitle(rate))
                                        .font(.system(size: 20, weight: .regular))
                                        .monospacedDigit()

                                    Spacer(minLength: 0)
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(rate)

                            if index != rates.count - 1 { Divider().background(Color.white.opacity(0.13)) }
                        }
                    }
                }
                .onAppear {
                    let nearest = rates.min(by: { abs($0 - currentRate) < abs($1 - currentRate) }) ?? 1
                    DispatchQueue.main.async { proxy.scrollTo(nearest, anchor: UnitPoint(x: 0.5, y: 0.62)) }
                }
            }
        }
    }

    private func rateTitle(_ rate: Double) -> String {
        if abs(rate * 100 - (rate * 100).rounded()) < 0.001, abs(rate * 10 - (rate * 10).rounded()) >= 0.001 { return String(format: "%.2fx", rate) }
        return String(format: "%.1fx", rate)
    }
}

private struct PlayerPlaybackInfoFloatingPanel: View {
    let source: ResolvedPlaybackSource

    var body: some View {
        PlayerFloatingPanelChrome(width: 470, height: 318) {
            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 15) {
                    infoSection(title: "媒体", fields: mediaFields)
                    if !videoFields.isEmpty { Divider().background(Color.white.opacity(0.12)); infoSection(title: "视频", fields: videoFields) }
                    if !audioFields.isEmpty { Divider().background(Color.white.opacity(0.12)); infoSection(title: "音频", fields: audioFields) }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
    }

    private var videoStream: MediaStream? { source.mediaSource.mediaStreams?.first(where: { $0.type?.caseInsensitiveCompare("Video") == .orderedSame }) }
    private var audioStream: MediaStream? { source.mediaSource.mediaStreams?.first(where: { $0.type?.caseInsensitiveCompare("Audio") == .orderedSame }) }

    private var mediaFields: [PlayerInfoField] {
        var fields: [PlayerInfoField] = []
        appendField("容器", source.mediaSource.container?.uppercased(), to: &fields)
        appendField("时长", source.mediaSource.durationSeconds.map(formatTime), to: &fields)
        if let size = source.mediaSource.size { appendField("文件大小", ByteCountFormatter.string(fromByteCount: size, countStyle: .file), to: &fields) }
        return fields
    }

    private var videoFields: [PlayerInfoField] {
        guard let video = videoStream else { return [] }
        var fields: [PlayerInfoField] = []
        appendField("编码", video.codec?.uppercased(), to: &fields)
        if let width = video.width, let height = video.height { appendField("分辨率", "\(width) × \(height)", to: &fields) }
        appendField("显示比例", video.displayAspectRatio.map { String(format: "%.3f:1", $0) }, to: &fields)
        if let rotation = video.rotation, rotation % 360 != 0 { appendField("旋转", "\(rotation)°", to: &fields) }
        if let frameRate = video.averageFrameRate ?? video.realFrameRate { appendField("帧率", String(format: "%.3g fps", frameRate), to: &fields) }
        if let bitRate = video.bitRate { appendField("码率", bitrateTitle(bitRate), to: &fields) }
        appendField("动态范围", video.videoRangeType ?? video.videoRange, to: &fields)
        if let bitDepth = video.bitDepth { appendField("位深", "\(bitDepth) bit", to: &fields) }
        appendField("像素格式", video.pixelFormat, to: &fields)
        return fields
    }

    private var audioFields: [PlayerInfoField] {
        guard let audio = audioStream else { return [] }
        var fields: [PlayerInfoField] = []
        appendField("编码", audio.codec?.uppercased(), to: &fields)
        appendField("声道", audio.channelLayout ?? audio.channels.map(String.init), to: &fields)
        if let sampleRate = audio.sampleRate { appendField("采样率", "\(sampleRate) Hz", to: &fields) }
        if let bitRate = audio.bitRate { appendField("码率", bitrateTitle(bitRate), to: &fields) }
        appendField("语言", audio.language, to: &fields)
        return fields
    }

    private func infoSection(title: String, fields: [PlayerInfoField]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.58))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], alignment: .leading, spacing: 9) {
                ForEach(fields) { field in
                    HStack(spacing: 8) {
                        Text(field.title).foregroundColor(.white.opacity(0.58))
                        Spacer(minLength: 6)
                        Text(field.value).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.78)
                    }
                    .font(.system(size: 13, weight: .regular))
                }
            }
        }
    }

    private func appendField(_ title: String, _ value: String?, to fields: inout [PlayerInfoField]) {
        guard let value, !value.isEmpty else { return }
        fields.append(PlayerInfoField(title: title, value: value))
    }

    private func bitrateTitle(_ value: Int) -> String {
        value >= 1_000_000 ? String(format: "%.2f Mbps", Double(value) / 1_000_000) : String(format: "%.0f Kbps", Double(value) / 1_000)
    }
}

private struct PlayerInfoField: Identifiable {
    let title: String
    let value: String
    var id: String { title + "=" + value }
}

private struct PlayerAudioDelayFloatingPanel: View {
    let read: (MPVAdjustableProperty) -> Double?
    let write: (MPVAdjustableProperty, Double) -> Void

    @State private var delay = 0.0

    var body: some View {
        PlayerFloatingPanelChrome(width: 280) {
            VStack(alignment: .leading, spacing: 12) {
                PlayerAdjustmentPanelTitle(title: "音频延迟")
                PlayerAdjustmentRow(title: "音频延迟", value: $delay, range: -5...5, step: 0.1, format: { String(format: "%.1fs", $0) }) { write(.audioDelay, $0) }
                PlayerAdjustmentNote(text: "正值：声音推后；负值：声音提前")
                PlayerAdjustmentResetButton {
                    delay = 0
                    write(.audioDelay, 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 4)
        }
        .onAppear { delay = read(.audioDelay) ?? 0 }
    }
}

private struct PlayerSubtitleSettingsFloatingPanel: View {
    let read: (MPVAdjustableProperty) -> Double?
    let write: (MPVAdjustableProperty, Double) -> Void
    let aiActions: AISubtitlePanelActions?
    let maxHeight: CGFloat

    @AppStorage(PlayerSubtitleStyle.scaleKey) private var scale = 1.0
    @AppStorage(PlayerSubtitleStyle.positionOffsetKey) private var positionOffset = 0.0
    @AppStorage(AISubtitleSettings.captionScaleKey) private var aiScale = 1.0
    @AppStorage(AISubtitleSettings.originalScaleKey) private var aiOriginalScale = AISubtitleSettings.defaultOriginalScale
    @AppStorage(AISubtitleSettings.captionPositionKey) private var aiPosition = AISubtitleSettings.defaultCaptionPosition
    @AppStorage(AISubtitleSettings.backgroundOpacityKey) private var aiBackground = AISubtitleSettings.defaultBackgroundOpacity
    @AppStorage(AISubtitleSettings.outlineWidthKey) private var aiOutline = AISubtitleSettings.defaultOutlineWidth
    @AppStorage(AISubtitleSettings.displayModeKey) private var aiModeRaw = AISubtitleSettings.DisplayMode.bilingual.rawValue
    @ObservedObject private var aiStatus = AISubtitleLiveStatus.shared
    @State private var delay = 0.0
    @State private var recognitionLanguage: String?

    var body: some View {
        PlayerFloatingPanelChrome(width: 280, height: min(maxHeight, 560)) {
            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    PlayerAdjustmentPanelTitle(title: "字幕设置")
                    PlayerAdjustmentRow(title: "字幕延迟", value: $delay, range: -10...10, step: 0.1, format: { String(format: "%.1fs", $0) }) { write(.subtitleDelay, $0) }
                    PlayerAdjustmentRow(title: "字幕大小", value: $scale, range: 0.5...2.5, step: 0.05, format: { String(format: "%.2f", $0) }) { write(.subtitleScale, $0) }
                    PlayerAdjustmentRow(title: "垂直位置", value: $positionOffset, range: -10...50, step: 1, format: { String(format: "%.0f", $0) }) {
                        write(.subtitlePosition, PlayerSubtitleStyle(scale: scale, positionOffset: $0).mpvPosition)
                    }
                    PlayerAdjustmentNote(text: "延迟只对本次播放生效；大小和位置会记住。")
                    PlayerAdjustmentResetButton {
                        delay = 0
                        scale = 1
                        positionOffset = 0
                        write(.subtitleDelay, 0)
                        write(.subtitleScale, 1)
                        write(.subtitlePosition, PlayerSubtitleStyle(scale: 1, positionOffset: 0).mpvPosition)
                    }
                    if let aiActions { aiSection(aiActions) }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 4)
            }
        }
        .onAppear {
            delay = read(.subtitleDelay) ?? 0
            recognitionLanguage = aiActions?.recognitionLanguage()
        }
    }

    @ViewBuilder
    private func aiSection(_ actions: AISubtitlePanelActions) -> some View {
        let setMode = actions.setMode
        Divider().background(Color.white.opacity(0.2))
        HStack {
            Text("AI 字幕").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
            Spacer()
            Text(aiStatus.activeModeTitle.map { "已开启 · \($0)" } ?? "已关闭").font(.system(size: 13)).foregroundColor(.white.opacity(0.55))
        }
        HStack(spacing: 6) {
            modeButton("关闭", selected: !aiStatus.active) { setMode(nil) }
            ForEach(AISubtitleSettings.DisplayMode.allCases, id: \.rawValue) { mode in
                modeButton(mode.title, selected: aiStatus.active && aiModeRaw == mode.rawValue) {
                    aiModeRaw = mode.rawValue
                    setMode(mode)
                }
            }
        }
        HStack {
            Text("识别语言").font(.system(size: 13, weight: .medium)).foregroundColor(.white)
            Spacer()
            Menu {
                Button { choose(nil, actions) } label: { if recognitionLanguage == nil { Label("自动检测", systemImage: "checkmark") } else { Text("自动检测") } }
                ForEach(AISubtitleSettings.recognitionLanguages, id: \.code) { option in
                    Button { choose(option.code, actions) } label: { if recognitionLanguage == option.code { Label(option.title, systemImage: "checkmark") } else { Text(option.title) } }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(AISubtitleSettings.recognitionLanguages.first { $0.code == recognitionLanguage }?.title ?? "自动检测")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.75))
            }
        }
        PlayerAdjustmentRow(title: "AI 字幕大小", value: $aiScale, range: 0.5...2.5, step: 0.05, format: { String(format: "%.2f", $0) }) { _ in }
        PlayerAdjustmentRow(title: "双语原文大小", value: $aiOriginalScale, range: 0.5...1.2, step: 0.05, format: { String(format: "%.2f", $0) }) { _ in }
        PlayerAdjustmentRow(title: "AI 垂直位置", value: $aiPosition, range: 0...100, step: 1, format: { String(format: "%.0f", $0) }) { _ in }
        PlayerAdjustmentRow(title: "AI 背景深浅", value: $aiBackground, range: 0...0.9, step: 0.05, format: { String(format: "%.0f%%", $0 * 100) }) { _ in }
        PlayerAdjustmentRow(title: "AI 描边", value: $aiOutline, range: 0...3, step: 0.5, format: { $0 == 0 ? "关" : String(format: "%.1f", $0) }) { _ in }
        PlayerAdjustmentNote(text: "识别语言只对这一集生效；自动检测会先听几句再固定语言。AI 垂直位置 0 贴屏幕底边，100 贴顶边；和自带字幕各自调整，互不影响。")
        PlayerAdjustmentResetButton {
            aiScale = 1
            aiOriginalScale = AISubtitleSettings.defaultOriginalScale
            aiPosition = AISubtitleSettings.defaultCaptionPosition
            aiBackground = AISubtitleSettings.defaultBackgroundOpacity
            aiOutline = AISubtitleSettings.defaultOutlineWidth
        }
    }

    private func choose(_ code: String?, _ actions: AISubtitlePanelActions) {
        guard code != recognitionLanguage else { return }
        recognitionLanguage = code
        actions.setRecognitionLanguage(code)
    }

    private func modeButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.white : Color.white.opacity(0.14)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PlayerAdjustmentPanelTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
    }
}

private struct PlayerAdjustmentNote: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
    }
}

private struct PlayerAdjustmentResetButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("重置")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(Color(red: 1, green: 0.36, blue: 0.32))
                .frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 标题 + 当前值，下面是 − / 滑杆 / + 。值按步长取整，只在真正变化时写入播放器。
private struct PlayerAdjustmentRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    let onChange: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundColor(.white)
                Spacer()
                Text(format(value)).font(.system(size: 13).monospacedDigit()).foregroundColor(.white.opacity(0.55))
            }
            HStack(spacing: 10) {
                stepButton(systemName: "minus", delta: -step)
                PlayerCompactSlider(value: value, range: range, onChange: update)
                stepButton(systemName: "plus", delta: step)
            }
        }
    }

    private func stepButton(systemName: String, delta: Double) -> some View {
        let atLimit = delta < 0 ? value <= range.lowerBound + step / 2 : value >= range.upperBound - step / 2
        return Button { update(value + delta) } label: {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.14)))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(atLimit)
        .opacity(atLimit ? 0.4 : 1)
    }

    private func update(_ raw: Double) {
        let snapped = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
        guard abs(snapped - value) >= step / 2 else { return }
        value = snapped
        onChange(snapped)
    }
}

/// 细轨小圆钮的滑杆；系统 Slider 的圆钮在小面板里太大。
private struct PlayerCompactSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let onChange: (Double) -> Void

    private let thumbSize: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let usable = max(geometry.size.width - thumbSize, 1)
            let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 3)
                Capsule().fill(Color.white.opacity(0.9)).frame(width: thumbSize / 2 + usable * fraction, height: 3)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
                    .offset(x: usable * fraction)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                let position = min(1, max(0, (gesture.location.x - thumbSize / 2) / usable))
                onChange(range.lowerBound + Double(position) * (range.upperBound - range.lowerBound))
            })
        }
        .frame(height: 32)
    }
}
