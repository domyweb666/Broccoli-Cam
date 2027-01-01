import SwiftUI
import UIKit

/// 提詞區塊：固定在預覽頂端、緊鄰前鏡頭的窄區塊。
/// 只是預覽上的 Overlay，不會進入影片；可以蓋住預覽中的臉。
struct TeleprompterView: View {
    @ObservedObject var model: TeleprompterModel
    let text: String
    let fontSize: CGFloat
    let backgroundOpacity: Double
    /// 點了某一行，給那一行開頭的 UTF-16 位置。
    var onTapOffset: ((Int) -> Void)? = nil
    /// 點了一下就先叫這個；回 true 表示這一下用掉了，不跳行。
    var onTap: (() -> Bool)? = nil
    /// 倒數中：起點行加一圈奶油白細框，看得出開錄會從哪一行開始（研究 21 改善 7 倒數 A 版）。
    var marksStart = false
    /// 錄影中：框下緣漸淡那一帶不收「從這一行開始」的點擊，伸手按工具列偏上一點不會跳行（研究 21 改善 7）。
    var ignoresFadeTaps = false

    @State private var drag: DragState?

    /// 下緣從這個比例開始漸淡，和 mask 一致。
    private static let fadeStart: CGFloat = 0.78

    /// 手指按著的這一次。
    private struct DragState {
        let origin: CGPoint
        /// 手指移動夠多、算是在滑動時的捲動位置；還沒算滑動是 nil。
        var startOffset: CGFloat?
        /// 算滑動那一刻手指已經走了多少，扣掉才不會跳一下。
        var slack: CGFloat = 0
    }

    /// 手指移動超過這麼多才算滑動，不到就是點一下。
    private static let dragThreshold: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let width = max(0, geo.size.width - 28)
            let layout = model.layout(for: text, width: width, fontSize: fontSize)
            // 捲動位置和唸到哪不經過這裡的 body，由 model 直接推給畫字的 view。
            PromptLines(layout: layout, model: model)
                .frame(width: width, height: geo.size.height)
                .frame(width: geo.size.width, height: geo.size.height)
                .overlay(alignment: .topLeading) {
                    if marksStart, let line = startLine(in: layout) {
                        startMark(line, width: geo.size.width)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(text)
                .onAppear {
                    model.viewportHeight = geo.size.height
                }
                .onChange(of: geo.size) { _, size in
                    model.viewportHeight = size.height
                }
        }
        .background(Color.black.opacity(backgroundOpacity))
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: Self.fadeStart),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .contentShape(Rectangle())
        .gesture(touch)
    }

    /// 點一下和滑動用同一個手勢分：移動夠多就是滑動，放開時沒怎麼動就是點一下。
    private var touch: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                var state = drag ?? DragState(origin: value.startLocation)
                // 上一次被系統打斷、沒有收到放開，就當成新的一次。
                if state.origin != value.startLocation {
                    state = DragState(origin: value.startLocation)
                }
                let distance = hypot(value.translation.width, value.translation.height)
                if state.startOffset == nil && distance >= Self.dragThreshold {
                    state.startOffset = model.offset
                    state.slack = value.translation.height
                }
                if let start = state.startOffset {
                    model.setOffset(start - (value.translation.height - state.slack))
                }
                drag = state
            }
            .onEnded { value in
                let moved = drag?.origin == value.startLocation && drag?.startOffset != nil
                drag = nil
                let distance = hypot(value.translation.width, value.translation.height)
                guard !moved, distance < Self.dragThreshold else { return }
                if onTap?() == true { return }
                guard let onTapOffset else { return }
                if ignoresFadeTaps, model.viewportHeight > 0,
                   value.location.y > model.viewportHeight * Self.fadeStart { return }
                if let utf16Offset = model.lineStart(atViewY: value.location.y, in: text) {
                    onTapOffset(utf16Offset)
                }
            }
    }
}

extension TeleprompterView {
    /// 開錄會從哪一行開始：捲動位置上緣那一行（不算空行）。
    fileprivate func startLine(in layout: PromptLayout?) -> PromptLayout.Line? {
        guard let layout else { return nil }
        let top: CGFloat = model.offset - 0.5
        return layout.lines.first { !$0.isBlank && $0.top + $0.height > top }
    }

    /// 起點行的細框：奶油白 1pt、圓角 8、不填色（30-prototype-spec A3 第 2 項）。
    fileprivate func startMark(_ line: PromptLayout.Line, width: CGFloat) -> some View {
        let y: CGFloat = TeleprompterModel.topPadding - model.offset + line.top
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 1)
            .frame(width: max(0, width - 16), height: line.height + 2)
            .offset(x: 8, y: y - 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 提綱的重點：一張大字，靜止不動，貼著鏡頭。
/// 比提詞大一點，眼睛掃一下就知道要講什麼；放不下再縮，縮到最小還放不下就改成可以用手或跳轉鍵捲的。
struct PromptPointView: View {
    let model: TeleprompterModel
    let text: String
    let fontSize: CGFloat
    let backgroundOpacity: Double
    /// 可以捲的時候，點了某一行。
    var onTapOffset: ((Int) -> Void)? = nil
    /// 點了一下就先叫這個，跟 TeleprompterView 一樣。
    var onTap: (() -> Bool)? = nil
    /// 是不是放不下、要捲。
    var onScrolls: (Bool) -> Void = { _ in }

    var body: some View {
        GeometryReader { geo in
            card(in: geo.size)
        }
    }

    private func card(in size: CGSize) -> some View {
        let box = CGSize(width: max(0, size.width - 28),
                         height: max(0, size.height - TeleprompterModel.topPadding * 2))
        let isReady: Bool = box.width > 1 && box.height > 1
        let fitted: PromptLayout? = isReady ? model.pointLayout(for: text, in: box, fontSize: fontSize) : nil
        let scrolls: Bool = isReady && fitted == nil
        return ZStack {
            if scrolls {
                TeleprompterView(model: model, text: text, fontSize: fontSize,
                                 backgroundOpacity: backgroundOpacity, onTapOffset: onTapOffset, onTap: onTap)
            } else {
                still(fitted, width: box.width, size: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: scrolls, initial: true) { _, value in
            onScrolls(value)
        }
    }

    private func still(_ layout: PromptLayout?, width: CGFloat, size: CGSize) -> some View {
        PromptLines(layout: layout, model: nil)
            .frame(width: width, height: size.height)
            .frame(width: size.width, height: size.height)
            .background(Color.black.opacity(backgroundOpacity))
            .contentShape(Rectangle())
            .onTapGesture { _ = onTap?() }
            .accessibilityElement()
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// 畫提詞的文字。用的就是換算用的那一份排版，點到哪行、捲到哪行才不會差。
/// 整篇一鏡到底的稿子很長，只留看得到的那幾行，一行一個小圖層；捲動時只搬位置，不重畫。
/// 捲動位置、唸到哪每一格都在變，不放在這裡：放在這裡就要每一格重算整個 SwiftUI body。
/// 由 model 直接推給 PromptLinesUIView；這裡只在排版換了、或 view 第一次出來時，當下去 model 讀一次。
private struct PromptLines: UIViewRepresentable {
    let layout: PromptLayout?
    /// 捲動位置和唸到哪的來源。重點那張靜止的是 nil：停在最上面、不變色。
    let model: TeleprompterModel?

    func makeUIView(context: Context) -> PromptLinesUIView {
        PromptLinesUIView(frame: .zero)
    }

    func updateUIView(_ view: PromptLinesUIView, context: Context) {
        view.attach(to: model)
        view.show(layout, offset: model?.offset ?? 0, spoken: model?.spokenOffset ?? 0)
    }

    static func dismantleUIView(_ view: PromptLinesUIView, coordinator: ()) {
        view.detach()
    }
}

private final class PromptLinesUIView: UIView {
    private var layout: PromptLayout?
    private var offset: CGFloat = 0
    /// 唸到第幾個字（UTF-16），這之前的字變綠。
    private var spoken = 0
    private let content = UIView()
    private var lineViews: [Int: PromptLineUIView] = [:]
    /// 正在跟著哪個 model 捲，和登記的號碼。
    private weak var source: TeleprompterModel?
    private var listener: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func show(_ next: PromptLayout?, offset nextOffset: CGFloat, spoken nextSpoken: Int) {
        if layout !== next {
            layout = next
            removeLines { _ in true }
        }
        offset = nextOffset
        spoken = nextSpoken
        refresh()
    }

    /// 跟著這個 model 捲。換了 model 就把舊的登記取消。
    func attach(to model: TeleprompterModel?) {
        guard model !== source else { return }
        detach()
        guard let model else { return }
        source = model
        listener = model.observeScroll { [weak self] offset, spoken in
            self?.scrolled(to: offset, spoken: spoken)
        }
    }

    func detach() {
        if let listener {
            source?.stopObservingScroll(listener)
        }
        listener = nil
        source = nil
    }

    /// model 推過來的新位置。每一格都會來，沒變就不動。
    private func scrolled(to nextOffset: CGFloat, spoken nextSpoken: Int) {
        guard nextOffset != offset || nextSpoken != spoken else { return }
        offset = nextOffset
        spoken = nextSpoken
        refresh()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    private func refresh() {
        guard let layout, bounds.height > 0 else { return }
        let shift = TeleprompterModel.topPadding - offset
        content.frame = CGRect(x: 0, y: shift, width: layout.width, height: layout.height)
        let margin = PromptLineUIView.margin
        let lowest = -shift - margin
        let highest = bounds.height - shift + margin
        // 行是由上往下排好的，用二分搜尋找看得到的那一段，長稿每一格才不用整篇掃一遍。
        let lines = layout.lines
        let first = Self.firstIndex(in: lines) { $0.top + $0.height >= lowest }
        let end = Self.firstIndex(in: lines) { $0.top > highest }
        let visible = first..<max(first, end)
        removeLines { !visible.contains($0) }
        for index in visible {
            let line = lines[index]
            // 分段線也算空行（跳轉不停在線上），但要畫出橫線和「第 N 段」。
            guard !line.isBlank || line.dividerLabel != nil else { continue }
            if let existing = lineViews[index] {
                existing.setSpoken(spoken)
            } else {
                let view = PromptLineUIView(layout: layout, line: line, spoken: spoken)
                content.addSubview(view)
                lineViews[index] = view
            }
        }
    }

    /// 第一個符合條件的行；都不符合是 lines.count。條件要是前面的行都不符合、從某一行起都符合。
    private static func firstIndex(in lines: [PromptLayout.Line], where isPast: (PromptLayout.Line) -> Bool) -> Int {
        var low = 0
        var high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if isPast(lines[mid]) {
                high = mid
            } else {
                low = mid + 1
            }
        }
        return low
    }

    private func removeLines(where gone: (Int) -> Bool) {
        for (index, view) in lineViews where gone(index) {
            view.removeFromSuperview()
            lineViews[index] = nil
        }
    }
}

/// 一行字。
private final class PromptLineUIView: UIView {
    /// 四周多留一點，陰影和超出行高的筆畫才不會被切掉。
    static let margin: CGFloat = 8

    private let layout: PromptLayout
    private let line: PromptLayout.Line
    private var spoken: Int

    init(layout: PromptLayout, line: PromptLayout.Line, spoken: Int) {
        self.layout = layout
        self.line = line
        self.spoken = Self.clamped(spoken, to: line)
        let frame = CGRect(x: 0, y: line.top, width: layout.width, height: line.height)
        super.init(frame: frame.insetBy(dx: -Self.margin, dy: -Self.margin))
        isOpaque = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        return nil
    }

    /// 這一行裡唸到的位置沒變就不重畫。
    func setSpoken(_ next: Int) {
        let value = Self.clamped(next, to: line)
        guard value != spoken else { return }
        spoken = value
        setNeedsDisplay()
    }

    private static func clamped(_ spoken: Int, to line: PromptLayout.Line) -> Int {
        min(max(spoken, line.start), line.end)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        layout.draw(line, spoken: spoken, at: CGPoint(x: Self.margin, y: Self.margin - line.top),
                    in: context, bounds: bounds)
    }
}
