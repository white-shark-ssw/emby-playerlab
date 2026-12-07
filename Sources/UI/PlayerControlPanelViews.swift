import SwiftUI

enum PlayerControlPanel: String, Identifiable {
    case info
    case episodes
    case speed
    case audioDelay
    case subtitleSettings

    var id: String { rawValue }
    var title: String {
        switch self {
        case .info: return "播放信息"
        case .episodes: return "选集"
        case .speed: return "倍速"
        case .audioDelay: return "音频延迟"
        case .subtitleSettings: return "字幕设置"
        }
    }
}

struct PlayerBottomFunctionBar: View {
    let tracksEnabled: Bool
    let adjustmentsAvailable: Bool
    let trackProvider: () -> [PlayerSelectableTrack]
    let onTrackSelected: (PlayerSelectableTrack) -> Void
    let onTrackMenuVisibilityChanged: (Bool) -> Void
    var aiSubtitleMenu: (() -> UIMenuElement?)?
    let showsEpisodes: Bool
    let currentRate: Double
    let settingsPresented: Bool
    let onSelect: (PlayerControlPanel) -> Void
    let onSettings: () -> Void

    private static let slotWidth: CGFloat = 60

    var body: some View {
        // 音轨 / 字幕放在右侧一组，原生菜单和设置面板都从右边出来，不挡画面中央。
        HStack(spacing: 0) {
            Group {
                functionButton(accessibilityTitle: "播放信息", systemImage: "info.circle", enabled: true) { onSelect(.info) }
                if showsEpisodes { functionButton(accessibilityTitle: "选集", systemImage: "rectangle.stack", enabled: true) { onSelect(.episodes) } }
            }
            .frame(width: Self.slotWidth)
            Spacer(minLength: 12)
            Group {
                trackMenuButton(.audio, systemImage: "waveform", extra: PlayerTrackMenuAction(title: "音频延迟", systemImage: "timer") { onSelect(.audioDelay) })
                trackMenuButton(.subtitle, systemImage: "captions.bubble", extra: PlayerTrackMenuAction(title: "字幕设置", systemImage: "gearshape") { onSelect(.subtitleSettings) })
                functionButton(accessibilityTitle: currentRate == 1 ? "倍速" : String(format: "倍速 %.2gx", currentRate), systemImage: "speedometer", enabled: true) { onSelect(.speed) }
                settingsButton
            }
            .frame(width: Self.slotWidth)
        }
        .frame(maxWidth: .infinity)
    }

    private func trackMenuButton(_ kind: PlayerSelectableTrackKind, systemImage: String, extra: PlayerTrackMenuAction) -> some View {
        PlayerTrackMenuButton(
            kind: kind,
            systemImage: systemImage,
            enabled: tracksEnabled,
            trackProvider: trackProvider,
            onSelect: onTrackSelected,
            extraActions: adjustmentsAvailable ? [extra] : [],
            submenuProvider: kind == .subtitle ? aiSubtitleMenu : nil,
            onMenuVisibilityChanged: onTrackMenuVisibilityChanged
        )
        // UIButton 竖直方向默认可被拉伸，不固定高度会把整个底栏撑开。
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
    }

    private var settingsButton: some View {
        Button(action: onSettings) {
            Image(systemName: "ellipsis")
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 36, height: 34)
                .background(settingsPresented ? Color.white.opacity(0.16) : Color.clear)
                .clipShape(Circle())
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(Rectangle())
                .scaleEffect(settingsPresented ? 0.94 : 1)
                .animation(.easeOut(duration: 0.16), value: settingsPresented)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放设置")
    }

    private func functionButton(accessibilityTitle: String, systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .accessibilityLabel(accessibilityTitle)
    }
}

struct PlayerControlPanelSheet: View {
    let panel: PlayerControlPanel
    let source: ResolvedPlaybackSource
    let currentRate: Double
    let onRateSelected: (Double) -> Void
    let adjustmentValue: (MPVAdjustableProperty) -> Double?
    let onAdjustmentChanged: (MPVAdjustableProperty, Double) -> Void
    var onAISubtitleMode: ((AISubtitleSettings.DisplayMode?) -> Void)?

    @Environment(\.presentationMode) private var presentationMode

    @ViewBuilder
    var body: some View {
        switch panel {
        case .info, .speed, .audioDelay, .subtitleSettings:
            PlayerFloatingPanelOverlay(
                panel: panel,
                source: source,
                currentRate: currentRate,
                onRateSelected: onRateSelected,
                adjustmentValue: adjustmentValue,
                onAdjustmentChanged: onAdjustmentChanged,
                onAISubtitleMode: onAISubtitleMode,
                onDismiss: dismiss
            )
            .playerFloatingPanelPresentation()
        case .episodes:
            NavigationView {
                PlayerUnavailablePanelView(message: "选集使用播放器内底部横向面板。")
                    .navigationTitle(panel.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成", action: dismiss) }
                    }
            }
            .navigationViewStyle(StackNavigationViewStyle())
        }
    }

    private func dismiss() {
        presentationMode.wrappedValue.dismiss()
    }
}

private struct PlayerUnavailablePanelView: View {
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "hourglass").font(.system(size: 34)).foregroundColor(.secondary)
            Text(message).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .padding(28)
    }
}
