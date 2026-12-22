import XCTest
@testable import BroccoliCam

/// 連選拖曳（CaptionDragSelect）：長按的那一格到手指那一格選到哪幾句，碰到不是黃的要停在它前面。
final class CaptionDragSelectTests: XCTestCase {
    private typealias Span = CaptionDragSelect.Span

    private func span(_ anchor: Int, _ current: Int, _ canPick: [Bool]) -> Span? {
        CaptionDragSelect.span(anchor: anchor, current: current, canPick: canPick)
    }

    private let allYellow: [Bool] = [true, true, true, true, true]

    // MARK: - 都是黃的

    func testStayingOnAnchorPicksOnlyIt() {
        XCTAssertEqual(span(2, 2, allYellow), Span(lower: 2, upper: 2, isBlocked: false))
    }

    func testDraggingDownPicksEverythingPassed() {
        XCTAssertEqual(span(1, 4, allYellow), Span(lower: 1, upper: 4, isBlocked: false))
    }

    func testDraggingUpPicksEverythingPassed() {
        XCTAssertEqual(span(3, 0, allYellow), Span(lower: 0, upper: 3, isBlocked: false))
    }

    func testDraggingBackDropsWhatWasPassed() {
        // 先拖到第 4 格，再拖回第 2 格：只剩起點到第 2 格。
        XCTAssertEqual(span(1, 4, allYellow), Span(lower: 1, upper: 4, isBlocked: false))
        XCTAssertEqual(span(1, 2, allYellow), Span(lower: 1, upper: 2, isBlocked: false))
        XCTAssertEqual(span(1, 1, allYellow), Span(lower: 1, upper: 1, isBlocked: false))
    }

    func testDraggingAcrossAnchorFlipsSide() {
        // 往下拖過之後越過起點往上拖：下面的退掉，改選上面的。
        XCTAssertEqual(span(2, 4, allYellow), Span(lower: 2, upper: 4, isBlocked: false))
        XCTAssertEqual(span(2, 0, allYellow), Span(lower: 0, upper: 2, isBlocked: false))
    }

    // MARK: - 碰到不能選的

    func testStopsBeforeLineThatCannotBePicked() {
        let canPick: [Bool] = [true, true, false, true, true]
        XCTAssertEqual(span(0, 1, canPick), Span(lower: 0, upper: 1, isBlocked: false))
        // 手指在不能選的那一格上：停在它前面。
        XCTAssertEqual(span(0, 2, canPick), Span(lower: 0, upper: 1, isBlocked: true))
        // 拖過頭到後面的黃句也不能跳著選。
        XCTAssertEqual(span(0, 4, canPick), Span(lower: 0, upper: 1, isBlocked: true))
    }

    func testStopsBeforeBlockedLineGoingUp() {
        let canPick: [Bool] = [true, false, true, true]
        XCTAssertEqual(span(3, 2, canPick), Span(lower: 2, upper: 3, isBlocked: false))
        XCTAssertEqual(span(3, 0, canPick), Span(lower: 2, upper: 3, isBlocked: true))
    }

    func testBlockedRightNextToAnchorKeepsOnlyAnchor() {
        let canPick: [Bool] = [false, true, false]
        XCTAssertEqual(span(1, 0, canPick), Span(lower: 1, upper: 1, isBlocked: true))
        XCTAssertEqual(span(1, 2, canPick), Span(lower: 1, upper: 1, isBlocked: true))
    }

    func testComingBackFromBlockedSideIsNoLongerBlocked() {
        let canPick: [Bool] = [true, true, false, true]
        XCTAssertEqual(span(0, 3, canPick), Span(lower: 0, upper: 1, isBlocked: true))
        XCTAssertEqual(span(0, 1, canPick), Span(lower: 0, upper: 1, isBlocked: false))
    }

    // MARK: - 邊界

    func testCurrentOutsideListIsClamped() {
        XCTAssertEqual(span(2, 99, allYellow), Span(lower: 2, upper: 4, isBlocked: false))
        XCTAssertEqual(span(2, -5, allYellow), Span(lower: 0, upper: 2, isBlocked: false))
    }

    func testAnchorMustBePickable() {
        XCTAssertNil(span(1, 3, [true, false, true, true]))
    }

    func testAnchorOutsideListIsNil() {
        XCTAssertNil(span(5, 0, allYellow))
        XCTAssertNil(span(-1, 0, allYellow))
        XCTAssertNil(span(0, 0, []))
    }

    func testSingleLine() {
        XCTAssertEqual(span(0, 0, [true]), Span(lower: 0, upper: 0, isBlocked: false))
        XCTAssertEqual(span(0, 3, [true]), Span(lower: 0, upper: 0, isBlocked: false))
    }
}
