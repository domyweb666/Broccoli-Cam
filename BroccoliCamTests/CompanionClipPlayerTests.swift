import XCTest
@testable import BroccoliCam

// 聆聽者播放器的純邏輯：淡化時間、等第一格的上限、排隊等接縫的計算。
// 素材在 2026-12 重做過接縫（tools/companion_clips.py --smooth），頭尾都貼著定格圖，淡化才能縮短。

final class CompanionClipPlayerTests: XCTestCase {
    func testFadeIsShortAndShared() {
        // 播放器和 CompanionView 共用這一個數字。
        XCTAssertEqual(CompanionClipPlayer.fade, 0.15, accuracy: 0.0001)
    }

    func testDisplayWaitIsCapped() {
        XCTAssertGreaterThan(CompanionClipPlayer.displayWait, 0)
        XCTAssertLessThanOrEqual(CompanionClipPlayer.displayWait, 0.25)
    }

    func testOldLayerOutlivesSlowestFadeIn() {
        // 舊的那台要等新的一層等完第一格、淡入做完之後才能拿去載別的片，不然畫面上會換掉。
        XCTAssertGreaterThan(CompanionClipPlayer.releaseDelay,
                             CompanionClipPlayer.displayWait + CompanionClipPlayer.fade)
    }

    func testCatchUpRateIsGentle() {
        XCTAssertGreaterThanOrEqual(CompanionClipPlayer.catchUpRate, 1)
        XCTAssertLessThanOrEqual(CompanionClipPlayer.catchUpRate, 1.2)
    }

    func testSeamWaitUsesCatchUpRate() throws {
        let plan = try XCTUnwrap(CompanionClipPlayer.seamWait(for: .nod, remaining: 2.0, canFastForward: true))
        XCTAssertEqual(plan.rate, CompanionClipPlayer.catchUpRate)
        XCTAssertEqual(plan.wait, 2.0 / TimeInterval(CompanionClipPlayer.catchUpRate), accuracy: 0.0001)
    }

    func testSeamWaitWithoutFastForwardPlaysAtNormalSpeed() throws {
        let plan = try XCTUnwrap(CompanionClipPlayer.seamWait(for: .nod, remaining: 1.5, canFastForward: false))
        XCTAssertEqual(plan.rate, 1)
        XCTAssertEqual(plan.wait, 1.5, accuracy: 0.0001)
    }

    func testSeamWaitGivesUpPastEachLimit() {
        let reactions: [CompanionReaction] = [.nod, .brow, .tilt, .lean]
        for reaction in reactions {
            let limit = CompanionClipPlayer.seamWaitLimit(reaction)
            let rate = TimeInterval(CompanionClipPlayer.catchUpRate)
            XCTAssertNotNil(CompanionClipPlayer.seamWait(for: reaction, remaining: limit * rate - 0.01,
                                                         canFastForward: true), "\(reaction)")
            XCTAssertNil(CompanionClipPlayer.seamWait(for: reaction, remaining: limit * rate + 0.01,
                                                      canFastForward: true), "\(reaction)")
            XCTAssertNil(CompanionClipPlayer.seamWait(for: reaction, remaining: limit + 0.01,
                                                      canFastForward: false), "\(reaction)")
        }
    }

    func testSeamWaitNeverNegative() throws {
        let plan = try XCTUnwrap(CompanionClipPlayer.seamWait(for: .brow, remaining: -0.2, canFastForward: true))
        XCTAssertEqual(plan.wait, 0, accuracy: 0.0001)
    }
}
