import XCTest
@testable import BroccoliCam

/// L() 在中文版要跟直接寫字一模一樣：不多千分位逗號、百分號不變、沒填表就照原句。
final class LocalizedTests: XCTestCase {
    func testPlainSentenceStaysTheSame() {
        XCTAssertEqual(L("這句話沒有填進翻譯表"), "這句話沒有填進翻譯表")
    }

    func testBigNumbersKeepNoComma() {
        let count = 12_345
        XCTAssertEqual(L("測試 \(count) 字"), "測試 12345 字")
    }

    func testPercentSigns() {
        let done = 50
        XCTAssertEqual(L("測試 \(done)%"), "測試 50%")
        XCTAssertEqual(L("測試 100%，完成"), "測試 100%，完成")
    }

    func testTextInsideSentence() {
        let name = "我的 100% 稿子 %@"
        XCTAssertEqual(L("測試「\(name)」刪掉了"), "測試「我的 100% 稿子 %@」刪掉了")
    }

    func testAppRunsInChineseOnly() {
        XCTAssertEqual(AppLanguage.code, AppLanguage.source)
    }
}
