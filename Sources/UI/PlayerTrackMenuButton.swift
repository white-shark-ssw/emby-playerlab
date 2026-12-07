import SwiftUI
import UIKit

struct PlayerTrackMenuAction {
    let title: String
    let systemImage: String
    let handler: () -> Void
}

/// 音轨 / 字幕按钮：点开是系统原生菜单，不遮挡画面、不打断播放。
/// 菜单内容在每次打开时现取，保证勾选状态与播放器一致。
struct PlayerTrackMenuButton: UIViewRepresentable {
    let kind: PlayerSelectableTrackKind
    let systemImage: String
    let enabled: Bool
    let trackProvider: () -> [PlayerSelectableTrack]
    let onSelect: (PlayerSelectableTrack) -> Void
    let extraActions: [PlayerTrackMenuAction]
    /// Extra submenu row built each time the menu opens (subtitle menu: AI 字幕 · <mode>).
    var submenuProvider: (() -> UIMenuElement?)?
    let onMenuVisibilityChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> PlayerMenuUIButton {
        let button = PlayerMenuUIButton(type: .system)
        button.tintColor = .white
        button.setImage(UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)), for: .normal)
        button.showsMenuAsPrimaryAction = true
        if #available(iOS 16.0, *) { button.preferredMenuElementOrder = .fixed }
        button.accessibilityLabel = kind.title
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        let coordinator = context.coordinator
        button.menu = UIMenu(title: kind.title, children: [UIDeferredMenuElement.uncached { completion in completion(coordinator.menuElements()) }])
        button.onMenuVisibilityChanged = { coordinator.parent.onMenuVisibilityChanged($0) }
        return button
    }

    func updateUIView(_ button: PlayerMenuUIButton, context: Context) {
        context.coordinator.parent = self
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : 0.38
    }

    @MainActor
    final class Coordinator {
        var parent: PlayerTrackMenuButton

        init(parent: PlayerTrackMenuButton) { self.parent = parent }

        func menuElements() -> [UIMenuElement] {
            let parent = parent
            let tracks = parent.trackProvider().filter { $0.kind == parent.kind }
            var trackItems: [UIMenuElement] = tracks.map { track in
                let action = UIAction(title: track.title, state: track.isSelected ? .on : .off) { _ in parent.onSelect(track) }
                action.subtitle = track.detail
                return action
            }
            if trackItems.isEmpty { trackItems = [UIAction(title: "没有可用的\(parent.kind.title)", attributes: .disabled) { _ in }] }
            var elements: [UIMenuElement] = [UIMenu(title: "", options: .displayInline, children: trackItems)]
            if let submenu = parent.submenuProvider?() { elements.append(UIMenu(title: "", options: .displayInline, children: [submenu])) }
            let extras = parent.extraActions.map { extra in UIAction(title: extra.title, image: UIImage(systemName: extra.systemImage)) { _ in extra.handler() } }
            if !extras.isEmpty { elements.append(UIMenu(title: "", options: .displayInline, children: extras)) }
            return elements
        }
    }
}

final class PlayerMenuUIButton: UIButton {
    var onMenuVisibilityChanged: ((Bool) -> Void)?

    // 菜单打开期间暂停控制栏自动隐藏，否则按钮消失会把菜单一起带走。
    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenuVisibilityChanged?(true)
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        onMenuVisibilityChanged?(false)
    }
}
