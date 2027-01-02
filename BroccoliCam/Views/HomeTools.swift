import SwiftUI

// 直放主畫面的工具：提詞框的位置、點提詞才出現的幾顆鍵、「更多」半頁、素材縮圖、提詞框調整模式。

/// 直放時被鍵占掉的地方，提詞框要讓開。
struct PromptObstacles {
    /// 下面那一疊（分段列、收音、錄影鍵）連同離底的空隙有多高。
    var controls: CGFloat = 0
    /// 右邊那排鍵從哪個高度開始。
    var railTop: CGFloat = .infinity
}

/// 提詞框在預覽區裡的位置。只管直放；橫放照舊是貼著鏡頭的一直欄（RecordingView 的 PromptBand）。
enum PromptFrame {
    /// 上緣留的空白，和原本的提詞一樣。
    static let topInset: CGFloat = 8
    /// 左右至少留這麼多。
    static let edge: CGFloat = 6
    /// 右邊那排鍵占的寬度：鍵 48 加離螢幕邊 12。
    static let railWidth: CGFloat = 60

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

    /// 框最低可以到哪裡。不能壓到下面那一疊鍵；有人聽時字要貼著鏡頭，只能在上半部。
    /// 鍵再高也留得下最小的框。
    static func bottomLimit(in size: CGSize, listener: Bool, controls: CGFloat = 0) -> CGFloat {
        let usual: CGFloat = size.height * (listener ? 0.5 : 0.78)
        return max(min(usual, size.height - controls), topInset + minimumSize(in: size).height)
    }

    /// 把框收進可以放的範圍：不小於最小、不超出預覽區、不被鍵蓋住。
    /// 有人聽（字疊在聆聽者上、要貼鏡頭）時左右固定置中，只能上下拉，而且整個在上半部。
    /// 低到碰到右邊那排鍵時，右緣多讓一截：先往左移，移不動才變窄。
    static func constrain(_ rect: CGRect, in size: CGSize, listener: Bool,
                          avoiding obstacles: PromptObstacles = PromptObstacles()) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let minimum = minimumSize(in: size)
        let lowest: CGFloat = bottomLimit(in: size, listener: listener, controls: obstacles.controls)
        let maxHeight: CGFloat = lowest - topInset
        var result = rect
        // 先定高低，才知道會不會碰到右邊那排鍵。
        result.size.height = min(max(result.height, min(minimum.height, maxHeight)), maxHeight)
        result.origin.y = min(max(result.minY, topInset), lowest - result.height)
        let right: CGFloat = edge + (result.maxY > obstacles.railTop ? railWidth : 0)
        // 有人聽時框要置中，左右一起讓。
        let maxWidth: CGFloat = size.width - right - (listener ? right : edge)
        result.size.width = min(max(result.width, minimum.width), maxWidth)
        if listener {
            result.origin.x = (size.width - result.width) / 2
        } else {
            result.origin.x = min(max(result.minX, edge), size.width - right - result.width)
        }
        return result
    }

    /// 存下來的比例換成這台手機上的位置。沒存過就是預設位置。
    /// 只管畫在哪，存的值不動。
    static func resolve(_ stored: CGRect?, in size: CGSize, listener: Bool,
                        avoiding obstacles: PromptObstacles = PromptObstacles()) -> CGRect {
        guard let stored else {
            return constrain(standard(in: size), in: size, listener: listener, avoiding: obstacles)
        }
        let rect = CGRect(x: stored.minX * size.width, y: stored.minY * size.height,
                          width: stored.width * size.width, height: stored.height * size.height)
        return constrain(rect, in: size, listener: listener, avoiding: obstacles)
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

    /// 調整模式的說明照中心擺在框外 40 點。字超過兩行就再往外推，才不會壓到框和右下角的把手；兩行以內不動。
    static func hintShift(height: CGFloat, centerY: CGFloat, below: Bool) -> CGFloat {
        let extra: CGFloat = height / 2 - 26
        guard extra > 0 else { return 0 }
        return below ? extra : max(-extra, height / 2 - centerY)
    }

    // MARK: - 提詞下面那排鍵

    static let toolbarHeight: CGFloat = 54
    /// 五顆鈕排得開的寬度。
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
        case .off: return L("跟讀，關著")
        case .on: return L("跟讀，正在跟")
        case .lost: return L("跟讀跟丟了，點一下從目前這行重新聽")
        case .noPermission: return L("跟讀沒有權限，點了開系統設定")
        }
    }
}

/// 回開頭、上下一行、試捲、跟讀、調整字框：能不能按、按了做什麼。提詞下面那排鍵和「更多」共用。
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

/// 跟讀鍵：關著、在跟、跟丟、沒權限四種樣子。
struct VoiceKey: View {
    let state: VoiceState
    let action: () -> Void

    var body: some View {
        IconKey(icon: .symbol(state.symbol), label: state.accessibilityLabel, name: L("跟讀"),
                isOn: state == .on, tint: tint, action: action)
            .overlay {
                if state == .lost {
                    Circle()
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    private var tint: Color {
        switch state {
        case .off, .on: return .white
        case .lost: return Theme.accent
        case .noPermission: return .white.opacity(0.6)
        }
    }
}

/// 提詞框下面那排鍵。平常收著，點了提詞才出來；字自己在捲、還沒錄影的時候也留著，才停得下來。
/// 錄影中跟讀跟丟了，那一顆會自己出來，點了重跟。
struct PromptKeys: View {
    /// 播放中才寫「暫停」。捲動位置不發布，這裡只在播放、停下來時重畫。
    @ObservedObject var prompter: TeleprompterModel
    let tools: PromptTools
    /// 剛點過提詞，或開著旁白。
    let isRevealed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLost: Bool {
        tools.showsVoice && tools.voice == .lost
    }

    private var isOpen: Bool {
        isRevealed || (!tools.isBusy && prompter.isPlaying)
    }

    var body: some View {
        HStack(spacing: 12) {
            if isOpen {
                // 錄影中不能回開頭：按到整篇跳回去，這條多半要重錄（研究 21 改善 7）。
                if tools.rewinds && !tools.isBusy {
                    IconKey(icon: "arrow.up.to.line", label: L("回開頭"), action: tools.onRewind)
                }
                if tools.jumps {
                    IconKey(icon: "chevron.up", label: L("往上跳")) { tools.onJump(false) }
                    IconKey(icon: "chevron.down", label: L("往下跳")) { tools.onJump(true) }
                }
                if tools.scrolls {
                    IconKey(icon: prompter.isPlaying ? "pause.fill" : "play.fill",
                            label: prompter.isPlaying ? L("暫停") : L("試捲"), action: tools.onPlay)
                }
            }
            // 沒在錄的時候，跟讀在右邊那排。
            if tools.showsVoice, tools.isBusy, isOpen || isLost {
                VoiceKey(state: tools.voice, action: tools.onVoice)
                    .overlay(alignment: .top) {
                        if isLost {
                            LostPill()
                                .fixedSize()
                                .offset(y: -(LostPill.height + 4))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            }
        }
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isOpen)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: tools.voice)
    }
}

/// 跟丟時跟讀鍵上方的短字。不是按鈕，說明放在鍵的旁白裡。
private struct LostPill: View {
    static let height: CGFloat = 24

    var body: some View {
        Text("跟丟了")
            .font(.caption.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(Theme.accent)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: Self.height)
            .background(Color.black.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: 1))
    }
}

/// 「更多」半頁：主畫面沒放的工具。按了要做事的先把半頁收起來，調字的大小不收。
struct MoreTools: View {
    @ObservedObject var prompter: TeleprompterModel
    let tools: PromptTools
    @Binding var fontSize: Double
    /// 錄前暖身（設定開著才給）。
    let onWarmup: (() -> Void)?
    /// 橫著拍的說明。
    let onSideways: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if tools.hasPrompt {
                TileRow {
                    if tools.scrolls {
                        key(prompter.isPlaying ? L("暫停") : L("試捲"), prompter.isPlaying ? "pause.fill" : "play.fill",
                            action: tools.onPlay)
                    }
                    if tools.rewinds {
                        key(L("回開頭"), "arrow.up.to.line", action: tools.onRewind)
                    }
                    key(L("字框"), "rectangle.dashed", action: tools.onAdjust)
                        .accessibilityLabel("調整提詞框位置和大小")
                        .disabled(!tools.canAdjust)
                }
                FontSizeRow(fontSize: $fontSize)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 60)
                    .background(CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            TileRow {
                if let onWarmup {
                    key(L("暖身"), "mouth", action: onWarmup)
                }
                key(L("橫著拍"), "rectangle", action: onSideways)
            }
        }
        .padding(.bottom, 12)
    }

    private func key(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        TileKey(title, icon: .symbol(symbol)) {
            close()
            action()
        }
    }
}

/// 左下角的素材鍵：最近一支的縮圖。有東西還沒處理完，就加黃框和數字。
struct MaterialsThumbKey: View {
    /// 還沒存的影片裡最新的一支；沒有就拿最近的字幕專案。
    let newest: URL?
    /// 素材頁、完成頁關掉就換一個，縮圖重抓一次。
    let refresh: Int
    let count: Int
    let label: String
    let action: () -> Void

    @State private var image: UIImage?

    private struct Source: Hashable {
        let url: URL?
        let refresh: Int
    }

    private static let side: CGFloat = 48

    var body: some View {
        HoldNameButton(name: L("素材"), label: label, action: action) {
            picture
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(count > 0 ? CutLook.warn : Color.white, lineWidth: 2)
                        .padding(-2)
                }
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        badge
                    }
                }
                .contentShape(Rectangle())
        }
        .task(id: Source(url: newest, refresh: refresh)) {
            image = await load()
        }
    }

    @ViewBuilder
    private var picture: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CutLook.glass)
        }
    }

    private var badge: some View {
        Text("\(count)")
            .font(.system(size: 13, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(CutLook.warnInk)
            .padding(.horizontal, 4)
            .frame(minWidth: 22, minHeight: 22)
            .background(CutLook.warn, in: Capsule())
            .offset(x: 7, y: -7)
            .accessibilityHidden(true)
    }

    private func load() async -> UIImage? {
        if let newest, let made = await MaterialsLibrary.makeThumbnail(newest, at: 0.5) { return made }
        guard let entry = try? await CaptionStore.shared.list().first(where: { !$0.isMissingVideo }),
              let clip = entry.project?.clips.first else { return nil }
        let url: URL = CaptionStore.shared.url(clip.file, in: entry.id)
        return await MaterialsLibrary.makeThumbnail(url, at: (clip.start ?? 0) + 0.5)
    }
}

/// 下面那排只有圖示的鍵。
struct HomeKey<Glyph: View>: View {
    let name: String
    let label: String
    let action: () -> Void
    @ViewBuilder let glyph: () -> Glyph

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HoldNameButton(name: name, label: label, action: action) {
            glyph()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                .opacity(isEnabled ? 1 : 0.35)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
    }
}

/// 拍攝模式的圖示：直的畫面，上面是字、下面是人。
struct ModeGlyph: View {
    var body: some View {
        VStack(spacing: 2.5) {
            Capsule().frame(width: 10, height: 2)
            Capsule().frame(width: 10, height: 2)
            Image(systemName: "person.fill")
                .font(.system(size: 8.5, weight: .bold))
                .padding(.top, 1)
        }
        .frame(width: 20, height: 26)
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(lineWidth: 2.2)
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
            sizeButton("A−", label: L("字變小"), delta: -step)
            Slider(value: $fontSize, in: Self.range, step: 1)
                .tint(Theme.accent)
                .accessibilityLabel("字級")
                .accessibilityValue("\(Int(fontSize))")
            sizeButton("A＋", label: L("字變大"), delta: step)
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
    /// 跟主畫面讓開同一批鍵，放開後才不會再跳一下。
    let obstacles: PromptObstacles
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
            // 上下多蓋一截，安全區外面也要暗。
            path.addRect(CGRect(origin: .zero, size: size).insetBy(dx: 0, dy: -100))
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
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.6), radius: 2)
                .padding(.horizontal, 12)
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
            ? L("拖上面的把手上下移動，拖右下角改大小\n有人聽時字要貼著鏡頭，只能放在上半部")
            : L("拖上面的把手移動，拖右下角改大小")
        let below: Bool = rect.maxY + 70 < size.height
        let y: CGFloat = below ? rect.maxY + 40 : max(24, rect.minY - 40)
        return Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.92))
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: size.width - 32)
            .visualEffect { content, proxy in
                content.offset(y: PromptFrame.hintShift(height: proxy.size.height, centerY: y, below: below))
            }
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
        return constrained(base.offsetBy(dx: dx, dy: translation.height))
    }

    /// 拖右下角。置中的時候往右拉一點，兩邊一起變寬。
    /// 拖的時候寬度八點一格：寬度一變提詞整篇就要重排，長稿每一格都排會卡。
    private func resized(_ base: CGRect, by translation: CGSize, snap: Bool) -> CGRect {
        var width: CGFloat = base.width + translation.width * (listener ? 2 : 1)
        if snap { width = (width / 8).rounded() * 8 }
        let next = CGRect(x: base.minX, y: base.minY, width: width, height: base.height + translation.height)
        return constrained(next)
    }

    /// 旁白上下滑一下移動一點。
    private func nudge(_ dy: CGFloat) {
        onCommit(constrained(rect.offsetBy(dx: 0, dy: dy)))
    }

    private func constrained(_ next: CGRect) -> CGRect {
        PromptFrame.constrain(next, in: size, listener: listener, avoiding: obstacles)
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
