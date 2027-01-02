import SwiftUI
import UIKit

/// 「少字、全螢幕」改版的共用零件。完成頁、匯出、字幕校對、剪一剪、拍攝模式都用這裡的。
///
/// 圖示一律傳 PartIcon，可以直接寫 SF Symbols 的名字；框裡一個字寫 `.word("字")`，重新錄影寫 `.redo`。
/// 停用一律在外面加 `.disabled(...)`，零件自己會變淡。
/// 字的參數都是 String，傳進來之前要包 `L("…")`（docs/多語施工規則.md）。
///
/// - IconKey：48 點的圓形圖示鍵。label 是旁白念的整句，name 是按住跳出來的短名字（不給就用 label）。
///   `IconKey(icon: "arrow.uturn.backward", label: "復原") { model.undo() }`
///   `IconKey(icon: "exclamationmark.bubble", label: "有 2 句漏講，打開看", name: "漏講", count: 2, tint: CutLook.warn) { ... }`
///   長按要開選單的鍵不能用它（按住是跳名字），改用 `Menu { ... } label: { IconKeyFace(icon: ...) } primaryAction: { ... }`。
/// - PillKey：上面那排有字的膠囊鍵（匯出、口頭禪）。`PillKey("匯出", icon: "square.and.arrow.up", isOn: tidied) { ... }`
/// - ToolKey：完成頁那四顆。寬度自己會撐開，放進 `HStack(spacing: 10)` 就平分。mark 給 nil 就沒有記號。
///   `ToolKey(name: "字幕", icon: .word("字"), mark: .count(3)) { ... }`；旁白念「字幕，還有 3 句要確認」，要念別的給 label。
/// - WideKey：橫排圖示＋字的大按鈕，奶油白；`isPrimary: false` 是深灰；`busy: true` 轉圈。
/// - TileKey：上圖下字。isOn 是選中（奶油白底）。圖示不夠用就用有 art 的那個，自己畫圖。
///   幾顆並排用 TileRow 包起來，大字時會自己改成直排。
/// - halfSheet：半頁。掛在整頁最外面那層（影片和按鈕都要在它裡面），不是掛在某一顆按鈕上。
///   `screen.halfSheet(isPresented: $showsExport, title: "匯出") { VStack(spacing: 16) { ... } }`
/// - HoldNameButton：按住跳出名字的按鈕，外觀自己給。IconKey、ToolKey、PillKey 都是用它做的。
/// - VideoShade：影片上緣和下緣漸暗。跟影片放同一個 ZStack，一起 `.ignoresSafeArea()`。
/// - VideoTopRow：左邊返回、右邊自己放。放在安全區裡面，不要跟著影片延伸。
/// - PlayerBar：播放鍵、細進度條、時間。時間、長度、區段都用同一條時間軸的秒數。
///   剪一剪照原片的時間：`cuts: timeline.removed.map { $0.start...$0.end }`；
///   完成頁播的是剪好的樣子：剪點的長度是 0，寫 `at...at`，一樣會畫出缺口。
///   開始拖曳叫 onScrubBegan（暫停），拖曳中一直叫 onScrub，放開叫 onScrubEnded。點黃點只叫 onDot，不會暫停也不會跳。
///   旁白上下滑一次跳 5 秒，只叫 onScrub。

// MARK: - 顏色

extension CutLook {
    /// 奶油白上面的字和圖示。
    static let ink = Color(red: 42 / 255, green: 36 / 255, blue: 24 / 255)
    /// 影片上的圓形鍵。
    static let glass = Color(red: 18 / 255, green: 16 / 255, blue: 17 / 255).opacity(0.62)
    /// 影片下面那塊面板。
    static let panel = Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255)
    /// 面板上的鍵。
    static let key = Color(red: 42 / 255, green: 42 / 255, blue: 45 / 255)
    /// 半頁（CutLook.sheet）上的鍵，要再亮一點才看得出來。
    static let sheetKey = Color(red: 51 / 255, green: 51 / 255, blue: 55 / 255)
    /// 黃色：要人去看一下的。
    static let warn = Color(red: 255 / 255, green: 214 / 255, blue: 10 / 255)
    /// 黃色上面的字。
    static let warnInk = Color(red: 26 / 255, green: 22 / 255, blue: 0)
    /// 綠色上面的勾。
    static let goodInk = Color(red: 14 / 255, green: 42 / 255, blue: 26 / 255)
    /// 未完成的虛線圈。
    static let todoRing = Color(red: 163 / 255, green: 163 / 255, blue: 170 / 255)
}

// MARK: - 圖示

enum PartIcon: ExpressibleByStringLiteral {
    /// SF Symbols 的名字。
    case symbol(String)
    /// 圓角框裡一個字。
    case word(String)
    /// 繞一圈的箭頭，中間一顆紅點。
    case redo

    init(stringLiteral value: String) {
        self = .symbol(value)
    }
}

/// 顏色跟著外面的 foregroundStyle。size 是圖示占的方塊。
struct PartIconView: View {
    let icon: PartIcon
    let size: CGFloat

    init(_ icon: PartIcon, size: CGFloat) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        picture
            .frame(minWidth: size, minHeight: size)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var picture: some View {
        switch icon {
        case .symbol(let name):
            symbol(name)
        case .word(let word):
            Text(word)
                .font(.system(size: size * 0.5, weight: .bold))
                .frame(width: size, height: size * 0.84)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(lineWidth: 1.9)
                }
        case .redo:
            symbol("arrow.counterclockwise")
                .overlay {
                    Circle()
                        .fill(Theme.record)
                        .frame(width: size * 0.26, height: size * 0.26)
                        .offset(y: size * 0.04)
                }
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.82, weight: .medium))
    }
}

// MARK: - 按住跳出名字

/// 一般按一下就做事；按住 0.35 秒在上面跳出名字，放開收掉，那一下不算按。
struct HoldNameButton<Face: View>: View {
    let name: String
    /// 旁白念的字。
    let label: String
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let face: () -> Face

    @State private var isPressed = false
    @State private var showsName = false
    /// 名字跳出來過，這次放開不算按。
    @State private var ignoresTap = false

    var body: some View {
        Button {
            guard !ignoresTap else { return }
            action()
        } label: {
            face()
        }
        .buttonStyle(PressWatchStyle(isPressed: $isPressed))
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay {
            if showsName {
                bubble
            }
        }
        .zIndex(showsName ? 1 : 0)
        .task(id: isPressed) {
            await pressChanged()
        }
    }

    private var bubble: some View {
        GeometryReader { geo in
            NamePlace(key: geo.frame(in: .global), screenWidth: UIScreen.main.bounds.width) {
                NameBubble(name)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @MainActor
    private func pressChanged() async {
        if isPressed {
            ignoresTap = false
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            ignoresTap = true
            showsName = true
        } else {
            showsName = false
            // 放開和按鈕的動作誰先到不一定，晚一點再解除；一直不解除的話，旁白下一次按會沒反應。
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            ignoresTap = false
        }
    }
}

private struct PressWatchStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
    }
}

private struct PressFadeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 白底的名字小膠囊。
struct NameBubble: View {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    var body: some View {
        // 外面不給寬度、或一行放得下，就是一行；給的寬度不夠才折成兩行。
        ViewThatFits(in: .horizontal) {
            words
                .lineLimit(1)
                .fixedSize()
            words
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var words: some View {
        Text(name)
            .font(.subheadline.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(Color(red: 26 / 255, green: 26 / 255, blue: 28 / 255))
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .frame(minHeight: 32)
            .background(.white, in: Capsule())
    }
}

/// 名字放在鍵的正上方，不超出螢幕左右。最上面那排的上方是瀏海和動態島，改放在靠螢幕中間的那一側。
private struct NamePlace: Layout {
    /// 鍵在螢幕上的位置。
    let key: CGRect
    let screenWidth: CGFloat

    private static let gap: CGFloat = 8
    private static let islandBottom: CGFloat = 60

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        var fit: ProposedViewSize = Self.fit(bubble, room: screenWidth - Self.gap * 2)
        var size: CGSize = bubble.sizeThatFits(fit)
        let x: CGFloat
        let y: CGFloat
        if key.minY - Self.gap - size.height >= Self.islandBottom {
            let most: CGFloat = max(Self.gap, screenWidth - Self.gap - size.width)
            let wanted: CGFloat = min(max(Self.gap, key.midX - size.width / 2), most)
            x = bounds.minX + wanted - key.minX
            y = bounds.minY - Self.gap - size.height
        } else {
            let goesLeft: Bool = key.midX > screenWidth / 2
            fit = Self.fit(bubble, room: (goesLeft ? key.minX : screenWidth - key.maxX) - Self.gap * 2)
            size = bubble.sizeThatFits(fit)
            x = goesLeft ? bounds.minX - Self.gap - size.width : bounds.maxX + Self.gap
            y = bounds.midY - size.height / 2
        }
        bubble.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: fit)
    }

    /// 一行放得下就不限寬，放不下才給寬度讓它折行。
    private static func fit(_ bubble: LayoutSubview, room: CGFloat) -> ProposedViewSize {
        bubble.sizeThatFits(.unspecified).width <= room ? .unspecified : ProposedViewSize(width: max(0, room), height: nil)
    }
}

// MARK: - 字寬上限

extension View {
    /// 照字的寬度放，跟 .fixedSize() 一樣不給旁邊擠；超過 most 才收到 most，裡面的字再自己縮小或折行。
    func hug(most: CGFloat) -> some View {
        HugWidth(most: most) { self }
    }
}

private struct HugWidth: Layout {
    let most: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let only = subviews.first else { return .zero }
        return only.sizeThatFits(room(for: only))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let only = subviews.first else { return }
        only.place(at: bounds.origin, anchor: .topLeading, proposal: room(for: only))
    }

    private func room(for only: LayoutSubview) -> ProposedViewSize {
        only.sizeThatFits(.unspecified).width <= most ? .unspecified : ProposedViewSize(width: most, height: nil)
    }
}

// MARK: - 圓形圖示鍵

struct IconKey: View {
    let icon: PartIcon
    let label: String
    var name: String?
    var isOn = false
    /// 右上角的黃色數字，0 就不畫。
    var count = 0
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        HoldNameButton(name: name ?? label, label: label, isSelected: isOn, action: action) {
            IconKeyFace(icon: icon, isOn: isOn, count: count, tint: tint)
        }
    }
}

/// 圓形圖示鍵的樣子，沒有動作。給 Menu、ShareLink 這種自己帶按鈕的用。
struct IconKeyFace: View {
    let icon: PartIcon
    var isOn = false
    var count = 0
    var tint: Color = .white
    var size: CGFloat = 48
    var fill: Color = CutLook.glass

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        PartIconView(icon, size: 24)
            .foregroundStyle(isOn ? CutLook.ink : tint)
            .opacity(isEnabled ? 1 : 0.35)
            .frame(width: size, height: size)
            .background(isOn ? Theme.accent : fill, in: Circle())
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    CountBadge(count: count, size: 20)
                        .offset(x: 4, y: -4)
                }
            }
            .contentShape(Circle())
    }
}

/// 圓圈裡的數字，兩位數會變寬。
private struct CountBadge: View {
    let count: Int
    let size: CGFloat
    var fill: Color = CutLook.warn
    var ink: Color = CutLook.warnInk

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: size * 0.65, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: size, minHeight: size)
            .background(fill, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// 有字的膠囊鍵，跟圓形鍵一樣高。
struct PillKey: View {
    let title: String
    var icon: PartIcon?
    var isOn: Bool
    /// 字後面的奶油白數字，0 就不畫。
    var count: Int
    /// 旁白念的字，不給就念 title。
    var label: String?
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, icon: PartIcon? = nil, isOn: Bool = false, count: Int = 0, label: String? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.isOn = isOn
        self.count = count
        self.label = label
        self.action = action
    }

    var body: some View {
        // 字已經寫在上面，按住不用再跳名字。
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    PartIconView(icon, size: 22)
                }
                Text(title)
                    .font(.body.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if count > 0 {
                    CountBadge(count: count, size: 22, fill: Theme.accent, ink: CutLook.ink)
                }
            }
            .foregroundStyle(isOn ? CutLook.ink : Color.white)
            .opacity(isEnabled ? 1 : 0.35)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(isOn ? Theme.accent : CutLook.glass, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressFadeStyle())
        // 同一排還有圓形鍵，字再大就排不下。
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(label ?? title)
    }
}

// MARK: - 工具鍵

enum ToolMark: Equatable {
    /// 虛線圈。
    case todo
    /// 黃色數字：還有幾句要確認。
    case count(Int)
    /// 綠勾。
    case done
    /// 轉圈。
    case working
    /// 黃色驚嘆號。
    case problem

    /// 旁白接在名字後面念的。
    var words: String {
        switch self {
        case .todo: return L("未完成")
        case .count(let count): return L("還有 \(count) 句要確認")
        case .done: return L("做好了")
        case .working: return L("處理中")
        case .problem: return L("有問題")
        }
    }
}

struct ToolKey: View {
    let name: String
    let icon: PartIcon
    let mark: ToolMark?
    var label: String?
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HoldNameButton(name: name, label: spoken, action: action) {
            PartIconView(icon, size: 28)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(CutLook.key, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let mark {
                        ToolMarkView(mark: mark)
                            .padding(.top, 7)
                            .padding(.trailing, 8)
                    }
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var spoken: String {
        if let label { return label }
        guard let mark else { return name }
        return L("\(name)，\(mark.words)")
    }
}

private struct ToolMarkView: View {
    let mark: ToolMark

    private static let size: CGFloat = 18

    var body: some View {
        picture
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var picture: some View {
        switch mark {
        case .todo:
            Circle()
                .strokeBorder(CutLook.todoRing, style: StrokeStyle(lineWidth: 2, dash: [3.5, 2.5]))
                .frame(width: Self.size, height: Self.size)
        case .count(let count):
            CountBadge(count: count, size: Self.size)
        case .done:
            round("checkmark", ink: CutLook.goodInk, fill: Theme.good)
        case .working:
            ProgressView()
                .tint(.white)
                .scaleEffect(0.8)
                .frame(width: Self.size, height: Self.size)
        case .problem:
            round("exclamationmark", ink: CutLook.warnInk, fill: CutLook.warn)
        }
    }

    private func round(_ symbol: String, ink: Color, fill: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(ink)
            .frame(width: Self.size, height: Self.size)
            .background(fill, in: Circle())
    }
}

// MARK: - 圖示大按鈕

/// 橫排：圖示＋字，整條寬。
struct WideKey: View {
    let title: String
    let icon: PartIcon?
    let isPrimary: Bool
    /// 正在做：圖示換成轉圈。要不要停用由外面決定。
    let busy: Bool
    let height: CGFloat
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, icon: PartIcon? = nil, isPrimary: Bool = true, busy: Bool = false,
         height: CGFloat = 56, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.isPrimary = isPrimary
        self.busy = busy
        self.height = height
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if busy {
                    ProgressView()
                        .tint(isPrimary ? CutLook.ink : Color.white)
                        .accessibilityHidden(true)
                } else if let icon {
                    PartIconView(icon, size: 24)
                }
                Text(title)
                    .font(.body.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isPrimary ? CutLook.ink : Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isPrimary ? Theme.accent : CutLook.sheetKey,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressFadeStyle())
    }
}

/// 上圖下字。
struct TileKey<Art: View>: View {
    private let title: String
    private let isOn: Bool
    private let height: CGFloat
    private let action: () -> Void
    private let art: Art

    @Environment(\.isEnabled) private var isEnabled

    /// 自己畫圖。圖用外面給的顏色畫（選中時是深色），不要寫死白色。
    init(_ title: String, isOn: Bool = false, height: CGFloat = 92, action: @escaping () -> Void,
         @ViewBuilder art: () -> Art) {
        self.title = title
        self.isOn = isOn
        self.height = height
        self.action = action
        self.art = art()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                art
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isOn ? CutLook.ink : Color.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isOn ? Theme.accent : CutLook.sheetKey,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressFadeStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension TileKey where Art == PartIconView {
    init(_ title: String, icon: PartIcon, isOn: Bool = false, height: CGFloat = 92, action: @escaping () -> Void) {
        self.init(title, isOn: isOn, height: height, action: action) {
            PartIconView(icon, size: 30)
        }
    }
}

/// 幾顆 TileKey 並排平分；輔助使用的大字時改成直排。
struct TileRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout: AnyLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            content()
        }
    }
}

// MARK: - 半頁

extension View {
    /// 從下面滑上來的半頁。高度跟著內容，太高就能捲。按關閉鍵、點後面變暗的地方、旁白的返回手勢都會關。
    /// isPeeking：暫時收掉標題、後面不變暗，給邊拉滑桿邊看畫面用。
    func halfSheet<Content: View>(isPresented: Binding<Bool>, title: String, isPeeking: Bool = false,
                                  @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(HalfSheetModifier(isPresented: isPresented, title: title, isPeeking: isPeeking, sheet: content))
    }
}

/// 不用系統的 sheet：新系統的半頁會浮起來、四邊留縫，後面也不夠暗；
/// 而且同一頁還有確認視窗和整頁的畫面要開，系統一次只肯開一個。
private struct HalfSheetModifier<Sheet: View>: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let isPeeking: Bool
    let sheet: () -> Sheet

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ZStack {
            content
                .accessibilityHidden(isPresented)
            ZStack {
                if isPresented {
                    // contentShape 要在 ignoresSafeArea 前面，不然安全區外面看得到暗、點了沒反應。
                    Color.black.opacity(isPeeking ? 0.001 : 0.58)
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture(perform: close)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    // 撐滿整頁再滑，螢幕最底下那一截才不會先露出來。
                    VStack(spacing: 0) {
                        Spacer(minLength: 40)
                        // 先讓半頁拿高度；不寫的話它跟上面的空白對半分，高的內容只剩半個螢幕。
                        HalfSheetPanel(title: title, isPeeking: isPeeking, onClose: close, content: sheet)
                            .layoutPriority(1)
                    }
                    .transition(.move(edge: .bottom))
                }
            }
            // 收起來那 0.25 秒就不擋了，馬上按後面的鍵才有反應。
            .allowsHitTesting(isPresented)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isPresented)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPeeking)
        }
    }

    private func close() {
        isPresented = false
    }
}

private struct HalfSheetPanel<Content: View>: View {
    let title: String
    let isPeeking: Bool
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        VStack(spacing: 16) {
            if !isPeeking {
                header
            }
            HugOrScroll() {
                ScrollView {
                    content()
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.top, 14)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                .fill(CutLook.sheet)
                .ignoresSafeArea(edges: .bottom)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onClose)
        .task {
            // 等滑上來了，旁白才移得過去。
            try? await Task.sleep(nanoseconds: 350_000_000)
            isTitleFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.title3.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
            Button(action: onClose) {
                IconKeyFace(icon: "xmark", size: 44, fill: CutLook.sheetKey)
            }
            .buttonStyle(PressFadeStyle())
            .accessibilityLabel("關閉")
        }
        .frame(minHeight: 48)
    }
}

/// 裡面放一個 ScrollView：內容放得下就剛好那麼高，放不下才用完剩下的高度去捲。
struct HugOrScroll: Layout {
    /// 最多多高。
    var most: CGFloat = .infinity

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let scroll = subviews.first else { return .zero }
        let ideal: CGSize = scroll.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, proposal.height ?? ideal.height, most))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - 影片上面

/// 上緣和下緣漸暗，字和圖示才看得清楚。不擋點擊。
struct VideoShade: View {
    var top: CGFloat = 150
    var bottom: CGFloat = 424

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: top)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, .black.opacity(0.95)], startPoint: .top, endPoint: .bottom)
                .frame(height: bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 最上面那排：左邊返回，右邊放 IconKey、PillKey。
struct VideoTopRow<Trailing: View>: View {
    /// 返回鍵旁白念的字，例如「回上一頁，影片會自己存好」。
    let backLabel: String
    var isBackDisabled = false
    let onBack: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            IconKey(icon: "chevron.left", label: backLabel, name: L("返回"), action: onBack)
                .disabled(isBackDisabled)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }
}

// MARK: - 播放列

/// 進度條上的黃點，例如漏講的地方。
struct PlayerDot: Identifiable {
    let id: Int
    /// 在時間軸的第幾秒。
    let time: Double
    /// 旁白的動作名字，例如「看漏講的第 1 句」。
    let label: String
}

struct PlayerBar: View {
    /// 播到第幾秒。
    let time: Double
    let length: Double
    let isPlaying: Bool
    /// 剪掉的地方，畫成缺口。
    var cuts: [ClosedRange<Double>] = []
    /// 補錄插進去的地方，奶油白。
    var patches: [ClosedRange<Double>] = []
    var dots: [PlayerDot] = []
    /// 右邊的字，不給就寫 length（1:44）。
    var timeText: String?
    let onPlay: () -> Void
    let onScrub: (Double) -> Void
    var onScrubBegan: () -> Void = {}
    var onScrubEnded: () -> Void = {}
    /// 點黃點，給的是它的 id。不給的話黃點只是標示。
    var onDot: ((Int) -> Void)?

    @State private var isScrubbing = false
    /// 手勢被系統打斷時不會有「放開」，靠它知道結束了。
    @GestureState private var isTouching = false

    private var total: Double { length.isFinite ? max(0.1, length) : 0.1 }
    private var now: Double { time.isFinite ? min(total, max(0, time)) : 0 }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPlay) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFadeStyle())
            .accessibilityLabel(isPlaying ? "暫停" : "播放")
            track
            Text(timeText ?? CutTime.length(length))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                // 字太大會把進度條擠到沒地方拖。
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .padding(.leading, 8)
        .padding(.trailing, 20)
        .frame(minHeight: 48)
    }

    private var track: some View {
        GeometryReader { geo in
            marks(width: geo.size.width)
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(drag(width: geo.size.width))
        }
        .frame(minWidth: 60, maxWidth: .infinity, minHeight: 48, maxHeight: 48)
        .onChange(of: isTouching) { _, touching in
            if !touching { endScrub() }
        }
        .accessibilityElement()
        .accessibilityLabel("播放位置")
        .accessibilityValue(CutTime.position(now))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onScrub(min(total, now + 5))
            case .decrement: onScrub(max(0, now - 5))
            @unknown default: break
            }
        }
        .accessibilityActions {
            if let onDot {
                ForEach(dots) { dot in
                    Button(dot.label) { onDot(dot.id) }
                }
            }
        }
    }

    private func marks(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            // 先放一層整條寬的，下面每一段的位移才是從最左邊算。
            Color.clear
                .frame(width: width, height: 1)
            line(width: width)
            ForEach(Array(patches.enumerated()), id: \.offset) { _, patch in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.accent)
                    .frame(width: span(patch, width), height: 8)
                    .offset(x: start(patch, width))
            }
            ForEach(dots) { dot in
                Circle()
                    .fill(CutLook.warn)
                    .frame(width: 10, height: 10)
                    .offset(x: place(dot.time, width) - 5)
            }
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.accent)
                .frame(width: 4, height: 16)
                .offset(x: min(max(0, place(now, width) - 2), max(0, width - 4)))
        }
    }

    /// 缺口是真的挖掉，後面是影片還是面板都對。
    private func line(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.75))
                .frame(width: width, height: 4)
            ForEach(Array(cuts.enumerated()), id: \.offset) { _, cut in
                Rectangle()
                    .frame(width: span(cut, width), height: 6)
                    .offset(x: start(cut, width))
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, touching, _ in
                touching = true
            }
            .onChanged { value in
                if !isScrubbing {
                    // 從黃點按下去，要真的拖開才算拖曳。
                    if nearestDot(to: value.startLocation.x, width) != nil, abs(value.translation.width) < 6 { return }
                    isScrubbing = true
                    onScrubBegan()
                }
                let fraction: CGFloat = min(1, max(0, value.location.x / max(1, width)))
                onScrub(Double(fraction) * total)
            }
            .onEnded { value in
                if !isScrubbing, abs(value.translation.width) < 6,
                   let tapped = nearestDot(to: value.startLocation.x, width) {
                    onDot?(tapped.id)
                }
                endScrub()
            }
    }

    private func endScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        onScrubEnded()
    }

    /// 手指左右 22 點內最近的黃點。
    private func nearestDot(to x: CGFloat, _ width: CGFloat) -> PlayerDot? {
        guard onDot != nil else { return nil }
        let nearest: PlayerDot? = dots.min { abs(place($0.time, width) - x) < abs(place($1.time, width) - x) }
        guard let nearest, abs(place(nearest.time, width) - x) <= 22 else { return nil }
        return nearest
    }

    private func place(_ seconds: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(min(1, max(0, seconds / total))) * width
    }

    /// 再短也要看得到。
    private func span(_ range: ClosedRange<Double>, _ width: CGFloat) -> CGFloat {
        max(4, place(range.upperBound, width) - place(range.lowerBound, width))
    }

    private func start(_ range: ClosedRange<Double>, _ width: CGFloat) -> CGFloat {
        min(place(range.lowerBound, width), max(0, width - span(range, width)))
    }
}

// MARK: - 示範

#if targetEnvironment(simulator)
// i18n-off: 示範畫面，只有模擬器測試打得開
/// 測試用（-debugDemoProject marks）：上半是設計圖「圖示上的記號」，按「畫面」打開半頁，裡面放其他零件。
struct LessTextDemoView: View {
    @State private var showsParts = false
    @State private var time: Double = 12
    @State private var isPlaying = false
    @State private var note = "還沒按"

    private static let cuts: [ClosedRange<Double>] = [7...9, 19...21, 41...44, 88...88]
    private static let patches: [ClosedRange<Double>] = [55...60]
    private static let dots: [PlayerDot] = [
        PlayerDot(id: 1, time: 31, label: "看漏講的第 1 句"),
        PlayerDot(id: 2, time: 75, label: "看漏講的第 2 句")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Text("圖示上的記號")
                    .font(.title.weight(.bold))
                row("未完成") {
                    ToolKey(name: "剪輯", icon: "scissors", mark: .todo) {}
                }
                row("還有 3 句要確認") {
                    ToolKey(name: "字幕", icon: .word("字"), mark: .count(3)) {}
                }
                row("做好了") {
                    ToolKey(name: "聲音", icon: "speaker.wave.2", mark: .done) {}
                }
                Rectangle()
                    .fill(CutLook.fill12)
                    .frame(height: 1)
                row("按住，跳出名字") {
                    VStack(spacing: 8) {
                        NameBubble("畫面")
                            .accessibilityHidden(true)
                        ToolKey(name: "畫面", icon: "plus.viewfinder", mark: .todo) { showsParts = true }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
        }
        .foregroundStyle(.white)
        .background(CutLook.panel.ignoresSafeArea())
        .halfSheet(isPresented: $showsParts, title: "其他零件") { parts }
    }

    private func row<Key: View>(_ words: String, @ViewBuilder key: () -> Key) -> some View {
        HStack(alignment: .bottom, spacing: 20) {
            key()
                .frame(width: 84)
            Text(words)
                .font(.title3.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        }
    }

    private var parts: some View {
        VStack(spacing: 16) {
            video
            Text(note)
                .font(.subheadline)
            HStack(spacing: 10) {
                ToolKey(name: "處理中", icon: "speaker.wave.2", mark: .working) {}
                ToolKey(name: "有問題", icon: "speaker.wave.2", mark: .problem) {}
                ToolKey(name: "沒有記號", icon: "scissors", mark: nil) {}
                ToolKey(name: "停用", icon: "scissors", mark: .todo) {}
                    .disabled(true)
            }
            WideKey("存到照片", icon: "photo") { note = "按了存到照片" }
            TileRow {
                TileKey("原片", icon: "film", isOn: true) {}
                TileKey("檔案", icon: "folder") {}
                TileKey("字幕檔", icon: .word("字")) {}
            }
            WideKey("這次先存原片", icon: "film", isPrimary: false) {}
        }
    }

    /// 拿一塊灰色當影片。
    private var video: some View {
        ZStack {
            Color(white: 0.55)
            VideoShade(top: 70, bottom: 90)
            VStack(spacing: 0) {
                VideoTopRow(backLabel: "回上一頁") {} trailing: {
                    IconKey(icon: .redo, label: "重新錄影") {}
                    IconKey(icon: "exclamationmark.bubble", label: "有 2 句漏講，打開看", name: "漏講", count: 2,
                            tint: CutLook.warn) {}
                    IconKey(icon: "waveform", label: "已打開", isOn: true) {}
                    IconKey(icon: "arrow.uturn.backward", label: "復原") {}
                        .disabled(true)
                }
                Spacer(minLength: 8)
                PillKey("匯出", icon: "square.and.arrow.up", count: 7) {}
                Spacer(minLength: 8)
                PlayerBar(time: time, length: 100, isPlaying: isPlaying,
                          cuts: Self.cuts, patches: Self.patches, dots: Self.dots,
                          onPlay: { isPlaying.toggle() },
                          onScrub: { time = $0 },
                          onScrubBegan: { note = "開始拖曳" },
                          onScrubEnded: { note = "放開了" },
                          onDot: { note = "點了黃點 \($0)" })
            }
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
// i18n-on
#endif
