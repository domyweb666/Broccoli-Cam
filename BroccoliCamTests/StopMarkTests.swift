import XCTest
@testable import BroccoliCam

/// 停錄打勾（StopMark）、分段珠子（SegmentBeads）、留用亮一下（KeptPulse）。
/// 模擬器沒有相機，錄不了，「已留用」的珠子長怎樣只靠這裡。
final class StopMarkTests: XCTestCase {
    // MARK: - 停錄打勾

    func testUserStopShowsMarkUntilExpired() {
        var mark = StopMark()
        XCTAssertFalse(mark.isShown)
        mark.stopped(byUser: true)
        XCTAssertTrue(mark.isShown, "按停就要馬上打勾，不等檔案")
        XCTAssertEqual(mark.saves, 0, "檔案還沒存好就震了")
        let saved = mark.finished(damaged: false)
        XCTAssertTrue(saved)
        XCTAssertTrue(mark.isShown, "存好之後勾要再留一下")
        XCTAssertEqual(mark.saves, 1)
        mark.expire(run: mark.run)
        XCTAssertFalse(mark.isShown)
        XCTAssertEqual(mark.saves, 1, "收勾不該再震一次")
    }

    func testInterruptedStopNeverShowsMark() {
        var mark = StopMark()
        mark.stopped(byUser: false)
        XCTAssertFalse(mark.isShown)
        let saved = mark.finished(damaged: false)
        XCTAssertFalse(saved)
        XCTAssertFalse(mark.isShown)
        XCTAssertEqual(mark.saves, 0)
    }

    /// 系統自己停的（沒有經過 stopped）也不打勾。
    func testFinishWithoutStopDoesNothing() {
        var mark = StopMark()
        let saved = mark.finished(damaged: false)
        XCTAssertFalse(saved)
        XCTAssertEqual(mark.saves, 0)
    }

    func testDamagedFileTakesMarkAway() {
        var mark = StopMark()
        mark.stopped(byUser: true)
        let saved = mark.finished(damaged: true)
        XCTAssertFalse(saved)
        XCTAssertFalse(mark.isShown)
        XCTAssertEqual(mark.saves, 0)
    }

    /// 存失敗就清掉，之後不會再震。
    func testClearTakesMarkAway() {
        var mark = StopMark()
        mark.stopped(byUser: true)
        mark.clear()
        XCTAssertFalse(mark.isShown)
        let saved = mark.finished(damaged: false)
        XCTAssertFalse(saved)
        XCTAssertEqual(mark.saves, 0)
    }

    /// 勾還在就又錄一次、又按停：上一次的收勾晚到，不能把這一次的勾收掉。
    func testLateExpireDoesNotHideNextMark() {
        var mark = StopMark()
        mark.stopped(byUser: true)
        _ = mark.finished(damaged: false)
        let old = mark.run
        mark.clear()
        mark.stopped(byUser: true)
        mark.expire(run: old)
        XCTAssertTrue(mark.isShown)
        _ = mark.finished(damaged: false)
        XCTAssertEqual(mark.saves, 2)
        mark.expire(run: mark.run)
        XCTAssertFalse(mark.isShown)
    }

    // MARK: - 分段珠子

    func testBeadsFollowKeptAndCurrent() {
        let beads = SegmentBeads(count: 5, kept: [0, 1], current: 2).beads
        XCTAssertEqual(beads.map(\.index), [0, 1, 2, 3, 4])
        XCTAssertEqual(beads.map(\.isKept), [true, true, false, false, false])
        XCTAssertEqual(beads.map(\.isCurrent), [false, false, true, false, false])
    }

    /// 回頭看留用過的那段：綠的，外面加白圈。
    func testCurrentBeadCanBeKept() {
        let beads = SegmentBeads(count: 3, kept: [1], current: 1).beads
        XCTAssertEqual(beads[1], SegmentBeads.Bead(index: 1, isKept: true, isCurrent: true))
    }

    func testBeadsOnlyForTwoToTwelveSegments() {
        XCTAssertTrue(SegmentBeads(count: 0, kept: [], current: 0).beads.isEmpty)
        XCTAssertTrue(SegmentBeads(count: 1, kept: [], current: 0).beads.isEmpty)
        XCTAssertEqual(SegmentBeads(count: 2, kept: [], current: 0).beads.count, 2)
        XCTAssertEqual(SegmentBeads(count: 12, kept: [], current: 0).beads.count, 12)
        XCTAssertTrue(SegmentBeads(count: 13, kept: [], current: 0).beads.isEmpty)
    }

    /// 同一段重錄再留用也要亮，所以兩次不能相等。
    func testPulseOnSameSegmentIsDifferent() {
        XCTAssertNotEqual(KeptPulse(index: 2, serial: 1), KeptPulse(index: 2, serial: 2))
    }
}
