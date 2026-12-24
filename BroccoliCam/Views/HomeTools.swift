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
    /// 五顆鈕排得開的寬度（每顆中心距約 60 以上）。
    static let toolbarMinWidth: CGFloat = 300

    /// 工具列放在框正下方；下面放不下就放到框上面。上下都放不下就貼著看得到的最下面，蓋住一點框。
    /// reserved 是預覽下緣被控制列蓋住的高度。
    static func toolbarFrame(below rect: CGRect, in size: CGSize, reserved: CGFloat = 0) -> CGRect {
        let width: CGFloat = min(max(rect.width, toolbarMinWidth), size.width - edge * 2)
        let half: CGFloat = width / 2
        let midX: CGFloat = min(max(rect.midX, edge + half), size.width - edge - half)
        var top: CGFloat = rect.maxY + 8
        let visible: CGFloat = size.height - reserved - 4
        if top + toolbarHeight > min(size.height * 0.86, visible) {
            let above: CGFloat = rect.minY - 8 - toolbarHeight
            top = above >= 4 ? above : min(top, visible - toolbarHeight)
        }
        return CGRect(x: midX - half, y: top, width: width, height: toolbarHeight)
    }

    // MARK: - 「更多」第二列和字級條

    /// 工具列、第二列、字級條之間的空隙（30-prototype-spec 1.5：第二列在工具列下 6pt）。
    static let rowGap: CGFloat = 6
    /// 字級條連底色的高度。
    static let fontRowHeight: CGFloat = 54

    /// 第二列和字級條中心的高度。
    struct ExtraRows: Equatable {
        let more: CGFloat
        let font: CGFloat
    }

    /// 平常排在工具列下面。提詞框拉得很低時下面放不下，字級條會跑出預覽、被錄影鍵那一排蓋住，改排到上面。
    /// 兩列一起算，按「大小」的時候第二列才不會換位置。
    /// reserved 是預覽下緣被控制列蓋住的高度。
    static func extraRows(toolbar: CGRect, prompt: CGRect, moreHeight: CGFloat,
                          in size: CGSize, reserved: CGFloat) -> ExtraRows {
        let total: CGFloat = moreHeight + rowGap + fontRowHeight
        let lowest: CGFloat = size.height - reserved - 4
        // 從 top 往下排：第二列、字級條。
        func downward(from top: CGFloat) -> ExtraRows {
            ExtraRows(more: top + moreHeight / 2, font: top + moreHeight + rowGap + fontRowHeight / 2)
        }
        // 從 bottom 往上排：第二列靠近工具列，字級條在它上面。
        func upward(from bottom: CGFloat) -> ExtraRows {
            ExtraRows(more: bottom - moreHeight / 2, font: bottom - moreHeight - rowGap - fontRowHeight / 2)
        }
        let isAbove: Bool = toolbar.midY < prompt.minY
        let below: CGFloat = toolbar.maxY + rowGap
        if !isAbove, below + total <= lowest { return downward(from: below) }
        // 字的上面有空位就放那裡，調大小時看得到字。
        let bottom: CGFloat = min(toolbar.minY, prompt.minY) - rowGap
        if bottom - total >= 4 { return upward(from: bottom) }
        // 上下都沒空位：蓋在提詞框上，不蓋工具列（「更多」要按得到才收得起來）。
        return isAbove ? downward(from: below) : upward(from: toolbar.minY - rowGap)
    }
}

/// 跟讀鈕現在的樣子（研究 21 改善 6：三種樣子讓鈕講實話，加上關著）。
enum VoiceState: Equatable {
    /// 設定關著。
    case off
    /// 在跟：奶油白實心。
    case on
    /// 這一條錄影中跟丟了，提詞已改回固定速度：奶油白外框、不實心，點一下從目前這行重新聽。
    case lost
    /// 沒有語音辨識權限：灰底、波形加斜線，點了開系統設定。
    case noPermission

    var symbol: String {
        self == .noPermission ? "waveform.slash" : "waveform"
    }

    /// 旁白念的名字（30-prototype-spec A4 第 6 項）。
    var accessibilityLabel: String {
        switch self {
        case .off: return "跟讀，關著"
        case .on: return "跟讀，正在跟"
        case .lost: return "跟讀跟丟了，點一下從目前這行重新聽"
        case .noPermission: return "跟讀沒有權限，點了開系統設定"
        }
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
    /// 跟讀鈕的樣子。
    var voice: VoiceState
    /// 有字，調整字框、字大小才有意思。
    var hasPrompt: Bool
    /// 錄影中、倒數、接片、剛錄完一段還沒決定：不能調字框。
    var canAdjust: Bool
    /// 倒數、錄影、接片中。回開頭、大小、字框在這時候原地停用（研究 21 改善 7）。
    var isBusy: Bool
    let onRewind: () -> Void
    let onJump: (_ forward: Bool) -> Void
    let onPlay: () -> Void
    let onVoice: () -> Void
    let onAdjust: () -> Void
}

/// 排法 A 的圓鈕樣子，第一列和「更多」展開的第二列共用。
enum ToolCircle {
    static let side: CGFloat = 44
    /// 一般的深灰圓。
    static let fill = Color.white.opacity(0.14)
    /// 「更多」展開時的底。
    static let openFill = Color.white.opacity(0.24)
    /// 停用時的底和圖示（30-prototype-spec A4：白 6% 底、白 30% 圖示）。
    static let disabledFill = Color.white.opacity(0.06)
    static let disabledInk = Color.white.opacity(0.3)
    /// 沒權限的灰底 #3A3A3C。
    static let noPermissionFill = Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255)
}

/// 排法 A：掛在提詞框正下方的一條工具列（研究 21 改善 7、40-decisions #9 #15）。
/// 五顆：往上、往下、試捲、跟讀、更多（三點）。回開頭、大小、字框收進「更多」展開的第二列。
/// 用不到的鍵換成一樣大的空位，旁邊的鍵不移位（要保留的優點 9）。
struct PromptToolbar: View {
    /// 播放中才寫「暫停」。捲動位置不發布，這裡只在播放、停下來時重畫。
    @ObservedObject var prompter: TeleprompterModel
    let tools: PromptTools
    /// 第二列展開了。
    let showsMore: Bool
    let onMore: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            slot(tools.jumps) { circle("chevron.up", label: "往上跳") { tools.onJump(false) } }
            slot(tools.jumps) { circle("chevron.down", label: "往下跳") { tools.onJump(true) } }
            slot(tools.scrolls) { playButton }
            slot(tools.showsVoice) { voiceButton }
            slot(true) { moreButton }
        }
        .padding(5)
        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 每顆平分寬度；用不到的留一樣大的空位。
    @ViewBuilder
    private func slot<Content: View>(_ shown: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        if shown {
            content().frame(maxWidth: .infinity)
        } else {
            Color.clear
                .frame(width: ToolCircle.side, height: ToolCircle.side)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }

    private func circle(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: ToolCircle.side, height: ToolCircle.side)
                .background(ToolCircle.fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 試捲：語音跟讀壞掉時的備用自動捲動。退一階，跟其他鍵一樣是深灰圓（研究 21 改善 7）。
    /// 錄影中這顆是暫停。
    private var playButton: some View {
        let playing: Bool = prompter.isPlaying
        return Button(action: tools.onPlay) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: ToolCircle.side, height: ToolCircle.side)
                .background(ToolCircle.fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "暫停" : "試捲")
    }

    /// 跟讀。跟丟時鈕上方多一顆不收點擊的短字「跟丟了」（40-decisions #9）。
    private var voiceButton: some View {
        VoiceCircle(state: tools.voice, action: tools.onVoice)
            .overlay(alignment: .top) {
                if tools.voice == .lost {
                    LostPill()
                        .fixedSize()
                        // 工具列內距 5，再空 4：小膠囊底邊離工具列上緣 4pt（30-prototype-spec A4 第 4 項）。
                        .offset(y: -(LostPill.height + 9))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: tools.voice)
    }

    /// 更多：三點（40-decisions #15，同一列已經有往下的箭頭）。錄影、倒數中原地停用。
    private var moreButton: some View {
        let enabled: Bool = !tools.isBusy
        return Button(action: onMore) {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? Color.white : ToolCircle.disabledInk)
                .frame(width: ToolCircle.side, height: ToolCircle.side)
                .background(enabled ? (showsMore ? ToolCircle.openFill : ToolCircle.fill) : ToolCircle.disabledFill,
                            in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(enabled ? "更多工具" : "更多工具，錄影中不能用")
        .accessibilityValue(showsMore ? "已展開" : "已收起")
    }
}

/// 跟讀的圓鈕：關著、在跟、跟丟、沒權限四種樣子。
struct VoiceCircle: View {
    let state: VoiceState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: state.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: ToolCircle.side, height: ToolCircle.side)
                .background(fill, in: Circle())
                .overlay {
                    if state == .lost {
                        Circle().strokeBorder(Theme.accent, lineWidth: 2)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.accessibilityLabel)
    }

    private var fill: Color {
        switch state {
        case .off: return ToolCircle.fill
        case .on: return Theme.accent
        case .lost: return Color.black.opacity(0.4)
        case .noPermission: return ToolCircle.noPermissionFill
        }
    }

    private var ink: Color {
        switch state {
        case .off: return .white
        case .on: return .black
        case .lost: return Theme.accent
        case .noPermission: return .white.opacity(0.6)
        }
    }
}

/// 排法 A 跟丟時鈕上方的短字。不是按鈕，說明放在鈕的旁白裡。
struct LostPill: View {
    static let height: CGFloat = 24

    var body: some View {
        Text("跟丟了")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: Self.height)
            .background(Color.black.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: 1))
    }
}

/// 排法 A 按「更多」展開的第二列：回開頭、大小、字框，每顆下面配字（40-decisions #9）。
/// 錄影、倒數中整列收起；回開頭、大小、字框在這時候本來就不能用。
struct PromptMoreRow: View {
    let tools: PromptTools
    /// 字級條開著，「大小」亮起來。
    let showsFontRow: Bool
    let onFontSize: () -> Void

    /// 圓鈕 44＋空 2＋字 16，上下內距各 4。
    static let height: CGFloat = 70
    static let width: CGFloat = 207

    var body: some View {
        HStack(spacing: 0) {
            cell(caption: "回開頭", shown: tools.rewinds, enabled: !tools.isBusy, label: "回開頭",
                 action: tools.onRewind) { on in
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(on ? Color.white : ToolCircle.disabledInk)
            }
            cell(caption: "大小", shown: tools.hasPrompt, enabled: !tools.isBusy, isOn: showsFontRow,
                 label: "字的大小", action: onFontSize) { on in
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    Text("大").font(.system(size: 15, weight: .bold))
                    Text("小").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(showsFontRow ? Color.black : (on ? Color.white : ToolCircle.disabledInk))
            }
            cell(caption: "字框", shown: tools.hasPrompt, enabled: tools.canAdjust,
                 label: "調整提詞框位置和大小", action: tools.onAdjust) { on in
                Image(systemName: "rectangle.dashed")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(on ? Color.white : ToolCircle.disabledInk)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .frame(width: Self.width, height: Self.height)
        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder
    private func cell<Icon: View>(caption: String, shown: Bool, enabled: Bool, isOn: Bool = false, label: String,
                                  action: @escaping () -> Void,
                                  @ViewBuilder icon: (_ enabled: Bool) -> Icon) -> some View {
        if shown {
            Button(action: action) {
                VStack(spacing: 2) {
                    icon(enabled)
                        .frame(width: ToolCircle.side, height: ToolCircle.side)
                        .background(isOn ? Theme.accent : (enabled ? ToolCircle.fill : ToolCircle.disabledFill),
                                    in: Circle())
                    Text(caption)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(enabled ? Color.white : ToolCircle.disabledInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(height: 16)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel(label)
        } else {
            Color.clear
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }
}

/// 倒數 A 版：跨在提詞框上緣的「回開頭」膠囊（30-prototype-spec A3 第 3 項）。
/// 自己看著提詞：字已經在開頭就不出，按了回到開頭也馬上收起。
struct CountdownBackPill: View {
    @ObservedObject var prompter: TeleprompterModel
    let rect: CGRect

    var body: some View {
        ZStack {
            if prompter.hasStarted {
                Button {
                    prompter.reset()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.to.line")
                            .font(.system(size: 12, weight: .semibold))
                        Text("回開頭")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.black.opacity(0.7), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1))
                    // 看得到的 28 高，點得到的上下外擴到 44。
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .fixedSize()
                .accessibilityLabel("回到開頭")
                .transition(.opacity)
            }
        }
        // 左緣對齊提詞框，中心比框頂高 4：一半在框外，不壓到第一行字。
        .frame(width: max(rect.width, 1), height: 44, alignment: .leading)
        .position(x: rect.midX, y: rect.minY - 4)
        .animation(.easeInOut(duration: 0.2), value: prompter.hasStarted)
    }
}

/// 第一次沒稿：提詞框的位置放「貼上」主鍵和「不看稿直接錄」（研究 21 改善 8 A 版、40-decisions #10）。
/// 只放鍵，不放說明句（帳本 #4、4.5）。
struct EmptyPromptView: View {
    let rect: CGRect
    let onPaste: (String) -> Void
    let onNoScript: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            // 系統的貼上鍵：按了直接貼，不跳「允許貼上」框。字由系統決定（繁中寫「貼上」）。
            PasteButton(payloadType: String.self) { strings in
                let text: String = strings.joined(separator: "\n")
                DispatchQueue.main.async {
                    onPaste(text)
                }
            }
            .labelStyle(.titleAndIcon)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Theme.accent)
            .accessibilityLabel("貼上稿子")

            Button(action: onNoScript) {
                Text("不看稿直接錄")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(width: rect.width, height: rect.height)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .position(x: rect.midX, y: rect.midY)
        .transition(.opacity)
    }
}

/// 字級：A−、滑桿、A＋。調的是 settings.fontSize；設定頁那條「文字大小」拿掉了，只在主畫面調。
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
