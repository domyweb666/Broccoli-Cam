import XCTest
@testable import BroccoliCam

/// 口播語言可以換：不寫語言就是台灣國語；換成一套很小的英文，轉音、斷句、口頭禪、重點字都照英文走，不混進中文規則。
final class SpokenLanguageTests: XCTestCase {
    private let mandarin = SpokenLanguage.taiwanMandarin

    /// 測試用的假語言，只填幾樣，其他用預設值（關著）。
    private let english = SpokenLanguage(
        id: "test-en",
        locale: Locale(identifier: "en-US"),
        matchesRecognizer: { $0.language.languageCode?.identifier == "en" },
        charsPerMinute: 900,
        textLanguage: "en",
        tokenizerLanguage: .english,
        captionFonts: [.pingfang],
        defaultFont: .pingfang,
        sentenceMarks: [".", "?", "!"],
        speechStops: [".", "?", "!"],
        pauseMarks: [","],
        sentenceJoiner: ", ",
        fillerSounds: [["u", "m"], ["u", "h"]],
        looseSounds: [["u", "m"], ["u", "h"]],
        numberWords: { SpokenLanguageTests.bareNumbers($0) },
        stopWords: ["this", "have"]
    )

    // MARK: - 小工具

    /// 空白隔開、整個都是數字的。
    private static func bareNumbers(_ text: String) -> [String] {
        let words: [String] = text.components(separatedBy: " ")
        return words.filter { word in !word.isEmpty && word.allSatisfy { $0.isNumber } }
    }

    private func line(_ pieces: [String], from: Double) -> CaptionLine {
        let text: String = pieces.joined(separator: " ")
        let words: [CaptionWord] = spoken(pieces, from: from)
        return CaptionLine(text: text, scriptText: nil, heardText: text, start: from,
                           end: words.last?.end ?? from, status: .heard, words: words)
    }

    /// 一個接一個，每個 0.2 秒。
    private func spoken(_ pieces: [String], from: Double = 0) -> [CaptionWord] {
        pieces.enumerated().map { index, piece in
            let start: Double = from + 0.2 * Double(index)
            return CaptionWord(text: piece, start: start, end: start + 0.2)
        }
    }

    private func sentences(_ text: String, _ language: SpokenLanguage) -> [String] {
        CaptionBreaker.sentences(CaptionBreaker.glyphs(of: text), language: language).map { glyphs in
            String(glyphs.map { $0.character }).trimmingCharacters(in: .whitespaces)
        }
    }

    /// 句子的 id 每次都不一樣，只比會看到的。
    private func summary(_ outcome: CaptionAligner.Outcome) -> [String] {
        outcome.lines.map { line in
            let time: String = String(format: "%.4f-%.4f", line.start, line.end)
            return "\(line.status.rawValue)|\(line.text)|\(line.heardText ?? "")|\(time)|\(line.doubtNote ?? "")"
        }
    }

    // MARK: - 不寫語言就是台灣國語

    func testCurrentIsTaiwanMandarin() {
        XCTAssertEqual(SpokenLanguage.current.id, mandarin.id)
        XCTAssertEqual(SpeechFollower.locale, Locale(identifier: "zh-TW"))
        XCTAssertEqual(mandarin.textLanguage, "zh-Hant")
        XCTAssertEqual(mandarin.charsPerMinute, 220)
        XCTAssertEqual(mandarin.captionFonts, CaptionFont.allCases)
        XCTAssertEqual(CaptionStyle().font, .pingfang)
        XCTAssertEqual(CaptionFontStore.fallback, "PingFangTC-Semibold")
    }

    func testDefaultsMatchMandarin() {
        let script = "嗯，我們不要買 3 個。早上先喝咖啡、然後運動！OK?"
        XCTAssertEqual(SpokenKeys.keys(of: script).map(\.value),
                       SpokenKeys.keys(of: script, language: mandarin).map(\.value))
        XCTAssertEqual(sentences(script, .current), sentences(script, mandarin))
        XCTAssertEqual(sentences(script, .current), ["嗯，我們不要買 3 個", "早上先喝咖啡、然後運動", "OK"])
        XCTAssertEqual(CaptionBreaker.wordBoundaries(script), CaptionBreaker.wordBoundaries(script, language: mandarin))
        XCTAssertEqual(CaptionEmphasis.choices(in: script), CaptionEmphasis.choices(in: script, language: mandarin))

        let input = FillerWords.Input(duration: 10, lines: [line(["嗯", "我們", "然後", "走"], from: 1)])
        XCTAssertEqual(FillerWords.detect(input), FillerWords.detect(input, language: mandarin))
        XCTAssertEqual(FillerWords.detect(input).map(\.text), ["嗯", "然後"])
    }

    func testAlignerDefaultMatchesMandarin() {
        let script = "這個方法我不推薦給新手使用。每天留三十分鐘就好。"
        let heard: [CaptionWord] = spoken("這個方法我推薦給新手使用每天留十三分鐘就好".map { String($0) })
        let plain = CaptionAligner.lines(script: script, words: heard, failed: [], duration: 5, maxChars: 20,
                                         boundaries: CaptionBreaker.wordBoundaries)
        let same = CaptionAligner.lines(script: script, words: heard, failed: [], duration: 5, maxChars: 20,
                                        language: mandarin, boundaries: CaptionBreaker.wordBoundaries)
        XCTAssertFalse(plain.lines.isEmpty)
        XCTAssertEqual(summary(plain), summary(same))
        XCTAssertEqual(plain.hitCount, same.hitCount)
    }

    // MARK: - 換語言

    func testSoundsFollowLanguageAndCacheKeepsThemApart() {
        XCTAssertEqual(SpokenKeys.key(for: "我"), "wo")
        XCTAssertEqual(SpokenKeys.key(for: "我", language: english), "我")
        XCTAssertEqual(SpokenKeys.key(for: "我"), "wo")
        XCTAssertEqual(SpokenKeys.key(for: "3"), "san")
        XCTAssertEqual(SpokenKeys.keys(of: "Go 3!", language: english).map(\.value), ["g", "o", "3"])
    }

    func testScriptCacheKeepsLanguagesApart() {
        let text = "你好。Hi."
        let first = SpokenScriptCache.shared.entry(for: text)
        let second = SpokenScriptCache.shared.entry(for: text, language: english)
        XCTAssertEqual(first.keys.map(\.value), ["ni", "hao", "h", "i"])
        XCTAssertEqual(second.keys.map(\.value), ["你", "好", "h", "i"])
        XCTAssertEqual(first.stops.map(\.utf16Offset), [2, 2, 5, 5])
        XCTAssertEqual(second.stops.map(\.utf16Offset), [5, 5, 5, 5], "「。」不是英文的句尾")
    }

    func testBreakingFollowsLanguage() {
        XCTAssertEqual(sentences("Wait. Really? Yes!", english), ["Wait", "Really", "Yes"])
        XCTAssertEqual(sentences("好。Fine", mandarin), ["好", "Fine"])
        XCTAssertEqual(sentences("好。Fine", english), ["好。Fine"])

        let glyphs: [CaptionBreaker.Glyph] = CaptionBreaker.glyphs(of: "red, blue、green")
        XCTAssertEqual(CaptionBreaker.clauses(glyphs, language: english), [0..<3, 3..<12])
        XCTAssertEqual(CaptionBreaker.clauses(glyphs, language: mandarin), [0..<3, 3..<7, 7..<12])
        XCTAssertFalse(CaptionBreaker.isParticle("的", language: english))
        XCTAssertTrue(CaptionBreaker.isParticle("的"))
    }

    func testFillersFollowLanguage() {
        let input = FillerWords.Input(duration: 10, lines: [line(["Um", "so", "嗯", "然後", "uh"], from: 1)],
                                      heard: spoken(["uh"], from: 5) + spoken(["嗯"], from: 7))
        let found = FillerWords.detect(input, language: english)
        XCTAssertEqual(found.map(\.text), ["um", "uh", "uh"])
        XCTAssertEqual(found.map(\.kind), [.sound, .sound, .sound])
        XCTAssertEqual(found.map { $0.lineID == nil }, [false, false, true])
        XCTAssertEqual(FillerWords.detect(input).map(\.text), ["嗯", "然後", "嗯"])

        let umbrella = FillerWords.Input(duration: 10, lines: [line(["umbrella"], from: 1)])
        XCTAssertEqual(FillerWords.detect(umbrella, language: english), [])
    }

    func testEmphasisFollowsLanguage() {
        XCTAssertEqual(CaptionEmphasis.numberWords(in: "跑 5 公里"), ["5 公里"])
        XCTAssertEqual(CaptionEmphasis.numberWords(in: "跑 5 公里", language: english), ["5"])
        XCTAssertFalse(CaptionEmphasis.isContentWord("have", language: english))
        XCTAssertTrue(CaptionEmphasis.isContentWord("camera", language: english))
        XCTAssertTrue(CaptionEmphasis.isContentWord("然後", language: english), "中文的停用詞不會混進來")
        XCTAssertFalse(CaptionEmphasis.isContentWord("然後"))
    }

    func testAlignerWorksWithAnotherLanguage() {
        let heard: [CaptionWord] = spoken(["good", "morning", "buy", "apples"])
        let outcome = CaptionAligner.lines(script: "Good morning. Buy apples!", words: heard, failed: [], duration: 2,
                                           maxChars: 20, language: english, boundaries: { _ in [] })
        XCTAssertEqual(outcome.lines.map(\.text), ["Good morning", "Buy apples"])
        XCTAssertEqual(outcome.lines.map(\.status), [.matched, .matched])
        XCTAssertEqual(outcome.hitCount, outcome.keyCount)
    }

    /// 少一個「不」：台灣國語會標出來，把那一項關掉的語言不會。
    func testWordDoubtsCanBeTurnedOff() {
        var quiet = SpokenLanguage.taiwanMandarin
        quiet.id = "test-no-doubt"
        quiet.opposites = [:]
        quiet.negations = []
        quiet.isNegation = { _, _ in false }
        let script = "這個方法我不推薦給新手使用"
        let heard: [CaptionWord] = spoken("這個方法我推薦給新手使用".map { String($0) })
        func doubts(_ language: SpokenLanguage) -> [CaptionDoubt?] {
            CaptionAligner.lines(script: script, words: heard, failed: [], duration: 3, maxChars: 20,
                                 language: language, boundaries: { _ in [] }).lines.map(\.doubt)
        }
        XCTAssertEqual(doubts(mandarin), [.word])
        XCTAssertEqual(doubts(quiet), [nil])
    }

    func testEngineFollowsLanguage() {
        let american = Locale(identifier: "en-US")
        let taiwan = Locale(identifier: "zh-TW")
        XCTAssertTrue(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true, matched: american,
                                                isInstalled: true, language: english))
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true, matched: taiwan,
                                                 isInstalled: true, language: english))
        XCTAssertFalse(CaptionEngines.usesModern(forcesLegacy: false, isAvailable: true, matched: american,
                                                 isInstalled: true))
    }

    func testFontsFollowLanguage() {
        XCTAssertEqual(CaptionFontStore.shared.offered(language: english), [.pingfang])
    }

    // MARK: - 存檔的字

    /// 併過的句子，「沒聽到」存的是原字，給人看的那句跟以前一樣。
    func testMergedDoubtKeepsStoredText() {
        var first = CaptionLine(text: "三成", start: 0, end: 1, status: .uncertain)
        first.doubt = .number
        first.doubtScript = "三成"
        var second = first
        second.doubtScript = "五成"
        second.doubtHeard = "四成"
        first.addDoubt(of: second)
        XCTAssertEqual(first.doubtHeard, "沒聽到、四成")
        XCTAssertEqual(first.doubtNote, "稿子 三成、五成，聽到 沒聽到、四成")
    }
}
