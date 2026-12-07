import SwiftUI

struct CacheSettingsView: View {
    @AppStorage(TransportSettingsKey.wifiPreloadMB) private var wifiCacheMB = VideoCacheCapacity.defaultWiFiMB
    @AppStorage(TransportSettingsKey.cellularPreloadMB) private var cellularCacheMB = VideoCacheCapacity.defaultCellularMB
    @AppStorage(TransportSettingsKey.keepLastCache) private var keepLastCache = true

    @State private var imageUsage = EmbyImageCacheUsage.zero
    @State private var videoUsage = CacheStorageUsage.zero
    @State private var subtitleUsage: Int64 = 0
    @State private var clearTarget: CacheClearTarget?
    @State private var statusMessage: String?

    var body: some View {
        Form {
            Section(header: Text("占用空间")) {
                Button { clearTarget = .images } label: { cacheUsageRow(title: "图片缓存", systemImage: "photo.on.rectangle", usage: imageUsage.bytes) }.buttonStyle(.plain)
                Button { clearTarget = .videos } label: { cacheUsageRow(title: "视频缓存", systemImage: "film", usage: videoUsage.bytes) }.buttonStyle(.plain)
                Button { clearTarget = .aiSubtitles } label: { cacheUsageRow(title: "AI 字幕缓存", systemImage: "captions.bubble", usage: subtitleUsage) }.buttonStyle(.plain)
                if let statusMessage { Text(statusMessage).font(.footnote).foregroundColor(.secondary) }
            }
            .onePlayerRowBackground()

            Section(header: Text("视频预加载")) {
                capacityMenu(title: "Wi-Fi 预加载上限", systemImage: "wifi", value: $wifiCacheMB, defaultValue: VideoCacheCapacity.defaultWiFiMB)
                capacityMenu(title: "蜂窝网络预加载上限", systemImage: "antenna.radiowaves.left.and.right", value: $cellularCacheMB, defaultValue: VideoCacheCapacity.defaultCellularMB)
            }
            .onePlayerRowBackground()

            Section(header: Text("缓存策略")) {
                Toggle("保留上次视频缓存", isOn: $keepLastCache)
            }
            .onePlayerRowBackground()
        }
        .onePlayerFormBackdrop()
        .navigationTitle("缓存管理")
        .navigationBarTitleDisplayMode(.inline)
        .systemNavigationBarVisible(true)
        .task {
            wifiCacheMB = VideoCacheCapacity.normalizedMB(wifiCacheMB, defaultValue: VideoCacheCapacity.defaultWiFiMB)
            cellularCacheMB = VideoCacheCapacity.normalizedMB(cellularCacheMB, defaultValue: VideoCacheCapacity.defaultCellularMB)
            await refreshUsage()
        }
        .alert(item: $clearTarget) { target in
            switch target {
            case .images:
                return Alert(
                    title: Text("清除图片缓存"),
                    message: Text("确定要清除所有已缓存的图片吗？清除后，海报和背景图片将在下次浏览时重新加载。"),
                    primaryButton: .destructive(Text("确定")) { Task { await clearImages() } },
                    secondaryButton: .cancel(Text("取消"))
                )
            case .videos:
                return Alert(
                    title: Text("清除视频缓存"),
                    message: Text("确定要清除所有视频缓存吗？"),
                    primaryButton: .destructive(Text("确定")) { Task { await clearVideos() } },
                    secondaryButton: .cancel(Text("取消"))
                )
            case .aiSubtitles:
                return Alert(
                    title: Text("清除 AI 字幕缓存"),
                    message: Text("确定要清除已识别和翻译的 AI 字幕吗？清除后再播放需要重新识别，翻译会重新消耗 tokens。"),
                    primaryButton: .destructive(Text("确定")) { Task { await clearSubtitles() } },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
        }
    }

    private func cacheUsageRow(title: String, systemImage: String, usage: Int64) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.system(size: 16)).foregroundColor(.accentColor).frame(width: 24)
            Text(title).foregroundColor(.primary)
            Spacer()
            Text(CacheStorageFormatter.string(bytes: usage)).font(.subheadline).foregroundColor(.secondary)
            Image(systemName: "trash").font(.system(size: 13, weight: .semibold)).foregroundColor(Color(uiColor: .tertiaryLabel))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func capacityMenu(title: String, systemImage: String, value: Binding<Int>, defaultValue: Int) -> some View {
        Menu {
            ForEach(VideoCacheCapacity.allCases) { option in
                Button {
                    value.wrappedValue = option.rawValue
                } label: {
                    if value.wrappedValue == option.rawValue { Label(option.title, systemImage: "checkmark") }
                    else { Text(option.title) }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage).font(.system(size: 16)).foregroundColor(.accentColor).frame(width: 24)
                Text(title).foregroundColor(.primary)
                Spacer()
                Text(VideoCacheCapacity.title(for: VideoCacheCapacity.normalizedMB(value.wrappedValue, defaultValue: defaultValue))).font(.subheadline).foregroundColor(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundColor(Color(uiColor: .tertiaryLabel))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    @MainActor
    private func refreshUsage() async {
        imageUsage = await EmbyImageDiskCache.shared.usage()
        videoUsage = await Task.detached(priority: .utility) { TransportCacheMaintenance.videoUsage() }.value
        subtitleUsage = await Task.detached(priority: .utility) { PlaybackASRTranscript.cacheUsageBytes() }.value
    }

    @MainActor
    private func clearSubtitles() async {
        do {
            try await Task.detached(priority: .utility) { try PlaybackASRTranscript.clearCache() }.value
            statusMessage = "AI 字幕缓存已清除"
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshUsage()
    }

    @MainActor
    private func clearImages() async {
        await EmbyImageDiskCache.shared.clear()
        EmbyDecodedImageRenderPool.shared.clear()
        statusMessage = "图片缓存已清除"
        await refreshUsage()
    }

    @MainActor
    private func clearVideos() async {
        do {
            try await Task.detached(priority: .utility) { try TransportCacheMaintenance.clearVideoCaches() }.value
            statusMessage = "视频缓存已清除"
        } catch {
            statusMessage = error.localizedDescription
        }
        await refreshUsage()
    }
}

private enum CacheClearTarget: String, Identifiable {
    case images
    case videos
    case aiSubtitles
    var id: String { rawValue }
}
