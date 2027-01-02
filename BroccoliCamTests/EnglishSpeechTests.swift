import XCTest
@testable import BroccoliCam

/// 口播英文：選語言、單字比對、斷句斷行、講錯數字和 not、跟讀、重講、口頭禪。純邏輯，不碰辨識。
final class EnglishSpeechTests: XCTestCase {
    private let english = SpokenLanguage.english

    // MARK: - 小工具

    private func values(_ text: String) -> [String] {
        EnglishSpeech.words(in: Array(text)).map(\.value)
    }

    private func loose(_ text: String) -> [String] {
        SpokenKeys.followKeys(of: text, language: english).map(\.value)
    }

    private func sentences(_ text: String, _ language: SpokenLanguage = .english) -> [String] {
        CaptionBreaker.sentences(CaptionBreaker.glyphs(of: text, language: language), language: language).map { glyphs in
            String(glyphs.map { $0.character }).trimmingCharacters(in: .whitespaces)
        }
    }

    /// 一個詞 0.3 秒，一個接一個。
    private func spoken(_ text: String, from: Double = 0) -> [CaptionWord] {
        text.components(separatedBy: " ").enumerated().map { index, word in
            let start: Double = from + 0.3 * Double(index)
            return CaptionWord(text: word, start: start, end: start + 0.3)
        }
    }

    private func align(_ script: String, _ heard: String, maxChars: Int = 21) -> CaptionAligner.Outcome {
        align(script, spoken(heard), maxChars: maxChars)
    }

    private func align(_ script: String, _ words: [CaptionWord], maxChars: Int = 21) -> CaptionAligner.Outcome {
        CaptionAligner.lines(script: script, words: words, failed: [], duration: (words.last?.end ?? 0) + 0.5,
                             maxChars: maxChars, language: english, boundaries: { _ in [] })
    }

    private func line(_ text: String, from: Double = 1, status: CaptionStatus = .heard) -> CaptionLine {
        let words: [CaptionWord] = spoken(text, from: from)
        return CaptionLine(text: text, scriptText: nil, heardText: text, start: from, end: words.last?.end ?? from,
                           status: status, words: words)
    }

    // MARK: - 選語言

    func testGuessFromScript() {
        XCTAssertEqual(SpokenLanguage.guess("大家好，今天教你用 iPhone 拍影片")?.id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.guess("今天去吃我的の店")?.id, "zh-TW", "夾一個の還是中文")
        XCTAssertEqual(SpokenLanguage.guess("我的の店")?.id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.guess("Hi, don't touch the red button.")?.id, "en")
        XCTAssertEqual(SpokenLanguage.guess("今日は東京に行きます。")?.id, "ja")
        XCTAssertEqual(SpokenLanguage.guess("안녕하세요. iPhone 소개합니다.")?.id, "ko")
        XCTAssertNil(SpokenLanguage.guess("2026 !!"))
        XCTAssertNil(SpokenLanguage.guess(""))
    }

    func testPickOrder() {
        XCTAssertEqual(SpokenLanguage.pick(script: "Hello there", choice: .mandarin, screen: "en").id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.pick(script: "大家好", choice: .auto, screen: "en").id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.pick(script: "", choice: .auto, screen: "en").id, "en")
        XCTAssertEqual(SpokenLanguage.pick(script: "", choice: .auto, screen: "ja-JP").id, "ja")
        XCTAssertEqual(SpokenLanguage.pick(script: "", choice: .auto, screen: "zh-Hant").id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.pick(script: "", choice: .auto, screen: "fr").id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.named("ko").id, "ko")
        XCTAssertEqual(SpokenLanguage.named(nil).id, "zh-TW")
        XCTAssertEqual(SpokenLanguage.named("xx").id, "zh-TW")
    }

    // MARK: - 單字

    func testNumbersBecomeFigures() {
        XCTAssertEqual(values("fifty percent"), ["50%"])
        XCTAssertEqual(values("50%"), ["50%"])
        XCTAssertEqual(values("twenty twenty-six"), ["2026"])
        XCTAssertEqual(values("one thousand two hundred"), ["1200"])
        XCTAssertEqual(values("1,200"), ["1200"])
        XCTAssertEqual(values("two thousand and five"), ["2005"])
        XCTAssertEqual(values("nineteen oh five"), ["1905"])
        XCTAssertEqual(values("first 1st twenty-first 21st"), ["1st", "1st", "21st", "21st"])
        XCTAssertEqual(values("twenty dollars"), ["$20"])
        XCTAssertEqual(values("three dollars and fifty cents"), ["$3.50"])
        XCTAssertEqual(values("$3.50"), ["$3.50"])
        XCTAssertEqual(values("a hundred"), ["100"])
        XCTAssertEqual(values("a book"), ["a", "book"])
        XCTAssertEqual(values("10:30"), ["1030"])
        XCTAssertEqual(values("ten thirty"), ["1030"])
        XCTAssertEqual(values("10:00 a.m."), ["10", "am"])
        XCTAssertEqual(values("5k"), ["5000"])
        XCTAssertEqual(values("1.5 million"), ["1500000"])
        XCTAssertEqual(values("one point five million"), ["1500000"])
        XCTAssertEqual(values("thirty second video"), ["30", "2nd", "video"], "三十秒，不是第三十二")
        XCTAssertEqual(values("twenty, thirty"), ["20", "30"], "不跨逗號")
        XCTAssertEqual(values("twenty\nsix"), ["20", "6"], "不跨換行")
    }

    func testContractionsAndQuotes() {
        XCTAssertEqual(values("do not"), ["don't"])
        XCTAssertEqual(values("don\u{2019}t"), ["don't"])
        XCTAssertEqual(values("cannot can not can't"), ["can't", "can't", "can't"])
        XCTAssertEqual(values("It is good"), ["it's", "good"])
        XCTAssertEqual(values("I am here, we will go"), ["i'm", "here", "we'll", "go"])
        XCTAssertEqual(values("café U.S. e-mail"), ["cafe", "us", "email"])
    }

    func testSoundAlikes() {
        XCTAssertEqual(loose("to two too 2"), ["2", "2", "2", "2"])
        XCTAssertEqual(loose("their there they're"), ["there", "there", "there"])
        XCTAssertEqual(loose("$3.99"), loose("three ninety-nine"))
        XCTAssertNotEqual(loose("can"), loose("can't"))
    }

    /// 音只掛在單字的第一個字上，位置要對得回原文。
    func testKeysPointAtFirstLetter() {
        let keys = SpokenKeys.keys(of: "Hi 👋 pay $20 now", language: english)
        XCTAssertEqual(keys.map(\.value), ["hi", "pay", "$20", "now"])
        XCTAssertEqual(keys.map(\.utf16Offset), [0, 6, 10, 14])
        let glyphs = CaptionBreaker.glyphs(of: "fifty percent off", language: english)
        XCTAssertEqual(glyphs.compactMap(\.key), [0, 1])
        XCTAssertEqual(SpokenKeys.count(in: "fifty percent off", language: english), 2)
    }

    // MARK: - 斷句、斷行

    func testSentenceEnds() {
        XCTAssertEqual(sentences("Mr. Lee is here. Say hi!"), ["Mr. Lee is here.", "Say hi!"])
        XCTAssertEqual(sentences("Wake up at 7 a.m. every day. Then run."), ["Wake up at 7 a.m. every day.", "Then run."])
        XCTAssertEqual(sentences("I wake up at 7 a.m. Then I run."), ["I wake up at 7 a.m.", "Then I run."])
        XCTAssertEqual(sentences("We start in 2026. Next, a demo."), ["We start in 2026.", "Next, a demo."])
        XCTAssertEqual(sentences("It costs 3.5 dollars at domy.org today."), ["It costs 3.5 dollars at domy.org today."])
        XCTAssertEqual(sentences("No. 5 is best. No. Stop."), ["No. 5 is best.", "No.", "Stop."])
        XCTAssertEqual(sentences("Really?! Yes... maybe. Wait... Go"), ["Really?!", "Yes... maybe.", "Wait...", "Go"])
        XCTAssertEqual(sentences("He said \"go.\" Then he left."), ["He said \"go.\"", "Then he left."])
        XCTAssertEqual(sentences("1. Open the app\n2. Tap record"), ["1. Open the app", "2. Tap record"])
    }

    func testLinesBreakAtSpaces() {
        let text = "Today I want to show you the easiest way to save fifty percent of your time"
        let glyphs = CaptionBreaker.glyphs(of: text, language: english)
        let times = [CaptionBreaker.Span?](repeating: nil, count: SpokenKeys.count(in: text, language: english))
        let lines = CaptionBreaker.lines(glyphs, maxChars: 16, times: times, forced: [], language: english,
                                         boundaries: { _ in [] })
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertEqual(lines.map(\.text).joined(separator: " "), text, "不切斷單字，也不掉字")
        XCTAssertTrue(lines.allSatisfy { $0.text.count <= 32 })
        XCTAssertTrue(lines.contains { $0.text.contains("fifty percent") }, "一個數字不拆兩行")
        XCTAssertFalse(lines.dropLast().contains { $0.text.hasSuffix(" the") || $0.text.hasSuffix(" to") })
    }

    func testSettingsConvert() {
        XCTAssertEqual(english.lineWidth(setting: 12), 16)
        XCTAssertEqual(english.lineWidth(setting: 18), 21)
        XCTAssertEqual(SpokenLanguage.taiwanMandarin.lineWidth(setting: 18), 18)
        XCTAssertEqual(english.followRate(setting: 220), 150, accuracy: 0.001)
        XCTAssertEqual(SpokenLanguage.taiwanMandarin.followRate(setting: 233), 233)
        XCTAssertEqual(ScriptSegments.spokenCount("Don't stop now, okay?", language: english), 4)
        XCTAssertEqual(ScriptSegments.estimatedSeconds("one, two, three, four, five", charsPerMinute: 220,
                                                       language: english), 2, accuracy: 0.001)
        XCTAssertEqual(english.join(["Go home.", "Then rest."]), "Go home. Then rest.")
        XCTAssertEqual(SpokenLanguage.current.join(["回家，", "休息"]), "回家，休息")
    }

    func testOutlineKeepsFirstSentence() {
        let script = "Mr. Lee wakes up early. He runs.\n\nThen he eats at 3.5 places. And sleeps."
        XCTAssertEqual(ScriptSegments.outline(of: script, segmented: true).map(\.text),
                       ["Mr. Lee wakes up early.", "Then he eats at 3.5 places."])
        XCTAssertEqual(ScriptSegments.outline(of: "你好。我是多米。\n\n第二段！還有", segmented: true).map(\.text),
                       ["你好。", "第二段！"])
    }

    // MARK: - 對字幕

    func testMatchesDifferentSpelling() {
        let outcome = align("It's 50% off in 2026. Don't miss it!",
                            "it is fifty percent off in twenty twenty six do not miss it")
        XCTAssertEqual(outcome.lines.map(\.text), ["It's 50% off in 2026.", "Don't miss it!"])
        XCTAssertEqual(outcome.lines.map(\.status), [.matched, .matched])
        XCTAssertEqual(outcome.lines.map(\.doubt), [nil, nil])
        XCTAssertEqual(outcome.hitCount, outcome.keyCount)
        XCTAssertEqual(outcome.lines.first?.words.first?.text, "It's")
        XCTAssertEqual(outcome.lines.first?.start ?? -1, 0, accuracy: 0.001)
    }

    func testCaptionWordsKeepSpaceInsideNumber() {
        let outcome = align("Save fifty percent today.", "save fifty percent today")
        XCTAssertEqual(outcome.lines.first?.words.map(\.text), ["Save", "fifty percent", "today."])
    }

    func testMissingAndExtraLines() {
        let missing = align("Open the camera app. Tap the red button. Read your script out loud.",
                            "open the camera app read your script out loud")
        XCTAssertEqual(missing.lines.first { $0.text == "Tap the red button." }?.status, .missing)
        let extra = align("Open the camera app. Read your script out loud.",
                          "open the camera app my dog is barking again read your script out loud")
        XCTAssertEqual(extra.lines.filter { $0.status == .extra }.map(\.text), ["my dog is barking again"])
    }

    func testWrongNumberIsMarked() {
        let line = align("You will save fifty percent every month.", "you will save fifteen percent every month").lines.first
        XCTAssertEqual(line?.doubt, .number)
        XCTAssertEqual(line?.doubtScript, "fifty percent")
        XCTAssertEqual(line?.doubtHeard, "fifteen percent")
        XCTAssertEqual(line?.choice?.heardText, "You will save fifteen percent every month.")
        XCTAssertNil(align("Save 50% every month.", "save 50 every month").lines.first?.doubt, "少一個 % 不算")
        XCTAssertNil(align("Count 1 2 3 and go.", "count 123 and go").lines.first?.doubt, "斷的地方不同")
        XCTAssertNil(align("It is $3.99 right now.", "it's three ninety nine right now").lines.first?.doubt)
    }

    func testSkippedNumberIsMarked() {
        let line = align("You only need seven minutes today.", "you only need minutes today").lines.first
        XCTAssertEqual(line?.doubt, .number)
        XCTAssertNil(line?.doubtHeard)
        XCTAssertNil(align("This is one good idea.", "this is good idea").lines.first?.doubt, "單獨的 one 不標")
    }

    func testNegationIsMarked() {
        let dropped = align("You can't go there alone.", "you can go there alone").lines.first
        XCTAssertEqual(dropped?.doubt, .word)
        XCTAssertEqual(dropped?.doubtScript, "can't go")
        XCTAssertEqual(dropped?.doubtHeard, "can go")
        XCTAssertEqual(dropped?.choice?.heardText, "You can go there alone.")
        let added = align("I like this new phone.", "I don't like this new phone").lines.first
        XCTAssertEqual(added?.doubt, .word)
        XCTAssertNil(align("It is not my phone today.", "it isn't my phone today").lines.first?.doubt, "兩種寫法一樣")
        XCTAssertEqual(align("You should buy this stock now.", "you should sell this stock now").lines.first?.doubtHeard,
                       "sell")
    }

    func testReportInEnglish() {
        let script = "You will save fifty percent every month. Tap the red button. Read your script out loud."
        let words = spoken("you will save fifteen percent every month read your script out loud")
        let end: Double = (words.last?.end ?? 0) + 0.5
        let hearing = TakeHearing(words: words, failed: [], engine: "", onDevice: true, fileLength: end, from: 0, to: end)
        let report = TakeReport(script: script, hearing: hearing, maxChars: 15, language: english)
        XCTAssertEqual(report.issues.map(\.kind), [.number, .missing])
        XCTAssertEqual(report.issues.map(\.languageID), ["en", "en"])
        XCTAssertEqual(report.issues.last?.script, "Tap the red button.")
        let long = TakeIssue(kind: .missing, script: String(repeating: "We go there now. ", count: 6), heard: nil,
                             time: 0, languageID: "en")
        XCTAssertTrue(long.text.contains("24"))
        XCTAssertTrue(long.text.contains("We go there now"))
    }

    func testPatchRangesInEnglish() {
        let words = spoken("open the camera app") + spoken("read your script out loud", from: 4)
        let hearing = TakeHearing(words: words, failed: [], engine: "", onDevice: true, fileLength: 7, from: 0, to: 7)
        let ranges = PatchSplit.ranges(scripts: ["Open the camera app.", "Tap record.", "Read your script out loud."],
                                       hearing: hearing, maxChars: 15, language: english)
        XCTAssertEqual(ranges.map { $0 != nil }, [true, false, true])
        XCTAssertEqual(ranges.last??.lowerBound ?? 0, 3.75, accuracy: 0.01)
    }

    // MARK: - 跟讀

    func testFollowMovesForward() {
        let script = "Hi, I'm Domi. Today I will show you two ways to save time."
        let keys = loose(script)
        var aligner = SpeechAligner(keys: keys, language: english)
        XCTAssertEqual(aligner.hear(loose("hi i am Domi")), .forward)
        XCTAssertEqual(aligner.position, 3)
        XCTAssertEqual(aligner.hear(loose("hi i am Domi today I'll show you too")), .forward)
        XCTAssertEqual(aligner.position, 8)
        XCTAssertEqual(aligner.hear(loose("hi i am Domi today I'll show you too ways to save time")), .forward)
        XCTAssertEqual(aligner.position, keys.count)
    }

    func testFollowNeedsMoreForFarJump() {
        let keys = loose("one apple fell down and then the small cat ran home with big fish")
        var aligner = SpeechAligner(keys: keys, language: english)
        XCTAssertEqual(aligner.hear(loose("nobody knows big fish")), .none, "只對上兩個字不能跳到最後")
        XCTAssertEqual(aligner.position, 0)
    }

    func testStopsAndTranscriptTail() {
        let text = "Mr. Lee is here. Say hi!"
        let keys = SpokenKeys.followKeys(of: text, language: english)
        let stops = SpeechLead.sentenceStops(in: text, keys: keys, language: english)
        XCTAssertEqual(stops.map(\.limit), [4, 4, 4, 4, 6, 6])
        XCTAssertEqual(stops.first?.utf16Offset, 15)
        let long = String(repeating: "wonderful ", count: 20)
        let tail: String = english.recentTranscript(long).trimmingCharacters(in: .whitespaces)
        XCTAssertTrue(tail.hasPrefix("wonderful"), "切到一半的字丟掉")
        XCTAssertEqual(english.recentTranscript("hello there"), "hello there")
        XCTAssertEqual(SpokenLanguage.current.recentTranscript(String(repeating: "字", count: 50)).count, 40)
    }

    // MARK: - 重講、口頭禪、重點字

    func testRetakeComparesWords() {
        let good = line("The camera app is really easy to use", status: .matched)
        XCTAssertTrue(AutoCut.isRetake(line("the camera app is real"), of: good, language: english))
        XCTAssertFalse(AutoCut.isRetake(line("my brother ate a pizza"), of: good, language: english))
        XCTAssertFalse(AutoCut.isRetake(line("the"), of: good, language: english))
    }

    func testFillersAreWholeWords() {
        let input = FillerWords.Input(duration: 20, lines: [line("Um, my umbrella is, like, you know really big")],
                                      heard: [CaptionWord(text: "uh", start: 10, end: 10.3)])
        let found = FillerWords.detect(input, language: english)
        XCTAssertEqual(found.map(\.text), ["um", "like", "you know", "uh"])
        XCTAssertEqual(found.map(\.kind), [.sound, .phrase, .phrase, .sound])
        XCTAssertEqual(found.first?.after, " my umbrella is")
        XCTAssertEqual(found.dropFirst().first?.before, "my umbrella is ")
    }

    func testEmphasisUsesWholeWords() {
        XCTAssertNil(CaptionEmphasis.range(of: "art", in: "Let's start now", language: english))
        XCTAssertNotNil(CaptionEmphasis.range(of: "art", in: "Let's start art now", language: english))
        XCTAssertEqual(CaptionEmphasis.numberWords(in: "Save fifty percent on the first 3 days", language: english),
                       ["fifty percent", "3"])
        XCTAssertEqual(CaptionEmphasis.resolve(text: "My camera is small", pick: nil, keywords: ["camera": 2],
                                               language: english), "camera")
        XCTAssertNil(CaptionEmphasis.resolve(text: "Let's start now", pick: "art", keywords: [:], language: english))
    }

    // MARK: - 國語照舊

    /// 不寫語言、寫 current、寫國語，三種結果都一樣。
    func testMandarinIsUntouched() {
        let mandarin = SpokenLanguage.taiwanMandarin
        let script = "嗯，我們買 3 個。早上先喝咖啡、然後運動！OK?"
        XCTAssertEqual(SpokenKeys.followKeys(of: script).map(\.value),
                       SpokenKeys.keys(of: script, language: mandarin).map(\.value))
        XCTAssertEqual(CaptionBreaker.glyphs(of: script).map(\.key),
                       CaptionBreaker.glyphs(of: script, language: mandarin).map(\.key))
        XCTAssertEqual(sentences(script, mandarin), ["嗯，我們買 3 個", "早上先喝咖啡、然後運動", "OK"])
        XCTAssertEqual(ScriptSegments.spokenCount(script), ScriptSegments.spokenCount(script, language: mandarin))
        XCTAssertEqual(ScriptSegments.estimatedSeconds(script, charsPerMinute: 233),
                       Double(ScriptSegments.spokenCount(script)) / 233 * 60)
        var plain = SpeechAligner(keys: SpokenKeys.keys(of: script).map(\.value))
        var named = SpeechAligner(keys: SpokenKeys.keys(of: script).map(\.value), language: mandarin)
        for heard in ["我們", "我們買三個", "我們買三個早上先喝咖啡"] {
            let spoken: [String] = SpokenKeys.keys(of: heard).map(\.value)
            XCTAssertEqual(plain.hear(spoken), named.hear(spoken))
            XCTAssertEqual(plain.position, named.position)
        }
        XCTAssertEqual(plain.position, 12)
        XCTAssertEqual(TakeIssue(kind: .missing, script: "喝咖啡", heard: nil, time: 0).text, "漏講「喝咖啡」")
    }
}
