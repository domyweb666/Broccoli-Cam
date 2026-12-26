import StoreKit
import StoreKitTest
import XCTest
@testable import BroccoliCam

/// 用 Xcode 的假商店（Pass.storekit，價格是假的）走一次：買、退款、再確認。不連 App Store、不用帳號。
/// 有些版本的模擬器從指令列跑時假商店不會生效，抓不到商品就跳過；抓得到商品之後的檢查都是真的。
@MainActor
final class PurchaseStoreKitTests: XCTestCase {
    func testBuyThenRefund() async throws {
        let config = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Pass", withExtension: "storekit"),
                                   "測試包裡沒有 Pass.storekit")
        let session: SKTestSession
        do {
            session = try SKTestSession(contentsOf: config)
        } catch {
            throw XCTSkip("假商店開不起來：\(error.localizedDescription)")
        }
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true

        let used: [PassEntry] = (0..<3).map { _ in PassEntry(project: UUID()) }
        let store = PurchaseStore(vault: MemoryPassVault(PassLedger(entries: used)))
        let loaded = expectation(description: "問過 App Store")
        Task {
            await store.refresh()
            loaded.fulfill()
        }
        guard await XCTWaiter.fulfillment(of: [loaded], timeout: 30) == .completed,
              case .ready(let price) = store.shelf else {
            throw XCTSkip("假商店沒有生效，抓不到商品")
        }
        XCTAssertFalse(price.isEmpty)
        XCTAssertEqual(store.ledger.standing, .notOwned, "問得到 Apple、沒買過")
        XCTAssertFalse(store.allows(UUID()))

        let bought = expectation(description: "買完")
        let buying = Task { () -> PassOutcome? in
            let result: PassOutcome? = await store.buy()
            bought.fulfill()
            return result
        }
        guard await XCTWaiter.fulfillment(of: [bought], timeout: 60) == .completed else {
            // iOS 26.5 模擬器從指令列跑時，假商店的設定寫不進去，會停在沒人按的確認視窗，一筆交易都沒有。
            // 有交易卻沒有結果，才是 App 的問題。
            if session.allTransactions().isEmpty {
                throw XCTSkip("假商店沒有成交，買斷這段沒驗到，要用沙盒帳號測")
            }
            XCTFail("已經成交了，買斷卻一直沒有結果")
            return
        }
        let outcome: PassOutcome? = await buying.value
        XCTAssertEqual(outcome, .bought)
        XCTAssertTrue(store.allows(UUID()), "買了就放行")

        await store.refresh()
        XCTAssertTrue(store.isOwned, "重新確認還是買過")

        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        for _ in 0..<20 where store.isOwned {
            try await Task.sleep(nanoseconds: 500_000_000)
            await store.refresh()
        }
        XCTAssertFalse(store.allows(UUID()), "退款之後回到沒買")
    }
}
