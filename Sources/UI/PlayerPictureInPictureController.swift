import AVFoundation
import AVKit
import Combine

@MainActor
final class PlayerPictureInPictureController: ObservableObject {
    @Published private(set) var isPossible = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var isActive = false
    /// 每次 PiP 会话回到空闲时加一，供播放页重新判断是否预备自动画中画。
    @Published private(set) var sessionResetCount = 0

    private let sessionCoordinator: PlayerPiPSessionCoordinator

    init() {
        let coordinator = PlayerPiPSessionCoordinator()
        sessionCoordinator = coordinator
        coordinator.onPossibleChanged = { [weak self] value in self?.isPossible = value }
        coordinator.onActiveChanged = { [weak self] value in self?.isActive = value }
        coordinator.onSessionReset = { [weak self] in self?.sessionResetCount &+= 1 }
    }

    func attach(playerLayer: AVPlayerLayer) {
        _ = playerLayer
        DiagnosticsLogger.shared.playback("PiP", "AVPlayerLayer attach ignored policy=samplebuffer-only")
    }

    func toggle(using playbackController: PlayerController) { sessionCoordinator.toggle(using: playbackController) }
    func stopAndDetach() { sessionCoordinator.stopAndDetach() }

    var isAutomaticArmed: Bool { sessionCoordinator.isAutomaticArmed }
    var presentationState: String { sessionCoordinator.behavior.presentation.rawValue }
    /// PiP 正在接管或即将由系统自动接管画面（预备中且在播放），此时进后台不暂停、不关视频轨。
    var expectsBackgroundPresentation: Bool {
        let behavior = sessionCoordinator.behavior
        switch behavior.presentation {
        case .idle: return false
        case .armed: return behavior.playback == .playing
        default: return true
        }
    }

    func syncAutomatic(enabled: Bool, using playbackController: PlayerController, reason: String) {
        guard enabled else { sessionCoordinator.disarmAutomatic(reason: reason); return }
        sessionCoordinator.armAutomatic(using: playbackController)
        sessionCoordinator.updateAutomaticPlayback(isPlaying: playbackController.playbackControlIsPlaying)
    }
}
