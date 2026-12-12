import XCTest
@testable import BroccoliCam

/// 一鍵剪的偵測、組裝、自己剪一句、整句被剪掉的判定、給畫面的數字。
/// 秒數都挑 0.1 的倍數，對齊 1/600 秒的刻度不會變；比較時留 1e-6 的誤差。
final class AutoCutTests: XCTestCase {
    private let accuracy = 1e-6

    // MARK: - 小工具

    /// 一句話，詞的時間是 from...to。lineEnd 給了就把句子的結尾拉長（模擬 0.35 秒補平、0.7 秒最短停留）。
    private func line(_ text: String, _ from: Double, _ to: Double, _ status: CaptionStatus = .matched,
                      script: String? = nil, lineEnd: Double? = nil) -> CaptionLine {
        let scriptText: String? = status == .matched || status == .uncertain || status == .missing
            ? (script ?? text) : nil
        let heard: String? = status == .missing ? nil : text
        let words: [CaptionWord] = status == .unrecognized ? [] : [CaptionWord(text: text, start: from, end: to)]
        return CaptionLine(text: text, scriptText: scriptText, heardText: heard, start: from,
                           end: lineEnd ?? to, status: status, isHidden: status == .missing, words: words)
    }

    /// 0.05 秒一格的音量，落在 loud 裡的格子 -20 dB，其他 -70 dB。
    private func levels(_ duration: Double, loud: [(Double, Double)]) -> SoundLevels {
        let window: Double = 0.05
        let count = Int((duration / window).rounded())
        let values: [Float] = (0..<count).map { index in
            let center: Double = (Double(index) + 0.5) * window
            return loud.contains { $0.0 <= center && center < $0.1 } ? -20 : -70
        }
        return SoundLevels(window: window, decibels: values)
    }

    private func input(_ duration: Double, _ lines: [CaptionLine], hasScript: Bool = true,
                       first: Double? = nil, last: Double? = nil, levels: SoundLevels? = nil,
                       failed: [ClosedRange<Double>] = []) -> AutoCut.Input {
        AutoCut.Input(duration: duration, lines: lines, hasScript: hasScript, firstSound: first, lastSound: last,
                      levels: levels, failed: failed)
    }

    private func assertCut(_ cut: CaptionCut?, _ start: Double, _ end: Double, _ reason: CaptionCut.Reason,
                           file: StaticString = #filePath, line: UInt = #line) {
        guard let cut else { return XCTFail("沒有這條剪法", file: file, line: line) }
        XCTAssertEqual(cut.start, start, accuracy: accuracy, "開頭", file: file, line: line)
        XCTAssertEqual(cut.end, end, accuracy: accuracy, "結尾", file: file, line: line)
        XCTAssertEqual(cut.reason, reason, file: file, line: line)
    }

    // MARK: - 停頓

    func testPauseThresholdBoundary() {
        let short = AutoCut.detect(input(10, [line("一二三", 1, 2), line("四五六", 3.19, 4)]))
        XCTAssertTrue(short.isEmpty, "1.19 秒不剪：\(short)")

        let enough = AutoCut.detect(input(10, [line("一二三", 1, 2), line("四五六", 3.2, 4)]))
        XCTAssertEqual(enough.count, 1)
        assertCut(enough.first, 2.2, 3.0, .pause)
    }

    func testPauseKeepsMarginOnBothSides() {
        let cuts = AutoCut.detect(input(10, [line("一二三", 1, 2), line("四五六", 5, 6)]))
        XCTAssertEqual(cuts.count, 1)
        assertCut(cuts.first, 2 + AutoCut.pauseKeep, 5 - AutoCut.pauseKeep, .pause)
        XCTAssertNil(cuts.first?.lineID)
        XCTAssertEqual(cuts.first?.isEnabled, true)
    }

    func testPauseUsesWordsNotPaddedLineTimes() {
        // 句子的結尾被拉到下一句開頭（補平），詞的時間才是真的：中間空了 1.5 秒。
        let cuts = AutoCut.detect(input(10, [line("一二三", 1, 2, lineEnd: 3.5), line("四五六", 3.5, 4.5)]))
        XCTAssertEqual(cuts.count, 1)
        assertCut(cuts.first, 2.2, 3.3, .pause)
    }

    func testPauseInsideLineIsNotCut() {
        var spoken = line("一二三四五六", 1, 6)
        spoken.words = [CaptionWord(text: "一二三", start: 1, end: 2), CaptionWord(text: "四五六", start: 4, end: 6)]
        XCTAssertFalse(AutoCut.cutsInsideLine)
        XCTAssertTrue(AutoCut.detect(input(10, [spoken])).isEmpty, "一句裡面的停頓先不剪")
    }

    func testMissingLinesDoNotCountAsSpeech() {
        // 漏講的句子時間是猜的，擋不住停頓。
        let cuts = AutoCut.detect(input(10, [line("一二三", 1, 2), line("漏講", 2.5, 3.5, .missing),
                                             line("四五六", 5, 6)]))
        XCTAssertEqual(cuts.count, 1)
        assertCut(cuts.first, 2.2, 4.8, .pause)
    }

    // MARK: - 頭尾空白

    func testLeadingAndTrailingSilenceFromRecording() {
        let cuts = AutoCut.detect(input(20, [line("一二三", 2.3, 5), line("四五六", 5.5, 17)], first: 2.3, last: 17))
        XCTAssertEqual(cuts.count, 2)
        assertCut(cuts.first, 0, 2.3 - SilenceTrim.lead, .leadingSilence)
        assertCut(cuts.last, 17 + SilenceTrim.tail, 20, .trailingSilence)
    }

    func testSilenceFromLevelsWhenRecordingHasNone() {
        let lines = [line("一二三", 3, 5), line("四五六", 5.5, 15)]
        let cuts = AutoCut.detect(input(20, lines, levels: levels(20, loud: [(3, 5), (5.5, 15)])))
        XCTAssertEqual(cuts.count, 2)
        assertCut(cuts.first, 0, 2.5, .leadingSilence)
        assertCut(cuts.last, 15.8, 20, .trailingSilence)
    }

    func testSilenceNeedsSoundEvidence() {
        // 只有字、沒有 firstSound 也沒有音量：辨識漏掉的開場白會被當成空白，所以不剪頭尾。
        let cuts = AutoCut.detect(input(20, [line("一二三", 3, 5), line("四五六", 5.5, 15)]))
        XCTAssertTrue(cuts.isEmpty, "\(cuts)")
    }

    func testSilenceNeverEatsWords() {
        // 錄影時量到的第一個聲音比辨識到的第一個字晚（小聲開口），以字為準，少剪。
        let cuts = AutoCut.detect(input(20, [line("一二三", 2, 5), line("四五六", 5.5, 15)], first: 4, last: 12))
        XCTAssertEqual(cuts.count, 2)
        assertCut(cuts.first, 0, 1.5, .leadingSilence)
        assertCut(cuts.last, 15.8, 20, .trailingSilence)
    }

    func testRecordingAndLevelsTakeTheWiderRange() {
        let lines = [line("一二三", 3, 5), line("四五六", 5.5, 15)]
        let cuts = AutoCut.detect(input(20, lines, first: 3, last: 15,
                                        levels: levels(20, loud: [(2, 5), (5.5, 16)])))
        assertCut(cuts.first, 0, 1.5, .leadingSilence)
        assertCut(cuts.last, 16.8, 20, .trailingSilence)
    }

    // MARK: - 音量和字不一致：取保守

    func testLoudGapBetweenWordsIsNotCut() {
        // 字說中間空了 3 秒，音量說那裡有聲音（笑、沒辨識到的話）：不剪。
        let lines = [line("一二三", 1, 2), line("四五六", 5, 6)]
        let cuts = AutoCut.detect(input(10, lines, levels: levels(10, loud: [(1, 2), (2.5, 4.5), (5, 6)])))
        XCTAssertTrue(cuts.filter { $0.reason == .pause }.isEmpty, "\(cuts)")
    }

    func testQuietWordIsNotCut() {
        // 音量說 1 到 3.2 秒都沒聲音，但中間辨識到一個字（小聲）：以字為準，剩下的空隙都不到 1.2 秒。
        let lines = [line("一二三", 0.5, 1), line("嗯對", 1.8, 2.3), line("四五六", 3.2, 4)]
        let cuts = AutoCut.detect(input(10, lines, levels: levels(10, loud: [(0.5, 1), (3.2, 4)])))
        XCTAssertTrue(cuts.filter { $0.reason == .pause }.isEmpty, "\(cuts)")
    }

    func testPartlyLoudGapCutsOnlyTheQuietPart() {
        // 字說 2 到 7 秒都沒字；音量說 4 到 4.5 有聲音。只剪兩邊都同意的：2～4、4.5～7。
        let lines = [line("一二三", 1, 2), line("四五六", 7, 8)]
        let cuts = AutoCut.detect(input(10, lines, levels: levels(10, loud: [(1, 2), (4, 4.5), (7, 8)])))
        let pauses = cuts.filter { $0.reason == .pause }
        XCTAssertEqual(pauses.count, 2)
        assertCut(pauses.first, 2.2, 3.8, .pause)
        assertCut(pauses.last, 4.7, 6.8, .pause)
    }

    func testUnrecognizedPartUsesLevelsOnly() {
        // 3 到 9 秒沒辨識到字；音量說 5 到 6 有聲音。兩段空白都靠音量剪。
        let lines = [line("一二三", 1, 3), line("", 3, 9, .unrecognized), line("四五六", 9, 10)]
        let cuts = AutoCut.detect(input(12, lines, levels: levels(12, loud: [(1, 3), (5, 6), (9, 10)]),
                                        failed: [3...9]))
        let pauses = cuts.filter { $0.reason == .pause }
        XCTAssertEqual(pauses.count, 2)
        assertCut(pauses.first, 3.2, 4.8, .pause)
        assertCut(pauses.last, 6.2, 8.8, .pause)
    }

    func testUnrecognizedPartWithoutLevelsIsNotCut() {
        let lines = [line("一二三", 1, 3), line("", 3, 9, .unrecognized), line("四五六", 9, 10)]
        let cuts = AutoCut.detect(input(12, lines, failed: [3...9]))
        XCTAssertTrue(cuts.isEmpty, "沒辨識到又沒音量，什麼都不知道，不剪：\(cuts)")
    }

    func testLevelsNotCoveringTheEndAreNotTrusted() {
        // 音量只掃到 5 秒，後面沒有證據：5 秒之後的空隙不剪。
        let lines = [line("一二三", 1, 2), line("四五六", 8, 9)]
        let partial = SoundLevels(window: 0.05, decibels: Array(levels(10, loud: [(1, 2)]).decibels.prefix(100)))
        let pauses = AutoCut.detect(input(10, lines, levels: partial)).filter { $0.reason == .pause }
        XCTAssertEqual(pauses.count, 1)
        assertCut(pauses.first, 2.2, 4.8, .pause)
    }

    // MARK: - 重講

    func testRetakeWithScriptCutsTheEarlierTry() {
        let bad = line("這本書改變了我看時", 3, 5, .extra)
        let good = line("這本書改變了我看時間的方式", 7, 10)
        let lines = [line("大家好", 1, 2.5), bad, good]
        let cuts = AutoCut.detect(input(12, lines))
        let retakes = cuts.filter { $0.reason == .retake }
        XCTAssertEqual(retakes.count, 1)
        assertCut(retakes.first, 2.8, 6.8, .retake)
        XCTAssertEqual(retakes.first?.lineID, bad.id)
        XCTAssertTrue(cuts.filter { $0.reason == .pause }.isEmpty, "兩次中間的停頓併在重講裡，不另外出")
    }

    func testRetakeDoesNotEatTheLineBefore() {
        // 前一句講完 0.1 秒就重講：從重講開口那一刻剪，前一句的字不動。
        let bad = line("這本書改變了我看時", 2.6, 5, .extra)
        let cuts = AutoCut.detect(input(12, [line("大家好", 1, 2.5), bad, line("這本書改變了我看時間的方式", 5.1, 8)]))
        let retake = cuts.first { $0.reason == .retake }
        assertCut(retake, 2.6, 5.0, .retake)
    }

    func testRetakeNeedsScript() {
        let lines = [line("這本書改變了我看時", 3, 5, .extra), line("這本書改變了我看時間的方式", 7, 10)]
        let cuts = AutoCut.detect(input(12, lines, hasScript: false))
        XCTAssertTrue(cuts.filter { $0.reason == .retake }.isEmpty)
        XCTAssertEqual(cuts.filter { $0.reason == .pause }.count, 1, "沒稿子還是剪停頓")
    }

    func testOutlineHeardLinesHaveNoRetake() {
        // 提綱的重點沒有稿子：句子都是聽出來的（heard），講兩次也看不出哪次講壞。
        let lines = [line("這本書改變了我看時", 3, 5, .heard), line("這本書改變了我看時間的方式", 5.5, 10, .heard)]
        XCTAssertTrue(AutoCut.detect(input(12, lines, hasScript: true)).isEmpty)
        XCTAssertTrue(AutoCut.detect(input(12, lines, hasScript: false)).isEmpty)
    }

    func testExtraFollowedByDifferentLineIsNotCut() {
        let lines = [line("今天天氣很好", 3, 5, .extra), line("這本書改變了我看時間的方式", 5.5, 10)]
        XCTAssertTrue(AutoCut.detect(input(12, lines)).isEmpty)
    }

    func testExtraNotDirectlyBeforeIsNotCut() {
        // 中間隔了一句別的（要確認的），不算緊接。
        let lines = [line("這本書改變了我看時", 3, 5, .extra), line("我想說的是", 5.5, 6.5, .uncertain),
                     line("這本書改變了我看時間的方式", 7, 10)]
        XCTAssertTrue(AutoCut.detect(input(12, lines)).filter { $0.reason == .retake }.isEmpty)
    }

    func testRetakeSkipsHiddenMissingLine() {
        // 漏講的句子藏起來塞在中間，不算隔開。
        let bad = line("這本書改變了我看時", 3, 5, .extra)
        let lines = [bad, line("漏講", 5.2, 5.9, .missing), line("這本書改變了我看時間的方式", 5.5, 10)]
        let retakes = AutoCut.detect(input(12, lines)).filter { $0.reason == .retake }
        XCTAssertEqual(retakes.map(\.lineID), [bad.id])
    }

    func testRetakeSplitIntoTwoExtraLines() {
        let first = line("這本書改變了", 3, 4, .extra)
        let second = line("我看時", 4.2, 5, .extra)
        let lines = [line("大家好", 1, 2), first, second, line("這本書改變了我看時間的方式", 7, 10)]
        let retakes = AutoCut.detect(input(12, lines)).filter { $0.reason == .retake }
        XCTAssertEqual(retakes.count, 2)
        assertCut(retakes.first, 2.8, 4.2, .retake)
        assertCut(retakes.last, 4.2, 6.8, .retake)
        XCTAssertEqual(retakes.map(\.lineID), [first.id, second.id])
    }

    func testRetakeOnlyBeforeMatched() {
        // 後面那次是要確認的（uncertain），不當成講好的那次。
        let lines = [line("這本書改變了我看時", 3, 5, .extra), line("這本書改變了我看時間的方式", 7, 10, .uncertain)]
        XCTAssertTrue(AutoCut.detect(input(12, lines)).filter { $0.reason == .retake }.isEmpty)
    }

    // MARK: - 31 規格的範例：原片 1:44，剪 6 處共 0:18，成品 1:26

    private struct Sample {
        let lines: [CaptionLine]
        let bad: CaptionLine
        let input: AutoCut.Input
    }

    /// 開頭空白 1.8、重講 7.6、停頓 2.4、1.9、2.2、結尾空白 2.1，共 18 秒。另外有一處 1 秒、一處 0.5 秒的空隙不剪。
    private func sample(goodStart: Double = 12.6, thirdStart: Double = 17.8) -> Sample {
        let bad = line("這本書改變了我看時", 5.0, 10.0, .extra)
        let lines = [
            line("大家好我是多米", 2.3, 4.5),
            bad,
            line("這本書改變了我看時間的方式", goodStart, 15.0),
            line("第三句", thirdStart, 31.0),
            line("第四句", 33.3, 58.0),
            line("漏講", 40, 41, .missing),
            line("第五句", 60.6, 80.0),
            line("第六句", 81.0, 101.1)
        ]
        return Sample(lines: lines, bad: bad,
                      input: input(104, lines, first: 2.3, last: 101.1))
    }

    func testSpecSample() {
        let sample = self.sample()
        let cuts = AutoCut.detect(sample.input)
        XCTAssertEqual(cuts.count, 6)
        assertCut(cuts[0], 0, 1.8, .leadingSilence)
        assertCut(cuts[1], 4.8, 12.4, .retake)
        assertCut(cuts[2], 15.2, 17.6, .pause)
        assertCut(cuts[3], 31.2, 33.1, .pause)
        assertCut(cuts[4], 58.2, 60.4, .pause)
        assertCut(cuts[5], 101.9, 104, .trailingSilence)
        XCTAssertEqual(cuts[1].lineID, sample.bad.id)

        let summary = EditTimeline(duration: 104, cuts: cuts).summary(of: cuts)
        XCTAssertEqual(summary.count, 6)
        XCTAssertEqual(summary.removed, 18, accuracy: accuracy)
        XCTAssertEqual(summary.original, 104, accuracy: accuracy)
        XCTAssertEqual(summary.result, 86, accuracy: accuracy)
        XCTAssertFalse(summary.isTooShort)

        // 專案上的同一組數字。
        var project = CaptionProject(isLandscape: false, duration: 104,
                                     clips: [CaptionClip(file: "a.mov", script: "稿子", firstSound: 2.3, lastSound: 101.1)],
                                     lines: sample.lines)
        project.cuts = project.oneTapCuts(levels: nil)
        XCTAssertEqual(project.cuts.count, 6)
        XCTAssertEqual(project.cutSummary, summary)
        XCTAssertEqual(project.cutLineIDs, [sample.bad.id])
    }

    // MARK: - 一鍵剪（組裝）

    func testRescuedCutStaysRescued() {
        let sample = self.sample()
        var cuts = AutoCut.oneTap(sample.input, existing: [])
        let retake = cuts.first { $0.reason == .retake }!
        let pause = cuts.first { $0.reason == .pause }!
        for index in cuts.indices where cuts[index].id == retake.id || cuts[index].id == pause.id {
            cuts[index].isEnabled = false
        }

        // 再按一次，字的時間稍微不一樣（例如重新辨識過）：位置幾乎一樣，還是救回。
        let moved = self.sample(goodStart: 12.8, thirdStart: 17.9)
        let again = AutoCut.oneTap(moved.input, existing: cuts)
        XCTAssertEqual(again.count, 6)
        let newRetake = again.first { $0.reason == .retake }!
        XCTAssertEqual(newRetake.id, retake.id)
        XCTAssertFalse(newRetake.isEnabled)
        XCTAssertEqual(newRetake.end, 12.6, accuracy: accuracy, "範圍用這次偵測的")
        let newPause = again.first { $0.id == pause.id }
        XCTAssertEqual(newPause?.isEnabled, false)
        XCTAssertEqual(again.filter(\.isEnabled).count, 4)
        XCTAssertEqual(EditTimeline(duration: 104, cuts: again).summary(of: again).count, 4)
    }

    func testFarAwayIsNotTheSamePlace() {
        let old = CaptionCut(start: 10, end: 12, reason: .pause, isEnabled: false)
        let near = CaptionCut(start: 10.4, end: 12.5, reason: .pause)
        let far = CaptionCut(start: 11, end: 12, reason: .pause)
        let otherReason = CaptionCut(start: 10, end: 12, reason: .retake)
        XCTAssertTrue(AutoCut.isSamePlace(old, near))
        XCTAssertFalse(AutoCut.isSamePlace(old, far))
        XCTAssertFalse(AutoCut.isSamePlace(old, otherReason))

        let result = AutoCut.applied([far], to: [old])
        XCTAssertEqual(result.count, 1)
        XCTAssertNotEqual(result.first?.id, old.id)
        XCTAssertEqual(result.first?.isEnabled, true, "不是同一處，照常剪")
    }

    func testPreviousAutoCutsAreReplaced() {
        let stale = CaptionCut(start: 50, end: 53, reason: .pause)
        let staleRescued = CaptionCut(start: 70, end: 73, reason: .pause, isEnabled: false)
        let fresh = [CaptionCut(start: 10, end: 12, reason: .pause)]
        let result = AutoCut.applied(fresh, to: [stale, staleRescued])
        XCTAssertEqual(result.map(\.start), [10])
    }

    func testManualCutsAreKept() {
        let lineID = UUID()
        let mine = CaptionCut(start: 20, end: 25, reason: .manual, lineID: lineID)
        let mineRescued = CaptionCut(start: 40, end: 42, reason: .manual, isEnabled: false)
        let fresh = [
            CaptionCut(start: 21, end: 24, reason: .pause),            // 在自己剪的裡面：不出
            CaptionCut(start: 40.1, end: 41.9, reason: .pause),        // 在救回過的自己剪的裡面：也不出
            CaptionCut(start: 30, end: 33, reason: .retake, lineID: lineID), // 對到自己剪的那句：不出
            CaptionCut(start: 60, end: 62, reason: .pause)
        ]
        let result = AutoCut.applied(fresh, to: [mineRescued, mine])
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[0], mine)
        XCTAssertEqual(result[1], mineRescued)
        XCTAssertEqual(result[2].start, 60)
        XCTAssertTrue(result.contains(mineRescued), "救回過的自己剪的照舊")
    }

    func testManualCutsSurviveRepeatedOneTap() {
        let sample = self.sample()
        let mine = CaptionCut(start: 70, end: 72, reason: .manual)
        let first = AutoCut.oneTap(sample.input, existing: [mine])
        let second = AutoCut.oneTap(sample.input, existing: first)
        XCTAssertEqual(first.count, 7)
        XCTAssertEqual(second.map(\.id), first.map(\.id), "按兩次一樣，id 不變")
        XCTAssertEqual(second, first)
    }

    // MARK: - 自己剪一句

    func testManualCutStaysOffNeighbourWords() {
        // 句子的時間被補平到彼此相接，詞的時間才有空隙。
        let a = line("第一句", 1, 2, lineEnd: 2.3)
        let b = line("第二句", 2.3, 3.5, lineEnd: 4.0)
        let c = line("第三句", 4.0, 5.0)
        let lines = [a, b, c]
        let cut = AutoCut.manualCut(for: b, in: lines, duration: 6)
        assertCut(cut, 2.2, 3.8, .manual)
        XCTAssertEqual(cut?.lineID, b.id)
        XCTAssertGreaterThanOrEqual(cut!.start, 2.0, "不吃到前一句的字")
        XCTAssertLessThanOrEqual(cut!.end, 4.0, "不吃到下一句的字")
    }

    func testManualCutWithTightNeighbours() {
        let a = line("第一句", 1, 2.25)
        let b = line("第二句", 2.3, 3.5)
        let c = line("第三句", 3.6, 5.0)
        // 前後都只空 0.05、0.1 秒：從這句開口剪到這句講完，前後句的字都不碰。
        assertCut(AutoCut.manualCut(for: b, in: [a, b, c], duration: 6), 2.3, 3.5, .manual)
    }

    func testManualCutFirstAndLastLine() {
        let a = line("第一句", 1, 2)
        let b = line("第二句", 3, 4)
        assertCut(AutoCut.manualCut(for: a, in: [a, b], duration: 4.1), 0.8, 2.8, .manual)
        assertCut(AutoCut.manualCut(for: b, in: [a, b], duration: 4.1), 2.8, 4.1, .manual)
        XCTAssertNil(AutoCut.manualCut(for: line("空的", 1, 1), in: [a, b], duration: 4.1))
    }

    func testManualCutIgnoresMissingButRespectsUnrecognized() {
        let a = line("第一句", 1, 2)
        let missing = line("漏講", 2.2, 2.9, .missing)
        let unknown = line("", 3.5, 4.5, .unrecognized)
        let b = line("第二句", 2.5, 3, lineEnd: 3.5)
        let cut = AutoCut.manualCut(for: b, in: [a, missing, b, unknown], duration: 6)
        assertCut(cut, 2.3, 3.3, .manual)
    }

    // MARK: - 整句被剪掉的句子

    func testCutLineIDs() {
        let a = line("第一句", 1, 2, lineEnd: 2.3)
        let b = line("第二句", 2.3, 3.5, lineEnd: 4.0)
        let c = line("第三句", 4.0, 5.0)
        let empty = CaptionLine(text: "漏講", start: 3, end: 3, status: .missing, isHidden: true)
        let lines = [a, b, c, empty]
        let manual = AutoCut.manualCut(for: b, in: lines, duration: 6)!
        let timeline = EditTimeline(duration: 6, cuts: [manual])
        // b 的句子結尾拉到 4.0，超出剪掉的範圍，但講話的範圍整個在裡面。
        XCTAssertEqual(timeline.cutLineIDs(lines), [b.id, empty.id])

        // 只剪到一半的不算。
        let half = EditTimeline(duration: 6, cuts: [CaptionCut(start: 1.5, end: 3.2, reason: .manual)])
        XCTAssertEqual(half.cutLineIDs(lines), [empty.id])

        // 救回（沒啟用）就不算。
        var rescued = manual
        rescued.isEnabled = false
        XCTAssertTrue(EditTimeline(duration: 6, cuts: [rescued]).cutLineIDs(lines).isEmpty)
    }

    func testCutLineIDsEmptyWhenTooShort() {
        let a = line("第一句", 0.1, 0.9)
        let timeline = EditTimeline(duration: 1, cuts: [CaptionCut(start: 0, end: 0.9, reason: .manual)])
        XCTAssertTrue(timeline.isTooShort)
        XCTAssertTrue(timeline.cutLineIDs([a]).isEmpty)
    }

    // MARK: - 給畫面的數字

    func testSummaryNumbers() {
        let cuts = [
            CaptionCut(start: 0, end: 2, reason: .leadingSilence),
            CaptionCut(start: 5, end: 7, reason: .pause),
            CaptionCut(start: 6, end: 8, reason: .manual),           // 跟上一條重疊，秒數只算一次
            CaptionCut(start: 10, end: 12, reason: .pause, isEnabled: false)
        ]
        let summary = EditTimeline(duration: 30, cuts: cuts).summary(of: cuts)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.removed, 5, accuracy: accuracy)
        XCTAssertEqual(summary.original, 30, accuracy: accuracy)
        XCTAssertEqual(summary.result, 25, accuracy: accuracy)
        XCTAssertFalse(summary.isTooShort)

        let none = EditTimeline(duration: 30, cuts: []).summary(of: [])
        XCTAssertEqual(none, CutSummary(count: 0, removed: 0, original: 30, result: 30, isTooShort: false))

        let all = [CaptionCut(start: 0, end: 29.8, reason: .manual)]
        let tooShort = EditTimeline(duration: 30, cuts: all).summary(of: all)
        XCTAssertEqual(tooShort.count, 0)
        XCTAssertTrue(tooShort.isTooShort)
        XCTAssertEqual(tooShort.result, 30, accuracy: accuracy)
    }

    // MARK: - 音量與小工具

    func testLoudSpans() {
        let sound = SoundLevels(window: 0.1, decibels: [-80, -30, -30, -50, -44, -45, -20])
        let spans = sound.loudSpans()
        XCTAssertEqual(spans.count, 3)
        XCTAssertEqual(spans[0].start, 0.1, accuracy: accuracy)
        XCTAssertEqual(spans[0].end, 0.3, accuracy: accuracy)
        XCTAssertEqual(spans[1].start, 0.4, accuracy: accuracy)
        XCTAssertEqual(spans[1].end, 0.5, accuracy: accuracy)
        XCTAssertEqual(spans[2].start, 0.6, accuracy: accuracy)
        XCTAssertEqual(spans[2].end, 0.7, accuracy: accuracy)
        XCTAssertEqual(sound.covered, 0.7, accuracy: accuracy)
        XCTAssertTrue(SoundLevels(window: 0.1, decibels: []).loudSpans().isEmpty)
    }

    func testRetakeSimilarity() {
        let good = line("這本書改變了我看時間的方式", 5, 8)
        XCTAssertTrue(AutoCut.isRetake(line("這本書改變了我看時", 1, 3, .extra), of: good))
        XCTAssertTrue(AutoCut.isRetake(line("這本書，改變我看世界的方式", 1, 3, .extra), of: good))
        XCTAssertFalse(AutoCut.isRetake(line("今天天氣很好", 1, 3, .extra), of: good))
        XCTAssertFalse(AutoCut.isRetake(line("這", 1, 3, .extra), of: good), "一個字不夠判斷")
        XCTAssertEqual(AutoCut.commonLength(Array("abcde"), Array("axcye")), 3)
        XCTAssertEqual(AutoCut.letters("Hi，你好 3!"), Array("hi你好3"))
    }

    func testProjectInputUsesRecordedSoundOnlyForSingleTake() {
        var project = CaptionProject(isLandscape: false, duration: 20,
                                     clips: [CaptionClip(file: "a.mov", script: "", firstSound: 2, lastSound: 18)])
        XCTAssertFalse(project.hasScript)
        XCTAssertEqual(project.autoCutInput(levels: nil).firstSound, 2)
        project.clips.append(CaptionClip(file: "b.mov", script: "第二段", firstSound: 1, lastSound: 5))
        XCTAssertTrue(project.hasScript)
        XCTAssertNil(project.autoCutInput(levels: nil).firstSound, "接成的不用錄影時量的")
        project.clips = [CaptionClip(file: "a.mov", start: 1, end: 19, script: "", firstSound: 2, lastSound: 18)]
        XCTAssertNil(project.autoCutInput(levels: nil).lastSound, "裁過的時間對不上，不用")
    }
}
