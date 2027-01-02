import SwiftUI
import UIKit

/// 字幕樣式：款式、顏色、字型、重點字、字級、位置、字幕框寬度。「我的風格」和校對頁共用。
/// 校對頁的影片上還可以直接拖字幕、雙指縮放（CaptionPlacementView），這裡是按鈕和滑桿。
struct CaptionStylePicker: View {
    @Binding var style: CaptionStyle
    /// 口播講哪種語言，字型只列那種語言的。nil 就看現在這個字型是哪種語言的。
    var language: SpokenLanguage?
    @StateObject private var shelf = CaptionFontShelf()

    private var fontLanguage: SpokenLanguage { language ?? style.font.language }
    /// 對好字幕時真的會用的字型。選的是別種語言的，會換成這種語言預設的。
    private var shownFont: CaptionFont { fontLanguage.suited(style.font) }

    var body: some View {
        VStack(spacing: 12) {
            lookGrid
            textColorRow
            // 底色只有彩色底看得到，別款不列。
            if style.look == .tint { boxColorRow }
            fontRow
            // 日文、韓文還不會挑重點字，不列。
            if fontLanguage.picksEmphasis {
                emphasisRow
                if style.emphasize { markColorRow }
            }
            resetButton(L("顏色字型回到預設"), isDefault: isDefaultInk) { resetInk() }
            sizeRow
            CaptionSliderRow(title: L("字級"), value: scaleBinding, range: CaptionStyle.scaleRange,
                             display: Self.percent(style.scale))
            positionRow
            if style.spot != nil {
                Text("現在是拖過的位置。按上、中、下會回到固定的位置。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            CaptionSliderRow(title: L("字幕框寬度"), value: widthBinding, range: CaptionStyle.widthRange,
                             display: Self.percent(style.width))
            resetButton(L("位置大小回到預設"), isDefault: isDefaultLayout) { style.resetLayout() }
        }
        .task(id: fontLanguage.id) { await shelf.open(current: shownFont, language: fontLanguage) }
        .onDisappear { shelf.leave() }
    }

    private func resetButton(_ title: String, isDefault: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDefault ? Color.white.opacity(0.35) : Theme.accent)
        .disabled(isDefault)
    }

    private var isDefaultLayout: Bool {
        var plain = style
        plain.resetLayout()
        return plain == style
    }

    private var isDefaultInk: Bool {
        style.textColor == nil && style.markColor == nil && style.boxColor == nil
            && shownFont == fontLanguage.defaultFont
    }

    /// 只管顏色和字型，款式、位置、大小都留著。
    private func resetInk() {
        var next = style
        next.textColor = nil
        next.markColor = nil
        next.boxColor = nil
        next.font = fontLanguage.defaultFont
        // 還在下載的字型，下載好也不要再套上來。
        shelf.leave()
        style = next
    }

    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    // 滑桿一格一格送進來，取到小數兩位，存檔和撤銷才不會留一堆 0.83333。
    private var scaleBinding: Binding<Double> {
        Binding(get: { style.scale },
                set: { style.scale = CaptionStyle.clampScale(($0 * 100).rounded() / 100) })
    }

    private var widthBinding: Binding<Double> {
        Binding(get: { style.width },
                set: { style.width = CaptionStyle.clampWidth(($0 * 100).rounded() / 100) })
    }

    // MARK: - 款式

    private var lookGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
            ForEach(CaptionStyle.Look.allCases) { look in
                lookButton(look)
            }
        }
    }

    private func lookButton(_ look: CaptionStyle.Look) -> some View {
        let selected = style.look == look
        return Button {
            style.look = look
        } label: {
            VStack(spacing: 8) {
                CaptionLookSample(style: sample(look), fontName: CaptionFontStore.shared.usableName(shownFont),
                                  marksWord: fontLanguage.picksEmphasis)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(Color(white: 0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 3)
                    }
                Text(look.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? Theme.accent : Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(look.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 樣本只換款式，顏色和字型照現在選的；位置、大小固定，拉滑桿時樣本才不用重畫。
    private func sample(_ look: CaptionStyle.Look) -> CaptionStyle {
        var made = style
        made.look = look
        made.resetLayout()
        made.position = .middle
        made.scale = CaptionStyle.scaleRange.upperBound
        return made
    }

    // MARK: - 顏色

    private var textColorRow: some View {
        CaptionColorRow(title: L("字的顏色"), swatches: isOnLight ? CaptionSwatch.deep : CaptionSwatch.bright,
                        fallback: lookTextColor, color: $style.textColor)
    }

    private var markColorRow: some View {
        CaptionColorRow(title: L("重點字顏色"), swatches: isOnLight ? CaptionSwatch.deep : CaptionSwatch.bright,
                        fallback: CaptionStyle.defaultMark, color: $style.markColor)
    }

    private var boxColorRow: some View {
        CaptionColorRow(title: L("底色"), swatches: CaptionSwatch.boxes, fallback: CaptionStyle.defaultTint,
                        color: $style.boxColor)
    }

    /// 字疊在淺色的底上：色票改給深色的，才看得清楚。
    private var isOnLight: Bool {
        switch style.look {
        case .lightBox: return true
        case .tint: return (style.boxColor ?? CaptionStyle.defaultTint).isLight
        case .outline, .box, .yellow, .shadow: return false
        }
    }

    /// 沒自己選時這一款的字色，和 CaptionRenderer 畫的一樣。只拿來當選色器一開始的顏色。
    private var lookTextColor: CaptionColor {
        switch style.look {
        case .outline, .box, .shadow: return .white
        case .yellow: return CaptionColor(red: 1, green: 0.86, blue: 0.16)
        case .lightBox: return CaptionColor(red: 0.1, green: 0.1, blue: 0.1)
        case .tint: return (style.boxColor ?? CaptionStyle.defaultTint).readable
        }
    }

    // MARK: - 字型

    private var fontRow: some View {
        let spoken: SpokenLanguage = fontLanguage
        // 中文以外的字型手機裡本來就有，不用講要下載。
        let mayDownload: Bool = spoken.id == SpokenLanguage.taiwanMandarin.id
        return VStack(alignment: .leading, spacing: 6) {
            Text("字型")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shelf.fonts.filter { spoken.captionFonts.contains($0) }) { font in
                        fontChip(font)
                    }
                }
            }
            if shelf.failed {
                Text("下載不到，等一下連上網路再試。")
                    .font(.footnote)
                    .foregroundStyle(.yellow)
            }
            if mayDownload {
                Text("字型由 Apple 提供，第一次用要連網路下載。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fontChip(_ font: CaptionFont) -> some View {
        let selected = shownFont == font
        let isReady = shelf.ready.contains(font)
        let isLoading = shelf.loading == font
        let state: String = isLoading ? L("下載中") : (isReady ? "" : L("還沒下載"))
        // 已經能用的字型，名字就用那個字型寫。
        let face: Font = isReady
            ? .custom(CaptionFontStore.shared.usableName(font), size: 18, relativeTo: .headline) : .headline
        return Button {
            shelf.choose(font) { style.font = $0 }
        } label: {
            HStack(spacing: 6) {
                Text(font.label)
                    .font(face)
                    .lineLimit(1)
                if isLoading {
                    Text(Self.percent(shelf.progress))
                        .font(.footnote)
                        .monospacedDigit()
                } else if !isReady {
                    Image(systemName: "arrow.down.circle")
                        .font(.footnote)
                }
            }
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(selected ? Theme.accent : Color.white.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 一次下載一個，其他還沒下載的先等。
        .disabled(shelf.loading != nil && !isReady && !isLoading)
        .accessibilityLabel("字型，\(font.label)")
        .accessibilityValue(state)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 重點字

    /// 重點字放大：每句挑一個數字或常講到的詞放大、換顏色（沒選是綠色）。關掉就跟以前一樣。
    private var emphasisRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $style.emphasize) {
                Text("重點字放大")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .toggleStyle(.switch)
            .tint(Theme.switchOn)
            .frame(minHeight: 44)
            Text(emphasisNote)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emphasisNote: String {
        guard style.emphasize else { return L("字幕每個字一樣大。") }
        return style.markColor == nil
            ? L("每句挑一個數字或常講到的詞，放大、換成綠色。點句子可以自己換。")
            : L("每句挑一個數字或常講到的詞，放大、換成你選的顏色。點句子可以自己換。")
    }

    // MARK: - 大小、位置

    /// 小中大是字級的快速鍵，按了就把滑桿設到那一級。
    private var sizeRow: some View {
        HStack(spacing: 10) {
            ForEach(CaptionStyle.Size.allCases) { size in
                CaptionChip(title: size.label, selected: style.size == size) {
                    style.scale = size.scale
                }
                .accessibilityLabel("字級\(size.label)")
            }
        }
    }

    /// 上中下是位置的快速鍵，按了就回到那個固定位置（拖過的位置清掉）。
    private var positionRow: some View {
        HStack(spacing: 10) {
            ForEach(CaptionStyle.Position.allCases) { position in
                CaptionChip(title: position.label, selected: style.spot == nil && style.position == position) {
                    style.position = position
                    style.spot = nil
                }
                .accessibilityLabel("位置\(position.label)")
            }
        }
    }
}

/// 標題、目前的值、滑桿。白字，放在黑底的校對頁和設定頁都看得到。
private struct CaptionSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(display)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
    }
}

/// 一顆可以選的小方塊。
struct CaptionChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(selected ? Theme.accent : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 樣式的小樣本：CaptionRenderer 真的畫出來的字，和燒上去的同一套顏色、字型。
private struct CaptionLookSample: View {
    let style: CaptionStyle
    /// 現在真的畫得出來的字型。字型下載好時這個值會變，SwiftUI 才知道要重畫。
    let fontName: String
    /// 這種語言會不會挑重點字。不會的樣本也不放大，免得以為有。
    let marksWord: Bool

    private static let canvas = CGSize(width: 600, height: 600)

    var body: some View {
        // 翻譯時「重點」要是「看重點」裡的一截，不然樣本沒有放大的字。
        if let drawn = CaptionRenderer.preview(text: L("看重點"), emphasis: marksWord ? L("重點") : nil, style: style,
                                               canvas: Self.canvas) {
            Image(decorative: drawn.image, scale: 3)
        } else {
            Color.clear
        }
    }
}

// MARK: - 選顏色

/// 一顆色票。
private struct CaptionSwatch: Identifiable {
    let name: String
    let color: CaptionColor
    /// 名字會跟著語言換，不拿來認。同一排裡沒有重複的顏色。
    var id: String { color.hex }

    init(_ name: String, _ color: CaptionColor) {
        self.name = name
        // 先取到存檔的精細度，選了、存了、再讀回來才會是同一個顏色。
        self.color = CaptionColor(hex: color.hex) ?? color
    }

    init(_ name: String, hex: String) {
        self.init(name, CaptionColor(hex: hex) ?? .white)
    }

    /// 疊在影片或深色底上的字。
    static let bright: [CaptionSwatch] = [
        CaptionSwatch(L("白"), .white), CaptionSwatch(L("黃"), hex: "#FFDB29"),
        CaptionSwatch(L("橘"), hex: "#FF9F45"), CaptionSwatch(L("粉紅"), hex: "#FF8FB1"),
        CaptionSwatch(L("綠"), CaptionStyle.defaultMark), CaptionSwatch(L("藍"), hex: "#5BC0FF"),
        CaptionSwatch(L("黑"), hex: "#1A1A1A")
    ]
    /// 疊在淺色底上的字。
    static let deep: [CaptionSwatch] = [
        CaptionSwatch(L("黑"), hex: "#1A1A1A"), CaptionSwatch(L("紅"), hex: "#C62828"),
        CaptionSwatch(L("深橘"), hex: "#B8500A"), CaptionSwatch(L("深綠"), hex: "#1B7A43"),
        CaptionSwatch(L("深藍"), hex: "#1A56C4"), CaptionSwatch(L("紫"), hex: "#6D3FC0"),
        CaptionSwatch(L("咖啡"), CaptionStyle.defaultTint)
    ]
    /// 彩色底的底色。
    static let boxes: [CaptionSwatch] = [
        CaptionSwatch(L("咖啡"), CaptionStyle.defaultTint), CaptionSwatch(L("黑"), hex: "#1A1A1A"),
        CaptionSwatch(L("深藍"), hex: "#1F3A5F"), CaptionSwatch(L("深綠"), hex: "#1F5D43"),
        CaptionSwatch(L("紅"), hex: "#C62828"), CaptionSwatch(L("黃"), hex: "#FFDB29"),
        CaptionSwatch(L("奶油"), hex: "#F8EAD2")
    ]
}

/// 一排色票，最後一格是系統的選色器；右上角「照款式」回到沒選。
private struct CaptionColorRow: View {
    let title: String
    let swatches: [CaptionSwatch]
    /// 沒選時畫出來的顏色，選色器從它開始挑。
    let fallback: CaptionColor
    @Binding var color: CaptionColor?

    /// 存檔只記到 #RRGGBB，比對也只比到那裡。
    private var picked: CaptionSwatch? {
        color.flatMap { chosen in swatches.first { $0.color.hex == chosen.hex } }
    }
    /// 選了，但不是色票裡的。
    private var isCustom: Bool { color != nil && picked == nil }
    private var status: String { picked?.name ?? (isCustom ? L("自己選的") : "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityHidden(true)
                Spacer()
                followButton
            }
            HStack(spacing: 0) {
                ForEach(swatches) { swatch in
                    swatchButton(swatch)
                }
                well
            }
        }
    }

    private var followButton: some View {
        let selected = color == nil
        return Button {
            color = nil
        } label: {
            Text("照款式")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? Theme.accent : Color.white.opacity(0.12), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，照款式")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func swatchButton(_ swatch: CaptionSwatch) -> some View {
        let selected = picked?.id == swatch.id
        return Button {
            color = swatch.color
        } label: {
            ZStack {
                Circle()
                    .fill(swatch.color.onScreen)
                    .frame(width: 28, height: 28)
                Circle()
                    .strokeBorder(Color.white.opacity(0.4), lineWidth: 1)
                    .frame(width: 28, height: 28)
                if selected {
                    ring
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(swatch.color.readable.onScreen)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，\(swatch.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var well: some View {
        ColorPicker(L("\(title)，自己選"), selection: wellBinding, supportsOpacity: false)
            .labelsHidden()
            .overlay {
                if isCustom { ring.allowsHitTesting(false) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
    }

    private var ring: some View {
        Circle()
            .strokeBorder(Theme.accent, lineWidth: 3)
            .frame(width: 38, height: 38)
    }

    private var wellBinding: Binding<Color> {
        Binding(get: { (color ?? fallback).onScreen },
                set: { if let next = CaptionColor(picked: $0) { color = next } })
    }
}

extension CaptionColor {
    /// 給畫面看的顏色。
    var onScreen: Color { Color(red: red, green: green, blue: blue) }

    /// 系統選色器選的顏色。比一般螢幕更鮮豔的會收回 0…1；取到「#RRGGBB」的精細度，存了再讀回來才會一樣。
    init?(picked color: Color) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        self.init(hex: CaptionColor(red: Double(r), green: Double(g), blue: Double(b)).hex)
    }
}

// MARK: - 選字型

/// 字型那一排背後的事：這支手機能用哪幾種、哪幾種已經下載好、正在下載哪一種。
@MainActor
final class CaptionFontShelf: ObservableObject {
    /// 先放黑體，查好了再補上其他的。
    @Published private(set) var fonts: [CaptionFont] = [.pingfang]
    @Published private(set) var ready: Set<CaptionFont> = [.pingfang]
    @Published private(set) var loading: CaptionFont?
    /// 下載到哪裡，0…1。
    @Published private(set) var progress: Double = 0
    @Published private(set) var failed = false
    /// 下載好要套用的那一種。中途改選別的、離開這一頁就清掉。
    private var wanted: (font: CaptionFont, apply: @MainActor (CaptionFont) -> Void)?

    /// 查字型要跟系統問，放在背景。
    func open(current: CaptionFont, language: SpokenLanguage) async {
        let found = await Task.detached(priority: .userInitiated) { () -> (offered: [CaptionFont], ready: [CaptionFont]) in
            let offered: [CaptionFont] = CaptionFontStore.shared.offered(language: language)
            return (offered, offered.filter { CaptionFontStore.shared.isReady($0) })
        }.value
        fonts = found.offered
        ready.formUnion(found.ready)
        // 以前下載過的字型，每次重開 App 都要再跟系統要一次才用得到。
        guard loading == nil, !ready.contains(current), found.offered.contains(current) else { return }
        await fetch(current)
    }

    /// 能用的馬上套用；還沒下載的先下載，成功才套用，失敗就維持原本的字型。
    func choose(_ font: CaptionFont, apply: @escaping @MainActor (CaptionFont) -> Void) {
        failed = false
        if ready.contains(font) {
            wanted = nil
            apply(font)
            return
        }
        // 正在下載的就是這一種時，等它下載好一起套用。
        guard loading == nil || loading == font else { return }
        wanted = (font, apply)
        if loading == nil {
            Task { await fetch(font) }
        }
    }

    func leave() {
        wanted = nil
    }

    private func fetch(_ font: CaptionFont) async {
        loading = font
        progress = 0
        let done = await CaptionFontStore.shared.load(font, progress: { @Sendable [weak self] value in
            Task { @MainActor [weak self] in
                self?.moved(to: value, of: font)
            }
        })
        loading = nil
        if done { ready.insert(font) } else { failed = true }
        guard let next = wanted, next.font == font else { return }
        wanted = nil
        if done { next.apply(font) }
    }

    private func moved(to value: Double, of font: CaptionFont) {
        guard loading == font else { return }
        progress = min(1, max(0, value))
    }
}
