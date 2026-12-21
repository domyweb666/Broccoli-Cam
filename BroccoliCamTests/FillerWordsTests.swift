import XCTest
@testable import BroccoliCam

/// 口頭禪：偵測（一個字一個詞、一個詞一個詞、跨詞、夾在大詞裡）、要剪的範圍、勾和不勾、字幕上的字跟著拿掉。
/// 秒數都挑 0.1 的倍數，比較時留 1e-6 的誤差。
final class FillerWordsTests: XCTestCase {
    private let accuracy = 1e-6

    // MARK: - 小工具

    /// 一句話，pieces 一個是一個詞，從 from 開始每個詞 pace 秒、一個接一個。text 沒給就是詞接起來。
    private func line(_ pieces: [String], from: Double, pace: Double = 0.2, text: String? = nil,
                      status: CaptionStatus = .heard) -> CaptionLine {
        var words: [CaptionWord] = []
        var cursor: Double = from
        for piece in pieces {
            words.append(CaptionWord(text: piece, start: cursor, end: cursor + pace))
            cursor += pace
        }
        let shown: String = text ?? pieces.joined()
        return CaptionLine(text: shown, scriptText: nil, heardText: shown, start: from, end: cursor,
                           status: status, words: words)
    }

    /// 一個字一個詞。
    private func spelled(_ text: String, from: Double, pace: Double = 0.2) -> CaptionLine {
        line(text.map { String($0) }, from: from, pace: pace)
    }

    private func detect(_ lines: [CaptionLine], duration: Double = 20, heard: [CaptionWord] = []) -> [FillerWords.Candidate] {
        FillerWords.detect(FillerWords.Input(duration: duration, lines: lines, heard: heard))
    }

    private func candidate(cut start: Double, _ end: Double) -> FillerWords.Candidate {
        FillerWords.Candidate(id: "test-\(start)", kind: .sound, text: "嗯", lineID: nil, words: 0..<0,
                              start: start, end: end, cut: EditTimeline.Span(start: start, end: end),
                              before: "", after: "")
    }

    // MARK: - 偵測

    func testFindsSoundsAndPhrasesOneCharacterPerWord() {
        let spoken = spelled("嗯我覺得然後那個人", from: 1)
        let found = detect([spoken])
        XCTAssertEqual(found.map(\.text), ["嗯", "然後", "那個"])
        XCTAssertEqual(found.map(\.kind), [.sound, .phrase, .phrase])
        XCTAssertEqual(found.map(\.lineID), [spoken.id, spoken.id, spoken.id])
        XCTAssertEqual(found.map(\.words), [0..<1, 4..<6, 6..<8])
        guard found.count == 3 else { return }
        XCTAssertEqual(found[1].start, 1.8, accuracy: accuracy)
        XCTAssertEqual(found[1].end, 2.2, accuracy: accuracy)
        XCTAssertEqual(found[1].before, "嗯我覺得")
        XCTAssertEqual(found[1].after, "那個人")
        XCTAssertEqual(found[0].before, "")
        XCTAssertEqual(Set(found.map(\.id)).count, 3, "每一處的 id 不一樣")
    }

    func testFindsPhrasesOneTermPerWord() {
        // 一個詞一個 word；「就是說」整個算一處，不拆成「就是」。
        let spoken = line(["嗯", "我們", "然後", "就是說", "出發"], from: 1)
        let found = detect([spoken])
        XCTAssertEqual(found.map(\.text), ["嗯", "然後", "就是說"])
        XCTAssertEqual(found.map(\.words), [0..<1, 2..<3, 3..<4])
    }

    func testPhraseMaySpanWordsAndPunctuationOnWordsIsIgnored() {
        // 標點黏在詞上（對字幕時就是這樣存的）。
        let spoken = line(["好，", "然", "後，", "走"], from: 1, text: "好，然後，走")
        let found = detect([spoken])
        XCTAssertEqual(found.map(\.text), ["然後"])
        XCTAssertEqual(found.first?.words, 1..<3)
        XCTAssertEqual(found.first?.before, "好")
        XCTAssertEqual(found.first?.after, "走")
    }

    func testFillerInsideBiggerWordIsSkipped() {
        // 一句一個詞（一段一個 segment）：不知道「嗯」在第幾秒。
        XCTAssertTrue(detect([line(["嗯我覺得然後出發"], from: 1, pace: 3)]).isEmpty)
        // 「然後」的「後」跟「來」是同一個詞，切不開。
        XCTAssertTrue(detect([line(["然", "後來"], from: 1)]).isEmpty)
        // 整個詞剛好就是口頭禪的找得到。
        XCTAssertEqual(detect([line(["那個"], from: 1, pace: 0.4)]).map(\.text), ["那個"])
    }

    func testRunOfSoundsIsOnePlace() {
        let found = detect([spelled("嗯嗯呃好", from: 1)])
        XCTAssertEqual(found.map(\.text), ["嗯嗯呃"])
        XCTAssertEqual(found.first?.words, 0..<3)
    }

    func testParticlesInsideLineAreNotListed() {
        // 「好啊」「對喔」是正常講話，句子裡的啊、喔不列。
        XCTAssertTrue(detect([spelled("好啊對喔", from: 1)]).isEmpty)
    }

    func testLinesWithoutWordTimesAreSkipped() {
        var noWords = spelled("嗯我覺得", from: 1)
        noWords.words = []
        var noLength = spelled("嗯我覺得", from: 3)
        noLength.words[0].end = noLength.words[0].start
        var missing = spelled("嗯我覺得", from: 5)
        missing.status = .missing
        var unrecognized = spelled("嗯我覺得", from: 7)
        unrecognized.status = .unrecognized
        XCTAssertTrue(detect([noWords, noLength, missing, unrecognized]).isEmpty)
        XCTAssertTrue(detect([spelled("嗯我覺得", from: 1)], duration: 0).isEmpty)
    }

    func testResultIsSortedByTime() {
        let found = detect([spelled("然後走", from: 5), spelled("嗯好", from: 1)])
        XCTAssertEqual(found.map(\.text), ["嗯", "然後"])
    }

    // MARK: - 要剪的範圍

    func testCutBetweenTouchingWordsShrinksInward() {
        // 我 1.0–1.2、嗯 1.2–1.4、好 1.4–1.6：前後都貼著，各往裡縮一點。
        let found = detect([spelled("我嗯好", from: 1)])
        XCTAssertEqual(found.count, 1)
        guard let cut = found.first?.cut else { return XCTFail("沒找到") }
        XCTAssertEqual(cut.start, 1.2 + FillerWords.edge, accuracy: accuracy)
        XCTAssertEqual(cut.end, 1.4 - FillerWords.edge, accuracy: accuracy)
    }

    func testCutTakesSilenceAfterAndKeepsMargins() {
        var spoken = spelled("我嗯好", from: 1)
        spoken.words[1] = CaptionWord(text: "嗯", start: 2, end: 2.3)
        spoken.words[2] = CaptionWord(text: "好", start: 3, end: 3.2)
        let found = detect([spoken])
        guard let cut = found.first?.cut else { return XCTFail("沒找到") }
        // 前面有空白：從開口前 pauseKeep 秒剪起。後面的空白一起剪到下一個字開口前 pauseKeep 秒。
        XCTAssertEqual(cut.start, 2 - AutoCut.pauseKeep, accuracy: accuracy)
        XCTAssertEqual(cut.end, 3 - AutoCut.pauseKeep, accuracy: accuracy)
    }

    func testCutAtTheEndStopsAtDuration() {
        let last = detect([spelled("好嗯", from: 1)], duration: 20)
        XCTAssertEqual(last.first?.cut.end ?? 0, 1.4 + AutoCut.pauseKeep, accuracy: accuracy)
        let clipped = detect([spelled("好嗯", from: 1)], duration: 1.5)
        XCTAssertEqual(clipped.first?.cut.end ?? 0, 1.5, accuracy: accuracy)
    }

    func testCutDoesNotReachIntoNeighbourLines() {
        // 上一句講到 1.6，這句的「嗯」從 1.7 開始：只隔 0.1 秒，剪的範圍不早於 1.7。
        let found = detect([spelled("我覺得", from: 1), spelled("嗯好", from: 1.7)])
        guard let cut = found.first?.cut else { return XCTFail("沒找到") }
        XCTAssertEqual(cut.start, 1.7, accuracy: accuracy)
        XCTAssertEqual(cut.end, 1.9 - FillerWords.edge, accuracy: accuracy)
    }

    func testTooShortToCutIsNotListed() {
        XCTAssertTrue(detect([spelled("我嗯好", from: 1, pace: 0.1)]).isEmpty, "0.1 秒的字兩邊各縮掉就剩不到 0.06 秒")
    }

    // MARK: - 句子外面單獨的一聲

    func testLooseSoundsOutsideLinesNeedHeardWords() {
        let lines = [spelled("我覺得", from: 1), spelled("好", from: 3)]
        XCTAssertTrue(detect(lines).isEmpty)

        let heard = [
            CaptionWord(text: "我覺得", start: 1, end: 1.6),
            CaptionWord(text: "嗯", start: 2, end: 2.3),
            CaptionWord(text: "好", start: 3, end: 3.2),
            CaptionWord(text: "喔", start: 4, end: 4.2),
            CaptionWord(text: "對", start: 5, end: 5.2)
        ]
        let found = detect(lines, heard: heard)
        XCTAssertEqual(found.map(\.text), ["嗯", "喔"], "排進句子的字、不是語助詞的字都不列")
        XCTAssertEqual(found.map(\.kind), [.sound, .sound])
        XCTAssertEqual(found.map(\.lineID), [nil, nil])
        guard found.count == 2 else { return }
        XCTAssertEqual(found[0].cut.start, 2 - AutoCut.pauseKeep, accuracy: accuracy)
        XCTAssertEqual(found[0].cut.end, 3 - AutoCut.pauseKeep, accuracy: accuracy)
        // 後面那個沒排進句子的「對」也算有人在講，不能剪到。
        XCTAssertEqual(found[1].cut.start, 4 - AutoCut.pauseKeep, accuracy: accuracy)
        XCTAssertEqual(found[1].cut.end, 5 - AutoCut.pauseKeep, accuracy: accuracy)
    }

    func testProjectGivesHeardWordsOnlyForOneUntrimmedClip() {
        let hearing = TakeHearing(words: [CaptionWord(text: "嗯", start: 2, end: 2.3)], failed: [], engine: "測試",
                                  onDevice: true, fileLength: 10, from: 0, to: 10)
        var clip = CaptionClip(file: "a.mov", start: nil, end: nil, script: "", hearing: hearing)
        var project = CaptionProject(isLandscape: false, duration: 10, clips: [clip])
        project.lines = [spelled("我覺得", from: 1), spelled("好", from: 3)]
        XCTAssertEqual(project.fillers.map(\.text), ["嗯"])

        clip.start = 0.5
        project.clips = [clip]
        XCTAssertTrue(project.fillers.isEmpty, "裁過的片段，影片檔的秒數不是原時間")
    }

    // MARK: - 勾和不勾

    func testToggleAddsAndRemovesOneManualCut() {
        let spoken = spelled("我嗯好", from: 1)
        guard let found = detect([spoken]).first else { return XCTFail("沒找到") }
        let other = CaptionCut(start: 5, end: 6, reason: .pause)

        let on = FillerWords.toggled(found, on: true, in: [other])
        XCTAssertEqual(on.count, 2)
        guard let made = on.first(where: { $0.reason == .manual }) else { return XCTFail("沒有加剪法") }
        XCTAssertEqual(made.start, found.cut.start, accuracy: accuracy)
        XCTAssertEqual(made.end, found.cut.end, accuracy: accuracy)
        XCTAssertNil(made.lineID, "帶了句子的 id 會被當成整句剪掉")
        XCTAssertTrue(made.isEnabled)
        XCTAssertTrue(found.isCut(by: made))
        XCTAssertFalse(found.isCut(by: other))

        // 再勾一次不會變兩條；救回過的那條換成新的。
        var restored = on
        for index in restored.indices where restored[index].reason == .manual { restored[index].isEnabled = false }
        let again = FillerWords.toggled(found, on: true, in: restored)
        XCTAssertEqual(again.filter { $0.reason == .manual }.count, 1)
        XCTAssertEqual(again.filter(\.isEnabled).count, 2)

        let off = FillerWords.toggled(found, on: false, in: on)
        XCTAssertEqual(off, [other])
    }

    func testStateFollowsCuts() {
        let spoken = spelled("我嗯好", from: 1)
        guard let found = detect([spoken]).first else { return XCTFail("沒找到") }
        XCTAssertEqual(FillerWords.state(of: found, cuts: [], timeline: EditTimeline(duration: 20, cuts: [])), .kept)

        let on = FillerWords.toggled(found, on: true, in: [])
        XCTAssertEqual(FillerWords.state(of: found, cuts: on, timeline: EditTimeline(duration: 20, cuts: on)), .cut)

        var restored = on
        restored[0].isEnabled = false
        XCTAssertEqual(FillerWords.state(of: found, cuts: restored, timeline: EditTimeline(duration: 20, cuts: restored)),
                       .kept, "救回就是沒勾")

        // 整句被剪掉：這一處跟著不見。
        let whole = [CaptionCut(start: 0.8, end: 1.8, reason: .manual, lineID: spoken.id)]
        XCTAssertEqual(FillerWords.state(of: found, cuts: whole, timeline: EditTimeline(duration: 20, cuts: whole)), .gone)
    }

    func testOneTapKeepsFillerCuts() {
        let spoken = spelled("我嗯好", from: 1)
        guard let found = detect([spoken]).first else { return XCTFail("沒找到") }
        let mine = FillerWords.toggled(found, on: true, in: [])
        let fresh = [CaptionCut(start: 5, end: 7, reason: .pause)]
        let result = AutoCut.applied(fresh, to: mine)
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.contains { found.isCut(by: $0) }, "一鍵剪不動自己勾的")
    }

    func testUnsafeWhenResultWouldBeTooShort() {
        let filler = candidate(cut: 0.2, 0.5)
        XCTAssertFalse(FillerWords.isSafe(filler, in: [], duration: 0.7), "剩 0.4 秒，太短")
        XCTAssertTrue(FillerWords.isSafe(filler, in: [], duration: 10))
    }

    func testUnsafeWhenTimelineWouldSwallowTheSliverBetweenTwoCuts() {
        let existing = [CaptionCut(start: 1, end: 2, reason: .manual)]
        // 兩刀中間只留 0.05 秒，時間軸會把那一小段併掉，裡面可能有字。
        XCTAssertFalse(FillerWords.isSafe(candidate(cut: 2.05, 2.5), in: existing, duration: 10))
        XCTAssertTrue(FillerWords.isSafe(candidate(cut: 2.2, 2.5), in: existing, duration: 10))
        // 剛好接著前一刀的沒關係。
        XCTAssertTrue(FillerWords.isSafe(candidate(cut: 2, 2.5), in: existing, duration: 10))
    }

    // MARK: - 字幕上的字

    /// 把這句第 index 個詞整個剪掉的時間軸。
    private func removing(_ index: Int, of line: CaptionLine) -> EditTimeline {
        let word = line.words[index]
        return EditTimeline(duration: 20, removing: [EditTimeline.Span(start: word.start, end: word.end)])
    }

    func testSpokenTextDropsCutWords() {
        let spoken = spelled("我嗯好", from: 1)
        XCTAssertEqual(removing(1, of: spoken).spokenText(of: spoken), "我好")
        XCTAssertEqual(EditTimeline(duration: 20).spokenText(of: spoken), "我嗯好", "沒剪就不動")
    }

    func testSpokenTextFollowsTheCutMadeByToggling() {
        // 勾出來的那一刀往裡縮過，沒有包住整個詞，字一樣要拿掉。
        let spoken = spelled("我嗯好", from: 1)
        guard let found = detect([spoken]).first else { return XCTFail("沒找到") }
        let cuts = FillerWords.toggled(found, on: true, in: [])
        let timeline = EditTimeline(duration: 20, cuts: cuts)
        XCTAssertEqual(timeline.spokenText(of: spoken), "我好")
        XCTAssertTrue(timeline.cutLineIDs([spoken]).isEmpty, "句子還在，只是少了一個字")
    }

    func testSpokenTextTidiesPunctuation() {
        let opening = line(["嗯，", "我", "覺", "得"], from: 1, text: "嗯，我覺得")
        XCTAssertEqual(removing(0, of: opening).spokenText(of: opening), "我覺得")

        let middle = line(["我", "覺", "得，", "嗯，", "這", "本", "書"], from: 1, text: "我覺得，嗯，這本書")
        XCTAssertEqual(removing(3, of: middle).spokenText(of: middle), "我覺得，這本書")

        let closing = line(["我", "覺", "得，", "嗯。"], from: 1, text: "我覺得，嗯。")
        XCTAssertEqual(removing(3, of: closing).spokenText(of: closing), "我覺得。")

        let plain = line(["我", "覺", "得", "嗯，", "這", "本", "書"], from: 1, text: "我覺得嗯，這本書")
        XCTAssertEqual(removing(3, of: plain).spokenText(of: plain), "我覺得，這本書")
    }

    func testSpokenTextLeavesEditedLinesAlone() {
        // 改過字，字幕上的字跟詞對不起來：不知道要拿掉哪個字，不動。
        var edited = spelled("我嗯好", from: 1)
        edited.text = "我很好"
        XCTAssertEqual(removing(1, of: edited).spokenText(of: edited), "我很好")

        var noWords = spelled("我嗯好", from: 1)
        noWords.words = []
        XCTAssertEqual(EditTimeline(duration: 20, removing: [EditTimeline.Span(start: 1.2, end: 1.4)])
            .spokenText(of: noWords), "我嗯好")
    }

    func testSpokenTextIsEmptyWhenEveryWordIsCut() {
        let spoken = spelled("嗯", from: 1, pace: 0.4)
        XCTAssertEqual(removing(0, of: spoken).spokenText(of: spoken), "")
    }
}
