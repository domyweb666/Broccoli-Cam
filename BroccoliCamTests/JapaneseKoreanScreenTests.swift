import XCTest
@testable import BroccoliCam

/// 日文、韓文的畫面：日期、數字、截字、哪些功能先不列。單元測試都在中文版跑，所以把語言當參數傳。
final class JapaneseKoreanScreenTests: XCTestCase {
    private func day(_ calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12)))
    }

    func testForeignDay() throws {
        let calendar = Calendar(identifier: .gregorian)
        let date = try day(calendar)
        for code in ["ja", "ja_JP"] {
            let locale: Locale = AppLanguage.formatLocale(of: code)
            XCTAssertEqual(ForeignDay.text(date, year: false, calendar: calendar, locale: locale), "12月5日")
            XCTAssertEqual(ForeignDay.text(date, year: true, calendar: calendar, locale: locale), "2026年12月5日")
            XCTAssertEqual(ForeignDay.text(date, year: false, wide: true, calendar: calendar, locale: locale), "12月5日")
        }
        for code in ["ko", "ko_KR"] {
            let locale: Locale = AppLanguage.formatLocale(of: code)
            XCTAssertEqual(ForeignDay.text(date, year: false, calendar: calendar, locale: locale), "12월 5일")
            XCTAssertEqual(ForeignDay.text(date, year: true, calendar: calendar, locale: locale), "2026년 12월 5일")
            XCTAssertEqual(ForeignDay.text(date, year: false, wide: true, calendar: calendar, locale: locale), "12월 5일")
        }
    }

    /// 中文照舊：數字不加逗號、日期照台灣的寫法。
    func testLocales() {
        XCTAssertEqual(AppLanguage.formatLocale(of: "zh-Hant").identifier, "en_US_POSIX")
        XCTAssertEqual(AppLanguage.dateLocale(of: "zh-Hant").identifier, "zh_Hant_TW")
        for code in ["en", "ja", "ko"] {
            XCTAssertEqual(AppLanguage.formatLocale(of: code).identifier, code)
            XCTAssertEqual(AppLanguage.dateLocale(of: code).identifier, code)
        }
        XCTAssertEqual(12_345.formatted(.number.locale(AppLanguage.formatLocale(of: "ja"))), "12,345")
        XCTAssertEqual(12_345.formatted(.number.locale(AppLanguage.formatLocale(of: "ko"))), "12,345")
    }

    /// 日文、韓文的句子比中文長，版面走外文那邊。
    func testLayoutFollowsForeignSide() {
        XCTAssertTrue(AppLanguage.isChinese("zh-Hant"))
        for code in ["en", "ja", "ko"] { XCTAssertFalse(AppLanguage.isChinese(code), code) }
        XCTAssertEqual(AppLanguage.isChinese, AppLanguage.isChinese(AppLanguage.code))
    }

    /// 全形字一個抵一個中文字，切在假名、漢字中間不用退到前面的空格。
    func testJapaneseSnippet() {
        XCTAssertEqual(Snippet.head("あいうえおかきくけこさしすせそ", 10, chinese: false), "あいうえおかきくけこ")
        XCTAssertEqual(Snippet.tail("あいうえおかきくけこさしすせそ", 10, chinese: false), "かきくけこさしすせそ")
        XCTAssertEqual(Snippet.head("新しい iPhoneで動画を撮ってみました", 10, chinese: false), "新しい iPhoneで動画を")
        XCTAssertEqual(Snippet.head("今日は朝から晴れ 散歩に行きました", 10, chinese: false), "今日は朝から晴れ 散")
        // 半形假名只有一半寬。
        XCTAssertEqual(Snippet.head("ｱｲｳｴｵｶｷｸｹｺｻｼ", 4, chinese: false), "ｱｲｳｴｵｶｷｸｹｺ")
    }

    /// 韓文的詞有空格，不切在詞中間。
    func testKoreanSnippet() {
        XCTAssertEqual(Snippet.head("오늘은 날씨가 좋아서 산책을 했어요", 10, chinese: false), "오늘은 날씨가 좋아서")
        XCTAssertEqual(Snippet.head("오늘은 날씨가 좋아서 산책을 했어요", 9, chinese: false), "오늘은 날씨가")
        XCTAssertEqual(Snippet.tail("오늘은 날씨가 좋아서 산책을 했어요", 8, chinese: false), "산책을 했어요")
        XCTAssertEqual(Snippet.head("가나다라마바사아자차카타", 10, chinese: false), "가나다라마바사아자차")
        // 拆成字母存的也照音節算。
        let split: String = "가나다라마바사아자차카타".decomposedStringWithCanonicalMapping
        XCTAssertEqual(Snippet.head(split, 10, chinese: false), "가나다라마바사아자차")
    }

    /// 付費頁照畫面語言猜對方講什麼，還不會的功能不列。中文、英文照舊。
    func testScreenLanguagePicksSpokenLanguage() {
        func guess(_ screen: String) -> SpokenLanguage { .pick(script: "", choice: .auto, screen: screen) }
        for screen in ["zh-Hant", "en"] {
            XCTAssertTrue(guess(screen).findsFillers, screen)
            XCTAssertTrue(guess(screen).picksEmphasis, screen)
        }
        for screen in ["ja", "ko"] {
            XCTAssertFalse(guess(screen).findsFillers, screen)
            XCTAssertFalse(guess(screen).picksEmphasis, screen)
        }
        XCTAssertEqual(SpokenLanguage.ofScreen.id, SpokenLanguage.taiwanMandarin.id)
    }

    /// 日文、韓文沒有重點字可以選，校對頁的「放大字」才不會出現。
    func testNoEmphasisChoices() {
        XCTAssertEqual(CaptionEmphasis.choices(in: "今日は東京で3つの動画を撮りました", language: .japanese), [])
        XCTAssertEqual(CaptionEmphasis.choices(in: "오늘은 서울에서 영상 3개를 찍었어요", language: .korean), [])
    }
}
