import SwiftUI

// 第十三輪主畫面重排：排法 A（工具列掛在提詞框下）、排法 B（工具排在快門上方）、提詞框調整模式。
// 兩種排法用同一份 PromptTools（能不能按、按了做什麼），只換擺放，邏輯不複製兩份。

/// 提詞框在預覽區裡的位置。只管直放；橫放照舊是貼著鏡頭的一直欄（RecordingView 的 PromptBand）。
enum PromptFrame {
    /// 上緣留的空白，和原本的提詞一樣。
    static let topInset: CGFloat = 8
    /// 左右至少留這麼多。
    static let edge: CGFloat = 6

    /// 預設位置：寬 84%、高 32%，貼著上緣置中（就是原本的提詞區）。
    static func standard(in size: CGSize) -> CGRect {
        let width: CGFloat = size.width * 0.84
        let height: CGFloat = size.height * 0.32
        return CGRect(x: (size.width - width) / 2, y: topInset, width: width, height: height)
    }

    /// 再小就放不下兩三行字。
    static func minimumSize(in size: CGSize) -> CGSize {
        CGSize(width: max(150, size.width * 0.42), height: max(80, size.height * 0.12))
    }

    /// 框最低可以到哪裡。底下要留給工具列、優化鍵和快門；有人聽時字要貼著鏡頭，只能在上半部。
    static func bottomLimit(in size: CGSize, listener: Bool) -> CGFloat {
        size.height * (listener ? 0.5 : 0.78)
    }

    /// 把框收進可以放的範圍：不小於最小、不超出預覽區。
    /// 有人聽（字疊在聆聽者上、要貼鏡頭）時左右固定置中，只能上下拉，而且整個在上半部。
    static func constrain(_ rect: CGRect, in size: CGSize, listener: Bool) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let minimum = minimumSize(in: size)
        let lowest: CGFloat = bottomLimit(in: size, listener: listener)
        let maxWidth: CGFloat = size.width - edge * 2
        let maxHeight: CGFloat = lowest - topInset
        var result = rect
        result.size.width = min(max(result.width, minimum.width), maxWidth)
        result.size.height = min(max(result.height, min(minimum.height, maxHeight)), maxHeight)
        if listener {
            result.origin.x = (size.width - result.width) / 2
        } else {
            result.origin.x = min(max(result.minX, edge), size.width - edge - result.width)
        }
        result.origin.y = min(max(result.minY, topInset), lowest - result.height)
        return result
    }

    /// 存下來的比例換成這台手機上的位置。沒存過就是預設位置。
    static func resolve(_ stored: CGRect?, in size: CGSize, listener: Bool) -> CGRect {
        guard let stored else { return constrain(standard(in: size), in: size, listener: listener) }
        let rect = CGRect(x: stored.minX * size.width, y: stored.minY * size.height,
                          width: stored.width * size.width, height: stored.height * size.height)
        return constrain(rect, in: size, listener: listener)
    }

    /// 存成比例，換手機、換尺寸都套得上。
    static func relative(_ rect: CGRect, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                      width: rect.width / size.width, height: rect.height / size.height)
    }

    /// 眼神線：框的中心低過預覽區高度的三分之一，看字時眼睛會明顯往下飄。
    static func lineY(in size: CGSize) -> CGFloat {
        size.height / 3
    }

    static func isLow(_ rect: CGRect, in size: CGSize) -> Bool {
        rect.midY > lineY(in: size)
    }

    // MARK: - 排法 A 的工具列

    static let toolbarHeight: CGFloat = 54
    /// 七顆鈕排得下的寬度。
    static let toolbarMinWidth: CGFloat = 320

    /// 工具列放在框正下方；下面放不下就放到框上面。
    static func toolbarFrame(below rect: CGRect, in size: CGSize) -> CGRect {
        let width: CGFloat = min(max(rect.width, toolbarMinWidth), size.width - edge * 2)
        let half: CGFloat = width / 2
        let midX: CGFloat = min(max(rect.midX, edge + half), size.width - edge - half)
        var top: CGFloat = rect.maxY + 8
        if top + toolbarHeight > size.height * 0.86, rect.minY - 8 - toolbarHeight >= 4 {
            top = rect.minY - 8 - toolbarHeight
        }
        return CGRect(x: midX - half, y: top, width: width, height: toolbarHeight)
    }
}

/// 回開頭、上下一行、試捲、跟讀、調整字框：能不能按、按了做什麼。排法 A 的工具列和排法 B 的工具排共用。
struct PromptTools {
    /// 有字在捲（或放不下要捲的重點），可以一下回到開頭。
    var rewinds: Bool
    /// 上一行／下一行（分段錄影沒在錄時是換段）。
    var jumps: Bool
    /// 照念的字可以自己捲（試捲）。重點是靜止的，不用播。
    var scrolls: Bool
    /// 跟讀這顆要不要放。提綱的重點不跟聲音。
    var showsVoice: Bool
    /// 有字，調整字框、字大小才有意思。
    var hasPrompt: Bool
    /// 錄影中、倒數、接片、剛錄完一段還沒決定：不能調字框。
    var canAdjust: Bool
    /// 倒數、錄影、接片中。
    var isBusy: Bool
    let onRewind: () -> Void
    let onJump: (_ forward: Bool) -> Void
    let onPlay: () -> Void
    let onVoice: () -> Void
    let onAdjust: () -> Void
}

/// 排法 A：掛在提詞框正下方的一條工具列。圖示照設計稿，沒有字，旁白念得到名字。
struct PromptToolbar: View {
    @EnvironmentObject private var settings: SettingsStore
    /// 播放中才寫「暫停」。捲動位置不發布，這裡只在播放、停下來時重畫。
    @ObservedObject var prompter: TeleprompterModel
    let tools: PromptTools
    let showsFontRow: Bool
    let onFontSize: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if tools.rewinds {
                slot { circle("arrow.up.to.line", label: "回開頭", action: tools.onRewind) }
            }
            if tools.jumps {
                slot { circle("chevron.up", label: "提詞往上跳") { tools.onJump(false) } }
                slot { circle("chevron.down", label: "提詞往下跳") { tools.onJump(true) } }
            }
            if tools.scrolls {
                slot { playButton }
            }
            if tools.showsVoice {
                slot {
                    circle("waveform", label: "語音跟隨", isOn: settings.voiceFollow, action: tools.onVoice)
                        .accessibilityValue(settings.voiceFollow ? "開" : "關")
                }
            }
            slot { fontButton }
            slot {
                circle("arrow.up.left.and.arrow.down.right", label: "調整提詞框位置和大小", action: tools.onAdjust)
                    .disabled(!tools.canAdjust)
                    .opacity(tools.canAdjust ? 1 : 0.35)
            }
        }
        .padding(5)
        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 每顆平分寬度，鍵少的時候不會擠在一邊。
    private func slot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity)
    }

    private func circle(_ systemImage: String, label: String, isOn: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isOn ? Color.black : Color.white)
                .frame(width: 44, height: 44)
                .background(isOn ? Theme.accent : Color.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 試捲：語音跟讀壞掉時的備用自動捲動。白底最顯眼。
    private var playButton: some View {
        let playing: Bool = prompter.isPlaying
        return Button(action: tools.onPlay) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(width: 52, height: 44)
                .background(Color.white, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "暫停捲動" : "試捲")
    }

    private var fontButton: some View {
        Button(action: onFontSize) {
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                Text("大").font(.system(size: 15, weight: .bold))
                Text("小").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(showsFontRow ? Color.black : Color.white)
            .frame(width: 44, height: 44)
            .background(showsFontRow ? Theme.accent : Color.white.opacity(0.14), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(tools.isBusy)
        .opacity(tools.isBusy ? 0.35 : 1)
        .accessibilityLabel("字的大小")
    }
}

/// 字級：A−、滑桿、A＋。和設定頁的「文字大小」綁同一個值（settings.fontSize）。
struct FontSizeRow: View {
    @Binding var fontSize: Double

    static let range: ClosedRange<Double> = 16...48
    /// A−／A＋ 一次差多少。
    private let step: Double = 2

    var body: some View {
        HStack(spacing: 10) {
            sizeButton("A−", label: "字變小", delta: -step)
            Slider(value: $fontSize, in: Self.range, step: 1)
                .tint(Theme.accent)
                .accessibilityLabel("字級")
                .accessibilityValue("\(Int(fontSize))")
            sizeButton("A＋", label: "字變大", delta: step)
        }
    }

    private func sizeButton(_ title: String, label: String, delta: Double) -> some View {
        let next: Double = min(max(fontSize + delta, Self.range.lowerBound), Self.range.upperBound)
        return Button {
            fontSize = next
        } label: {
            Text(title)
                .font(.system(size: delta > 0 ? 19 : 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(next == fontSize)
        .opacity(next == fontSize ? 0.35 : 1)
        .accessibilityLabel(label)
    }
}

// MARK: - 調整模式

/// 提詞框調整模式蓋在預覽上的那一層：框外變暗、拖把手（或框裡）移動、拖右下角改大小。
/// 拖的時候只回報草稿（onDrag），放開才存（onCommit），不用每一格都寫設定。
struct PromptFrameEditor: View {
    let size: CGSize
    /// 現在畫的位置（拖的時候是草稿）。
    let rect: CGRect
    /// 有人聽：只能上下拉、在上半部。
    let listener: Bool
    let onDrag: (CGRect) -> Void
    let onCommit: (CGRect) -> Void

    /// 這一次拖動開始時的框。
    @State private var start: CGRect?

    private static let space = "promptEditor"

    var body: some View {
        ZStack(alignment: .topLeading) {
            shade
            if PromptFrame.isLow(rect, in: size) {
                eyeLine
            }
            border
            moveArea
            handle
            corner
            hint
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: Self.space)
        .animation(.easeInOut(duration: 0.2), value: PromptFrame.isLow(rect, in: size))
    }

    /// 框外變暗，也擋住點到預覽上的其他東西。
    private var shade: some View {
        Path { path in
            path.addRect(CGRect(origin: .zero, size: size))
            path.addRoundedRect(in: rect, cornerSize: CGSize(width: 16, height: 16))
        }
        .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityHidden(true)
    }

    /// 字太低時的提醒線，不擋操作。
    private var eyeLine: some View {
        let y: CGFloat = PromptFrame.lineY(in: size)
        return ZStack(alignment: .topTrailing) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
            Text("字放在這條線以上，眼神比較不會往下飄")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.6), radius: 2)
                .padding(.trailing, 12)
                .padding(.top, y + 6)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private var border: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.accent, lineWidth: 2)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
    }

    /// 框裡面也可以拖著移動，把手太小不好抓。
    private var moveArea: some View {
        Color.white.opacity(0.001)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .gesture(move)
            .accessibilityHidden(true)
    }

    private var handle: some View {
        Image(systemName: listener ? "arrow.up.and.down" : "arrow.up.and.down.and.arrow.left.and.right")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.black)
            .frame(width: 56, height: 28)
            .background(Theme.accent, in: Capsule())
            .frame(width: 72, height: 44)
            .contentShape(Rectangle())
            .position(x: rect.midX, y: rect.minY)
            .gesture(move)
            .accessibilityElement()
            .accessibilityLabel("移動提詞框")
            .accessibilityAdjustableAction { direction in
                nudge(direction == .increment ? 20 : -20)
            }
    }

    private var corner: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(Color.black)
            .frame(width: 26, height: 26)
            .background(Theme.accent, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(x: rect.maxX, y: rect.maxY)
            .gesture(resize)
            .accessibilityLabel("改提詞框大小")
    }

    /// 怎麼操作。框下面放得下就放下面，不然放上面。
    private var hint: some View {
        let text: String = listener
            ? "拖上面的把手上下移動，拖右下角改大小\n有人聽時字要貼著鏡頭，只能放在上半部"
            : "拖上面的把手移動，拖右下角改大小"
        let below: Bool = rect.maxY + 70 < size.height
        let y: CGFloat = below ? rect.maxY + 40 : max(24, rect.minY - 40)
        return Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.92))
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: size.width - 32)
            .position(x: size.width / 2, y: y)
            .allowsHitTesting(false)
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let base = begin()
                onDrag(moved(base, by: value.translation))
            }
            .onEnded { value in
                let base = begin()
                start = nil
                onCommit(moved(base, by: value.translation))
            }
    }

    private var resize: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let base = begin()
                onDrag(resized(base, by: value.translation, snap: true))
            }
            .onEnded { value in
                let base = begin()
                start = nil
                onCommit(resized(base, by: value.translation, snap: false))
            }
    }

    /// 這一次拖動從哪個框開始。
    private func begin() -> CGRect {
        if let start { return start }
        start = rect
        return rect
    }

    private func moved(_ base: CGRect, by translation: CGSize) -> CGRect {
        let dx: CGFloat = listener ? 0 : translation.width
        return PromptFrame.constrain(base.offsetBy(dx: dx, dy: translation.height), in: size, listener: listener)
    }

    /// 拖右下角。置中的時候往右拉一點，兩邊一起變寬。
    /// 拖的時候寬度八點一格：寬度一變提詞整篇就要重排，長稿每一格都排會卡。
    private func resized(_ base: CGRect, by translation: CGSize, snap: Bool) -> CGRect {
        var width: CGFloat = base.width + translation.width * (listener ? 2 : 1)
        if snap { width = (width / 8).rounded() * 8 }
        let next = CGRect(x: base.minX, y: base.minY, width: width, height: base.height + translation.height)
        return PromptFrame.constrain(next, in: size, listener: listener)
    }

    /// 旁白上下滑一下移動一點。
    private func nudge(_ dy: CGFloat) {
        onCommit(PromptFrame.constrain(rect.offsetBy(dx: 0, dy: dy), in: size, listener: listener))
    }
}

/// 調整模式下方的面板：字級、回到預設位置、完成。
struct PromptAdjustPanel: View {
    @Binding var fontSize: Double
    let onReset: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text("字級")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .fixedSize()
                FontSizeRow(fontSize: $fontSize)
            }
            HStack(spacing: 10) {
                Button(action: onReset) {
                    Text("回到預設位置")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.white.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Button(action: onDone) {
                    Text("完成")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 24)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
