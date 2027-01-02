import XCTest
@testable import BroccoliCam

/// 畫面上跟口播語言有關的：字型、單位、提綱猜語言、口頭禪分組、講錯語言的句子。中文的結果一個都不能變。
final class SpokenSettingsTests: XCTestCase {
    private let mandarin = SpokenLanguage.taiwanMandarin

    // MARK: - 字型

    func testChineseFontsStayTheSame() {
        let eight: [CaptionFont] = [.pingfang, .rounded, .kaiti, .songti, .hannotate, .hanzipen, .weibei, .wawati]
        XCTAssertEqual(CaptionFont.allCases, eight, "中文的選單就是這八個")
        for font in eight {
            XCTAssertEqual(mandarin.suited(font), font, "中文選的字型不換")
            XCTAssertEqual(font.textLanguage, "zh-Hant")
        }
        var style = CaptionStyle(font: .kaiti)
        XCTAssertEqual(style.suited(mandarin), style)
        style.font = .pingfang
        XCTAssertEqual(style.drawingKey, "outline|1.0000|bottom|1.0000|em||||PingFangTC-Semibold|zh-Hant")
    }

    func testFontsSuitTheLanguage() {
        XCTAssertEqual(SpokenLanguage.english.suited(.pingfang), .avenir)
        XCTAssertEqual(SpokenLanguage.english.suited(.georgia), .georgia, "自己選過的留著")
        XCTAssertEqual(SpokenLanguage.japanese.suited(.kaiti), .hiragino)
        XCTAssertEqual(SpokenLanguage.korean.suited(.avenir), .gothic)
        XCTAssertEqual(mandarin.suited(.avenir), .pingfang)
        for language in SpokenLanguage.all {
            XCTAssertTrue(language.captionFonts.contains(language.defaultFont), language.id)
            for font in language.captionFonts {
                XCTAssertEqual(font.language.id, language.id, font.rawValue)
                XCTAssertEqual(font.textLanguage, language.textLanguage, font.rawValue)
                XCTAssertFalse(font.names.isEmpty, font.rawValue)
            }
        }
    }

    // MARK: - 單位

    func testMandarinUnitsShowTheSetting() {
        for rate in stride(from: 150.0, through: 320, by: 10) {
            XCTAssertEqual(mandarin.rateText(setting: rate), L("\(Int(rate)) 字／分"))
        }
        for count in 6...24 { XCTAssertEqual(mandarin.lineText(setting: Double(count)), L("\(count) 字")) }
        XCTAssertEqual(mandarin.countText(186), L("\(186) 字"))
    }

    func testOtherLanguagesAreConverted() {
        XCTAssertEqual(SpokenLanguage.english.countText(186), L("\(186) 個單字"))
        XCTAssertEqual(SpokenLanguage.english.rateText(setting: 220), L("\(150) 個單字／分"))
        XCTAssertEqual(SpokenLanguage.japanese.rateText(setting: 220), L("\(300) 字／分"))
        XCTAssertEqual(SpokenLanguage.korean.rateText(setting: 110), L("\(150) 字／分"))
        XCTAssertEqual(SpokenLanguage.english.lineText(setting: 12), L("\(32) 個字母"))
        XCTAssertEqual(SpokenLanguage.english.lineText(setting: 18), L("\(42) 個字母"), "最多 42 個字母")
        XCTAssertEqual(SpokenLanguage.japanese.lineText(setting: 12), L("\(12) 字"))
        XCTAssertEqual(SpokenLanguage.korean.lineText(setting: 12), L("\(12) 字"))
    }

    func testEveryChoiceHasItsOwnName() {
        XCTAssertEqual(Set(SpokenChoice.allCases.map(\.label)).count, SpokenChoice.allCases.count)
    }

    // MARK: - 提綱

    private func pick(_ script: String, _ choice: SpokenChoice = .auto, screen: String) -> String {
        let pieces = ScriptSegments.pieces(of: script, amount: .outline, segmented: true)
        return SpokenLanguage.pick(pieces: pieces, choice: choice, screen: screen).id
    }

    func testOutlineIsReadWhenTheScreenIsNotChinese() {
        let chinese = "・早上先想今天最重要的一件事\n・接下來兩個小時只做這件事"
        let english = "- Start with one thing\n- Turn off your phone"
        XCTAssertEqual(pick(chinese, screen: "en"), "zh-TW", "英文畫面、中文提綱，是要講中文")
        XCTAssertEqual(pick(english, screen: "ja"), "en")
        XCTAssertEqual(pick("・1\n・2", screen: "en"), "en", "猜不出來照畫面")
        XCTAssertEqual(pick(english, screen: "zh-Hant"), "zh-TW", "中文畫面照舊")
        XCTAssertEqual(pick(chinese, .korean, screen: "en"), "ko", "手動選的優先")
        XCTAssertEqual(pick("Say this line first.\n・重點一\n・重點二", screen: "zh-Hant"), "en", "有照念的就看照念的")
    }

    func testProjectFollowsTheOutlineToo() throws {
        let points = ScriptSegments.pieces(of: "・早上先想一件事\n・手機先放遠一點", amount: .outline, segmented: false)
        let hint: String? = SpokenLanguage.outlineLanguage(of: points)
        XCTAssertEqual(hint, "zh-TW")
        XCTAssertNil(SpokenLanguage.outlineLanguage(of: [.spoken("大家好")]), "有稿子就不用記")
        let made = CaptionProject(isLandscape: false, duration: 10,
                                  clips: [CaptionClip(file: "a.mov", script: "", outlineLanguage: hint)])
        let loaded = try JSONDecoder().decode(CaptionProject.self, from: JSONEncoder().encode(made))
        XCTAssertEqual(loaded.languageToHear(choice: .auto, screen: "en").id, "zh-TW")
        XCTAssertEqual(loaded.languageToHear(choice: .english, screen: "en").id, "en")
        let old = CaptionProject(isLandscape: false, duration: 10, clips: [CaptionClip(file: "a.mov", script: "")])
        XCTAssertEqual(old.languageToHear(choice: .auto, screen: "en").id, "en", "沒記的照畫面")
    }

    // MARK: - 重點字、口頭禪、講錯語言的句子

    func testBigWordIsAWholeWord() {
        let text = "We start with art"
        let found = CaptionEmphasis.range(of: "art", in: text, language: .english)
        XCTAssertEqual(found.map { NSRange($0, in: text) }, NSRange(location: 14, length: 3))
        XCTAssertNil(CaptionEmphasis.range(of: "art", in: "We start", language: .english))
    }

    func testFillerGroups() {
        func item(_ text: String, _ kind: FillerWords.Kind, _ start: Double) -> FillerWords.Candidate {
            FillerWords.Candidate(id: "\(text)-\(start)", kind: kind, text: text, lineID: nil, words: 0..<0,
                                  start: start, end: start + 0.3,
                                  cut: EditTimeline.Span(start: start, end: start + 0.3), before: "", after: "")
        }
        let english = FillerGroup.make([item("you know", .phrase, 1), item("um", .sound, 2), item("um uh", .sound, 3)])
        XCTAssertEqual(english.map(\.word), ["um", "you know"])
        XCTAssertEqual(english.first?.items.count, 2)
        let chinese = FillerGroup.make([item("嗯", .sound, 1), item("嗯嗯", .sound, 2), item("那個", .phrase, 3)])
        XCTAssertEqual(chinese.map(\.word), ["嗯", "那個"])
        XCTAssertEqual(chinese.first?.items.count, 2)
    }

    func testOnlySomeLanguagesFindFillers() {
        XCTAssertTrue(mandarin.findsFillers)
        XCTAssertTrue(SpokenLanguage.english.findsFillers)
        XCTAssertFalse(SpokenLanguage.japanese.findsFillers)
        XCTAssertFalse(SpokenLanguage.korean.findsFillers)
    }

    func testUnavailableNamesTheLanguage() {
        XCTAssertEqual(CaptionProblem.unavailable.label(mandarin), L("這支手機現在不能辨識中文，這次沒辨識到聲音"))
        for language in [SpokenLanguage.english, .japanese, .korean] {
            XCTAssertTrue(CaptionProblem.unavailable.label(language).contains(language.name), language.id)
            let long: String = SubtitleError.unavailable(language.id).errorDescription ?? ""
            XCTAssertTrue(long.contains(language.name), language.id)
            XCTAssertFalse(long.contains(mandarin.name), language.id)
        }
    }
}
