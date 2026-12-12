import XCTest
@testable import BroccoliCam

/// 剪輯時間軸的算術。測試裡的秒數都挑在 1/600 秒的格子上（0.05、0.1、0.5…），對齊刻度不會讓數字變。
final class EditTimelineTests: XCTestCase {
    private let accuracy = 1e-9

    private func cut(_ start: Double, _ end: Double, _ reason: CaptionCut.Reason = .manual,
                     enabled: Bool = true) -> CaptionCut {
        CaptionCut(start: start, end: end, reason: reason, isEnabled: enabled)
    }

    private func line(_ text: String, _ start: Double, _ end: Double,
                      words: [CaptionWord] = []) -> CaptionLine {
        CaptionLine(text: text, start: start, end: end, status: .matched, words: words)
    }

    private func assertSpans(_ spans: [EditTimeline.Span], _ expected: [(Double, Double)],
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(spans.count, expected.count, "段數不對：\(spans)", file: file, line: line)
        for (span, want) in zip(spans, expected) {
            XCTAssertEqual(span.start, want.0, accuracy: accuracy, file: file, line: line)
            XCTAssertEqual(span.end, want.1, accuracy: accuracy, file: file, line: line)
        }
    }

    // MARK: - 空剪法等於原樣

    func testNoCutsIsIdentity() {
        let timeline = EditTimeline(duration: 12.5, cuts: [])
        XCTAssertTrue(timeline.isIdentity)
        XCTAssertFalse(timeline.isTooShort)
        XCTAssertTrue(timeline.removed.isEmpty)
        assertSpans(timeline.kept, [(0, 12.5)])
        XCTAssertEqual(timeline.outputDuration, 12.5, accuracy: accuracy)
        for time in [0, 0.123, 6.789, 12.5] {
            XCTAssertEqual(timeline.outputTime(for: time), time)
            XCTAssertEqual(timeline.sourceTime(for: time), time)
        }
        XCTAssertEqual(timeline, EditTimeline(duration: 12.5))
    }

    func testNoCutsLeavesLinesUntouched() {
        let lines = [line("一", 0.123, 1.234), line("二", 1.234, 1.234), line("三", 11, 14)]
        let timeline = EditTimeline(duration: 12.5, cuts: [])
        XCTAssertEqual(timeline.lines(lines), lines)
    }

    func testDisabledCutsDoNothing() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(1, 3, enabled: false), cut(5, 6, .pause, enabled: false)])
        XCTAssertTrue(timeline.isIdentity)
        XCTAssertFalse(timeline.isTooShort)
        XCTAssertEqual(timeline.outputDuration, 10, accuracy: accuracy)
    }

    func testBrokenCutsAreIgnored() {
        let timeline = EditTimeline(duration: 10, cuts: [
            cut(.nan, 3), cut(2, .infinity), cut(-.infinity, 1), cut(4, 4), cut(6, 5), cut(11, 12), cut(-3, -1)
        ])
        XCTAssertTrue(timeline.isIdentity)
        XCTAssertFalse(timeline.isTooShort)
    }

    func testZeroOrBrokenDuration() {
        for duration in [0, -5, Double.nan, Double.infinity] {
            let timeline = EditTimeline(duration: duration, cuts: [cut(0, 1)])
            XCTAssertEqual(timeline.duration, 0)
            XCTAssertTrue(timeline.kept.isEmpty)
            XCTAssertTrue(timeline.removed.isEmpty)
            XCTAssertEqual(timeline.outputDuration, 0)
        }
    }

    // MARK: - 合併、夾進範圍

    func testOverlappingAndTouchingCutsMerge() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(4, 5), cut(1, 3), cut(2, 4), cut(7, 8)])
        assertSpans(timeline.removed, [(1, 5), (7, 8)])
        assertSpans(timeline.kept, [(0, 1), (5, 7), (8, 10)])
        XCTAssertEqual(timeline.removedDuration, 5, accuracy: accuracy)
        XCTAssertEqual(timeline.outputDuration, 5, accuracy: accuracy)
    }

    func testCutInsideAnotherCut() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 8), cut(3, 4)])
        assertSpans(timeline.removed, [(2, 8)])
        XCTAssertEqual(timeline.outputDuration, 4, accuracy: accuracy)
    }

    func testCutsAreClampedToTheVideo() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(-2, 1), cut(9, 25)])
        assertSpans(timeline.removed, [(0, 1), (9, 10)])
        assertSpans(timeline.kept, [(1, 9)])
        XCTAssertEqual(timeline.outputDuration, 8, accuracy: accuracy)
    }

    func testCutPointsSnapToGrid() {
        // 1.0004 秒在 600 分之一秒的格子上是 1；2.0009 是 1201 格。
        let timeline = EditTimeline(duration: 10, cuts: [cut(1.0004, 2.0009)])
        assertSpans(timeline.removed, [(1, 1201.0 / 600)])
        for span in timeline.removed {
            XCTAssertEqual((span.start * 600).rounded(), span.start * 600, accuracy: 1e-6)
            XCTAssertEqual((span.end * 600).rounded(), span.end * 600, accuracy: 1e-6)
        }
    }

    func testTinyPieceBetweenCutsIsRemovedToo() {
        // 兩刀中間只剩 0.05 秒，留著只會閃一下，一起剪掉。
        let timeline = EditTimeline(duration: 10, cuts: [cut(1, 2), cut(2.05, 3)])
        assertSpans(timeline.removed, [(1, 3)])
    }

    func testPieceLongEnoughBetweenCutsStays() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(1, 2), cut(2.5, 3)])
        assertSpans(timeline.removed, [(1, 2), (2.5, 3)])
        assertSpans(timeline.kept, [(0, 1), (2, 2.5), (3, 10)])
    }

    func testTinyPieceAtHeadAndTailIsRemovedToo() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(0.05, 1), cut(9, 9.95)])
        assertSpans(timeline.removed, [(0, 1), (9, 10)])
        assertSpans(timeline.kept, [(1, 9)])
    }

    // MARK: - 頭尾

    func testHeadAndTailCuts() {
        let timeline = EditTimeline(duration: 20, cuts: [cut(0, 1.8, .leadingSilence), cut(18, 20, .trailingSilence)])
        assertSpans(timeline.removed, [(0, 1.8), (18, 20)])
        assertSpans(timeline.kept, [(1.8, 18)])
        XCTAssertEqual(timeline.outputDuration, 16.2, accuracy: accuracy)
        // 開頭被剪掉的都對到成品第 0 秒。
        XCTAssertEqual(timeline.outputTime(for: 0), 0, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 1), 0, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 1.8), 0, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 10), 8.2, accuracy: accuracy)
        // 結尾被剪掉的都對到成品最後。
        XCTAssertEqual(timeline.outputTime(for: 18), 16.2, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 19), 16.2, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 20), 16.2, accuracy: accuracy)
        // 成品第 0 秒是開頭空白之後的第一刻；成品最後一刻是結尾空白之前，不會跳到片尾。
        XCTAssertEqual(timeline.sourceTime(for: 0), 1.8, accuracy: accuracy)
        XCTAssertEqual(timeline.sourceTime(for: 16.2), 18, accuracy: accuracy)
    }

    // MARK: - 換算

    func testTimesOutsideAreClamped() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 4)])
        XCTAssertEqual(timeline.outputTime(for: -3), 0, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 99), 8, accuracy: accuracy)
        XCTAssertEqual(timeline.sourceTime(for: -3), 0, accuracy: accuracy)
        XCTAssertEqual(timeline.sourceTime(for: 99), 10, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: .nan), 0)
        XCTAssertEqual(timeline.sourceTime(for: .nan), 0)
    }

    func testTimeInsideACutMapsToTheJoint() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 4), cut(6, 7)])
        XCTAssertEqual(timeline.outputTime(for: 2), 2, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 3), 2, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 4), 2, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 6.5), 4, accuracy: accuracy)
        // 接點上的成品時間對到接點後面那一刻。
        XCTAssertEqual(timeline.sourceTime(for: 2), 4, accuracy: accuracy)
        XCTAssertEqual(timeline.sourceTime(for: 4), 7, accuracy: accuracy)
        XCTAssertEqual(timeline.sourceTime(for: 1.999), 1.999, accuracy: accuracy)
    }

    func testRoundTripFromSourceTime() {
        let timeline = EditTimeline(duration: 30, cuts: [cut(0, 1.5), cut(4, 6.25), cut(10, 10.5), cut(28, 30)])
        // 留著的範圍裡（不含每段的結尾）：原時間 → 成品時間 → 原時間，回到同一個數字。
        for span in timeline.kept {
            var time = span.start
            while time < span.end - 1e-6 {
                let there = timeline.outputTime(for: time)
                XCTAssertEqual(timeline.sourceTime(for: there), time, accuracy: accuracy, "原時間 \(time)")
                XCTAssertFalse(timeline.removes(at: time))
                time += 0.37
            }
        }
    }

    func testRoundTripFromOutputTime() {
        let timeline = EditTimeline(duration: 30, cuts: [cut(0, 1.5), cut(4, 6.25), cut(10, 10.5), cut(28, 30)])
        XCTAssertEqual(timeline.outputDuration, 23.75, accuracy: accuracy)
        // 成品時間 → 原時間 → 成品時間，整條都回得來，而且原時間一路往後。
        var time = 0.0
        var last = -1.0
        while time <= timeline.outputDuration {
            let back = timeline.sourceTime(for: time)
            XCTAssertEqual(timeline.outputTime(for: back), time, accuracy: accuracy, "成品時間 \(time)")
            XCTAssertGreaterThan(back, last)
            last = back
            time += 0.31
        }
        XCTAssertEqual(timeline.outputTime(for: timeline.sourceTime(for: timeline.outputDuration)),
                       timeline.outputDuration, accuracy: accuracy)
    }

    func testOutputSpan() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 4)])
        XCTAssertNil(timeline.outputSpan(start: 2.5, end: 3.5))
        let across = timeline.outputSpan(start: 1, end: 6)
        XCTAssertEqual(across?.start ?? -1, 1, accuracy: accuracy)
        XCTAssertEqual(across?.end ?? -1, 4, accuracy: accuracy)
        XCTAssertTrue(timeline.removes(start: 2.5, end: 3.5))
        XCTAssertTrue(timeline.removes(start: 2, end: 4))
        XCTAssertFalse(timeline.removes(start: 1, end: 3))
        XCTAssertTrue(timeline.removes(at: 2))
        XCTAssertFalse(timeline.removes(at: 4))
    }

    // MARK: - 太短保護

    func testCuttingEverythingCutsNothing() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(0, 10)])
        XCTAssertTrue(timeline.isTooShort)
        XCTAssertTrue(timeline.isIdentity)
        assertSpans(timeline.kept, [(0, 10)])
        XCTAssertEqual(timeline.outputDuration, 10, accuracy: accuracy)
        XCTAssertEqual(timeline.outputTime(for: 5), 5)
    }

    func testLeavingLessThanHalfASecondCutsNothing() {
        // 只剩開頭 0.2 秒加中間 0.2 秒，一共 0.4 秒。
        let timeline = EditTimeline(duration: 10, cuts: [cut(0.2, 5), cut(5.2, 10)])
        XCTAssertTrue(timeline.isTooShort)
        XCTAssertTrue(timeline.removed.isEmpty)
        XCTAssertEqual(timeline.outputDuration, 10, accuracy: accuracy)
        // 沒剪的時候字幕也原樣。
        let lines = [line("一", 1, 2)]
        XCTAssertEqual(timeline.lines(lines), lines)
    }

    func testLeavingJustEnoughStillCuts() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(0.3, 5), cut(5.3, 10)])
        XCTAssertFalse(timeline.isTooShort)
        assertSpans(timeline.removed, [(0.3, 5), (5.3, 10)])
        XCTAssertEqual(timeline.outputDuration, 0.6, accuracy: accuracy)
    }

    func testRestoringOneCutLiftsTheProtection() {
        var cuts = [cut(0.2, 5), cut(5.2, 10)]
        XCTAssertTrue(EditTimeline(duration: 10, cuts: cuts).isTooShort)
        cuts[1].isEnabled = false
        let timeline = EditTimeline(duration: 10, cuts: cuts)
        XCTAssertFalse(timeline.isTooShort)
        assertSpans(timeline.removed, [(0.2, 5)])
    }

    func testVideoShorterThanHalfASecondNeverCuts() {
        let timeline = EditTimeline(duration: 0.4, cuts: [cut(0, 0.2)])
        XCTAssertTrue(timeline.isTooShort)
        XCTAssertEqual(timeline.outputDuration, 0.4, accuracy: accuracy)
    }

    // MARK: - 字幕句子

    func testLinesMoveToOutputTime() {
        // 剪掉 0–2、4.5–5。
        let timeline = EditTimeline(duration: 10, cuts: [cut(0, 2), cut(4.5, 5)])
        let inside = line("整句被剪掉", 0.5, 1.5)
        let clipped = line("前半被剪掉", 1.5, 3)
        let across = line("中間被剪一塊", 4, 6)
        let after = line("後面的", 7, 8)
        let result = timeline.lines([inside, clipped, across, after])

        XCTAssertEqual(result.map(\.id), [clipped.id, across.id, after.id])
        XCTAssertEqual(result[0].start, 0, accuracy: accuracy)
        XCTAssertEqual(result[0].end, 1, accuracy: accuracy)
        XCTAssertEqual(result[1].start, 2, accuracy: accuracy)
        XCTAssertEqual(result[1].end, 3.5, accuracy: accuracy)
        XCTAssertEqual(result[2].start, 4.5, accuracy: accuracy)
        XCTAssertEqual(result[2].end, 5.5, accuracy: accuracy)
        XCTAssertEqual(result.map(\.text), ["前半被剪掉", "中間被剪一塊", "後面的"])
    }

    func testLineTailClippedByCut() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(3, 5)])
        let result = timeline.lines([line("尾巴被剪掉", 2, 4)])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].start, 2, accuracy: accuracy)
        XCTAssertEqual(result[0].end, 3, accuracy: accuracy)
    }

    func testLineLeftTooShortIsDropped() {
        // 剪完只剩 0.03 秒，畫面上只會閃一格。
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 3)])
        XCTAssertTrue(timeline.lines([line("幾乎都被剪掉", 1.97, 3)]).isEmpty)
        XCTAssertEqual(timeline.lines([line("還剩一點", 1.9, 3)]).count, 1)
    }

    func testWordsAndDoubtTimeMoveToo() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 4)])
        var spoken = line("一二三", 1, 6, words: [
            CaptionWord(text: "一", start: 1, end: 2),
            CaptionWord(text: "二", start: 2.5, end: 3.5),
            CaptionWord(text: "三", start: 4, end: 6)
        ])
        spoken.doubt = .number
        spoken.doubtScript = "30%"
        spoken.doubtTime = 5
        let result = timeline.lines([spoken])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].words.map(\.text), ["一", "三"])
        XCTAssertEqual(result[0].words[1].start, 2, accuracy: accuracy)
        XCTAssertEqual(result[0].words[1].end, 4, accuracy: accuracy)
        XCTAssertEqual(result[0].doubtTime ?? -1, 3, accuracy: accuracy)
        XCTAssertEqual(result[0].doubtScript, "30%")
    }

    func testLinesWithoutLength() {
        // 漏講的句子沒有長度：落在剪掉的範圍裡才拿掉，其他只換時間。
        let timeline = EditTimeline(duration: 10, cuts: [cut(2, 4)])
        let gone = line("在剪掉的範圍裡", 3, 3)
        let stays = line("在後面", 6, 6)
        let result = timeline.lines([gone, stays])
        XCTAssertEqual(result.map(\.id), [stays.id])
        XCTAssertEqual(result[0].start, 4, accuracy: accuracy)
        XCTAssertEqual(result[0].end, 4, accuracy: accuracy)
    }

    func testLineSettingsSurvive() {
        let timeline = EditTimeline(duration: 10, cuts: [cut(0, 1)])
        var hidden = line("藏起來的", 2, 3)
        hidden.isHidden = true
        hidden.isConfirmed = true
        hidden.scriptText = "稿子"
        hidden.heardText = "聽到的"
        let result = timeline.lines([hidden])
        var expected = hidden
        expected.start = 1
        expected.end = 2
        XCTAssertEqual(result, [expected])
    }

    // MARK: - 開頭、結尾空白

    func testSilenceCutsBothEnds() {
        let cuts = CaptionCut.silenceCuts(duration: 20, firstSound: 2.3, lastSound: 17, lead: 0.5, tail: 0.8)
        XCTAssertEqual(cuts.map(\.reason), [.leadingSilence, .trailingSilence])
        XCTAssertEqual(cuts[0].start, 0, accuracy: accuracy)
        XCTAssertEqual(cuts[0].end, 1.8, accuracy: accuracy)
        XCTAssertEqual(cuts[1].start, 17.8, accuracy: accuracy)
        XCTAssertEqual(cuts[1].end, 20, accuracy: accuracy)
        XCTAssertTrue(cuts.allSatisfy(\.isEnabled))
        XCTAssertTrue(cuts.allSatisfy { $0.lineID == nil })
        XCTAssertEqual(EditTimeline(duration: 20, cuts: cuts).outputDuration, 16, accuracy: accuracy)
    }

    func testSilenceCutsUseTheSharedMargins() {
        XCTAssertEqual(SilenceTrim.lead, 0.5)
        XCTAssertEqual(SilenceTrim.tail, 0.8)
        let cuts = CaptionCut.silenceCuts(duration: 20, firstSound: 2.3, lastSound: 17)
        XCTAssertEqual(cuts.first?.end ?? -1, 1.8, accuracy: accuracy)
        XCTAssertEqual(cuts.last?.start ?? -1, 17.8, accuracy: accuracy)
    }

    func testSilenceCutsOnlyWhereThereIsSilence() {
        // 一開口就講：開頭沒有空白可剪。
        let headless = CaptionCut.silenceCuts(duration: 20, firstSound: 0.6, lastSound: 15, lead: 0.5, tail: 0.8)
        XCTAssertEqual(headless.map(\.reason), [.trailingSilence])
        // 講到最後：結尾沒有空白可剪。
        let tailless = CaptionCut.silenceCuts(duration: 20, firstSound: 3, lastSound: 19.5, lead: 0.5, tail: 0.8)
        XCTAssertEqual(tailless.map(\.reason), [.leadingSilence])
        // 兩邊都沒有。
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 20, firstSound: 0.2, lastSound: 19.9, lead: 0.5, tail: 0.8).isEmpty)
    }

    func testSilenceCutsWithoutMeasurement() {
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 20, firstSound: nil, lastSound: nil).isEmpty)
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 20, firstSound: 2, lastSound: nil).isEmpty)
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 20, firstSound: nil, lastSound: 9).isEmpty)
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 0, firstSound: 1, lastSound: 2).isEmpty)
        XCTAssertTrue(CaptionCut.silenceCuts(duration: .nan, firstSound: 1, lastSound: 2).isEmpty)
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 20, firstSound: 9, lastSound: 3).isEmpty)
    }

    func testSilenceCutsRefuseWhenTooLittleIsLeft() {
        // 只偵測到 0.1 秒的聲音，多半是量錯了，不剪。
        XCTAssertTrue(CaptionCut.silenceCuts(duration: 20, firstSound: 5, lastSound: 5.1, lead: 0, tail: 0).isEmpty)
        XCTAssertEqual(CaptionCut.silenceCuts(duration: 20, firstSound: 5, lastSound: 5.1, lead: 0.5, tail: 0.8).count, 2)
    }
}
