import SwiftUI

/// 主畫面側邊的一條快速開關。預設只放語音跟隨、一鍵優化兩顆；
/// 設定裡打開「主畫面也放構圖和防抖鍵」才多出構圖線、防抖（QC-0012，回報 #87）。
/// 第十三輪起直放時跟讀移到工具列（排法 A）或工具排（排法 B），這一條只剩優化（加構圖、防抖）；橫放照舊。
/// 每顆是「圓形圖示＋底下一行短字」，一眼看得懂是幹嘛的。
/// 版面不跟著手機轉，橫放時每顆各自轉正（和控制列一樣）。
struct QuickToggles: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    /// 倒數、錄影、接片中。只剩語音跟隨能按，整條變淡，錄影時才不會分心。
    let isBusy: Bool
    /// 提綱的重點不跟聲音，這顆就不顯示。
    let showsVoice: Bool
    /// 跟讀鈕的樣子（在跟、跟丟、沒權限、關著）。
    let voice: VoiceState
    let angle: Double
    /// 每一顆圓鈕的邊長，至少 44（compact 的狀態排是 36，點擊範圍外擴到 44）。
    let side: CGFloat
    /// 直放新版面（12 月改版）：排成一橫排、不寫短字，放在膠囊列旁邊或預覽下緣。
    var compact: Bool = false
    /// compact 時關著的圓鈕底色，跟旁邊的膠囊同一個底。
    var chipFill: Color = .clear
    let onVoice: () -> Void
    let onLook: () -> Void
    /// 錄前暖身的按鈕（設定開著、直放才給）。nil 就不放這顆。
    var onWarmup: (() -> Void)?

    /// 圖示和底下短字之間的空隙。
    fileprivate static let captionGap: CGFloat = 2
    /// 短字那一行的高度。字級上限 xLarge 的 caption2 放得下。
    fileprivate static let captionTextHeight: CGFloat = 16
    /// 每顆比圓鈕多出來的長度（短字＋空隙）。
    fileprivate static let captionHeight: CGFloat = captionGap + captionTextHeight

    /// 會顯示幾顆。外面算高度和這裡實際排的都用這個，兩邊才會一致。
    /// 一鍵優化一定在；構圖線、防抖要設定裡打開才放，防抖還要裝置有兩種以上可以切。
    static func count(showsVoice: Bool, showsAll: Bool, stabilizationChoices: Int) -> Int {
        var total = 1
        if showsVoice { total += 1 }
        if showsAll {
            total += 1
            if stabilizationChoices > 1 { total += 1 }
        }
        return total
    }

    /// 整條的高度，外面用來決定放得下哪一種大小。
    /// 橫放時每顆轉了 90 度，短字跑到旁邊，佔的長度只剩圓鈕那麼長。
    static func fullHeight(side: CGFloat, count: Int, sideways: Bool) -> CGFloat {
        let n: CGFloat = CGFloat(max(count, 1))
        let unit: CGFloat = sideways ? side : side + captionHeight
        return unit * n + 4 * (n - 1) + 3 * 2
    }

    private var kit: ToggleKit {
        ToggleKit(settings: settings, camera: camera, isBusy: isBusy, angle: angle, side: side,
                  captions: !compact, offFill: compact ? chipFill : .clear)
    }

    var body: some View {
        if compact {
            // 一橫排、各自有底，不另外墊一整條底色（設計稿第一列 B、A）。
            HStack(spacing: 8) {
                buttons
            }
        } else {
            VStack(spacing: 4) {
                buttons
            }
            .padding(3)
            .background(.black.opacity(isBusy ? 0.18 : 0.35),
                        in: RoundedRectangle(cornerRadius: side / 2 + 3, style: .continuous))
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if showsVoice {
            kit.voice(voice, action: onVoice)
        }
        kit.look(onLook)
        if let onWarmup {
            kit.warmup(onWarmup)
        }
        if kit.showsGuide {
            kit.guide
        }
        if kit.showsStabilization {
            kit.stabilization
        }
    }
}

/// 排法 B：快門上方一排有字的小圓鈕。回開頭、試捲、跟讀、優化、字框（設定打開的話再加構圖、防抖）。
/// 上一行／下一行留在提詞框右下方（和以前一樣），這一排已經七顆，再塞兩顆每顆會小於 44。
struct BottomToolRow: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    /// 播放中才寫「暫停」。
    @ObservedObject var prompter: TeleprompterModel
    let tools: PromptTools
    let onLook: () -> Void
    /// 錄前暖身的按鈕（設定開著才給）。nil 就不放這顆。
    var onWarmup: (() -> Void)?

    private let side: CGFloat = 44

    /// 這一排的高度（圓鈕＋短字＋上下留白），外面算控制列蓋進預覽多少用。
    static let height: CGFloat = 44 + QuickToggles.captionHeight + 6

    private var kit: ToggleKit {
        ToggleKit(settings: settings, camera: camera, isBusy: tools.isBusy, angle: 0, side: side)
    }

    var body: some View {
        // 前五格一定佔位：用不到的換成一樣大的空位，旁邊的鍵不移位（要保留的優點 9）。
        HStack(spacing: 0) {
            if tools.rewinds {
                // 錄影、倒數中原地停用，位置不動（研究 21 改善 7）。
                slot(QuickButton(systemImage: "arrow.up.to.line", isOn: false, caption: "回開頭",
                                 label: "回開頭", value: "", angle: 0, side: side,
                                 dim: tools.isBusy ? 0.3 : 1, action: tools.onRewind)
                    .disabled(tools.isBusy))
            } else {
                blank
            }
            if tools.scrolls {
                let playing: Bool = prompter.isPlaying
                slot(QuickButton(systemImage: playing ? "pause.fill" : "play.fill", isOn: false,
                                 caption: playing ? "暫停" : "試捲", label: playing ? "暫停" : "試捲",
                                 value: "", angle: 0, side: side, action: tools.onPlay))
            } else {
                blank
            }
            if tools.showsVoice {
                slot(kit.voice(tools.voice, captionWidth: 70, action: tools.onVoice))
            } else {
                blank
            }
            slot(kit.look(onLook))
            if let onWarmup {
                slot(kit.warmup(onWarmup))
            }
            if tools.hasPrompt {
                slot(QuickButton(systemImage: "rectangle.dashed", isOn: false, caption: "字框",
                                 label: "調整提詞框位置和大小", value: "", angle: 0, side: side,
                                 dim: tools.canAdjust ? 1 : 0.3, action: tools.onAdjust)
                    .disabled(!tools.canAdjust))
            } else {
                blank
            }
            if kit.showsGuide {
                slot(kit.guide)
            }
            if kit.showsStabilization {
                slot(kit.stabilization)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(.black.opacity(tools.isBusy ? 0.18 : 0.35),
                    in: RoundedRectangle(cornerRadius: side / 2 + 3, style: .continuous))
        .padding(.horizontal, 10)
    }

    private var blank: some View {
        Color.clear
            .frame(width: side, height: side + QuickToggles.captionHeight)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }

    private func slot<Content: View>(_ content: Content) -> some View {
        content.frame(maxWidth: .infinity)
    }
}

/// 跟讀、優化、構圖、防抖四顆的做法。直的那條和排法 B 的那一排共用，邏輯只寫一次。
private struct ToggleKit {
    let settings: SettingsStore
    let camera: CameraService
    let isBusy: Bool
    let angle: Double
    let side: CGFloat
    /// 圓鈕底下寫不寫短字。直放新版面的那一排不寫，旁白照樣念。
    var captions: Bool = true
    /// 關著時的圓鈕底色（直放新版面跟旁邊膠囊同底）。
    var offFill: Color = .clear

    var showsGuide: Bool {
        settings.showAllQuickToggles
    }

    var showsStabilization: Bool {
        settings.showAllQuickToggles && camera.availableStabilizations.count > 1
    }

    /// 跟讀的四種樣子（研究 21 改善 6）。captionWidth 給排法 B：一格比圓鈕寬，「跟讀・沒權限」才放得下。
    func voice(_ state: VoiceState, captionWidth: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        QuickButton(systemImage: state.symbol, isOn: state == .on, caption: Self.voiceCaption(state, wide: captionWidth != nil),
                    label: state.accessibilityLabel, value: "",
                    angle: angle, side: side, dim: isBusy && state != .lost ? 0.6 : 1,
                    tone: state == .lost ? .lost : (state == .noPermission ? .noPermission : .plain),
                    captionWidth: captionWidth, showsCaption: captions, offFill: offFill, action: action)
    }

    /// 排法 B 的字：在跟、關著「跟讀」，跟丟「點我重跟」，沒權限「跟讀・沒權限」（30-prototype-spec A4）。
    /// 側邊那條（橫放）一格只有圓鈕寬，沒權限只寫「沒權限」。
    private static func voiceCaption(_ state: VoiceState, wide: Bool) -> String {
        switch state {
        case .off, .on: return "跟讀"
        case .lost: return "點我重跟"
        case .noPermission: return wide ? "跟讀・沒權限" : "沒權限"
        }
    }

    func look(_ action: @escaping () -> Void) -> some View {
        QuickButton(systemImage: "wand.and.stars", isOn: settings.lookEnabled, caption: "優化",
                    label: "一鍵優化", value: settings.lookEnabled ? "開" : "關",
                    angle: angle, side: side, dim: isBusy ? 0.25 : 1,
                    showsCaption: captions, offFill: offFill, action: action)
            .disabled(isBusy)
    }

    /// 錄前暖身：按了才開始，錄影、倒數中停用。只寫字，不用圖示（肺的圖看不懂是什麼）。
    func warmup(_ action: @escaping () -> Void) -> some View {
        WarmupButton(side: side, inRow: captions, fill: offFill, dim: isBusy ? 0.25 : 1, action: action)
            .disabled(isBusy)
    }

    var guide: some View {
        let settings = self.settings
        return QuickButton(systemImage: guideImage, isOn: settings.guideStyle != .off, caption: "構圖",
                           label: "構圖線", value: settings.guideStyle.label,
                           angle: angle, side: side, dim: isBusy ? 0.25 : 1,
                           showsCaption: captions, offFill: offFill) {
            settings.guideStyle = settings.guideStyle.next
        }
        .disabled(isBusy)
    }

    var stabilization: some View {
        let current: StabilizationLevel = camera.effectiveStabilization(settings.stabilization)
        let settings = self.settings
        let list: [StabilizationLevel] = camera.availableStabilizations
        return QuickButton(systemImage: "figure.walk.motion", isOn: current != .off, caption: "防抖",
                           label: "防抖", value: current.label,
                           angle: angle, side: side,
                           badge: current == .strong ? "強" : nil, dim: isBusy ? 0.25 : 1,
                           showsCaption: captions, offFill: offFill) {
            guard !list.isEmpty else { return }
            let index = list.firstIndex(of: current) ?? 0
            settings.stabilization = list[(index + 1) % list.count]
        }
        .disabled(isBusy)
    }

    private var guideImage: String {
        switch settings.guideStyle {
        case .off: return "viewfinder"
        case .head: return "person.crop.rectangle"
        case .grid: return "squareshape.split.3x3"
        }
    }
}

/// 圓鈕的特殊樣子：跟讀跟丟（奶油白外框）、沒權限（灰底）。
private enum QuickTone {
    case plain
    case lost
    case noPermission
}

/// 「暖身」：一顆只有字的膠囊，高度跟旁邊的圓鈕一樣。只在直放出現，不用轉。
private struct WarmupButton: View {
    let side: CGFloat
    /// 排法 B 的那一排：旁邊的鈕底下都有短字，這顆佔一樣高，膠囊對齊圓鈕。
    let inRow: Bool
    let fill: Color
    let dim: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("暖身")
                .font(.subheadline.weight(.semibold))
                // 跟旁邊的圖示一樣設上限，字級放到很大時不會擠掉旁邊的膠囊。
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, inRow ? 8 : 12)
                .frame(height: inRow ? 32 : side)
                .background(inRow ? Color.white.opacity(0.16) : fill, in: Capsule())
                .frame(height: side)
                .padding(.bottom, inRow ? QuickToggles.captionHeight : 0)
                .opacity(dim)
                .contentShape(Rectangle().inset(by: min(0, (side - 44) / 2)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("暖身")
    }
}

private struct QuickButton: View {
    let systemImage: String
    let isOn: Bool
    /// 圖示底下的短字（跟讀、優化、構圖、防抖）。
    let caption: String
    let label: String
    let value: String
    let angle: Double
    let side: CGFloat
    var badge: String?
    /// 錄影時各顆自己淡，還能按的那顆淡得少一點。
    /// 不要改成整條一起 .opacity：iOS 26 實測那樣錄影中連還能按的語音跟隨都收不到點擊。
    var dim: Double = 1
    var tone: QuickTone = .plain
    /// 短字那一行要比圓鈕寬時給（排法 B 一格有 70 多寬）。
    var captionWidth: CGFloat?
    /// 直放新版面的那一排只放圓鈕，不寫短字。
    var showsCaption: Bool = true
    /// 關著時的圓鈕底色。
    var offFill: Color = .clear
    let action: () -> Void

    /// 直放時的大小：圓鈕在上、短字在下；不寫短字就只有圓鈕。
    private var uprightSize: CGSize {
        guard showsCaption else { return CGSize(width: side, height: side) }
        return CGSize(width: max(side, captionWidth ?? side), height: side + QuickToggles.captionHeight)
    }

    /// 圓鈕小於 44 時，點擊範圍往外擴到 44。
    private var touchInset: CGFloat {
        min(0, (side - 44) / 2)
    }

    private var iconFill: Color {
        switch tone {
        case .plain: return isOn ? Theme.accent : offFill
        case .lost: return Color.black.opacity(0.4)
        case .noPermission: return Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255)
        }
    }

    private var iconInk: Color {
        switch tone {
        case .plain: return isOn ? Color.black : Color.white
        case .lost: return Theme.accent
        case .noPermission: return Color.white.opacity(0.6)
        }
    }

    var body: some View {
        let sideways: Bool = angle != 0
        Button(action: action) {
            unit
                .frame(width: uprightSize.width, height: uprightSize.height)
                // 整顆（圖示連短字）一起轉，橫放時使用者看到的還是圖示在上、字在下。
                .rotationEffect(.degrees(angle))
                // 轉了 90 度後佔的長寬對調，外框跟著換，才不會凸出底色。
                .frame(width: sideways ? uprightSize.height : uprightSize.width,
                       height: sideways ? uprightSize.width : uprightSize.height)
                .animation(.easeInOut(duration: 0.25), value: angle)
                .opacity(dim)
                .contentShape(Rectangle().inset(by: touchInset))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    @ViewBuilder
    private var unit: some View {
        if showsCaption {
            VStack(spacing: QuickToggles.captionGap) {
                filledIcon
                captionText
            }
        } else {
            filledIcon
        }
    }

    private var filledIcon: some View {
        icon
            .background(iconFill, in: Circle())
            .overlay {
                if tone == .lost {
                    Circle().strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
    }

    private var captionText: some View {
        Text(caption)
            .font(.caption2.weight(.semibold))
            // 和圖示一樣設上限，字級放到很大時不會撐破這一條。
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(tone == .lost ? Theme.accent : Color.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: uprightSize.width, height: QuickToggles.captionTextHeight)
            .accessibilityHidden(true)
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.medium))
            // 圓鈕大小固定，字級放到很大時圖示不要超出去。
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(iconInk)
            .frame(width: side, height: side)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(.black.opacity(0.75), in: Circle())
                }
            }
    }
}

/// 提詞旁邊的跳轉鍵：往上、往下各一顆。
struct JumpKeys: View {
    let angle: Double
    let side: CGFloat
    /// 底下有自己的小窗時左右排，往下的那顆才不會疊到小窗。
    var sideBySide = false
    let onJump: (_ forward: Bool) -> Void

    var body: some View {
        // 橫放時使用者看到的「上」是手機的右邊（90）或左邊（-90），兩顆改成左右排，看起來還是上下。
        let isColumn: Bool = angle == 0 && !sideBySide
        let stack: AnyLayout = isColumn ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        stack {
            if angle > 0 {
                key(forward: true)
                key(forward: false)
            } else {
                key(forward: false)
                key(forward: true)
            }
        }
    }

    private func key(forward: Bool) -> some View {
        Button {
            onJump(forward)
        } label: {
            Image(systemName: forward ? "chevron.down" : "chevron.up")
                .font(.title3.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(.white.opacity(0.9))
                .rotationEffect(.degrees(angle))
                .frame(width: side, height: side)
                .background(.black.opacity(0.4), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(forward ? "往下跳" : "往上跳")
    }
}
