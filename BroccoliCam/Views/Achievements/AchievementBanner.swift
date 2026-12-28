import Combine
import SwiftUI
import UIKit

/// 拿到新郵票時從上面滑下來的一條：郵票小圖＋「拿到新郵票：名稱」。
/// 好幾張一起拿到合成一條「拿到 3 張新郵票」。5 秒後自己收；不發通知、不蓋整頁。
struct AchievementBanner: View {
    let achievements: [Achievement]
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if let first = achievements.first {
                    // 橫的比直的寬，一樣留 60 寬，字的位置才不會跟著跳。
                    StickerView(achievement: first, got: true, box: CGSize(width: 60, height: 52))
                        .rotationEffect(.degrees(-6))
                        .frame(width: 60, height: 52)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AchievementText.bannerTitle(achievements))
                        .font(.headline)
                        .foregroundStyle(AchievementPalette.cream)
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(AchievementPalette.creamSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AchievementPalette.creamTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            .background(AchievementPalette.banner, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(AchievementPalette.accent.opacity(0.35), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.4), radius: 10, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        }
        .buttonStyle(StickerPressStyle())
        .accessibilityLabel(AchievementText.bannerTitle(achievements))
        .accessibilityHint(hint)
    }

    private var hint: String {
        achievements.count == 1 ? AchievementText.bannerOneHint : AchievementText.bannerManyHint
    }
}

/// 掛在 App 最外層（BroccoliCamApp 的 overlay）。本身看不見，只負責把「拿到那一條」的透明視窗裝上去。
/// 那一條放在自己的視窗裡，才蓋得過完成頁、剪一剪這些全螢幕的頁面（解鎖多半發生在那裡）。
struct AchievementToast: View {
    var body: some View {
        AchievementWindowProbe()
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct AchievementWindowProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView {
        ProbeView()
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window is AchievementOverlayWindow) else { return }
            AchievementBannerCenter.shared.attach(to: window)
        }
    }
}

/// 只在那一條上面接手指，其他地方的點擊穿過去給底下的 App。
final class AchievementOverlayWindow: UIWindow {
    /// 會接手指的範圍（視窗座標）。
    var activeRect: CGRect = .zero

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, activeRect.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

/// 透明視窗裡的畫面，狀態由 AchievementBannerCenter 推進來。
final class AchievementBannerModel: ObservableObject {
    @Published var items: [Achievement] = []
}

/// 拿到那一條的調度：看 AchievementStore.banner，有就把透明視窗打開、滑下來，5 秒收；
/// 點了一張打開那張的詳情，好幾張打開成就頁（都從最上層的畫面蓋上去）。
@MainActor
final class AchievementBannerCenter {
    static let shared = AchievementBannerCenter()

    private weak var mainWindow: UIWindow?
    private var overlay: AchievementOverlayWindow?
    private let model = AchievementBannerModel()
    private var watcher: AnyCancellable?
    private var hideTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    /// 那一條本身多高（不含上面的安全區）。
    private var bannerHeight: CGFloat = 72

    func attach(to window: UIWindow) {
        mainWindow = window
        guard overlay == nil, let scene = window.windowScene else { return }
        let made = AchievementOverlayWindow(windowScene: scene)
        made.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        made.backgroundColor = .clear
        let layer = AchievementBannerLayer(
            model: model,
            onTap: { [weak self] in self?.open() },
            onHeight: { [weak self] height in self?.setHeight(height) }
        )
        let host = AchievementHostingController(rootView: AnyView(layer))
        host.view.backgroundColor = .clear
        made.rootViewController = host
        made.isHidden = true
        overlay = made
        watcher = AchievementStore.shared.$banner
            .receive(on: DispatchQueue.main)
            .sink { [weak self] list in
                MainActor.assumeIsolated {
                    self?.update(list)
                }
            }
    }

    private var animation: Animation? {
        UIAccessibility.isReduceMotionEnabled ? nil : AchievementMotion.banner
    }

    private func update(_ list: [Achievement]) {
        guard let overlay else { return }
        hideTask?.cancel()
        if list.isEmpty {
            dismissTask?.cancel()
            withAnimation(animation) {
                model.items = []
            }
            overlay.activeRect = .zero
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.model.items.isEmpty else { return }
                self.overlay?.isHidden = true
            }
            return
        }
        if overlay.isHidden {
            overlay.isHidden = false
            // 視窗先上畫面，下一輪再滑下來，動畫才看得到。
            Task { @MainActor [weak self] in
                guard let self else { return }
                withAnimation(self.animation) {
                    self.model.items = list
                }
                self.refreshActiveRect()
            }
        } else {
            withAnimation(animation) {
                model.items = list
            }
        }
        refreshActiveRect()
        UIAccessibility.post(notification: .announcement, argument: AchievementText.bannerTitle(list))
        dismissTask?.cancel()
        dismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(AchievementMotion.bannerSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            AchievementStore.shared.clearBanner()
        }
    }

    private func setHeight(_ height: CGFloat) {
        guard height > 0 else { return }
        bannerHeight = height
        refreshActiveRect()
    }

    private func refreshActiveRect() {
        guard let overlay, !model.items.isEmpty else { return }
        let top: CGFloat = overlay.safeAreaInsets.top
        overlay.activeRect = CGRect(x: 0, y: 0, width: overlay.bounds.width, height: top + 8 + bannerHeight + 8)
    }

    private func open() {
        let tapped: [Achievement] = model.items
        AchievementStore.shared.clearBanner()
        guard !tapped.isEmpty, let presenter = topController() else { return }
        let host = AchievementHostingController(rootView: AnyView(EmptyView()))
        if tapped.count == 1, let one = tapped.first {
            host.rootView = AnyView(
                AchievementDetailView(achievement: one, onClose: { [weak host] in
                    host?.dismiss(animated: true)
                })
                .tint(Theme.accent)
            )
            host.modalPresentationStyle = .fullScreen
        } else {
            host.rootView = AnyView(
                NavigationStack {
                    AchievementsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(AchievementText.done) { [weak host] in
                                    host?.dismiss(animated: true)
                                }
                            }
                        }
                }
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
            )
            host.modalPresentationStyle = .pageSheet
        }
        host.overrideUserInterfaceStyle = .dark
        presenter.present(host, animated: true)
    }

    /// 主視窗最上層、沒有正在收起來的畫面。
    private func topController() -> UIViewController? {
        var top: UIViewController? = mainWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }
}

/// 狀態列一直藏著（跟相機一樣）。
final class AchievementHostingController: UIHostingController<AnyView> {
    override var prefersStatusBarHidden: Bool { true }
}

/// 透明視窗的內容：最上面那一條，其他地方空著。
private struct AchievementBannerLayer: View {
    @ObservedObject var model: AchievementBannerModel
    let onTap: () -> Void
    let onHeight: (CGFloat) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !model.items.isEmpty {
                AchievementBanner(achievements: model.items, onTap: onTap)
                    .background {
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { onHeight(geo.size.height) }
                                .onChange(of: geo.size.height) { _, height in onHeight(height) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(transition)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }

    private var transition: AnyTransition {
        UIAccessibility.isReduceMotionEnabled
            ? AnyTransition.opacity
            : AnyTransition.move(edge: .top).combined(with: .opacity)
    }
}
