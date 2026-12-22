import XCTest
@testable import BroccoliCam

/// 字幕的新舊辨識引擎：什麼時候用新的、新引擎的結果怎麼換成和舊引擎一樣的字（切字、時間）。都是純計算。
final class CaptionEnginesTests: XCTestCase {
    private let accuracy = 1e-9

    private func piece(_ text: String, _ start: Double?, _ end: Double?, confidence: Double? = nil) -> AnalyzerRun {
        AnalyzerRun(text: text, start: start, end: end, confidence: confidence)
    }

    private func check(_ heard: HeardWord, _ text: String, _ start: Double, _ end: Double, line: UInt = #line) {
        XCTAssertEqual(heard.word.text, text, line: line)
        XCTAssertEqual(heard.word.start, start, accuracy: accuracy, line: line)
        XCTAssertEqual(heard.word.end, end, accuracy: accuracy, line: line)
    }

    // MARK: - 選引擎

    func testOnlyTaiwanMandarinCounts() {
        XCTAssertTrue(CaptionEngines.isTaiwanMandarin(Locale(identifier: "zh-TW")))
        XCTAssertTrue(CaptionEngines.isTaiwanMandarin(Locale(identifier: "zh-Hant-TW")))
        // 系統給「差不多的語言」時可能給這些，都不能用。
        XCTAssertFalse(CaptionEngines.isTaiwanMandarin(Locale(identifier: "zh-CN")))
        XCTAssertFalse(CaptionEngines.isTaiwanMandarin(Locale(identifier: "zh-Hans-CN")))
        XCTAssertFalse(CaptionEngines.isTaiwanMandarin(Locale(identifier: "zh-HK")))
        XCTAssertFalse(CaptionEngines.isTaiwanMandarin(Locale(identifier: "yue-Hant-HK")))
        XCTAssertFalse(CaptionEngines.isTaiwanMandarin(Locale(identifier: "en-US")))
    }

    func testUsesModernOnlyWhenEverythingIsReady() {
        let taiwan = Locale(identifier: "zh-TW")
        XCTAssertTrue(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true, matched: taiwan,
                                                isInstalled: true))
        // 少一樣就用舊引擎。
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: true, isAvailable: true, matched: taiwan,
                                                 isInstalled: true))
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: false, matched: taiwan,
                                                 isInstalled: true))
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true, matched: nil,
                                                 isInstalled: true))
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true, matched: taiwan,
                                                 isInstalled: false))
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true,
                                                 matched: Locale(identifier: "zh-CN"), isInstalled: true))
    }

    func testFallsBackWhenModernFailedOrHeardNothing() {
        XCTAssertFalse(CaptionEngines.needsLegacy(failed: false, wordCount: 12))
        XCTAssertTrue(CaptionEngines.needsLegacy(failed: true, wordCount: 12))
        XCTAssertTrue(CaptionEngines.needsLegacy(failed: false, wordCount: 0))
        XCTAssertTrue(CaptionEngines.needsLegacy(failed: true, wordCount: 0))
    }

    // MARK: - 切字

    func testPiecesSplitChineseAndKeepLatinTogether() {
        XCTAssertEqual(CaptionEngines.pieces("我用 iPhone，很快。"), ["我", "用", "iPhone", "很", "快"])
        XCTAssertEqual(CaptionEngines.pieces("成長30%到1,000元"), ["成", "長", "30%", "到", "1,000", "元"])
        XCTAssertEqual(CaptionEngines.pieces("，。 "), [])
        XCTAssertEqual(CaptionEngines.pieces(""), [])
    }

    // MARK: - 時間

    func testRunTimeIsSharedEvenlyByCharacter() {
        let phrase = AnalyzerPhrase(start: 1, end: 1.6, runs: [piece("你好嗎", 1, 1.6, confidence: 0.9)])
        let words = CaptionEngines.words(from: [phrase], duration: 10)
        XCTAssertEqual(words.count, 3)
        check(words[0], "你", 1, 1.2)
        check(words[1], "好", 1.2, 1.4)
        check(words[2], "嗎", 1.4, 1.6)
        XCTAssertEqual(words.map { $0.confidence }, [0.9, 0.9, 0.9])
    }

    func testLatinWordTakesTimeByLetters() {
        let phrase = AnalyzerPhrase(start: 0, end: 1, runs: [piece("我用 iPhone，很快。", 0, 1)])
        let words = CaptionEngines.words(from: [phrase], duration: 10)
        XCTAssertEqual(words.count, 5)
        check(words[0], "我", 0, 0.1)
        check(words[1], "用", 0.1, 0.2)
        check(words[2], "iPhone", 0.2, 0.8)
        check(words[3], "很", 0.8, 0.9)
        check(words[4], "快", 0.9, 1)
    }

    func testPunctuationRunsWithoutTimeAreIgnored() {
        let phrase = AnalyzerPhrase(start: 0, end: 0.7, runs: [piece("你好", 0, 0.4), piece("，", nil, nil),
                                                               piece("嗎", 0.5, 0.7)])
        let words = CaptionEngines.words(from: [phrase], duration: 10)
        XCTAssertEqual(words.count, 3)
        check(words[0], "你", 0, 0.2)
        check(words[1], "好", 0.2, 0.4)
        check(words[2], "嗎", 0.5, 0.7)
    }

    func testUntimedRunFallsBackToPhraseRange() {
        let phrase = AnalyzerPhrase(start: 2, end: 3, runs: [piece("今天", nil, nil, confidence: 0.8),
                                                             piece("很好", 2.5, 3, confidence: 0.8)])
        let words = CaptionEngines.words(from: [phrase], duration: 10)
        XCTAssertEqual(words.count, 4)
        check(words[0], "今", 2, 2.25)
        check(words[1], "天", 2.25, 2.5)
        check(words[2], "很", 2.5, 2.75)
        check(words[3], "好", 2.75, 3)
        // 時間是攤出來的，信心不算數。
        XCTAssertEqual(words.compactMap { $0.confidence }, [])
    }

    func testPhraseWithoutAnyTimeIsDropped() {
        let empty = AnalyzerPhrase(start: 4, end: 4, runs: [piece("沒有時間", nil, nil)])
        let broken = AnalyzerPhrase(start: .nan, end: .nan, runs: [piece("也沒有", nil, nil)])
        let reversed = AnalyzerPhrase(start: 0, end: 1, runs: [piece("倒過來", 0.9, 0.2), piece("好", nil, nil)])
        XCTAssertEqual(CaptionEngines.words(from: [empty, broken], duration: 10), [])
        // 起訖倒過來的當成沒帶時間，整段平均攤。
        let words = CaptionEngines.words(from: [reversed], duration: 10)
        XCTAssertEqual(words.count, 4)
        check(words[0], "倒", 0, 0.25)
        check(words[3], "好", 0.75, 1)
    }

    func testTimesStayInsideTheClip() {
        let phrase = AnalyzerPhrase(start: 0.8, end: 1.4, runs: [piece("好的", 0.8, 1.4)])
        let words = CaptionEngines.words(from: [phrase], duration: 1)
        XCTAssertEqual(words.count, 2)
        check(words[0], "好", 0.8, 1)
        check(words[1], "的", 1, 1)
    }

    func testConfidenceZeroMeansNotGiven() {
        let phrase = AnalyzerPhrase(start: 0, end: 1, runs: [piece("好", 0, 0.5, confidence: 0),
                                                             piece("的", 0.5, 1, confidence: 1.5)])
        let words = CaptionEngines.words(from: [phrase], duration: 10)
        XCTAssertEqual(words.count, 2)
        XCTAssertNil(words[0].confidence)
        XCTAssertEqual(words[1].confidence, 1)
    }

    func testPhrasesKeepTheirOrder() {
        let first = AnalyzerPhrase(start: 0, end: 0.4, runs: [piece("早安", 0, 0.4)])
        let second = AnalyzerPhrase(start: 1, end: 1.4, runs: [piece("你好", 1, 1.4)])
        let words = CaptionEngines.words(from: [first, second], duration: 10)
        XCTAssertEqual(words.map { $0.word.text }, ["早", "安", "你", "好"])
        XCTAssertEqual(words.map { $0.word.start }, words.map { $0.word.start }.sorted())
    }
}
