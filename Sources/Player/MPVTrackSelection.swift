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
            let title = emby?.displayTitle ?? track.title ?? Self.languageName(track.language) ?? "\(track.kind.title) \(ordinal)"
            var detail: [String] = []
            if let language = Self.languageName(track.language), !title.contains(language) { detail.append(language) }
            if let codec = track.codec, !codec.isEmpty, !title.localizedCaseInsensitiveContains(codec) { detail.append(codec.uppercased()) }
            if track.isExternal { detail.append("外挂") }
            if track.isDefault { detail.append("默认") }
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
