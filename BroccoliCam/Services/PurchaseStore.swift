import Combine
import Foundation
import StoreKit

/// 後製全開（一次買斷）：額度、買了沒、價格、購買、恢復購買。所有出口都問這裡。
///
/// - 帶出去之前先問 `allows`，成功了才叫 `count`。只存原片的不用問。
/// - 買了沒：以 Apple 驗證過的交易為準。問不到 Apple 時沿用上次確認過的結果，從來沒確認過就先放行。
/// - 能不能帶出去、要不要多扣，算法在 Models/ExportPass.swift，不在這裡。
@MainActor
final class PurchaseStore: ObservableObject {
    static let shared = PurchaseStore.make()
    nonisolated static let productID = "org.domyweb.broccolicam.pro"

    enum Shelf: Equatable {
        case loading
        /// 商品抓到了，帶 StoreKit 給的價格字樣。
        case ready(String)
        /// 沒網路、或商品還不能賣。不顯示價格，給人重試。
        case missing
    }

    @Published private(set) var ledger: PassLedger
    @Published private(set) var shelf: Shelf = .loading
    @Published private(set) var isBuying = false
    @Published private(set) var isRestoring = false

    private let book: PassBook
    private var product: Product?
    private var listener: Task<Void, Never>?
    private var isRefreshing = false
    private var lastRefresh: Date?
    /// 每確認一次「買過」就加一。問 Apple 要等，等的時候剛好買好了，舊的答案就不能蓋過去。
    private var ownedMarks = 0

    init(vault: PassVault) {
        book = PassBook(vault: vault)
        ledger = book.ledger
    }

    // MARK: - 額度

    var isOwned: Bool { ledger.isOwned }

    /// 完成頁匯出鍵下面那行。鑰匙圈讀不到時不知道剩幾支，不寫。
    var finishNote: String? {
        book.isLoaded ? PassText.finishNote(ledger) : nil
    }

    /// 完成頁用的：練習那支寫「不算在免費的 3 支裡」，其他照剩幾支寫。
    func finishNote(for project: CaptionProject?, script: String) -> String? {
        let practice: Bool = Self.isPractice(project, script: script)
        guard book.isLoaded, ledger.isFreePractice(project?.id, practice: practice) else { return finishNote }
        return PassText.practiceNote
    }

    /// 「我的風格」會自動放大標題、人名條，沒動過的影片也變成後製，要說為什麼。
    /// 只給只加了這兩樣的那支叫（ExportPlan.hasOnlyCards）。買過、練習、這支已經算過的不用說。
    func cardsNote(for project: CaptionProject) -> String? {
        guard book.isLoaded, !ledger.isOwned, !ledger.contains(project.id),
              !ledger.isFreePractice(project.id, practice: Self.isPractice(project)) else { return nil }
        return PassText.cardsNote(title: project.visuals.opener.shown != nil, nameTag: project.visuals.nameTag.isShown)
    }

    /// 照練習稿錄的。有專案看專案記的稿子（補錄過的看補錄前的片段），還沒有專案看影片帶來的稿子。
    private static func isPractice(_ project: CaptionProject?, script: String = "") -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "debugPractice") { return true }
        #endif
        return GuideScript.isPractice(project.map { $0.matchClips.map(\.script).joined(separator: "\n") } ?? script)
    }

    /// 這支影片的後製成品能不能帶出去。還沒有專案就給 nil 和影片的稿子。
    func allows(_ project: CaptionProject?, script: String) -> Bool {
        allows(project?.id, practice: Self.isPractice(project, script: script))
    }

    /// 只認編號。拿得到專案的用上面那個，練習那支才認得出來。
    func allows(_ project: UUID?, practice: Bool = false) -> Bool {
        let answer: Bool = book.allows(project, practice: practice)
        publish()
        return answer
    }

    /// 帶出去成功了，記一支。記過的、買過的不會多扣。
    func count(_ project: CaptionProject) {
        book.count(PassEntry(project), practice: Self.isPractice(project))
        publish()
    }

    private func confirm(_ standing: PassStanding) {
        if standing == .owned { ownedMarks += 1 }
        book.confirm(standing)
        publish()
    }

    private func publish() {
        if ledger != book.ledger { ledger = book.ledger }
    }

    // MARK: - 跟 Apple 確認

    /// App 一打開就叫。家長同意、退款、別台手機買的、兌換代碼，都從 `Transaction.updates` 進來。
    func start() {
        #if DEBUG && targetEnvironment(simulator)
        if demo != nil { return }
        #endif
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.received(result)
            }
        }
        Task { await refresh() }
    }

    /// 回到 App 時叫。還沒確認過、還沒拿到價格、或離上次超過一小時才問。
    func refreshIfNeeded() async {
        guard listener != nil else { return }
        let isStale: Bool = lastRefresh.map { Date().timeIntervalSince($0) > 3600 } ?? true
        guard isStale || product == nil || ledger.standing == .unknown else { return }
        await refresh()
    }

    /// 看買過沒有、拿價格。
    func refresh() async {
        #if DEBUG && targetEnvironment(simulator)
        if let demo {
            shelf = demo.shelf
            return
        }
        #endif
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await check(reached: false)
        // 商品問得到，代表真的連得到 Apple，這時候說沒買過才算數。
        if await loadProduct() {
            await check(reached: true)
            lastRefresh = Date()
        }
    }

    /// reached：確定連得到 Apple。連不到時查不到交易，不代表沒買過，維持上次的結果。
    @discardableResult
    private func check(reached: Bool) async -> PassEvidence {
        let mark: Int = ownedMarks
        let evidence: PassEvidence = await Self.evidence()
        if let next = evidence.standing(from: ledger.standing, reached: reached),
           next == .owned || mark == ownedMarks {
            confirm(next)
        }
        return evidence
    }

    /// 只有驗證過的交易才算買過或退款。
    private static func evidence() async -> PassEvidence {
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.productID == productID,
                  transaction.revocationDate == nil else { continue }
            return .owned
        }
        let latest: VerificationResult<StoreKit.Transaction>? = await StoreKit.Transaction.latest(for: productID)
        guard let latest else { return .nothing }
        guard case .verified(let transaction) = latest else { return .unverified }
        return transaction.revocationDate == nil ? .owned : .refunded
    }

    private func received(_ result: VerificationResult<StoreKit.Transaction>) async {
        // 驗證沒過的不算、也不結掉。
        guard case .verified(let transaction) = result else { return }
        if transaction.productID == Self.productID {
            if transaction.revocationDate == nil {
                confirm(.owned)
            } else {
                // Apple 明講這筆退款了。沒有別筆有效的，就收回。
                let mark: Int = ownedMarks
                let evidence: PassEvidence = await Self.evidence()
                if evidence != .owned, mark == ownedMarks { confirm(.notOwned) }
            }
        }
        await transaction.finish()
    }

    /// 拿商品和價格。回傳是不是真的問到了。
    /// 清單是空的（商品還沒過審、設定錯）不算問到：這時候說沒買過，會把人擋住又買不到。
    @discardableResult
    private func loadProduct() async -> Bool {
        if product == nil { shelf = .loading }
        do {
            let found: [Product] = try await Product.products(for: [Self.productID])
            if let item = found.first {
                product = item
                shelf = .ready(item.displayPrice)
            } else if product == nil {
                shelf = .missing
            }
            return !found.isEmpty
        } catch {
            if product == nil { shelf = .missing }
            return false
        }
    }

    // MARK: - 買

    /// 正在買的時候又按了一次，回 nil，畫面不用動。
    func buy() async -> PassOutcome? {
        guard !isBuying else { return nil }
        isBuying = true
        defer { isBuying = false }
        #if DEBUG && targetEnvironment(simulator)
        if let demo {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if demo.outcome == .bought { confirm(.owned) }
            return demo.outcome
        }
        #endif
        guard let product else { return .failed }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result else { return .unclear }
                confirm(.owned)
                await transaction.finish()
                return .bought
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .unclear
            }
        } catch {
            return Self.outcome(of: error)
        }
    }

    /// StoreKit 丟的錯換成畫面上的結果。只有明確說沒買成的才算失敗（畫面會寫沒有扣到錢），其他一律當成不確定。
    nonisolated static func outcome(of error: Error) -> PassOutcome {
        if error is Product.PurchaseError { return .failed }
        guard let known = error as? StoreKitError else { return .unclear }
        switch known {
        case .userCancelled: return .cancelled
        case .notAvailableInStorefront: return .failed
        // 斷網可能斷在付款送出之後，不能說沒扣到錢。
        case .networkError: return .unclear
        default: return .unclear
        }
    }

    /// 恢復購買。會跳 Apple 帳號的登入視窗，所以只在使用者按了才叫。
    func restore() async -> PassRestore {
        guard !isRestoring else { return .cancelled }
        isRestoring = true
        defer { isRestoring = false }
        #if DEBUG && targetEnvironment(simulator)
        if let demo {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if demo.outcome == .bought { confirm(.owned) }
            return isOwned ? .found : .nothing
        }
        #endif
        do {
            try await AppStore.sync()
            let evidence: PassEvidence = await check(reached: true)
            if isOwned { return .found }
            return evidence == .unverified ? .failed : .nothing
        } catch {
            await check(reached: false)
            if isOwned { return .found }
            return Self.outcome(of: error) == .cancelled ? .cancelled : .failed
        }
    }

    // MARK: - 建立

    private static func make() -> PurchaseStore {
        #if DEBUG && targetEnvironment(simulator)
        if let demo = PassDemo.current {
            let store = PurchaseStore(vault: MemoryPassVault(demo.ledger))
            store.demo = demo
            store.shelf = demo.shelf
            return store
        }
        #endif
        return PurchaseStore(vault: KeychainPassVault())
    }

    #if DEBUG && targetEnvironment(simulator)
    private var demo: PassDemo?
    #endif
}

#if DEBUG && targetEnvironment(simulator)
/// 測試用，只編進 Debug 的模擬器版，Release 和真機版沒有這段。
/// 示範模式、跑測試時，額度放在記憶體（每次打開都從頭算，測試不會互相影響），也不連 App Store。
/// - `-debugPass`：fresh（預設，一支都沒用）、one、last（剩一支）、usedUp、usedUpNoCuts、owned
/// - `-debugPractice YES`：把這支當成照練習稿錄的
/// - `-debugPurchase`：按買斷的結果。success（預設）、pending、cancelled、failed、unclear、noProduct（抓不到商品）
struct PassDemo {
    let ledger: PassLedger
    let outcome: PassOutcome
    let shelf: PurchaseStore.Shelf

    static var current: PassDemo? {
        let defaults = UserDefaults.standard
        let pass: String? = defaults.string(forKey: "debugPass")
        let isRunningTests: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        guard pass != nil || isRunningTests || defaults.string(forKey: "debugDemoProject") != nil
                || defaults.string(forKey: "debugPhotoResult") != nil else { return nil }
        let purchase: String = defaults.string(forKey: "debugPurchase") ?? "success"
        // 價格是假的，只看版面。
        return PassDemo(ledger: ledger(named: pass ?? "fresh"), outcome: outcome(named: purchase),
                        shelf: purchase == "noProduct" ? .missing : .ready("NT$123"))
    }

    private static func ledger(named name: String) -> PassLedger {
        let made: [PassEntry] = [PassEntry(project: UUID(), cuts: 11, removed: 52),
                                 PassEntry(project: UUID(), cuts: 9, removed: 47),
                                 PassEntry(project: UUID(), cuts: 7, removed: 35)]
        switch name {
        case "one": return PassLedger(entries: Array(made.prefix(1)), standing: .notOwned)
        case "last": return PassLedger(entries: Array(made.prefix(2)), standing: .notOwned)
        case "usedUp": return PassLedger(entries: made, standing: .notOwned)
        case "usedUpNoCuts": return PassLedger(entries: made.map { PassEntry(project: $0.project) }, standing: .notOwned)
        case "owned": return PassLedger(entries: made, standing: .owned)
        default: return PassLedger(standing: .notOwned)
        }
    }

    private static func outcome(named name: String) -> PassOutcome {
        switch name {
        case "pending": return .pending
        case "cancelled": return .cancelled
        case "failed": return .failed
        case "unclear": return .unclear
        default: return .bought
        }
    }
}
#endif
