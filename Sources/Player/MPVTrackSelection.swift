import Foundation

/// Emby 上的外挂文字字幕（与视频同目录的 .srt / .ass 等）。由 Emby 字幕接口提供，MPV 在文件加载后通过 `sub-add` 挂载。
struct EmbyExternalSubtitle: Hashable {
    let url: URL
    let title: String
    let language: String?
}

/// MPV `track-list` 中的一条音轨或字幕轨。
struct MPVTrackInfo {
    let kind: PlayerSelectableTrackKind
    let id: Int
    let title: String?
    let language: String?
    let codec: String?
    let ffIndex: Int?
    let isExternal: Bool
    let isDefault: Bool
    let isForced: Bool
    let isSelected: Bool
}

extension EmbyAPIClient {
    /// 只取 MPV 能直接显示的文字字幕；图片字幕（PGS 等）Emby 无法转成文字，跳过。
    func externalSubtitles(itemId: String, mediaSource: MediaSource) -> [EmbyExternalSubtitle] {
        (mediaSource.mediaStreams ?? []).compactMap { stream in
            guard stream.type?.caseInsensitiveCompare("Subtitle") == .orderedSame, stream.isExternal == true, let index = stream.index, let format = Self.textSubtitleFormat(stream.codec) else { return nil }
            var components = URLComponents(url: baseURL.appendingPathComponent("Videos/\(itemId)/\(mediaSource.id)/Subtitles/\(index)/Stream.\(format)"), resolvingAgainstBaseURL: false)
            if let accessToken, !accessToken.isEmpty { components?.queryItems = [URLQueryItem(name: "api_key", value: accessToken)] }
            guard let url = components?.url else { return nil }
            return EmbyExternalSubtitle(url: url, title: stream.displayTitle ?? stream.title ?? "外挂字幕", language: stream.language)
        }
    }

    private static func textSubtitleFormat(_ codec: String?) -> String? {
        switch codec?.lowercased() {
        case "subrip", "srt": return "srt"
        case "ass": return "ass"
        case "ssa": return "ssa"
        case "webvtt", "vtt": return "vtt"
        default: return nil
        }
    }
}

@MainActor
extension PlayerController {
    var mpvTrackEngine: MPVPlayerEngine? { engine as? MPVPlayerEngine }

    func mpvSelectableTracks(_ mpv: MPVPlayerEngine) -> [PlayerSelectableTrack] {
        let tracks = mpv.currentTracks()
        let embyStreams = source.mediaSource.mediaStreams ?? []
        func row(_ track: MPVTrackInfo, ordinal: Int) -> PlayerSelectableTrack {
            // 内嵌轨道按容器流序号（ff-index）对应 Emby 的 MediaStream，优先用 Emby 的显示名。
            let embyType = track.kind == .audio ? "Audio" : "Subtitle"
            let emby = track.isExternal ? nil : embyStreams.first { $0.type?.caseInsensitiveCompare(embyType) == .orderedSame && $0.isExternal != true && $0.index == track.ffIndex }
            let language = Self.languageName(track.language)
            let title = emby?.displayTitle ?? track.title ?? language ?? "\(track.kind.title) \(ordinal)"
            // 副标题放轨道自己的名字（如“1998 公映国配”），和菜单主标题互补。
            var detail: [String] = []
            if let name = emby?.title ?? track.title, !name.isEmpty, name != title { detail.append(name) }
            else if let language, !title.contains(language) { detail.append(language) }
            if track.isExternal { detail.append("外挂") }
            if track.isForced { detail.append("强制") }
            return PlayerSelectableTrack(kind: track.kind, optionIndex: track.id, title: title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "), isSelected: track.isSelected)
        }

        let audio = tracks.filter { $0.kind == .audio }
        let subtitles = tracks.filter { $0.kind == .subtitle }
        var result = audio.enumerated().map { row($1, ordinal: $0 + 1) }
        if !subtitles.isEmpty {
            result.append(PlayerSelectableTrack(kind: .subtitle, optionIndex: nil, title: "关闭字幕", detail: nil, isSelected: !subtitles.contains { $0.isSelected }))
            result.append(contentsOf: subtitles.enumerated().map { row($1, ordinal: $0 + 1) })
        }
        return result
    }

    func mpvSelectTrack(_ track: PlayerSelectableTrack, engine mpv: MPVPlayerEngine) -> Bool {
        let succeeded = mpv.selectTrack(kind: track.kind, id: track.optionIndex)
        DiagnosticsLogger.shared.playback("PlayerTrack", "engine=mpv select kind=\(track.kind.rawValue) id=\(track.optionIndex.map(String.init) ?? "no") title=\(track.title) succeeded=\(succeeded)")
        return succeeded
    }

    private static func languageName(_ code: String?) -> String? {
        guard let code, !code.isEmpty, code.lowercased() != "und" else { return nil }
        return Locale(identifier: "zh-Hans").localizedString(forLanguageCode: code) ?? code
    }
}

/// 播放中可调的 MPV 数值属性。延迟只在本次播放生效；字幕大小和位置会记住。
enum MPVAdjustableProperty: String {
    case audioDelay = "audio-delay"
    case subtitleDelay = "sub-delay"
    case subtitleScale = "sub-scale"
    case subtitlePosition = "sub-pos"

    // 旧版 MPV 的 sub-pos 是整数选项，带小数会被拒绝。
    func format(_ value: Double) -> String { self == .subtitlePosition ? String(format: "%.0f", value) : String(format: "%.3f", value) }
}

struct PlayerSubtitleStyle {
    static let scaleKey = "player.subtitle.scale"
    static let positionOffsetKey = "player.subtitle.positionOffset"

    var scale: Double
    /// 相对屏幕底部向上抬高的百分比，0 为 MPV 默认位置。
    var positionOffset: Double
    var mpvPosition: Double { 100 - positionOffset }

    static var stored: PlayerSubtitleStyle {
        let defaults = UserDefaults.standard
        return PlayerSubtitleStyle(scale: defaults.object(forKey: scaleKey) as? Double ?? 1, positionOffset: defaults.double(forKey: positionOffsetKey))
    }
}

@MainActor
extension PlayerController {
    var supportsPlaybackAdjustments: Bool { mpvTrackEngine != nil }

    func playbackAdjustment(_ property: MPVAdjustableProperty) -> Double? { mpvTrackEngine?.adjustableValue(property) }

    func setPlaybackAdjustment(_ property: MPVAdjustableProperty, _ value: Double) {
        guard let mpv = mpvTrackEngine else { return }
        mpv.setAdjustableValue(property, value)
        DiagnosticsLogger.shared.playback("PlayerAdjust", "engine=mpv \(property.rawValue)=\(property.format(value))")
    }
}
