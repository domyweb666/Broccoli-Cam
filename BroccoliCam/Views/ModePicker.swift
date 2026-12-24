import SwiftUI
import UIKit

/// 正在拉構圖的哪一條滑桿。拉的時候選單降到只剩那一條，露出預覽上的頭像框或格線（30-prototype-spec D2）。
enum GuideSliderDrag: Equatable {
    case opacity
    case size
}

/// 主畫面按模式膠囊跳出來的「拍攝模式」選單。按「完成」或往下滑才關，裡面可以一次調好幾樣。
/// 不透明深色底，上面標題和「完成」，分「提詞」「聆聽者」「我的畫面」「構圖」四組（研究 21 改善 10）。
struct ModeSheet: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    /// 人自己把選單拉到最高。
    @State private var large = false
    /// 正在拉的構圖滑桿。不是 nil 時選單只剩那一條。
    @State private var dragging: GuideSliderDrag?

    /// 不透明底，跟復原條、提示條同一個深灰（bc.css --bc-sheet）。玻璃半透明時說明字在彩條上量到 3.7～4.2:1。
    static let background = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)

    /// 拉滑桿時選單的高度：把手、一行名稱和數值、一條滑桿（30-prototype-spec D2 的 124 含底部安全區）。
    private static let dragHeight: CGFloat = 112

    /// 預設展開的高度，照裡面實際有的東西一段段加起來，剛好看到全部、不會切一半。
    /// 放不下的時候系統會收到最高，裡面可以捲。
    private var height: CGFloat {
        let group: CGFloat = 20                      // 組和組之間
        let label: CGFloat = 18 + 12                 // 小標一行和下面的空隙
        // 標題列 60，下面留白 20，加上底部安全區約 40。
        var total: CGFloat = 60 + 20 + 40
        total += label + 80                          // 提詞：全稿／提綱／不看
        total += group + label + SwitchCard.detailHeight // 聆聽者：有人聽（兩行說明）
        if settings.hasListener {
            if CompanionAssets.available.count > 1 {
                total += 12 + 88                     // 頭像列：72＋圈 8＋上下 8
            }
            total += 12 + SwitchCard.detailHeight    // 即時反應（兩行說明）
            total += 12 + 18                         // 「擺法」小標
            if settings.usesPrompter {
                total += 12 + 40                     // 只剩兩種擺法的說明，兩行
            }
            total += 12 + 140 * 2 + 12               // 擺法兩列
        }
        total += group + label + SwitchCard.detailHeight + 20 // 我的畫面：說明三行
        total += group + label + 116                 // 構圖：關／頭像框／九宮格
        if settings.guideStyle != .off {
            // 滑桿一條約 56，卡片上下各留 12；頭像框多一條大小。
            total += 12 + 24 + (settings.guideStyle == .head ? 56 * 2 + 12 : 56)
            total += 12 + SwitchCard.detailHeight    // 錄影中保留構圖線（兩行說明）
        }
        return total
    }

    private var detents: Set<PresentationDetent> {
        dragging == nil ? [.height(height), .large] : [.height(Self.dragHeight)]
    }

    /// 拉滑桿時固定在矮的那一格；放開後回到原本的高度（人拉到最高就回最高）。
    private var detent: Binding<PresentationDetent> {
        Binding(
            get: { dragging != nil ? .height(Self.dragHeight) : (large ? .large : .height(height)) },
            set: { picked in
                guard dragging == nil else { return }
                large = picked == .large
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if dragging == nil {
                header
            }
            ScrollViewReader { proxy in
                ScrollView {
                    ModePicker(dragging: $dragging)
                        .padding(.horizontal, 20)
                        .padding(.top, dragging == nil ? 4 : 16)
                        .padding(.bottom, 20)
                }
                .scrollDisabled(dragging != nil)
                .onChange(of: dragging) { _, now in
                    // 放開後選單長回來，捲回剛剛拉的那條，手指還在原處附近。
                    guard now == nil else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(ModePicker.sliderID, anchor: .center)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: dragging)
        .presentationDetents(detents, selection: detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(Self.background)
        // 拉滑桿時預覽不壓暗，頭像框和格線看得清楚。
        .presentationBackgroundInteraction(dragging == nil ? .automatic : .enabled(upThrough: .height(Self.dragHeight)))
    }

    /// 標題「拍攝模式」置中，右上「完成」。
    private var header: some View {
        ZStack {
            Text("拍攝模式")
                .font(.headline)
                .foregroundStyle(Color.white)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .frame(height: 60)
    }
}

/// 看多少字、有沒有人聽、顯示不顯示我的畫面，三件事分開選，分組小標照這三件事分，再加一組構圖。
/// 只放在主畫面的拍攝模式選單裡，設定頁不再重複一份（QC-0012，回報 #94）。
/// 最底下的構圖區也只在這裡（設定頁那一份 2026-12-15 拿掉了）：開錄前最後一眼都在這個選單，構圖放這裡順手。
struct ModePicker: View {
    @EnvironmentObject private var settings: SettingsStore
    /// 正在拉的構圖滑桿。拉的時候這裡只畫那一條。
    @Binding var dragging: GuideSliderDrag?

    /// 構圖滑桿卡的位置，放開滑桿後捲回這裡。
    static let sliderID = "guideSliders"

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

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
        VStack(alignment: .leading, spacing: 20) {
            if dragging == nil {
                promptGroup
                listenerGroup
                selfGroup
            }
            guideGroup
        }
    }

    // MARK: - 四組

    private var promptGroup: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: "提詞")
            HStack(spacing: 12) {
                ForEach(PromptAmount.allCases) { amount in
                    amountButton(amount)
                }
            }
        }
    }

    /// 有人聽的子選項緊接在它下面，中間不隔別的卡（研究 21 改善 10）。
    private var listenerGroup: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: "聆聽者")
            SwitchCard(title: "有人聽", systemImage: "person.wave.2.fill", isOn: $settings.hasListener,
                       detail: "鏡頭旁邊多一位聆聽者，像對著真人講")
            if settings.hasListener {
                listenerOptions
            }
        }
    }

    /// 「顯示我的畫面」：開＝看得到自己。存的值還是 hideSelf，意思相反（40-decisions #12）。
    private var selfGroup: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: "我的畫面")
            SwitchCard(title: "顯示我的畫面", systemImage: "eye", isOn: $settings.showSelf,
                       detail: "關掉時，開錄後自己的畫面會淡掉，不會一直盯著自己。臉跑出畫面會淡回來提醒你。",
                       detailLines: 3)
        }
    }

    /// 構圖線：選哪一種、多濃、頭像框多大、錄影中留不留著。設定頁只剩角括號、變紅那兩個開關。
    /// 拉滑桿時只留那一條，其他都收起來（滑桿本身留在同一個位置上，手指拉著不會斷）。
    private var guideGroup: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dragging == nil {
                SectionLabel(title: "構圖")
                GuidePicker()
            }
            if settings.guideStyle != .off {
                VStack(spacing: 12) {
                    if dragging != .size {
                        guideSlider(.opacity, title: "濃淡", value: $settings.guideOpacity, range: 0.2...1)
                    }
                    if settings.guideStyle == .head && dragging != .opacity {
                        guideSlider(.size, title: "頭像框大小", value: $settings.guideScale, range: 0.7...1.4)
                    }
                }
                .foregroundStyle(Color.white)
                .tint(Theme.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.white.opacity(dragging == nil ? 0.10 : 0),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .id(Self.sliderID)
                if dragging == nil {
                    SwitchCard(title: "錄影中保留構圖線", systemImage: "rectangle.dashed", isOn: $settings.guideWhileRolling,
                               detail: "開錄後構圖線留著，我的畫面關掉時也看得到臉有沒有對準")
                }
            }
        }
    }

    /// 構圖滑桿：名稱、數值、滑桿。按下去選單降矮，放開長回來。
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

    @ViewBuilder
    private var listenerOptions: some View {
        if CompanionAssets.available.count > 1 {
            PersonPicker()
        }
        // 原本只在設定頁，設定頁的模式區拿掉後搬到這裡。
        SwitchCard(title: "即時反應", systemImage: "face.smiling", isOn: $settings.instantReaction,
                   detail: "聆聽者跟著你的停頓和音量點頭、抬眉")
        SectionLabel(title: "擺法")
        if settings.usesPrompter {
            Text("有稿時字要貼著鏡頭，聆聽者只能墊在字後面，所以只有這兩種")
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(CompanionLayout.allCases) { layout in
                layoutButton(layout)
            }
        }
    }

    private func amountButton(_ amount: PromptAmount) -> some View {
        let selected: Bool = settings.promptAmount == amount
        return Button {
            settings.promptAmount = amount
        } label: {
            VStack(spacing: 8) {
                Image(systemName: amount.symbol)
                Text(amount.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.title3.weight(.semibold))
            .modifier(ModeCard(selected: selected, height: 80))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 擺法按了只選不關，可以一個一個比，按「完成」才關（研究 21 改善 10）。
    private func layoutButton(_ layout: CompanionLayout) -> some View {
        let usable: Bool = !settings.usesPrompter || Self.worksWithPrompter(layout)
        // 選取框畫在實際生效的那顆，不畫在變灰、按不了的那顆上。
        let selected: Bool = effectiveLayout == layout
        let hint: String = usable ? "" : "有稿時字要貼著鏡頭，只能用視訊通話或對位再開講"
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

/// 選單裡的分組小標（bc.css .bc-section：13/600、白 72%）。
private struct SectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.white.opacity(0.72))
            .accessibilityAddTraits(.isHeader)
    }
}

/// 大顆的開關，一整條都能按。Toggle 只有右邊那一小塊會切，所以外面包一顆按鈕。
/// 標題底下可以放一行到兩行小字，說這個開關是幹嘛的（回報 #90）。
private struct SwitchCard: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    var detail: String? = nil
    /// 說明最多幾行。「顯示我的畫面」的說明比較長，放三行。
    var detailLines: Int = 2

    /// 沒有說明的高度。
    static let plainHeight: CGFloat = 60
    /// 有兩行說明的高度：標題一行約 25、空隙 4、說明兩行約 40，上下各留 12。
    /// ModeSheet 估高度也用這個。
    static let detailHeight: CGFloat = 96

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            card
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(title, isOn: $isOn)
                .accessibilityHint(detail ?? "")
        }
    }

    private var card: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.white)
                    // 「錄影中保留構圖線」在 SE 上差一點放不下，縮一點字，不要折成兩行。
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.6))
                        .multilineTextAlignment(.leading)
                        .lineLimit(detailLines)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(Theme.switchOn)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, detail == nil ? 0 : 12)
        .frame(maxWidth: .infinity, minHeight: detail == nil ? Self.plainHeight : Self.detailHeight)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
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

/// 大顆選項的外觀。模式和構圖線的選單共用。
struct ModeCard: ViewModifier {
    let selected: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(selected ? Theme.accent : Color.white.opacity(0.10),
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
