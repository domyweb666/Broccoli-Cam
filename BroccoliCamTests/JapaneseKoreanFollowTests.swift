import XCTest
@testable import BroccoliCam

/// 口播日文、韓文：跟讀的拍、漢字假名混寫、音節、數字、斷句。系統斷詞給的讀音各版本可能不同，只測一定要成立的。
final class JapaneseKoreanFollowTests: XCTestCase {
    private let japanese = SpokenLanguage.japanese
    private let korean = SpokenLanguage.korean

    private func values(_ text: String, _ language: SpokenLanguage) -> [String] {
        SpokenKeys.keys(of: text, language: language).map(\.value)
    }

    private func sentences(_ text: String, _ language: SpokenLanguage) -> [String] {
        CaptionBreaker.sentences(CaptionBreaker.glyphs(of: text, language: language), language: language).map { glyphs in
            String(glyphs.map { $0.character }).trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: - 日文

    func testMorasDropLongAndDoubledSounds() {
        XCTAssertEqual(JapaneseSpeech.moras("tōkyō"), ["to", "kyo"])
        XCTAssertEqual(JapaneseSpeech.moras("toukyou"), ["to", "kyo"])
        XCTAssertEqual(JapaneseSpeech.moras("gakkō"), ["ga", "ko"])
        XCTAssertEqual(JapaneseSpeech.moras("matchi"), ["ma", "chi"])
        XCTAssertEqual(JapaneseSpeech.moras("shashin"), ["sha", "shi", "n"])
        XCTAssertEqual(JapaneseSpeech.moras("konna"), ["ko", "n", "na"])
        XCTAssertEqual(JapaneseSpeech.moras("shin'yō"), ["shi", "n", "yo"])
        XCTAssertEqual(JapaneseSpeech.moras("漢字"), [])
    }

    /// 同一個詞寫漢字、寫假名，讀音一樣就是同一串；拍平均對到那幾個字上。
    func testKanjiAndKanaGiveSameBeats() {
        let kanji = JapaneseSpeech.keys(ofWord: "東京", latin: "tōkyō", at: 5)
        let kana = JapaneseSpeech.keys(ofWord: "とうきょう", latin: "toukyou", at: 0)
        XCTAssertEqual(kanji.map(\.value), kana.map(\.value))
        XCTAssertEqual(kanji.map(\.utf16Offset), [5, 6])
        XCTAssertEqual(JapaneseSpeech.keys(ofWord: "食べる", latin: "taberu", at: 0).map(\.utf16Offset), [0, 1, 2])
        XCTAssertEqual(JapaneseSpeech.keys(ofWord: "私", latin: "watashi", at: 2).map(\.utf16Offset), [2, 2, 2])
        XCTAssertEqual(JapaneseSpeech.keys(ofWord: "3", latin: nil, at: 0).map(\.value), ["sa", "n"])
        XCTAssertEqual(JapaneseSpeech.keys(ofWord: "iPhone", latin: nil, at: 0).map(\.value), ["iphone"])
        XCTAssertEqual(JapaneseSpeech.keys(ofWord: "カメラ", latin: nil, at: 0).map(\.value), ["ka", "me", "ra"])
        XCTAssertEqual(JapaneseSpeech.keys(ofWord: "。", latin: nil, at: 0).count, 0)
    }

    /// 真的跑系統斷詞：位置只會往後、都在稿子裡，照稿唸就一路跟到底。
    func testJapaneseFollowReachesTheEnd() {
        let script = "今日は東京で写真を撮ります。iPhoneを3台使います。"
        let keys = SpokenKeys.followKeys(of: script, language: japanese)
        XCTAssertGreaterThan(keys.count, 10)
        XCTAssertEqual(keys.map(\.utf16Offset), keys.map(\.utf16Offset).sorted())
        XCTAssertLessThan(keys.last?.utf16Offset ?? .max, script.utf16.count)
        XCTAssertTrue(keys.map(\.value).contains("iphone"))
        var aligner = SpeechAligner(keys: keys.map(\.value), language: japanese)
        let all: [String] = keys.map(\.value)
        for count in stride(from: 4, to: all.count, by: 4) {
            XCTAssertEqual(aligner.hear(Array(all.prefix(count))), .forward)
            XCTAssertEqual(aligner.position, count)
        }
        XCTAssertEqual(aligner.hear(all), .forward)
        XCTAssertEqual(aligner.position, all.count)
    }

    func testJapaneseCaptionSounds() {
        XCTAssertEqual(values("カメラ", japanese), values("かめら", japanese))
        XCTAssertEqual(values("ｶﾞｯｺｳ", japanese), values("がっこう", japanese))
        XCTAssertEqual(values("3時", japanese), values("三時", japanese))
        XCTAssertEqual(values("３時", japanese), values("三時", japanese))
        XCTAssertEqual(sentences("今日は晴れ。散歩に行こう！", japanese), ["今日は晴れ", "散歩に行こう"])
    }

    /// 漢字、假名寫法不同，還是要對得上，不能說成漏講。
    func testJapaneseMixedWritingStillMatches() {
        let heard: [CaptionWord] = "今日はカメラの使いかたを説明します".enumerated().map { index, character in
            CaptionWord(text: String(character), start: 0.2 * Double(index), end: 0.2 * Double(index + 1))
        }
        let outcome = CaptionAligner.lines(script: "きょうはカメラの使い方を説明します。", words: heard, failed: [], duration: 4,
                                           maxChars: 20, language: japanese, boundaries: { _ in [] })
        XCTAssertEqual(outcome.lines.map(\.status), [.matched])
        XCTAssertEqual(outcome.lines.map(\.doubt), [nil])
    }

    // MARK: - 韓文

    func testKoreanSyllables() {
        XCTAssertEqual(values("게", korean), values("개", korean))
        XCTAssertEqual(values("왜", korean), values("외", korean))
        XCTAssertEqual(values("3월", korean), values("삼월", korean))
        XCTAssertNotEqual(values("가", korean), values("거", korean))
        XCTAssertEqual(values("안녕 하세요", korean), values("안녕하세요", korean), "分寫不影響")
        XCTAssertEqual(korean.sound("각"), "각")
    }

    func testKoreanSentencesAndLines() {
        XCTAssertEqual(sentences("안녕하세요. 저는 도미입니다. 3.5배 빨라요!", korean),
                       ["안녕하세요.", "저는 도미입니다.", "3.5배 빨라요!"])
        let text = "오늘은 카메라 앱을 쉽게 쓰는 방법을 알려 드릴게요"
        let times = [CaptionBreaker.Span?](repeating: nil, count: SpokenKeys.count(in: text, language: korean))
        let lines = CaptionBreaker.lines(CaptionBreaker.glyphs(of: text, language: korean), maxChars: 12, times: times,
                                         forced: [], language: korean, boundaries: { _ in [] })
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertEqual(lines.map(\.text).joined(separator: " "), text, "照分寫斷行")
    }

    func testKoreanAlignsAndFollows() {
        let heard: [CaptionWord] = ["안녕하세요", "저는", "도미", "입니다"].enumerated().map { index, word in
            CaptionWord(text: word, start: 0.8 * Double(index), end: 0.8 * Double(index + 1))
        }
        let outcome = CaptionAligner.lines(script: "안녕하세요. 저는 도미입니다.", words: heard, failed: [], duration: 4,
                                           maxChars: 20, language: korean, boundaries: { _ in [] })
        XCTAssertEqual(outcome.lines.map(\.text), ["안녕하세요.", "저는 도미입니다."])
        XCTAssertEqual(outcome.lines.map(\.status), [.matched, .matched])
        XCTAssertEqual(outcome.lines.last?.heardText, "저는 도미 입니다", "聽到的字中間要有空格")

        var aligner = SpeechAligner(keys: values("안녕하세요. 사과 3개 주세요.", korean), language: korean)
        XCTAssertEqual(aligner.hear(values("안녕하세요 사과 세개 주세요", korean)), .forward)
        XCTAssertEqual(aligner.position, 12, "세 對不上 3，後面對上就跳過去")
    }

    // MARK: - 關著的功能

    func testClosedFeatures() {
        for language in [japanese, korean] {
            XCTAssertFalse(language.checksTakes)
            XCTAssertEqual(CaptionEmphasis.choices(in: "カメラ 카메라 2026", language: language), [])
            XCTAssertNil(CaptionEmphasis.resolve(text: "カメラ 카메라", pick: nil, keywords: ["カメラ": 3, "카메라": 3],
                                                 language: language))
            let words = [CaptionWord(text: "えっと", start: 1, end: 2), CaptionWord(text: "음", start: 2, end: 3)]
            let line = CaptionLine(text: "えっと 음", start: 1, end: 3, status: .heard, words: words)
            XCTAssertEqual(FillerWords.detect(FillerWords.Input(duration: 9, lines: [line], heard: words),
                                              language: language), [])
        }
        XCTAssertTrue(SpokenLanguage.current.checksTakes)
    }
}
