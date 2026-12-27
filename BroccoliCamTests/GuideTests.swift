import XCTest
@testable import BroccoliCam

/// 新手導覽：練習稿怎麼認、練習那支不扣免費支數、完成頁的兩個提示。
final class GuideTests: XCTestCase {
    private func project(script: String) -> CaptionProject {
        CaptionProject(isLandscape: false, duration: 30, clips: [
            CaptionClip(file: "source.mov", start: nil, end: nil, script: script)
        ])
    }

    // MARK: - 練習稿

    func testPracticeIgnoresLayoutButNotWords() {
        XCTAssertTrue(GuideScript.isPractice(GuideScript.body))
        XCTAssertTrue(GuideScript.isPractice(GuideScript.body.replacingOccurrences(of: "\n", with: "") + "  "),
                      "換行、空白不影響")
        XCTAssertFalse(GuideScript.isPractice(GuideScript.body + "大家好"), "加了自己的內容就不是練習")
        XCTAssertFalse(GuideScript.isPractice(""))
        XCTAssertFalse(GuideScript.isPractice("大家好，今天想跟你聊一本書"))
    }

    // MARK: - 額度

    func testPracticeIsFreeOnce() {
        let first = UUID(), second = UUID()
        var ledger = PassLedger(standing: .notOwned)
        ledger.count(PassEntry(project: first), practice: true)
        ledger.count(PassEntry(project: first), practice: true)
        XCTAssertEqual(ledger.left, 3, "練習不扣，重匯也不扣")
        XCTAssertTrue(ledger.contains(first))
        ledger.count(PassEntry(project: second), practice: true)
        XCTAssertEqual(ledger.left, 2, "第二支練習照一般規則算")
        XCTAssertEqual(ledger.practice, first)
    }

    func testPracticeOpensEvenWhenUsedUp() {
        let made = (0..<3).map { _ in PassEntry(project: UUID()) }
        var ledger = PassLedger(entries: made, standing: .notOwned)
        XCTAssertFalse(ledger.allows(nil))
        XCTAssertTrue(ledger.allows(nil, practice: true))
        let id = UUID()
        ledger.count(PassEntry(project: id), practice: true)
        XCTAssertTrue(ledger.allows(id), "練習那支之後重匯不擋")
        XCTAssertFalse(ledger.allows(UUID(), practice: true), "練習只有一次")
    }

    func testCountedOrOwnedVideoDoesNotTakePractice() {
        let id = UUID()
        var ledger = PassLedger(entries: [PassEntry(project: id)], standing: .notOwned)
        ledger.count(PassEntry(project: id), practice: true)
        XCTAssertNil(ledger.practice)
        XCTAssertEqual(ledger.used, 1)
        var owned = PassLedger(standing: .owned)
        owned.count(PassEntry(project: id), practice: true)
        XCTAssertNil(owned.practice, "買過的不用掉練習")
    }

    /// 已經在鑰匙圈裡的舊存檔沒有 practice 這一欄，讀進來不能壞、用掉的不能不見。
    func testOldLedgerStillReads() throws {
        let old = #"{"entries":[{"project":"8B0D6C0E-4B5B-4B7E-9C55-1B7E6C0F2A11","cuts":2,"removed":5}],"standing":"notOwned"}"#
        let ledger = try JSONDecoder().decode(PassLedger.self, from: Data(old.utf8))
        XCTAssertEqual(ledger.used, 1)
        XCTAssertNil(ledger.practice)
        var next = ledger
        next.count(PassEntry(project: UUID()), practice: true)
        XCTAssertEqual(try JSONDecoder().decode(PassLedger.self, from: JSONEncoder().encode(next)), next)
    }

    func testPracticeSurvivesMerge() {
        let id = UUID()
        XCTAssertEqual(PassLedger().merged(with: PassLedger(practice: id)).practice, id)
        XCTAssertEqual(PassLedger(practice: id).merged(with: PassLedger(practice: UUID())).practice, id, "存著的為主")
    }

    @MainActor
    func testStoreKnowsPracticeByScript() {
        let store = PurchaseStore(vault: MemoryPassVault(PassLedger(standing: .notOwned)))
        XCTAssertEqual(store.finishNote(for: nil, script: GuideScript.body), "這支是練習，不算在免費的 3 支裡")
        XCTAssertEqual(store.finishNote(for: nil, script: "大家好"), "做好的影片還可以免費匯出 3 支")
        let practice = project(script: GuideScript.body)
        store.count(practice)
        XCTAssertEqual(store.ledger.left, 3)
        XCTAssertEqual(store.finishNote(for: practice, script: ""), "這支是練習，不算在免費的 3 支裡")
        let again = project(script: GuideScript.body)
        XCTAssertEqual(store.finishNote(for: again, script: GuideScript.body), "做好的影片還可以免費匯出 3 支")
        store.count(again)
        XCTAssertEqual(store.ledger.left, 2)
    }

    // MARK: - 提示

    @MainActor
    func testTipsShowOnceInOrder() throws {
        let suite = "guideTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let tips = FinishTips(defaults: defaults)
        XCTAssertEqual(tips.current(isTidied: false, isBusy: false), .tidy)
        XCTAssertNil(tips.current(isTidied: false, isBusy: true), "正在整理時不出")
        tips.finish(.tidy)
        XCTAssertNil(tips.current(isTidied: false, isBusy: false))
        XCTAssertEqual(tips.current(isTidied: true, isBusy: false), .export)
        tips.finishAll()
        XCTAssertNil(FinishTips(defaults: defaults).current(isTidied: true, isBusy: false), "重開 App 也不再出")
        tips.reset()
        XCTAssertEqual(FinishTips(defaults: defaults).current(isTidied: false, isBusy: false), .tidy)
    }
}
