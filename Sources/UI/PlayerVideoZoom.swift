import SwiftUI
import UIKit

/// 播放画面的双指缩放 / 拖动状态。只改画面的显示变换（SwiftUI scaleEffect + offset），不改渲染层尺寸，不触发 MPV 重新布局。
final class PlayerVideoZoomModel: ObservableObject {
    static let scaleRange: ClosedRange<CGFloat> = 0.5...5
    /// 松手时离 100% 不到这个距离就吸附回原始大小。
    private static let snapTolerance: CGFloat = 0.04

    @Published private(set) var scale: CGFloat
    @Published private(set) var offset: CGSize = .zero
    @Published private(set) var badgeVisible = false

    private var badgeHideWorkItem: DispatchWorkItem?

    init() {
        let defaults = UserDefaults.standard
        let remembered = CGFloat(defaults.double(forKey: PlayerPreferenceKeys.rememberedZoomScale))
        if PlayerZoomPreferences.rememberScale, remembered > 0 {
            scale = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, remembered))
        } else {
            scale = 1
        }
    }

    var isAdjusted: Bool { abs(scale - 1) > 0.001 || offset != .zero }
    var percentText: String { "\(Int((scale * 100).rounded()))%" }

    func interactionBegan() {
        badgeHideWorkItem?.cancel()
        badgeHideWorkItem = nil
        badgeVisible = true
    }

    /// 以双指中心为锚点缩放：锚点下的画面内容保持不动。`focal` 是相对视图中心的坐标。
    func pinch(by factor: CGFloat, focal: CGPoint, viewport: CGSize) {
        guard factor.isFinite, factor > 0 else { return }
        let newScale = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, scale * factor))
        let ratio = newScale / scale
        let newOffset = CGSize(width: focal.x - (focal.x - offset.width) * ratio, height: focal.y - (focal.y - offset.height) * ratio)
        scale = newScale
        offset = clamped(newOffset, viewport: viewport)
    }

    func pan(by translation: CGPoint, viewport: CGSize) {
        guard isAdjusted else { return }
        offset = clamped(CGSize(width: offset.width + translation.x, height: offset.height + translation.y), viewport: viewport)
    }

    func interactionEnded(badgeHideAfter seconds: Double) {
        if abs(scale - 1) < Self.snapTolerance {
            withAnimation(.easeOut(duration: 0.18)) {
                scale = 1
                offset = .zero
            }
        }
        persistScaleIfNeeded()
        guard isAdjusted else {
            badgeVisible = false
            return
        }
        scheduleBadgeHide(after: seconds)
    }

    /// 控制层显示时一起显示标识，并跟随同样的自动隐藏时间。
    func showBadge(hideAfter seconds: Double) {
        guard isAdjusted else { return }
        badgeVisible = true
        scheduleBadgeHide(after: seconds)
    }

    func hideBadge() {
        badgeHideWorkItem?.cancel()
        badgeHideWorkItem = nil
        badgeVisible = false
    }

    func reset() {
        hideBadge()
        withAnimation(.easeOut(duration: 0.22)) {
            scale = 1
            offset = .zero
        }
        persistScaleIfNeeded()
    }

    private func scheduleBadgeHide(after seconds: Double) {
        badgeHideWorkItem?.cancel()
        badgeHideWorkItem = nil
        guard seconds > 0 else { return }
        let workItem = DispatchWorkItem { [weak self] in self?.badgeVisible = false }
        badgeHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: workItem)
    }

    private func persistScaleIfNeeded() {
        guard PlayerZoomPreferences.rememberScale else { return }
        UserDefaults.standard.set(Double(scale), forKey: PlayerPreferenceKeys.rememberedZoomScale)
    }

    /// 画面中心最远拖到屏幕边缘，避免把画面整个拖出屏幕。
    private func clamped(_ offset: CGSize, viewport: CGSize) -> CGSize {
        let limitX = max(viewport.width * scale, viewport.width) / 2
        let limitY = max(viewport.height * scale, viewport.height) / 2
        return CGSize(width: min(limitX, max(-limitX, offset.width)), height: min(limitY, max(-limitY, offset.height)))
    }
}

enum PlayerZoomPreferences {
    static var rememberScale: Bool { UserDefaults.standard.bool(forKey: PlayerPreferenceKeys.rememberZoomScale) }
}

/// 用 ViewModifier 承载缩放：缩放变化只重算这个 modifier，不重建里面的播放器 surface（不触发 updateUIView / layoutSubviews）。
struct PlayerVideoZoomEffect: ViewModifier {
    @ObservedObject var zoom: PlayerVideoZoomModel

    func body(content: Content) -> some View {
        content
            .scaleEffect(zoom.scale)
            .offset(zoom.offset)
    }
}

struct PlayerVideoZoomBadge: View {
    @ObservedObject var zoom: PlayerVideoZoomModel
    let controlsVisible: Bool
    let tapToReset: Bool

    var body: some View {
        let visible = zoom.isAdjusted && (zoom.badgeVisible || controlsVisible)
        VStack {
            Button {
                DiagnosticsLogger.shared.playback("PlayerZoom", "reset via badge scale=\(String(format: "%.2f", zoom.scale))")
                zoom.reset()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13.6, weight: .semibold))
                    Text(zoom.percentText).font(.system(size: 14.4, weight: .semibold)).monospacedDigit()
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .frame(height: 33.6)
                .background(Color.black.opacity(0.78))
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!tapToReset)
            .accessibilityLabel(tapToReset ? "重置画面缩放" : "画面缩放 \(zoom.percentText)")
            .padding(.top, 54)
            Spacer()
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible && tapToReset)
        .animation(.easeOut(duration: 0.18), value: visible)
    }
}
