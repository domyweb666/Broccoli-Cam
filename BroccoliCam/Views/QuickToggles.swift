import SwiftUI

/// 橫放時主畫面側邊的一條快速開關。預設只放語音跟隨、一鍵優化兩顆；
/// 設定裡打開「主畫面也放構圖和防抖鍵」才多出構圖線、防抖（QC-0012，回報 #87）。直放見 RecordingView.rail。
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
    /// 每一顆圓鈕的邊長，至少 44。
    let side: CGFloat
    let onVoice: () -> Void
    let onLook: () -> Void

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
        ToggleKit(settings: settings, camera: camera, isBusy: isBusy, angle: angle, side: side)
    }

    var body: some View {
        VStack(spacing: 4) {
            if showsVoice {
                kit.voice(voice, action: onVoice)
            }
            kit.look(onLook)
            if kit.showsGuide {
                kit.guide
            }
            if kit.showsStabilization {
                kit.stabilization
            }
        }
        .padding(3)
        .background(.black.opacity(isBusy ? 0.18 : 0.35),
                    in: RoundedRectangle(cornerRadius: side / 2 + 3, style: .continuous))
    }
}

/// 直放時右邊那排多出來的構圖、防抖（設定打開才有）。
struct ExtraQuickKeys: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    let isBusy: Bool

    private var kit: ToggleKit {
        ToggleKit(settings: settings, camera: camera, isBusy: isBusy, angle: 0, side: 48,
                  captions: false, offFill: CutLook.glass)
    }

    var body: some View {
        if kit.showsGuide {
            kit.guide
        }
        if kit.showsStabilization {
            kit.stabilization
        }
    }
}

/// 跟讀、優化、構圖、防抖四顆的做法。橫放那條和直放右邊那排共用，邏輯只寫一次。
private struct ToggleKit {
    let settings: SettingsStore
    let camera: CameraService
    let isBusy: Bool
    let angle: Double
    let side: CGFloat
    /// 圓鈕底下寫不寫短字。直放不寫，旁白照樣念。
    var captions: Bool = true
    /// 關著時的圓鈕底色。
    var offFill: Color = .clear

    var showsGuide: Bool {
        settings.showAllQuickToggles
    }

    var showsStabilization: Bool {
        settings.showAllQuickToggles && camera.availableStabilizations.count > 1
    }

    /// 跟讀的四種樣子（研究 21 改善 6）。
    func voice(_ state: VoiceState, action: @escaping () -> Void) -> some View {
        QuickButton(systemImage: state.symbol, isOn: state == .on, caption: Self.voiceCaption(state),
                    label: state.accessibilityLabel, value: "",
                    angle: angle, side: side, dim: isBusy && state != .lost ? 0.6 : 1,
                    tone: state == .lost ? .lost : (state == .noPermission ? .noPermission : .plain),
                    showsCaption: captions, offFill: offFill, action: action)
    }

    private static func voiceCaption(_ state: VoiceState) -> String {
        switch state {
        case .off, .on: return L("跟讀")
        case .lost: return L("點我重跟")
        case .noPermission: return L("沒權限")
        }
    }

    func look(_ action: @escaping () -> Void) -> some View {
        QuickButton(systemImage: "wand.and.stars", isOn: settings.lookEnabled, caption: L("優化"),
                    label: L("一鍵優化"), value: settings.lookEnabled ? L("開") : L("關"),
                    angle: angle, side: side, dim: isBusy ? 0.25 : 1,
                    showsCaption: captions, offFill: offFill, action: action)
            .disabled(isBusy)
    }

    var guide: some View {
        let settings = self.settings
        return QuickButton(systemImage: guideImage, isOn: settings.guideStyle != .off, caption: L("構圖"),
                           label: L("構圖線"), value: settings.guideStyle.label,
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
        return QuickButton(systemImage: "figure.walk.motion", isOn: current != .off, caption: L("防抖"),
                           label: L("防抖"), value: current.label,
                           angle: angle, side: side,
                           badge: current == .strong ? L("強") : nil, dim: isBusy ? 0.25 : 1,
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
    /// 直放只放圓鈕，不寫短字。
    var showsCaption: Bool = true
    /// 關著時的圓鈕底色。
    var offFill: Color = .clear
    let action: () -> Void

    /// 直放時的大小：圓鈕在上、短字在下；不寫短字就只有圓鈕。
    private var uprightSize: CGSize {
        guard showsCaption else { return CGSize(width: side, height: side) }
        return CGSize(width: side, height: side + QuickToggles.captionHeight)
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
                .contentShape(Rectangle())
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
            .minimumScaleFactor(0.6)
            .frame(width: uprightSize.width, height: QuickToggles.captionTextHeight)
            .accessibilityHidden(true)
    }

    /// 「強」一個字（中文、日文），圓的剛好；英文、韓文是好幾個字，圓的包不住。
    private static func badgeShape(_ badge: String) -> AnyShape {
        badge.count == 1 ? AnyShape(Circle()) : AnyShape(Capsule())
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
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(3)
                        .background(.black.opacity(0.75), in: Self.badgeShape(badge))
                }
            }
    }
}

/// 橫放時提詞旁邊的跳轉鍵：往上、往下各一顆。
struct JumpKeys: View {
    let angle: Double
    let side: CGFloat
    let onJump: (_ forward: Bool) -> Void

    var body: some View {
        // 橫放時使用者看到的「上」是手機的右邊（90）或左邊（-90），左右排看起來才是上下。
        HStack(spacing: 6) {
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
