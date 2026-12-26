import StoreKit
import XCTest
@testable import BroccoliCam

/// 後製額度：哪些情形能帶出去、什麼時候扣一支、鑰匙圈讀不到怎麼辦、畫面上的字。都不連 App Store。
final class ExportPassTests: XCTestCase {
    private func entry(_ id: UUID = UUID(), cuts: Int = 0, removed: Double = 0) -> PassEntry {
        PassEntry(project: id, cuts: cuts, removed: removed)
    }

    private func usedUp(_ standing: PassStanding = .notOwned) -> PassLedger {
        PassLedger(entries: [entry(), entry(), entry()], standing: standing)
    }

    // MARK: - 額度

    func testThreeVideosAreFreeAndFourthIsBlocked() {
        var ledger = PassLedger(standing: .notOwned)
        for index in 1...3 {
            let id = UUID()
            XCTAssertTrue(ledger.allows(id), "第 \(index) 支要能匯出")
            ledger.count(entry(id))
            XCTAssertEqual(ledger.left, 3 - index)
        }
        XCTAssertFalse(ledger.allows(UUID()), "第 4 支要擋")
        XCTAssertFalse(ledger.allows(nil), "還沒有專案的新影片也要擋")
    }

    func testSameProjectCountsOnce() {
        let id = UUID()
        var ledger = PassLedger(standing: .notOwned)
        for _ in 0..<5 { ledger.count(entry(id, cuts: 2, removed: 4)) }
        XCTAssertEqual(ledger.used, 1)
        ledger.count(entry(id, cuts: 6, removed: 18))
        XCTAssertEqual(ledger.used, 1, "改過再匯出也不多扣")
        XCTAssertEqual(ledger.entries.first?.cuts, 6, "剪掉的數字換成最新的")
    }

    func testCountedProjectStaysOpenAfterUsedUp() {
        let ledger = usedUp()
        XCTAssertTrue(ledger.allows(ledger.entries[0].project))
        XCTAssertFalse(ledger.wouldCount(ledger.entries[0].project))
    }

    /// 取消、失敗不扣：問過能不能匯出，沒有叫 count 就不會少。
    func testAskingDoesNotCount() {
        let book = PassBook(vault: MemoryPassVault(PassLedger(standing: .notOwned)))
        for _ in 0..<10 { XCTAssertTrue(book.allows(UUID())) }
        XCTAssertEqual(book.ledger.left, 3)
    }

    func testOwnedAllowsEverythingAndCountsNothing() {
        var ledger = PassLedger(standing: .owned)
        for _ in 0..<5 {
            XCTAssertTrue(ledger.allows(UUID()))
            ledger.count(entry())
        }
        XCTAssertEqual(ledger.used, 0)
    }

    func testRefundBlocksAgain() {
        var ledger = usedUp(.owned)
        XCTAssertTrue(ledger.allows(UUID()))
        ledger.standing = .notOwned
        XCTAssertFalse(ledger.allows(UUID()))
        XCTAssertTrue(ledger.allows(ledger.entries[1].project), "以前算過的那幾支照樣能重匯")
    }

    func testNeverConfirmedLetsThroughWithoutCountingPastLimit() {
        var ledger = usedUp(.unknown)
        XCTAssertTrue(ledger.allows(UUID()), "從來沒跟 Apple 確認過，先放行")
        ledger.count(entry())
        XCTAssertEqual(ledger.used, 3)
    }

    // MARK: - 存檔

    /// 可以假裝讀不到、寫不進去的鑰匙圈。
    private final class FlakyVault: PassVault {
        var stored: PassLedger?
        var canRead = true
        var canWrite = true
        var writes = 0

        func load() throws -> PassLedger? {
            guard canRead else { throw PassVaultError(status: -25308) }
            return stored
        }

        func save(_ ledger: PassLedger) throws {
            guard canWrite else { throw PassVaultError(status: -25308) }
            stored = ledger
            writes += 1
        }
    }

    func testLedgerSurvivesReopen() {
        let vault = MemoryPassVault()
        let first = PassBook(vault: vault)
        let id = UUID()
        first.confirm(.notOwned)
        first.count(entry(id, cuts: 3, removed: 7))
        let second = PassBook(vault: vault)
        XCTAssertTrue(second.ledger.contains(id), "重開（重裝）之後還記得")
        XCTAssertEqual(second.ledger.left, 2)
        XCTAssertEqual(second.ledger.standing, .notOwned)
    }

    func testOfflineKeepsLastAnswer() {
        let owned = PassBook(vault: MemoryPassVault(usedUp(.owned)))
        XCTAssertTrue(owned.allows(UUID()), "上次確認買過，沒網路也能匯出")
        let notOwned = PassBook(vault: MemoryPassVault(usedUp(.notOwned)))
        XCTAssertFalse(notOwned.allows(UUID()), "上次確認沒買，關掉網路也不會打開")
    }

    func testUnreadableKeychainLetsThroughAndDoesNotOverwrite() {
        let vault = FlakyVault()
        vault.stored = PassLedger(entries: [entry(), entry()], standing: .notOwned)
        vault.canRead = false
        let book = PassBook(vault: vault)
        XCTAssertFalse(book.isLoaded)
        let id = UUID()
        XCTAssertTrue(book.allows(id), "讀不到時不擋")
        book.count(entry(id))
        XCTAssertEqual(vault.writes, 0, "讀不到就寫回去，會把原本用掉的蓋掉")
        XCTAssertEqual(vault.stored?.used, 2)

        vault.canRead = true
        XCTAssertTrue(book.allows(id), "這支剛剛記過")
        XCTAssertTrue(book.isLoaded)
        XCTAssertEqual(vault.stored?.used, 3, "讀到之後合起來，再存回去")
        XCTAssertFalse(book.allows(UUID()))
    }

    func testFailedWriteIsRetried() {
        let vault = FlakyVault()
        vault.canWrite = false
        let book = PassBook(vault: vault)
        book.count(entry())
        XCTAssertNil(vault.stored)
        XCTAssertEqual(book.ledger.used, 1)
        vault.canWrite = true
        _ = book.allows(nil)
        XCTAssertEqual(vault.stored?.used, 1)
    }

    /// 真的鑰匙圈。測試環境沒有權限用鑰匙圈時跳過。
    func testKeychainRoundTrip() throws {
        let vault = KeychainPassVault(service: "org.domyweb.broccolicam.pass.tests")
        vault.remove()
        defer { vault.remove() }
        do {
            let before: PassLedger? = try vault.load()
            XCTAssertNil(before)
            try vault.save(usedUp())
        } catch let problem as PassVaultError {
            throw XCTSkip("這個環境不能用鑰匙圈：\(problem.status)")
        }
        let next = PassLedger(entries: [entry(cuts: 4, removed: 9)], standing: .owned)
        try vault.save(next)
        XCTAssertEqual(try vault.load(), next)
    }

    // MARK: - 專案

    @MainActor
    func testStoreCountsProjectWithItsCuts() {
        let store = PurchaseStore(vault: MemoryPassVault(PassLedger(standing: .notOwned)))
        var project = CaptionProject(isLandscape: false, duration: 60, clips: [
            CaptionClip(file: "source.mov", start: nil, end: nil, script: "")
        ])
        project.cuts = [CaptionCut(start: 5, end: 8, reason: .manual), CaptionCut(start: 20, end: 24, reason: .manual)]
        XCTAssertEqual(store.finishNote, "做好的影片還可以免費匯出 3 支")
        store.count(project)
        store.count(project)
        XCTAssertEqual(store.ledger.used, 1)
        XCTAssertEqual(store.ledger.entries.first?.cuts, 2)
        XCTAssertEqual(store.ledger.entries.first?.removed ?? 0, 7, accuracy: 0.1)
        XCTAssertEqual(store.finishNote, "做好的影片還可以免費匯出 2 支")
    }

    // MARK: - 跟 Apple 查到的結果

    func testOwnerIsOnlyRevokedByRefund() {
        for reached in [true, false] {
            XCTAssertNil(PassEvidence.nothing.standing(from: .owned, reached: reached), "查不到紀錄，不能把買過的人改成沒買")
            XCTAssertNil(PassEvidence.unverified.standing(from: .owned, reached: reached))
            XCTAssertEqual(PassEvidence.refunded.standing(from: .owned, reached: reached), .notOwned)
        }
    }

    func testNewUserIsNotOwnedOnlyWhenAppleAnswered() {
        XCTAssertNil(PassEvidence.nothing.standing(from: .unknown, reached: false), "沒連到 Apple，不知道")
        XCTAssertEqual(PassEvidence.nothing.standing(from: .unknown, reached: true), .notOwned)
        XCTAssertNil(PassEvidence.unverified.standing(from: .unknown, reached: true), "驗證沒過，不能說沒買過")
        XCTAssertEqual(PassEvidence.owned.standing(from: .notOwned, reached: false), .owned)
    }

    // MARK: - 原片

    /// 補錄過的專案存原片，不能帶出補錄好的成品。
    func testOriginalOfPatchedProjectLeavesPatchOut() {
        var project = CaptionProject(isLandscape: false, duration: 12, clips: [
            CaptionClip(file: "a.mov", start: nil, end: 2.5, script: ""),
            CaptionClip(file: "patch-1.mov", start: nil, end: nil, script: ""),
            CaptionClip(file: "a.mov", start: 2.5, end: nil, script: "")
        ])
        project.originClips = [CaptionClip(file: "a.mov", start: nil, end: nil, script: "")]
        let original = CaptionBridge.originalClips(project)
        XCTAssertEqual(original.map(\.url.lastPathComponent), ["a.mov"])
        XCTAssertNil(original.first?.start)
        XCTAssertNil(original.first?.end)
        XCTAssertEqual(CaptionBridge.stitchClips(project).count, 3, "剪輯和字幕照樣用補錄好的")

        project.originClips = nil
        XCTAssertEqual(CaptionBridge.originalClips(project).count, 3, "沒補錄過的就是現在的片段")
    }

    // MARK: - StoreKit 的錯

    func testErrorsBecomeOutcomes() {
        XCTAssertEqual(PurchaseStore.outcome(of: StoreKitError.userCancelled), .cancelled)
        XCTAssertEqual(PurchaseStore.outcome(of: StoreKitError.networkError(URLError(.notConnectedToInternet))), .unclear,
                       "可能斷在付款送出之後")
        XCTAssertEqual(PurchaseStore.outcome(of: Product.PurchaseError.productUnavailable), .failed)
        XCTAssertEqual(PurchaseStore.outcome(of: StoreKitError.unknown), .unclear, "不確定就不能說沒扣錢")
        XCTAssertEqual(PurchaseStore.outcome(of: CocoaError(.fileNoSuchFile)), .unclear)
    }

    // MARK: - 字

    func testSavings() {
        let ledger = PassLedger(entries: [entry(cuts: 11, removed: 52), entry(cuts: 9, removed: 47),
                                          entry(cuts: 7, removed: 35)])
        XCTAssertEqual(ledger.savings?.cuts, 27)
        XCTAssertEqual(ledger.savings?.timeText, "2 分 14 秒")
        XCTAssertEqual(PassSavings(cuts: 1, seconds: 41).timeText, "41 秒")
        XCTAssertEqual(PassSavings(cuts: 1, seconds: 60).timeText, "1 分")
        XCTAssertNil(usedUp().savings, "都沒剪過就不放小卡")
    }

    func testWords() {
        var ledger = PassLedger(entries: [entry()], standing: .notOwned)
        XCTAssertEqual(PassText.status(ledger), "還能免費匯出 2 支")
        XCTAssertEqual(PassText.statusDetail(ledger), "已經用掉 1 支。同一支影片重新下載、修改字幕再下載，都不會多算。")
        XCTAssertEqual(PassText.status(usedUp()), "3 支免費的用完了")
        XCTAssertNil(PassText.finishNote(usedUp()))
        ledger.standing = .owned
        XCTAssertEqual(PassText.status(ledger), "已買斷")
        XCTAssertNil(PassText.finishNote(ledger))
        for outcome in [PassOutcome.unclear, .pending, .bought] {
            let words = PassText.title(outcome) + (PassText.detail(outcome, inPaywall: true) ?? "")
            XCTAssertFalse(words.contains("沒有付錢") || words.contains("沒有扣到錢"), "沒有把握的時候不能這樣說")
        }
    }
}
