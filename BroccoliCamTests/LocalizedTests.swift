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

    /// 另外給鑰匙的，沒填表要顯示中文，不能把鑰匙露出來。
    func testKeyedSentenceShowsChinese() {
        XCTAssertEqual(CaptionStyle.Size.medium.label, "中")
        XCTAssertEqual(CaptionStyle.Position.middle.label, "中")
    }

    /// 存進清單的是中文原句，顯示時才換；認不得的照原樣。
    func testSavedNoticeReadsOldSentences() {
        let changed = SavedNotice.micChanged(from: "iPhone 麥克風", to: SavedNotice.noMic)
        XCTAssertEqual(changed, "錄到一半麥克風從「iPhone 麥克風」換成「沒有麥克風」，後面那段的音質會不一樣。")
        let saved = SavedNotice.cutEnd + "\n" + changed + "\n以前的別句"
        XCTAssertEqual(SavedNotice.shown(saved), saved)
    }

    func testAppRunsInChineseOnly() {
        XCTAssertEqual(AppLanguage.code, AppLanguage.source)
    }
}
