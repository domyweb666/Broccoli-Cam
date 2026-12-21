import XCTest
@testable import BroccoliCam

/// 句子中間剪掉口頭禪之後，換成成品時間的字幕（EditTimeline.lines）字也要跟著少。
final class FillerCaptionTextTests: XCTestCase {
    private func words(_ items: [(String, Double, Double)]) -> [CaptionWord] {
        items.map { CaptionWord(text: $0.0, start: $0.1, end: $0.2) }
    }

    func testCutWordIsGoneFromCaptionText() {
        let timeline = EditTimeline(duration: 10, cuts: [CaptionCut(start: 3, end: 3.6, reason: .manual)])
        let line = CaptionLine(text: "我覺得，嗯，可以", start: 2, end: 5, status: .matched, words: words([
            ("我", 2, 2.3), ("覺", 2.3, 2.6), ("得，", 2.6, 2.9), ("嗯，", 3.05, 3.5), ("可", 3.7, 4.3), ("以", 4.3, 5)
        ]))
        let result = timeline.lines([line])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.text, "我覺得，可以")
        XCTAssertEqual(result.first?.words.map(\.text), ["我", "覺", "得，", "可", "以"])
    }

    func testUncutLineKeepsItsText() {
        let timeline = EditTimeline(duration: 10, cuts: [CaptionCut(start: 6, end: 7, reason: .manual)])
        let line = CaptionLine(text: "嗯，我覺得", start: 2, end: 4, status: .matched, words: words([
            ("嗯，", 2, 2.5), ("我", 2.6, 3), ("覺", 3, 3.5), ("得", 3.5, 4)
        ]))
        XCTAssertEqual(timeline.lines([line]).first?.text, "嗯，我覺得")
    }

    /// 改過字、跟詞對不起來的句子不動它的字。
    func testEditedLineKeepsItsText() {
        let timeline = EditTimeline(duration: 10, cuts: [CaptionCut(start: 2, end: 2.55, reason: .manual)])
        let line = CaptionLine(text: "我真的覺得", start: 2, end: 4, status: .matched, words: words([
            ("嗯", 2, 2.5), ("我", 2.6, 3), ("覺", 3, 3.5), ("得", 3.5, 4)
        ]))
        XCTAssertEqual(timeline.lines([line]).first?.text, "我真的覺得")
    }
}
