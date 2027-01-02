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

    /// 中文畫面照字數截，一個字都不差。
    func testSnippetCountsCharactersInChinese() {
        XCTAssertEqual(Snippet.head("一二三四五六七八九十十一", 10, chinese: true), "一二三四五六七八九十")
        XCTAssertEqual(Snippet.tail("a quick brown fox", 10, chinese: true), " brown fox")
    }

    /// 外文畫面：英文留兩倍半長、不切斷單字，中文稿子照舊十個字。
    func testSnippetKeepsWholeWords() {
        XCTAssertEqual(Snippet.head("The quick brown fox jumps over", 10, chinese: false), "The quick brown fox jumps")
        XCTAssertEqual(Snippet.head("The quick brown fox jumped over", 10, chinese: false), "The quick brown fox")
        XCTAssertEqual(Snippet.tail("The quick brown fox jumped over", 10, chinese: false), "brown fox jumped over")
        XCTAssertEqual(Snippet.head("一二三四五六七八九十十一", 10, chinese: false), "一二三四五六七八九十")
        XCTAssertEqual(Snippet.head("Short one", 10, chinese: false), "Short one")
    }

    /// 標點跟著語言走，中文照舊。
    func testJoinedTextKeepsChinesePunctuation() {
        XCTAssertEqual(JoinedText.clauses(["甲", "乙", "丙"]), "甲，乙，丙")
        XCTAssertEqual(JoinedText.sentences(["甲", "乙"]), "甲。乙")
        XCTAssertEqual(JoinedText.clauses(["甲"]), "甲")
        XCTAssertEqual(JoinedText.clauses([]), "")
    }

    /// 英文的日期：月份寫字，不會把月和日看反。
    func testForeignDayFollowsLanguage() throws {
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12)))
        let english = Locale(identifier: "en")
        XCTAssertEqual(ForeignDay.text(date, year: true, calendar: calendar, locale: english), "Dec 5, 2026")
        XCTAssertEqual(ForeignDay.text(date, year: false, calendar: calendar, locale: english), "Dec 5")
        XCTAssertEqual(ForeignDay.text(date, year: false, wide: true, calendar: calendar, locale: english), "December 5")
    }

    func testAppRunsInChineseOnly() {
        XCTAssertEqual(AppLanguage.code, AppLanguage.source)
    }
}
