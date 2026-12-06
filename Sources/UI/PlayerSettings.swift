import Foundation

enum PlayerPreferenceKeys {
    static let enginePreference = "player.enginePreference"
    static let backwardSeconds = "seek.backwardSeconds"
    static let forwardSeconds = "seek.forwardSeconds"
    static let seekPrecision = "seek.precision"
    static let bufferPreset = "buffer.preset"
    static let orientationPolicy = "player.orientationPolicy"
    static let temporaryPlaybackRate = "player.temporaryPlaybackRate"
    static let volumeHapticsEnabled = "player.volumeHapticsEnabled"
    static let independentBrightnessEnabled = "player.independentBrightnessEnabled"
    static let independentBrightnessValue = "player.independentBrightnessValue"
    static let pauseWhenBackgrounded = "player.pauseWhenBackgrounded"
    static let resumeWhenForegrounded = "player.resumeWhenForegrounded"
    static let autoPictureInPicture = "player.autoPictureInPicture"
    static let defaultScaleMode = "player.defaultScaleMode"
    static let controlsAutoHideSeconds = "player.controlsAutoHideSeconds"
    static let autoLoadNextEpisode = "player.autoLoadNextEpisode"
    static let pinchZoomEnabled = "gesture.pinchZoomEnabled"
    static let zoomPanEnabled = "gesture.zoomPanEnabled"
    static let rememberZoomScale = "gesture.rememberZoomScale"
    static let rememberedZoomScale = "gesture.rememberedZoomScale"
    static let tapBadgeToResetZoom = "gesture.tapBadgeToResetZoom"
}

/// 双击 / 按钮 ±N 秒跳转的落点策略（拖动进度条不受影响）。
enum SeekPrecisionMode: String, CaseIterable, Identifiable {
    /// 只跳到关键帧：最快，但落点会偏离目标若干秒。
    case fast
    /// 先秒跳到关键帧；落点偏差超过容差时，再对同一目标做一次精确 seek。新的双击会直接取代未完成的校准。
    case smart
    /// 每次都精确 seek：落点准确，延迟取决于关键帧间隔和分辨率。
    case exact

    static let defaultMode: SeekPrecisionMode = .smart
    static var current: SeekPrecisionMode { SeekPrecisionMode(rawValue: UserDefaults.standard.string(forKey: PlayerPreferenceKeys.seekPrecision) ?? "") ?? defaultMode }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fast: return "快速"
        case .smart: return "智能"
        case .exact: return "精确"
        }
    }
}

enum PlaybackOrientationPolicy: String, CaseIterable, Identifiable {
    case adaptive
    case landscape
    case portrait

    var id: String { rawValue }
    var title: String {
        switch self {
        case .adaptive: return "自适应"
        case .landscape: return "横屏"
        case .portrait: return "竖屏"
        }
    }
}

enum PlayerVideoScaleMode: String, CaseIterable, Identifiable {
    case fit
    case fill
    case source
    case ratio16x9
    case ratio4x3

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fit: return "适应"
        case .fill: return "填充"
        case .source: return "原始比例"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        }
    }
}

enum BufferPreset: String, CaseIterable, Identifiable {
    case automatic
    case saving
    case balanced
    case aggressive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "自动"
        case .saving: return "节省"
        case .balanced: return "均衡"
        case .aggressive: return "激进"
        }
    }

    var seconds: Double {
        switch self {
        case .automatic: return 0
        case .saving: return 30
        case .balanced: return 90
        case .aggressive: return 180
        }
    }
}
