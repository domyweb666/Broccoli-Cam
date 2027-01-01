import XCTest
@testable import BroccoliCam

/// 稿子和聽到的不一樣時，哪些句子可以直接二選一。
final class CaptionChoiceTests: XCTestCase {
    private func line(_ text: String, script: String?, heard: String?) -> CaptionLine {
        var line = CaptionLine(text: text, scriptText: text, heardText: nil, start: 0, end: 2, status: .uncertain)
        line.doubt = .number
        line.doubtScript = script
        line.doubtHeard = heard
        return line
    }

    func testReplacesOnlyTheDifferentPart() {
        let choice = line("每天留 30 分鐘給自己", script: "30 分鐘", heard: "13 分鐘").choice
        XCTAssertEqual(choice?.script, "30 分鐘")
        XCTAssertEqual(choice?.heard, "13 分鐘")
        XCTAssertEqual(choice?.heardText, "每天留 13 分鐘給自己")
    }

    func testNoChoiceWhenItCannotBeReplaced() {
        XCTAssertNil(line("每天留 30 分鐘", script: "30", heard: nil).choice, "沒聽到")
        XCTAssertNil(line("三十天留 3 分鐘", script: "30", heard: "13").choice, "字改過，找不到了")
        XCTAssertNil(line("30 天每天 30 分鐘", script: "30", heard: "13").choice, "有兩個，不知道是哪一個")
        XCTAssertNil(line("30 分鐘或 50 分鐘", script: "30、50", heard: "13、15").choice, "併過的有好幾個")
        var same = line("每天留 30 分鐘", script: "30", heard: "13")
        same.clearDoubt()
        XCTAssertNil(same.choice)
    }
}
