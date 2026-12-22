import SwiftUI
import UIKit

/// 清單上的「長按不放再滑」。用 UIKit 的長按，整個清單只掛一個。
/// 以前每一列各掛一個 SwiftUI 的長按加拖曳，手指從字上面起手時會跟清單搶，清單捲不動。
/// 這裡長按成立前手指一動就算在捲，完全不擋；長按成立後清單自己會停，放開才恢復。
/// 放在清單的 .background，只看清單範圍裡的觸控，不影響點擊。
struct LongPressDrag: UIViewRepresentable {
    /// 長按成立，螢幕上的位置。
    let onBegan: (CGPoint) -> Void
    let onMoved: (CGPoint) -> Void
    let onEnded: () -> Void

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        update(view)
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        update(view)
    }

    private func update(_ view: AnchorView) {
        view.onBegan = onBegan
        view.onMoved = onMoved
        view.onEnded = onEnded
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.detach()
    }

    /// 只用來知道清單在哪。手勢掛在視窗上：清單的列會一直換，掛在視窗才不會跟著斷。
    final class AnchorView: UIView, UIGestureRecognizerDelegate {
        var onBegan: (CGPoint) -> Void = { _ in }
        var onMoved: (CGPoint) -> Void = { _ in }
        var onEnded: () -> Void = {}
        private var press: Press?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let made = Press(target: self, action: #selector(pressed(_:)))
            made.minimumPressDuration = 0.45
            made.delegate = self
            window.addGestureRecognizer(made)
            press = made
        }

        func detach() {
            guard let press else { return }
            press.view?.removeGestureRecognizer(press)
            self.press = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // 按鈕、輸入框自己有長按的用途（選字）。
            var view: UIView? = touch.view
            while let here = view {
                if here is UITextView || here is UIControl { return false }
                view = here.superview
            }
            return bounds.contains(touch.location(in: self))
        }

        @objc private func pressed(_ press: UILongPressGestureRecognizer) {
            // 跟 SwiftUI 的 .global 同一個座標。
            let place: CGPoint = press.location(in: nil)
            switch press.state {
            case .began: onBegan(place)
            case .changed: onMoved(place)
            case .ended, .cancelled, .failed: onEnded()
            default: break
            }
        }
    }

    /// SwiftUI 的點擊在手指碰到時就先佔住，長按不能因為它就不算；只讓清單的捲動擋。
    private final class Press: UILongPressGestureRecognizer {
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
            preventingGestureRecognizer is UIPanGestureRecognizer
        }
    }
}
