import SwiftUI
import UIKit

/// 正在拉構圖的哪一條滑桿。拉的時候半頁降到只剩那一條，露出預覽上的頭像框或格線（30-prototype-spec D2）。
enum GuideSliderDrag: Equatable {
    case opacity
    case size
}

/// 主畫面「拍攝模式」半頁的內容：提詞、構圖線、錄的時候看到。選了不關，可以一次調好幾樣。
/// 看多少字、有沒有人聽、看不看得到自己只在這裡調，設定頁不再重複一份（QC-0012，回報 #94）。
struct ModePicker: View {
    @EnvironmentObject private var settings: SettingsStore
    /// 正在拉的構圖滑桿。拉的時候這裡只畫那一條。
    @Binding var dragging: GuideSliderDrag?

    /// 「有人聽」底下打開的是哪一樣。
    @State private var opened: ListenerOption?

    private enum ListenerOption {
        case person
        case layout
        case reaction
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    /// 有稿時字要貼著鏡頭，聆聽者只能墊在字後面，只有這兩種擺得下（規則在 PreviewStack.layout）。
    private static func worksWithPrompter(_ layout: CompanionLayout) -> Bool {
        layout == .fullCall || layout == .alignFirst
    }

    /// 畫面上實際生效的擺法。選了用不了的那幾種，有字時會被當成視訊通話。
    /// 只改顯示，不改存的值：切回「不看」時原本的選擇還在。
    private var effectiveLayout: CompanionLayout {
        let chosen: CompanionLayout = settings.companionLayout
        guard settings.usesPrompter else { return chosen }
        return Self.worksWithPrompter(chosen) ? chosen : .fullCall
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if dragging == nil {
                promptGroup
            }
            guideGroup
            if dragging == nil {
                seeGroup
            }
        }
        .padding(.bottom, dragging == nil ? 12 : 4)
    }

    // MARK: - 三組

    private var promptGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("提詞"))
            TileRow {
                ForEach(PromptAmount.allCases) { amount in
                    let selected: Bool = settings.promptAmount == amount
                    TileKey(amount.label, isOn: selected) {
                        settings.promptAmount = amount
                    } art: {
                        ModeArt(kind: amount.art, isOn: selected)
                    }
                }
            }
        }
    }

    /// 構圖線選哪一種；選了九宮格或頭像框，底下才有濃淡、大小。
    /// 拉滑桿時只留那一條，其他都收起來（滑桿本身留在同一個位置上，手指拉著不會斷）。
    private var guideGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            if dragging == nil {
                SectionLabel(title: L("構圖線"))
                TileRow {
                    ForEach([GuideStyle.off, .grid, .head]) { style in
                        let selected: Bool = settings.guideStyle == style
                        TileKey(style.label, isOn: selected) {
                            settings.guideStyle = style
                        } art: {
                            ModeArt(kind: style.art, isOn: selected)
                        }
                    }
                }
            }
            if settings.guideStyle != .off {
                VStack(spacing: 12) {
                    if dragging != .size {
                        guideSlider(.opacity, title: L("濃淡"), value: $settings.guideOpacity, range: 0.2...1)
                    }
                    if settings.guideStyle == .head && dragging != .opacity {
                        guideSlider(.size, title: L("頭像框大小"), value: $settings.guideScale, range: 0.7...1.4)
                    }
                }
                .foregroundStyle(Color.white)
                .tint(Theme.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(dragging == nil ? CutLook.sheetKey : Color.clear,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    /// 構圖滑桿：名稱、數值、滑桿。按下去半頁降矮，放開長回來。
    private func guideSlider(_ kind: GuideSliderDrag, title: String, value: Binding<Double>,
                             range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(SettingsView.percent(value.wrappedValue))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range, step: 0.05) { editing in
                dragging = editing ? kind : nil
            }
            .accessibilityLabel(title)
            .accessibilityValue(SettingsView.percent(value.wrappedValue))
        }
    }

    /// 「自己」「有人聽」二選一，加一顆「自己黑屏」。黑屏存的還是 hideSelf（40-decisions #12），換大類時不動它。
    private var seeGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("錄的時候看到"))
            TileRow {
                seeTile(L("自己"), listens: false)
                seeTile(L("有人聽"), listens: true)
            }
            ModeSwitch(title: L("自己黑屏"), systemImage: "eye.slash", isOn: $settings.hideSelf,
                       spokenOn: L("錄的時候看不到自己"), spokenOff: L("錄的時候看得到自己"),
                       hint: L("臉跑出畫面會淡回來提醒你"))
            if settings.hasListener {
                listenerRow
                listenerDetail
            }
        }
    }

    private func seeTile(_ title: String, listens: Bool) -> some View {
        let selected: Bool = settings.hasListener == listens
        let dark: Bool = settings.hideSelf
        let kind: ModeArt.Kind
        let result: String
        switch (listens, dark) {
        case (false, false):
            kind = .me
            result = L("錄的時候只看到自己")
        case (false, true):
            kind = .black
            result = L("錄的時候全黑，提詞照樣看得到")
        case (true, false):
            kind = .both
            result = L("錄的時候看到聆聽者和自己")
        case (true, true):
            kind = .listener
            result = L("錄的時候只看到聆聽者")
        }
        return TileKey(title, isOn: selected) {
            settings.hasListener = listens
        } art: {
            ModeArt(kind: kind, isOn: selected)
        }
        .accessibilityLabel("\(title)，\(result)")
    }

    // MARK: - 有人聽

    private var listenerRow: some View {
        TileRow {
            if CompanionAssets.available.count > 1 {
                optionKey(L("換人"), systemImage: "person.wave.2", option: .person)
            }
            optionKey(L("擺法"), systemImage: "rectangle.portrait", option: .layout)
            optionKey(L("反應"), systemImage: "face.smiling", option: .reaction)
        }
    }

    private func optionKey(_ title: String, systemImage: String, option: ListenerOption) -> some View {
        let isOpen: Bool = opened == option
        return Button {
            opened = isOpen ? nil : option
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isOpen ? CutLook.ink : Color.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isOpen ? Theme.accent : CutLook.sheetKey,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "已展開" : "已收起")
    }

    @ViewBuilder
    private var listenerDetail: some View {
        switch opened {
        case .person?:
            PersonPicker()
        case .layout?:
            layoutPicker
        case .reaction?:
            ModeSwitch(title: L("即時反應"), systemImage: "face.smiling", isOn: $settings.instantReaction,
                       spokenOn: L("聆聽者會跟著你的停頓和音量點頭、抬眉"), spokenOff: L("聆聽者自己隨意點頭"))
        case nil:
            EmptyView()
        }
    }

    private var layoutPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.usesPrompter {
                Text("有稿時字要貼著鏡頭，聆聽者只能墊在字後面，所以只有這兩種")
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(CompanionLayout.allCases) { layout in
                    layoutButton(layout)
                }
            }
        }
    }

    /// 擺法按了只選不關，可以一個一個比（研究 21 改善 10）。
    private func layoutButton(_ layout: CompanionLayout) -> some View {
        let usable: Bool = !settings.usesPrompter || Self.worksWithPrompter(layout)
        // 選取框畫在實際生效的那顆，不畫在變灰、按不了的那顆上。
        let selected: Bool = effectiveLayout == layout
        let hint: String = usable ? "" : L("有稿時字要貼著鏡頭，只能用視訊通話或對位再開講")
        return Button {
            settings.companionLayout = layout
        } label: {
            VStack(spacing: 10) {
                LayoutThumb(layout: layout, selected: selected)
                Text(layout.label)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .modifier(ModeCard(selected: selected, height: 140))
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(usable ? 1 : 0.35)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(hint)
    }
}

private struct SectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color(red: 184 / 255, green: 184 / 255, blue: 190 / 255))
            .accessibilityAddTraits(.isHeader)
    }
}

/// 一整條都能按的開關。Toggle 只有右邊那一小塊會切，所以外面包一顆按鈕，旁白一句念完。
private struct ModeSwitch: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    let spokenOn: String
    let spokenOff: String
    var hint: String = ""

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 26)
                Text(title)
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Toggle(title, isOn: $isOn)
                    .labelsHidden()
                    .tint(Theme.switchOn)
                    .allowsHitTesting(false)
            }
            .foregroundStyle(Color.white)
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(title)，\(isOn ? L("開著") : L("關著"))，\(isOn ? spokenOn : spokenOff)")
        .accessibilityHint(hint)
        .accessibilityAction { isOn.toggle() }
    }
}

// MARK: - 小圖

/// 選項上面那張 38×48 的小圖：一個直的畫面，裡面是選了會看到的東西。線條顏色跟著外面。
private struct ModeArt: View {
    enum Kind {
        case fullText
        case points
        case noText
        case plain
        case grid
        case head
        case me
        case black
        case both
        case listener
    }

    let kind: Kind
    let isOn: Bool

    private var tile: Color { isOn ? Theme.accent : CutLook.sheetKey }

    var body: some View {
        ZStack {
            if kind == .black {
                RoundedRectangle(cornerRadius: 6)
                    .inset(by: 1)
                    .fill(Color.black)
            }
            content
            RoundedRectangle(cornerRadius: 6)
                .inset(by: 1)
                .stroke(lineWidth: 1.7)
        }
        .frame(width: 38, height: 48)
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .plain, .black:
            EmptyView()
        case .fullText:
            lines([(7, 11, 31, 11), (7, 18, 31, 18), (7, 25, 31, 25), (7, 32, 23, 32)], width: 2)
        case .points:
            lines([(14, 13, 31, 13), (14, 24, 31, 24), (14, 35, 26, 35),
                   (7.5, 13, 7.6, 13), (7.5, 24, 7.6, 24), (7.5, 35, 7.6, 35)], width: 2.6)
        case .noText:
            lines([(12, 17, 26, 31), (26, 17, 12, 31)], width: 2)
        case .grid:
            lines([(13, 1, 13, 47), (25, 1, 25, 47), (1, 16.5, 37, 16.5), (1, 31.5, 37, 31.5)], width: 1.3)
        case .head:
            headOutline
                .stroke(style: StrokeStyle(lineWidth: 1.7, dash: [3, 2.5]))
        case .me:
            Self.person(x: 19, y: 18, radius: 5.6, half: 10, top: 8, bottom: 19)
        case .listener:
            listenerOutline
                .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
        case .both:
            ZStack {
                listenerOutline
                    .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                smallWindow.fill(tile)
                smallWindow.stroke(lineWidth: 1.7)
                Self.person(x: 28, y: 34, radius: 2.4, half: 4, top: 3.3, bottom: 8)
            }
        }
    }

    private func lines(_ list: [(CGFloat, CGFloat, CGFloat, CGFloat)], width: CGFloat) -> some View {
        Path { path in
            for (x1, y1, x2, y2) in list {
                path.move(to: CGPoint(x: x1, y: y1))
                path.addLine(to: CGPoint(x: x2, y: y2))
            }
        }
        .stroke(style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private var headOutline: Path {
        Path { path in
            path.addEllipse(in: CGRect(x: 11.5, y: 9.5, width: 15, height: 19))
            path.move(to: CGPoint(x: 6, y: 44))
            path.addCurve(to: CGPoint(x: 19, y: 32.5), control1: CGPoint(x: 7, y: 36), control2: CGPoint(x: 12, y: 32.5))
            path.addCurve(to: CGPoint(x: 32, y: 44), control1: CGPoint(x: 26, y: 32.5), control2: CGPoint(x: 31, y: 36))
        }
    }

    private var listenerOutline: Path {
        Path { path in
            path.addEllipse(in: CGRect(x: 10.8, y: 9.8, width: 10.4, height: 10.4))
            path.move(to: CGPoint(x: 6.5, y: 33))
            path.addCurve(to: CGPoint(x: 16, y: 22.5), control1: CGPoint(x: 6.5, y: 26),
                          control2: CGPoint(x: 10.3, y: 22.5))
            path.addCurve(to: CGPoint(x: 25.5, y: 33), control1: CGPoint(x: 21.7, y: 22.5),
                          control2: CGPoint(x: 25.5, y: 26))
            path.move(to: CGPoint(x: 25, y: 10.5))
            path.addQuadCurve(to: CGPoint(x: 25, y: 18.5), control: CGPoint(x: 27.8, y: 14.5))
            path.move(to: CGPoint(x: 28.5, y: 8))
            path.addQuadCurve(to: CGPoint(x: 28.5, y: 21), control: CGPoint(x: 32.8, y: 14.5))
        }
    }

    private var smallWindow: Path {
        Path(roundedRect: CGRect(x: 21.5, y: 28, width: 13, height: 17), cornerRadius: 3)
    }

    /// 實心的人：頭和肩膀。top、bottom 是肩膀上下緣離頭中心多遠。
    private static func person(x: CGFloat, y: CGFloat, radius: CGFloat, half: CGFloat,
                               top: CGFloat, bottom: CGFloat) -> Path {
        Path { path in
            path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            let side: CGFloat = (bottom - top) * 0.32
            path.move(to: CGPoint(x: x - half, y: y + bottom))
            path.addCurve(to: CGPoint(x: x, y: y + top), control1: CGPoint(x: x - half, y: y + top + side),
                          control2: CGPoint(x: x - half * 0.6, y: y + top))
            path.addCurve(to: CGPoint(x: x + half, y: y + bottom), control1: CGPoint(x: x + half * 0.6, y: y + top),
                          control2: CGPoint(x: x + half, y: y + top + side))
            path.closeSubpath()
        }
    }
}

extension PromptAmount {
    fileprivate var art: ModeArt.Kind {
        switch self {
        case .full: return .fullText
        case .outline: return .points
        case .none: return .noText
        }
    }
}

extension GuideStyle {
    fileprivate var art: ModeArt.Kind {
        switch self {
        case .off: return .plain
        case .grid: return .grid
        case .head: return .head
        }
    }
}

extension PromptAmount {
    /// 選單和主畫面用的圖示。
    var symbol: String {
        switch self {
        case .full: return "text.alignleft"
        case .outline: return "list.bullet"
        case .none: return "text.badge.xmark"
        }
    }
}

/// 聆聽者的頭像橫排。只換人，不關選單，可以一個一個比。
private struct PersonPicker: View {
    @EnvironmentObject private var settings: SettingsStore

    private let side: CGFloat = 72

    var body: some View {
        HStack(spacing: 16) {
            ForEach(CompanionAssets.available) { person in
                personButton(person)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private func personButton(_ person: CompanionPerson) -> some View {
        let selected = CompanionAssets.resolve(settings.companionPerson) == person
        return Button {
            settings.companionPerson = person
        } label: {
            face(person)
                .frame(width: side, height: side)
                .clipShape(Circle())
                .padding(4)
                .overlay {
                    Circle()
                        .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 3)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(person.accessibilityName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 定格圖放大到臉，眼睛在圓的中間。裁法和圓形頭像的擺法一樣。
    private func face(_ person: CompanionPerson) -> some View {
        let height = side * 2.6
        return ZStack(alignment: .top) {
            Theme.accent.opacity(0.4)
            if let image = CompanionAssets.thumbnail(person) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: height * 9 / 16, height: height)
                    .offset(y: side / 2 - height * 0.21)
            }
        }
        .frame(width: side, height: side, alignment: .top)
    }
}

/// 擺法那幾張卡的外觀。
private struct ModeCard: ViewModifier {
    let selected: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(selected ? Theme.accent : CutLook.sheetKey,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// 擺法的小示意圖：灰的是自己，另一個顏色是聆聽者，橢圓是頭。
private struct LayoutThumb: View {
    let layout: CompanionLayout
    let selected: Bool

    private let w: CGFloat = 45
    private let h: CGFloat = 80

    private var me: Color { selected ? Color.black.opacity(0.35) : Color.white.opacity(0.28) }
    private var head: Color { selected ? Color.white : Color.white.opacity(0.85) }
    private var her: Color { selected ? Color.black.opacity(0.75) : Theme.accent }

    var body: some View {
        ZStack(alignment: .top) {
            switch layout {
            case .circle:
                selfBox(w, h)
                Circle().fill(her).frame(width: 16, height: 16).padding(.top, 3)
            case .topCard:
                selfBox(w, h)
                box(14, 24, 3).padding(.top, 3)
            case .fullCall:
                box(w, h, 5)
                selfBox(14, 25).offset(x: 13, y: 50)
            case .eyeStrip:
                selfBox(w, h)
                box(30, 10, 4).padding(.top, 3)
            case .fullFrame:
                VStack(spacing: 2) {
                    box(28, 27, 3)
                    selfBox(28, 50)
                }
            case .alignFirst:
                selfBox(w, h)
                box(14, 25, 3).offset(x: 13, y: 50)
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(head)
                    .offset(x: 13, y: 57)
            }
        }
        .frame(width: w, height: h, alignment: .top)
        .accessibilityHidden(true)
    }

    private func box(_ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(her)
            .frame(width: width, height: height)
    }

    private func selfBox(_ width: CGFloat, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(layout == .fullCall ? Color.black.opacity(0.6) : me)
            .frame(width: width, height: height)
            .overlay {
                Ellipse()
                    .fill(head)
                    .frame(width: width * 0.36, height: width * 0.52)
                    .offset(y: -height * 0.08)
            }
    }
}
