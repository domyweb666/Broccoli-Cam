import StoreKit
import SwiftUI
import UIKit

/// 付費頁：免費的用完了、要把下一支後製成品帶出去時才跳。當 sheet 的內容，高度跟著內容。
/// 買好了（或查到買過）就關掉、叫 onUnlocked，由打開它的那一頁接著做原本要做的事；
/// 「這次先存原片」關掉、叫 onOriginal。直接關掉什麼都不做，剪好的東西都還在。
struct PaywallView: View {
    let onUnlocked: () -> Void
    let onOriginal: () -> Void

    @ObservedObject private var store = PurchaseStore.shared
    @Environment(\.dismiss) private var dismiss
    /// 按下買斷之後的結果。nil 是還沒按。
    @State private var outcome: PassOutcome?
    @State private var restored: PassRestore?
    /// 已經要關了，不要叫兩次。
    @State private var isClosing = false

    /// 內容量到多高。量好之前先用最常見的樣子。
    @State private var height: CGFloat = 480
    /// 使用者把半頁拉到最高了。
    @State private var isLarge = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                page
                    .onGeometryChange(for: CGFloat.self) { geo in
                        geo.size.height
                    } action: { measured in
                        height = measured
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            // 大字級按鍵在下面，結果寫在上面，捲回去才看得到。
            .onChange(of: outcome) { _, _ in
                proxy.scrollTo(Self.topID, anchor: .top)
            }
        }
        .presentationDetents(fits ? [.height(height), .large] : [.large], selection: detent)
        .presentationBackground(CutLook.sheet)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(store.isBuying)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task { await store.refresh() }
        .onChange(of: store.isOwned) { _, owned in
            guard owned else { return }
            // 家長按了同意：照規格不自己存，關掉就好，使用者回去再按一次匯出，那時已經不會再跳這一頁。
            if outcome == .pending {
                close {}
            } else {
                close(onUnlocked)
            }
        }
    }

    private static let topID = "payTop"

    /// 大字時內容比螢幕還長，直接用最高的。
    private var fits: Bool { height < UIScreen.main.bounds.height * 0.88 }

    private var detent: Binding<PresentationDetent> {
        Binding(get: { isLarge || !fits ? .large : .height(height) },
                set: { picked in isLarge = picked == .large })
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                headline
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                closeKey
            }
            .id(Self.topID)
            if outcome == nil, let savings = store.ledger.savings {
                PassSavingsCard(savings: savings)
            }
            if outcome == nil || outcome == .cancelled || outcome == .bought { pitch }
            buttons
            if outcome != .pending {
                PassLinks(restored: $restored)
                PassRefundLine()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 上半

    @ViewBuilder
    private var headline: some View {
        if let outcome, outcome != .bought {
            PassResultBlock(outcome: outcome, inPaywall: true)
        } else {
            Text(PassText.usedUp)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var closeKey: some View {
        Button {
            close {}
        } label: {
            IconKeyFace(icon: "xmark", size: 44, fill: CutLook.sheetKey)
        }
        .buttonStyle(.plain)
        .disabled(store.isBuying)
        .accessibilityLabel("關閉")
    }

    private var pitch: some View {
        Text("付一次錢，以後做幾支都可以。\n不會每個月收錢。")
            .font(.body)
            .lineSpacing(6)
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 按鍵

    private var buttons: some View {
        VStack(spacing: 12) {
            switch outcome {
            case .pending:
                EmptyView()
            case .failed:
                PassBuyButton(title: PassText.again, action: buy)
            case .unclear:
                // 不知道有沒有扣錢，不給買斷鍵，免得多付一次。
                WideKey(PassText.restore, busy: store.isRestoring, action: restore)
                    .disabled(store.isRestoring)
            default:
                PassBuyButton(action: buy)
            }
            WideKey(PassText.original, icon: "film", isPrimary: false) { close(onOriginal) }
                .disabled(store.isBuying)
        }
    }

    private func buy() {
        Task {
            guard let result = await store.buy() else { return }
            if result == .bought {
                close(onUnlocked)
            } else {
                outcome = result
                PassVoice.say(result, inPaywall: true)
            }
        }
    }

    private func restore() {
        Task {
            restored = await store.restore()
        }
    }

    private func close(_ next: () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        next()
        dismiss()
    }
}

/// 設定裡的「後製全開」內頁：還剩幾支、包含什麼、買斷、恢復購買。
struct PassView: View {
    @ObservedObject private var store = PurchaseStore.shared
    @State private var outcome: PassOutcome?
    @State private var restored: PassRestore?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PassStatusCard(ledger: store.ledger)
                includes
                if !store.isOwned { purchase }
                PassLinks(style: .list, showsRedeem: !store.isOwned, restored: $restored)
                PassRefundLine()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(PassText.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
    }

    private var includes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.isOwned ? "這些都可以一直用" : "付一次錢，這些都可以一直用")
                .font(.footnote)
                .foregroundStyle(CutLook.text72)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                item(L("剪輯"), icon: "scissors", detail: Self.cutDetail)
                item(L("補錄"), icon: "mic")
                item(L("聲音優化"), icon: "waveform")
                item(L("字幕"), icon: "captions.bubble", detail: L("燒進影片、SRT 字幕檔"))
                item(L("畫面"), icon: "photo.on.rectangle.angled", detail: L("推近、配圖、大標題、人名條"))
                item(L("封面"), icon: "photo", isLast: true)
            }
            .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// 付錢前不知道他講哪種語言，照畫面的語言猜：那種語言還不會找口頭禪，就不要列出來。
    private static let cutDetail: String = SpokenLanguage.ofScreen.findsFillers
        ? L("一鍵整理、剪一剪、口頭禪") : L("一鍵整理、剪一剪")

    private func item(_ title: String, icon: String, detail: String? = nil, isLast: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.white)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(CutLook.text72)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .accessibilityElement(children: .combine)
            if !isLast {
                Divider().overlay(CutLook.fill12)
                    .padding(.leading, 16)
            }
        }
    }

    private var purchase: some View {
        VStack(spacing: 10) {
            if let outcome, outcome != .bought {
                PassResultBlock(outcome: outcome, inPaywall: false)
                    .padding(16)
                    .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            // 等家長同意、或不確定有沒有扣錢的時候，不給人再買一次。
            if outcome != .pending, outcome != .unclear {
                PassBuyButton(title: outcome == .failed ? PassText.again : nil, action: buy)
            }
            Text("只付一次，不會每個月收錢。拍影片、存原本的影片一直免費。")
                .font(.footnote)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private func buy() {
        Task {
            guard let result = await store.buy() else { return }
            outcome = result
            PassVoice.say(result, inPaywall: false)
        }
    }
}

/// 設定頁那一列：左邊「後製全開」，右邊跟著狀態換。大字級改成上下排。
struct PassRow: View {
    @ObservedObject private var store = PurchaseStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(PassText.name)
                    status
                }
            } else {
                HStack(spacing: 8) {
                    Text(PassText.name)
                    Spacer(minLength: 8)
                    status
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var status: some View {
        HStack(spacing: 5) {
            if store.isOwned {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.bold))
                    .accessibilityHidden(true)
            }
            Text(PassText.status(store.ledger))
                .font(.subheadline)
        }
        .foregroundStyle(store.isOwned ? Theme.good : Color.secondary)
    }
}

// MARK: - 零件

/// 買斷鍵。價格讀 StoreKit；還沒拿到先轉圈，拿不到就說看不到價格、給重試，不寫假價格。
private struct PassBuyButton: View {
    /// 換掉「價格 買斷」，沒買成功之後寫「再試一次」。
    var title: String?
    let action: () -> Void
    @ObservedObject private var store = PurchaseStore.shared

    var body: some View {
        switch store.shelf {
        case .loading:
            WideKey(L("買斷"), busy: true) {}
                .disabled(true)
        case .ready(let price):
            WideKey(title ?? PassText.buy(price), busy: store.isBuying, action: action)
                .disabled(store.isBuying)
        case .missing:
            VStack(spacing: 10) {
                Text(PassText.noPrice)
                    .font(.subheadline)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                WideKey(PassText.again) {
                    Task { await store.refresh() }
                }
            }
        }
    }
}

/// 退錢要找誰。
private struct PassRefundLine: View {
    var body: some View {
        Text(PassText.refund)
            .font(.footnote)
            .foregroundStyle(CutLook.text60)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

/// 恢復購買、輸入優惠代碼。付費頁是一排字，內頁是一張清單。
private struct PassLinks: View {
    enum Style {
        case inline, list
    }

    var style: Style = .inline
    var showsRedeem = true
    @Binding var restored: PassRestore?
    @State private var isRedeeming = false
    @ObservedObject private var store = PurchaseStore.shared

    var body: some View {
        VStack(spacing: 8) {
            switch style {
            case .inline: inline
            case .list: list
            }
            if let restored, let text = PassText.detail(restored) {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        // 兌換好的交易從 Transaction.updates 進來，這裡再查一次比較快。
        .offerCodeRedemption(isPresented: $isRedeeming) { _ in
            Task { await store.refresh() }
        }
    }

    private var inline: some View {
        TileRow {
            quietButton(PassText.restore, action: restore)
            quietButton(PassText.redeem) { isRedeeming = true }
        }
        .disabled(isBusy)
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .underline()
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var list: some View {
        VStack(spacing: 0) {
            listButton(PassText.restore, action: restore)
            if showsRedeem {
                Divider().overlay(CutLook.fill12)
                    .padding(.leading, 16)
                listButton(PassText.redeem) { isRedeeming = true }
            }
        }
        .disabled(isBusy)
        .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var isBusy: Bool { store.isRestoring || store.isBuying }

    private func listButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body)
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func restore() {
        Task {
            restored = nil
            let result: PassRestore = await store.restore()
            restored = result
            if let text = PassText.detail(result) {
                UIAccessibility.post(notification: .announcement, argument: text)
            }
        }
    }
}

/// 剪掉幾處、少了多久：兩張數字卡並排，大字級改成上下排。
private struct PassSavingsCard: View {
    let savings: PassSavings

    var body: some View {
        TileRow {
            card(L("\(savings.cuts) 處"), icon: "scissors", caption: L("幫你剪掉"),
                 spoken: L("剪掉停住和重講的地方，\(savings.cuts) 處"))
            card(CutTime.length(Double(savings.seconds)), icon: "film", caption: L("影片變短"),
                 spoken: L("影片變短了這麼多，\(savings.timeText)"))
        }
    }

    private func card(_ number: String, icon: PartIcon, caption: String, spoken: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                PartIconView(icon, size: 24)
                Text(number)
                    .font(.title.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .foregroundStyle(Theme.accent)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// 按下買斷之後的一句話：圖示、標題、說明。
private struct PassResultBlock: View {
    let outcome: PassOutcome
    let inPaywall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 52, height: 52)
                .background(CutLook.fill12, in: Circle())
                .accessibilityHidden(true)
            Text(PassText.title(outcome))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail = PassText.detail(outcome, inPaywall: inPaywall) {
                Text(detail)
                    .font(.body)
                    .lineSpacing(5)
                    .foregroundStyle(CutLook.text85)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var icon: String {
        switch outcome {
        case .bought: return "checkmark"
        case .pending: return "bell"
        case .cancelled: return "xmark"
        case .failed: return "exclamationmark.triangle"
        case .unclear: return "questionmark"
        }
    }

    private var color: Color {
        switch outcome {
        case .bought: return Theme.good
        case .pending: return Theme.accent
        case .cancelled: return CutLook.text85
        case .failed, .unclear: return .yellow
        }
    }
}

/// 內頁最上面的狀態卡：還有額度、用完了、已買斷。
private struct PassStatusCard: View {
    let ledger: PassLedger

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ledger.isOwned {
                Image(systemName: "checkmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Theme.good)
                    .frame(width: 40, height: 40)
                    .background(AchievementPalette.summaryBottom, in: Circle())
                    .accessibilityHidden(true)
            } else {
                HStack(spacing: 10) {
                    ForEach(0..<PassLedger.freeCount, id: \.self) { index in
                        Circle()
                            .fill(index < ledger.used ? Theme.accent.opacity(0.28) : Theme.accent)
                            .frame(width: 18, height: 18)
                    }
                }
                // 下面的字已經說了剩幾支。
                .accessibilityHidden(true)
            }
            Text(PassText.status(ledger))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(PassText.statusDetail(ledger))
                .font(.subheadline)
                .lineSpacing(5)
                .foregroundStyle(CutLook.text85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(AchievementPalette.summaryTop, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// 結果出來時讓旁白唸一次，不用自己找。
@MainActor
private enum PassVoice {
    static func say(_ outcome: PassOutcome, inPaywall: Bool) {
        let words: [String] = [PassText.title(outcome), PassText.detail(outcome, inPaywall: inPaywall)].compactMap { $0 }
        UIAccessibility.post(notification: .announcement, argument: JoinedText.sentences(words))
    }
}
