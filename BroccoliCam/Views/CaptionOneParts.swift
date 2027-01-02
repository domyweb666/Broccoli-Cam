import SwiftUI
import UIKit

/// 字幕校對「一次看一句」和改字用的零件。

// MARK: - 影片上的那一句

/// 黃框裡的大字。和稿子不一樣的那幾個字是黃的。
struct CaptionBigLine: View {
    let line: CaptionLine
    /// 對過的就不用黃框。
    let needsLook: Bool

    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 25

    var body: some View {
        VStack(spacing: 4) {
            words
                .font(.system(size: size, weight: .bold))
                .lineSpacing(4)
                .lineLimit(4)
                .minimumScaleFactor(0.5)
            // 二選一的兩邊下面就有，不用再寫一次。
            if needsLook, line.choice == nil, let note = line.doubtNote {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(CutLook.warn)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.black.opacity(0.55), in: shape)
        .overlay {
            shape.strokeBorder(needsLook ? CutLook.warn : Color.clear, lineWidth: 2)
        }
        .padding(.horizontal, 24)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .combine)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    private var words: Text {
        guard needsLook, let part = line.doubtScripts.first, let range = line.text.range(of: part) else {
            return Text(line.text.isEmpty ? " " : line.text)
        }
        let before: Text = Text(line.text[..<range.lowerBound])
        let marked: Text = Text(line.text[range]).foregroundColor(CutLook.warn)
        let after: Text = Text(line.text[range.upperBound...])
        return before + marked + after
    }
}

// MARK: - 分段進度

/// 一句一段：對過的綠、現在這句黃、還沒到的灰。點一段就跳到那一句。
struct CaptionSteps: View {
    enum Step {
        case done, current, todo
    }

    let steps: [Step]
    let onPick: (Int) -> Void
    /// 旁白上下滑：true 是下一句。
    let onStep: (Bool) -> Void

    /// 句子很多時縫要小一點，不然只看得到縫。
    private var gap: CGFloat {
        if steps.count <= 12 { return 6 }
        return steps.count <= 40 ? 3 : 1
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: gap) {
                ForEach(steps.indices, id: \.self) { index in
                    Capsule()
                        .fill(color(steps[index]))
                }
            }
            .frame(height: 5)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture { place in
                guard !steps.isEmpty, geo.size.width > 0 else { return }
                let index = Int(place.x / geo.size.width * CGFloat(steps.count))
                onPick(min(max(0, index), steps.count - 1))
            }
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(spoken)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(true)
            case .decrement: onStep(false)
            @unknown default: break
            }
        }
    }

    private func color(_ step: Step) -> Color {
        switch step {
        case .done: return Theme.good
        case .current: return CutLook.warn
        case .todo: return Color(red: 71 / 255, green: 71 / 255, blue: 76 / 255)
        }
    }

    private var spoken: String {
        guard let here = steps.firstIndex(of: .current) else { return L("\(steps.count) 句都對好了") }
        return L("第 \(here + 1) 句，共 \(steps.count) 句")
    }
}

// MARK: - 下面的鍵

/// 圖示＋字的大鍵。沒有字的時候 label 要自己給。
struct CaptionBigKey: View {
    var title: String?
    let icon: String
    var label: String?
    var isPrimary = false
    /// 二選一時下面那排小一點。
    var isSmall = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: isSmall ? 8 : 9) {
                PartIconView(.symbol(icon), size: isSmall ? 24 : 26)
                if let title {
                    Text(title)
                        .font(isSmall ? .body.weight(.medium) : .title3.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .foregroundStyle(isPrimary ? CutLook.ink : Color.white)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: isSmall ? 52 : 72)
            .background(isPrimary ? Theme.accent : CutLook.key, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title ?? "")
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isSmall ? 16 : 20, style: .continuous)
    }
}

/// 二選一的其中一邊：上面是那個字或數字，下面寫是稿子還是聽到的。
struct CaptionChoiceKey: View {
    let words: String
    let icon: String
    let source: String
    let action: () -> Void

    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 25

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Text(words)
                    .font(.system(size: size, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
                HStack(spacing: 5) {
                    PartIconView(.symbol(icon), size: 18)
                    Text(source)
                        .font(.subheadline)
                }
                .foregroundStyle(CutLook.text72)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(CutLook.key, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("用\(source)的 \(words)")
    }
}

// MARK: - 改字的輸入框

/// 一出現就叫出鍵盤。SwiftUI 的輸入框在 iOS 17 拿不到游標位置（拆句要用），所以包 UITextView。
struct CaptionTextBox: UIViewRepresentable {
    /// box：一次看一句的大輸入框。line：清單上原地改字，字的位置和沒在改時一樣。
    /// split：清單上原地拆句，只點位置、不打字，所以不叫出鍵盤。
    enum Look {
        case box
        case line
        case split
    }

    let text: String
    var look: Look = .box
    var ink: Color = .white
    /// 手指點在字的哪裡，游標就放哪裡。沒給的話改字放最後、拆句放中間。
    var tap: CGPoint?
    let onChange: (String) -> Void
    let onCursor: (Int) -> Void
    let onBegin: () -> Void
    let onEnd: () -> Void
    /// 鍵盤上的「完成」。
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> CaptionTextView {
        let view = CaptionTextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.adjustsFontForContentSizeCategory = true
        view.textColor = UIColor(ink)
        if look == .box {
            view.font = UIFont.preferredFont(forTextStyle: .title3)
            view.textContainerInset = UIEdgeInsets(top: 16, left: 8, bottom: 16, right: 8)
        } else {
            // 跟清單上的 Text 同一個字、不留邊，換成輸入框時字才不會跳。
            view.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
            view.textContainerInset = .zero
            view.textContainer.lineFragmentPadding = 0
            view.tintColor = UIColor(Theme.accent)
            view.startPoint = tap
        }
        if look == .split {
            // 空的輸入面板：有游標可以點、可以拖，鍵盤不出來。
            view.inputView = UIView()
        }
        view.returnKeyType = .done
        view.keyboardAppearance = .dark
        view.accessibilityLabel = L("這句字幕")
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.text = text
        let length = (text as NSString).length
        view.selectedRange = NSRange(location: look == .split ? length / 2 : length, length: 0)
        context.coordinator.known = text
        return view
    }

    func updateUIView(_ view: CaptionTextView, context: Context) {
        context.coordinator.owner = self
        let color = UIColor(ink)
        // 組字中換顏色會把組到一半的注音打斷。
        if view.textColor != color, view.markedTextRange == nil { view.textColor = color }
        // 只有外面改了才換字；自己打的不要蓋回去，注音組字才不會斷。
        guard text != context.coordinator.known else { return }
        context.coordinator.known = text
        view.text = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CaptionTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: look == .box ? max(60, fit.height) : fit.height.rounded(.up))
    }

    static func dismantleUIView(_ view: CaptionTextView, coordinator: Coordinator) {
        // 輸入框被收走時字還在組，先收進來。
        coordinator.report(view)
        view.delegate = nil
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var owner: CaptionTextBox
        /// 外面知道的字。
        var known = ""

        init(_ owner: CaptionTextBox) {
            self.owner = owner
        }

        func report(_ view: UITextView) {
            let value: String = view.text ?? ""
            guard value != known else { return }
            known = value
            let owner = self.owner
            // 可能正在更新畫面，晚一輪再送。
            DispatchQueue.main.async {
                owner.onChange(value)
            }
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            let owner = self.owner
            let place: Int = view.selectedRange.location
            DispatchQueue.main.async {
                owner.onBegin()
                // 一開始就擺好的游標沒有人動過，不會通知，這裡補報一次。
                owner.onCursor(place)
            }
        }

        func textViewDidChange(_ view: UITextView) {
            // 組字中先不送。
            guard view.markedTextRange == nil else { return }
            report(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard view.markedTextRange == nil else { return }
            owner.onCursor(view.selectedRange.location)
        }

        func textViewDidEndEditing(_ view: UITextView) {
            // 收鍵盤才組完的字不一定會通知游標動了，拆句要用，補報一次。
            let owner = self.owner
            owner.onCursor(view.selectedRange.location)
            report(view)
            DispatchQueue.main.async {
                owner.onEnd()
            }
        }

        /// 字幕一句一行：按 Enter 就是改好了，貼上的換行改成空格。
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText: String) -> Bool {
            if owner.look == .split { return false }
            guard replacementText.contains(where: { $0.isNewline }) else { return true }
            if replacementText.count == 1 {
                owner.onReturn()
                return false
            }
            let flat = replacementText.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
            if let start = view.position(from: view.beginningOfDocument, offset: range.location),
               let end = view.position(from: start, offset: range.length),
               let target = view.textRange(from: start, to: end) {
                view.replace(target, withText: flat)
                report(view)
            }
            return false
        }
    }
}

/// 第一次放上畫面就叫出鍵盤。
final class CaptionTextView: UITextView {
    private var hasAsked = false
    /// 第一次出現時游標放在這一點旁邊。
    var startPoint: CGPoint?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !hasAsked else { return }
        hasAsked = true
        // 還在排版面，晚一輪才叫得出來。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.placeCursor()
            _ = self.becomeFirstResponder()
        }
    }

    private func placeCursor() {
        guard let startPoint, bounds.width > 0 else { return }
        layoutIfNeeded()
        // 點的範圍比字高，上下超出去的拉回字上。
        let y: CGFloat = min(max(startPoint.y, 1), max(1, bounds.height - 1))
        guard let place = closestPosition(to: CGPoint(x: startPoint.x, y: y)) else { return }
        selectedTextRange = textRange(from: place, to: place)
    }
}
