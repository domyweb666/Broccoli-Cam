import XCTest
@testable import BroccoliCam

/// 口播語言一路傳下去：存檔記得講哪種語言、沒記的舊檔是國語、換語言要重新聽、日文韓文不做檢查、接字、切詞。
final class SpokenLanguageStorageTests: XCTestCase {
    private func hearing(_ words: [String], language: String?) -> TakeHearing {
        let made: [CaptionWord] = words.enumerated().map { index, word in
            CaptionWord(text: word, start: 0.3 * Double(index), end: 0.3 * Double(index + 1))
        }
        let end: Double = made.last?.end ?? 1
        return TakeHearing(words: made, failed: [], engine: "測試", onDevice: true, fileLength: end, from: 0, to: end,
                           language: language)
    }

    private func line(_ text: String, _ start: Double, status: CaptionStatus = .matched) -> CaptionLine {
        CaptionLine(text: text, scriptText: text, heardText: text, start: start, end: start + 1, status: status)
    }

    private func project(script: String = "", lines: [CaptionLine] = [],
                         recognition: CaptionRecognition? = nil) -> CaptionProject {
        CaptionProject(isLandscape: false, duration: 60, clips: [CaptionClip(file: "a.mov", script: script)],
                       lines: lines, recognition: recognition)
    }

    private func heard(_ language: String?) -> CaptionRecognition {
        CaptionRecognition(engine: "裝置端", onDevice: true, language: language)
    }

    private func words(_ text: String, _ language: SpokenLanguage) -> [String] {
        CaptionEngines.pieces(text, language: language)
    }

    // MARK: - 存檔

    func testHearingRemembersLanguage() throws {
        let made = hearing(["hello", "world"], language: "en")
        let loaded = try JSONDecoder().decode(TakeHearing.self, from: JSONEncoder().encode(made))
        XCTAssertEqual(loaded, made)
        XCTAssertEqual(loaded.languageID, "en")
        XCTAssertTrue(loaded.isComplete)
    }

    func testOldHearingIsMandarin() throws {
        let old = #"{"words":[{"text":"好","start":0,"end":0.3}],"failed":[],"engine":"裝置端","onDevice":true,"fileLength":1,"from":0,"to":1}"#
        let loaded = try JSONDecoder().decode(TakeHearing.self, from: Data(old.utf8))
        XCTAssertNil(loaded.language)
        XCTAssertEqual(loaded.languageID, "zh-TW")
        XCTAssertTrue(loaded.isComplete, "舊的聽寫照樣可以用")
    }

    func testBrokenLanguageKeepsTheHearing() throws {
        let odd = #"{"words":[{"text":"好","start":0,"end":0.3}],"failed":[],"engine":"","onDevice":true,"fileLength":1,"from":0,"to":1,"language":7}"#
        let loaded = try JSONDecoder().decode(TakeHearing.self, from: Data(odd.utf8))
        XCTAssertNil(loaded.language)
        XCTAssertTrue(loaded.isComplete)
    }

    func testRecognitionRemembersLanguage() throws {
        let made = heard("ja")
        XCTAssertEqual(try JSONDecoder().decode(CaptionRecognition.self, from: JSONEncoder().encode(made)), made)
        let old = #"{"engine":"連網","onDevice":false,"failedRanges":[]}"#
        XCTAssertNil(try JSONDecoder().decode(CaptionRecognition.self, from: Data(old.utf8)).language)
    }

    func testProjectRoundTrip() throws {
        let made = project(script: "Hello there.", lines: [line("Hello there.", 1)], recognition: heard("en"))
        let loaded = try JSONDecoder().decode(CaptionProject.self, from: JSONEncoder().encode(made))
        XCTAssertEqual(loaded.recognition?.language, "en")
        XCTAssertEqual(loaded.spokenLanguage.id, "en")
    }

    // MARK: - 專案講哪種語言

    func testProjectLanguage() {
        XCTAssertEqual(project(script: "Hello there.", recognition: heard(nil)).spokenLanguage.id, "zh-TW",
                       "對過字幕卻沒記的是舊專案")
        XCTAssertEqual(project(script: "大家好", recognition: heard("ko")).spokenLanguage.id, "ko", "照對的時候那種")
        XCTAssertEqual(project(script: "大家好，今天聊一本書").spokenLanguage.id, "zh-TW")
        XCTAssertEqual(project(lines: [line("大家好", 1)]).spokenLanguage.id, "zh-TW", "沒有稿子看句子")
    }

    func testLanguageToHear() {
        let english = project(script: "Hello there, welcome back.", recognition: heard(nil))
        XCTAssertEqual(english.languageToHear(choice: .auto, screen: "zh-Hant").id, "en", "有稿子就照稿子")
        XCTAssertEqual(english.languageToHear(choice: .korean, screen: "zh-Hant").id, "ko", "手動選的優先")
        XCTAssertEqual(project(recognition: heard("ja")).languageToHear(choice: .auto, screen: "en").id, "ja",
                       "沒稿子沿用上次聽的")
        XCTAssertEqual(project(recognition: heard(nil)).languageToHear(choice: .auto, screen: "en").id, "zh-TW")
        XCTAssertEqual(project(recognition: heard("ja")).languageToHear(choice: .english, screen: "ja").id, "en")
        XCTAssertEqual(project().languageToHear(choice: .auto, screen: "ko").id, "ko", "什麼都沒有照畫面語言")
    }

    func testFillersFollowTheLanguage() {
        func fillers(_ language: String) -> Int {
            let words: [CaptionWord] = ["so", "um", "hello"].enumerated().map { index, word in
                CaptionWord(text: word, start: 1 + 0.4 * Double(index), end: 1.4 + 0.4 * Double(index))
            }
            let said = CaptionLine(text: "so um hello", scriptText: nil, heardText: "so um hello", start: 1, end: 2.2,
                                   status: .heard, words: words)
            return project(lines: [said], recognition: heard(language)).fillers.count
        }
        XCTAssertGreaterThan(fillers("en"), 0)
        XCTAssertEqual(fillers("zh-TW"), 0)
        XCTAssertEqual(fillers("ko"), 0, "韓文還不會找")
    }

    // MARK: - 檢查

    private let file = URL(fileURLWithPath: "/take.mov")

    private func job(_ script: String, _ language: String?, hearing: TakeHearing?) -> TakeChecker.Job {
        TakeChecker.Job(url: file, script: script, maxChars: 12, hearing: hearing, languageID: language)
    }

    func testOnlyCheckedLanguages() {
        XCTAssertTrue(TakeChecker.canCheck("大家好"))
        XCTAssertTrue(TakeChecker.canCheck("Hello there", language: .english))
        XCTAssertFalse(TakeChecker.canCheck("今日は東京に行きます", language: .japanese))
        XCTAssertFalse(TakeChecker.canCheck("안녕하세요", language: .korean))
        XCTAssertFalse(TakeChecker.canCheck("。！", language: .taiwanMandarin))
    }

    func testHearingOfAnotherLanguageIsNotUsed() {
        let old = hearing(["大", "家", "好"], language: nil)
        XCTAssertNotNil(job("大家好", "zh-TW", hearing: old).usable, "舊的聽寫就是國語的")
        XCTAssertNotNil(job("大家好", nil, hearing: old).usable)
        XCTAssertNil(job("Hello", "en", hearing: old).usable)
        XCTAssertNotNil(job("Hello", "en", hearing: hearing(["hello"], language: "en")).usable)
        XCTAssertNil(job("大家好", "zh-TW", hearing: nil).usable)
    }

    #if targetEnvironment(simulator)
    func testAnotherLanguageIsAnotherCheck() {
        let checker = TakeChecker()
        // 讓開，不要真的去聽。
        checker.hold(.captions, true)
        let old = hearing(["大", "家", "好"], language: nil)
        let report = TakeReport(script: "大家好", hearing: old, maxChars: 12)
        checker.seed(TakeCheck(script: "大家好", maxChars: 12, state: .done(report), hearing: old), file: "take.mov")
        checker.sync([job("大家好", "zh-TW", hearing: old)])
        XCTAssertEqual(checker.checks["take.mov"]?.state, .done(report), "同一種語言，結果留著")
        checker.sync([job("大家好", "en", hearing: old)])
        XCTAssertEqual(checker.checks["take.mov"]?.state, .waiting, "換了語言要重新檢查")
        XCTAssertEqual(checker.checks["take.mov"]?.languageID, "en")
        checker.sync([])
        XCTAssertTrue(checker.checks.isEmpty, "不檢查的語言什麼都不留")
    }
    #endif

    // MARK: - 接字、切詞

    func testMergedLinesKeepTheSpace() {
        let first = line("We are home.", 1)
        let second = line("Then we eat.", 2)
        XCTAssertEqual(CaptionEditing.merged(first, second, language: .english).text, "We are home. Then we eat.")
        XCTAssertEqual(CaptionEditing.merged(first, second, language: .english).scriptText, "We are home. Then we eat.")
        XCTAssertEqual(CaptionEditing.merged(line("我們到家", 1), line("然後吃飯", 2)).text, "我們到家然後吃飯")
        XCTAssertEqual(CaptionEditing.merged(line("我用 iPhone", 1), line("Pro 拍", 2)).text, "我用 iPhone Pro 拍")
    }

    func testMergedMissingLines() {
        let parts = [line("Drink some water", 1, status: .missing), line("before you start", 2, status: .missing)]
        var english = project(script: "Drink some water before you start.", lines: parts, recognition: heard("en"))
        XCTAssertNotNil(english.mergeMissing(parts.map(\.id)))
        XCTAssertEqual(english.lines.map(\.text), ["Drink some water before you start"])
        let chinese = [line("先去喝水", 1, status: .missing), line("再開始", 2, status: .missing)]
        var mandarin = project(script: "先去喝水，再開始。", lines: chinese, recognition: heard(nil))
        XCTAssertEqual(mandarin.promptText(for: chinese.map(\.id)), "先去喝水，再開始。")
        XCTAssertNotNil(mandarin.mergeMissing(chinese.map(\.id)))
        XCTAssertEqual(mandarin.lines.map(\.text), ["先去喝水再開始"])
    }

    func testSpacedPieces() {
        XCTAssertEqual(words("I don't know, it\u{2019}s \"fine\".", .english), ["I", "don't", "know", "it\u{2019}s", "fine"])
        XCTAssertEqual(words("$20 is 50% of 1,000.", .english), ["$20", "is", "50%", "of", "1,000"])
        XCTAssertEqual(words("The U.S. at 9 a.m. \u{2014} well-known", .english), ["The", "U.S.", "at", "9", "a.m.", "well-known"])
        XCTAssertEqual(words("one\u{2014}two ... !", .english), ["one", "two"])
        XCTAssertEqual(words("안녕하세요, 오늘은 3개.", .korean), ["안녕하세요", "오늘은", "3개"])
        XCTAssertEqual(words("今日は。", .japanese), ["今", "日", "は"])
        XCTAssertEqual(words("我用 don't", .taiwanMandarin), CaptionEngines.pieces("我用 don't"))
    }

    func testEnglishPhraseBecomesWords() {
        let phrase = AnalyzerPhrase(start: 0, end: 1, runs: [
            AnalyzerRun(text: "I don't", start: 0, end: 0.6, confidence: 0.9),
            AnalyzerRun(text: " know.", start: 0.6, end: 1, confidence: nil)
        ])
        let made = CaptionEngines.words(from: [phrase], duration: 10, language: .english)
        XCTAssertEqual(made.map { $0.word.text }, ["I", "don't", "know"])
        XCTAssertEqual(made.last?.word.end ?? 0, 1, accuracy: 0.001)
    }

    /// 跟讀：稿子那邊（SpokenScriptCache）和聽到的那邊要用同一種音，跟得到最後。
    func testFollowUsesTheSameSounds() {
        let scripts: [(SpokenLanguage, String)] = [
            (.taiwanMandarin, "大家好，今天想跟你聊一本書，書裡有三個重點。"),
            (.english, "Hey there, it's two things. Save fifty percent of your time today."),
            (.japanese, "今日は東京に行きます。とても楽しみです。"),
            (.korean, "안녕하세요. 오늘은 좋은 책을 소개합니다.")
        ]
        for (language, script) in scripts {
            let entry = SpokenScriptCache.shared.entry(for: script, language: language)
            XCTAssertGreaterThanOrEqual(entry.keys.count, language.follow.leastKeys, language.id)
            var aligner = SpeechAligner(keys: entry.keys.map(\.value), language: language)
            var said = ""
            for character in script {
                said.append(character)
                let recent: String = language.recentTranscript(said)
                _ = aligner.hear(SpokenKeys.followKeys(of: recent, language: language).map(\.value))
            }
            XCTAssertEqual(aligner.position, entry.keys.count, language.id)
        }
    }

    // MARK: - 設定

    func testStoredChoice() {
        let defaults = UserDefaults.standard
        let before = defaults.string(forKey: SpokenChoice.key)
        defer { defaults.set(before, forKey: SpokenChoice.key) }
        defaults.removeObject(forKey: SpokenChoice.key)
        XCTAssertEqual(SpokenChoice.stored, .auto)
        defaults.set("japanese", forKey: SpokenChoice.key)
        XCTAssertEqual(SpokenChoice.stored, .japanese)
        XCTAssertEqual(SpokenLanguage.pick(script: "大家好").id, "ja")
        defaults.set("別的", forKey: SpokenChoice.key)
        XCTAssertEqual(SpokenChoice.stored, .auto, "認不得的當自動")
    }
}
