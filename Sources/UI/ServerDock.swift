import SwiftUI

enum V3ServerTab: CaseIterable, Hashable {
    case home, favorites, servers, search, settings

    var title: String {
        switch self {
        case .home: return "首页"
        case .favorites: return "收藏"
        case .servers: return "服务器"
        case .search: return "搜索"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .favorites: return "heart"
        case .servers: return "externaldrive.connected.to.line.below"
        case .search: return "magnifyingglass"
        case .settings: return "gearshape"
        }
    }
}

enum ServerDockMetrics {
    static let height: CGFloat = 56
    static let contentGap: CGFloat = 12
    static let horizontalMargin: CGFloat = 16
    /// Floating capsule: sits just above the home indicator instead of filling the safe area.
    static func bottomOffset(bottomInset: CGFloat) -> CGFloat { max(12, bottomInset - 12) }
    static func contentBottomPadding(bottomInset: CGFloat) -> CGFloat { height + bottomOffset(bottomInset: bottomInset) + contentGap }
}

struct ServerDockConfiguration {
    let selectedTab: V3ServerTab
    let onSelect: (V3ServerTab) -> Void
}

private struct ServerDockConfigurationKey: EnvironmentKey {
    static let defaultValue: ServerDockConfiguration? = nil
}

private struct ServerDockBottomInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var serverDockConfiguration: ServerDockConfiguration? {
        get { self[ServerDockConfigurationKey.self] }
        set { self[ServerDockConfigurationKey.self] = newValue }
    }

    var serverDockBottomInset: CGFloat {
        get { self[ServerDockBottomInsetKey.self] }
        set { self[ServerDockBottomInsetKey.self] = newValue }
    }
}

/// Each page hosts its own Dock instance; remembering the last highlighted tab lets a newly shown Dock slide its pill from there.
private enum ServerDockHighlightMemory { static var lastTab: V3ServerTab? }

struct ServerDockBar: View {
    let configuration: ServerDockConfiguration
    @Namespace private var pillSpace
    @State private var highlightedTab: V3ServerTab?
    private static let pillAnimation = Animation.spring(response: 0.38, dampingFraction: 0.78)

    var body: some View {
        let shown = highlightedTab ?? ServerDockHighlightMemory.lastTab ?? configuration.selectedTab
        HStack(spacing: 0) {
            ForEach(V3ServerTab.allCases, id: \.self) { tab in
                let selected = configuration.selectedTab == tab
                Button { configuration.onSelect(tab) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: selected && tab != .search ? tab.systemImage + ".fill" : tab.systemImage).font(.system(size: 19, weight: .medium))
                        Text(tab.title).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(selected ? .primary : .secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if shown == tab {
                            Capsule().fill(Color.primary.opacity(0.12))
                                .matchedGeometryEffect(id: "pill", in: pillSpace)
                                .padding(.vertical, 5).padding(.horizontal, 3)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: ServerDockMetrics.height)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().strokeBorder(Color(uiColor: OnePlayerSurface.hairline), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.22), radius: 14, x: 0, y: 6)
        .padding(.horizontal, ServerDockMetrics.horizontalMargin)
        .onAppear { slide(to: configuration.selectedTab) }
        .onChange(of: configuration.selectedTab) { slide(to: $0) }
    }

    private func slide(to tab: V3ServerTab) {
        let from = highlightedTab ?? ServerDockHighlightMemory.lastTab ?? tab
        highlightedTab = from
        // Write the memory after this update pass, so a Dock appearing in the same pass still starts from the old tab.
        DispatchQueue.main.async {
            ServerDockHighlightMemory.lastTab = tab
            guard from != tab else { return }
            withAnimation(Self.pillAnimation) { highlightedTab = tab }
        }
    }
}

/// The viewport owns Dock placement. Oversized page backgrounds may render beyond it without moving the bar.
struct ServerDockHost<Content: View, Dock: View>: View {
    let bottomInset: CGFloat
    let dock: Dock
    let content: Content

    init(bottomInset: CGFloat, dock: Dock, @ViewBuilder content: () -> Content) {
        self.bottomInset = bottomInset
        self.dock = dock
        self.content = content()
    }

    var body: some View {
        GeometryReader { geometry in
            content
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                .overlay(alignment: .bottom) { dock.padding(.bottom, ServerDockMetrics.bottomOffset(bottomInset: bottomInset)) }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private struct ServerDockPageModifier: ViewModifier {
    @Environment(\.serverDockConfiguration) private var configuration
    @Environment(\.serverDockBottomInset) private var bottomInset
    let isVisible: Bool
    let isDockHidden: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if isVisible, let configuration {
            // Hide by opacity, not by removing the host, so the page subtree keeps its identity.
            ServerDockHost(bottomInset: bottomInset, dock: ServerDockBar(configuration: configuration).opacity(isDockHidden ? 0 : 1).allowsHitTesting(!isDockHidden)) { content }
        } else {
            content
        }
    }
}

private struct ServerDockContentPaddingModifier: ViewModifier {
    @Environment(\.serverDockBottomInset) private var bottomInset

    func body(content: Content) -> some View { content.padding(.bottom, ServerDockMetrics.contentBottomPadding(bottomInset: bottomInset)) }
}

extension View {
    func serverDockPage(isVisible: Bool = true, isDockHidden: Bool = false) -> some View { modifier(ServerDockPageModifier(isVisible: isVisible, isDockHidden: isDockHidden)) }
    func serverDockContentPadding() -> some View { modifier(ServerDockContentPaddingModifier()) }
}
