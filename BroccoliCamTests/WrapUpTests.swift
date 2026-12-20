import XCTest
@testable import BroccoliCam

/// 收工結算卡的字、一鍵整理飛走的紙片、剛補錄的句子，這裡測純計算的部分。
/// 秒數挑 1/600 秒格子上的值，比較時留一點誤差。
final class WrapUpTests: XCTestCase {
    private let accuracy = 1e-9

    private func line(_ text: String, _ start: Double, _ end: Double,
                      _ status: CaptionStatus = .matched) -> CaptionLine {
        CaptionLine(text: text, scriptText: text, heardText: status == .missing ? nil : text,
                    start: start, end: end, status: status, isHidden: status == .missing)
    }

    private func project(cuts: [CaptionCut] = [], duration: Double = 100) -> CaptionProject {
        var made = CaptionProject(isLandscape: false, duration: duration, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "")
        ])
        made.cuts = cuts
        return made
    }

    private func result(denoise: SoundPolishResult.Denoise, noiseDrop: Double?,
                        before: Double?, after: Double?) -> SoundPolishResult {
        SoundPolishResult(denoise: denoise, denoiseQuality: nil, denoiseNote: nil,
                          loudnessBefore: before, loudnessAfter: after, gain: 0, passes: 1,
                          noiseDrop: noiseDrop, deepestLimit: 0, limitedShare: 0, seconds: 1,
                          frames: 48_000, channels: 1, waveBefore: [], waveAfter: [])
    }

    // MARK: - 結算卡

    func testOnlyListsWhatWasDone() {
        let nothing = WrapUp(takes: 1, project: project(), sound: nil)
        XCTAssertEqual(nothing.items, [.takes])
        XCTAssertEqual(nothing.closing, "可以出片了")
        XCTAssertEqual(WrapUp(takes: 0, project: nil, sound: nil).value(.takes), "1 段")
    }

    func testCutNumbersMatchTheList() {
        let made = project(cuts: [
            CaptionCut(start: 0, end: 3, reason: .leadingSilence),
            CaptionCut(start: 20, end: 25, reason: .pause),
            CaptionCut(start: 40, end: 50, reason: .retake),
            // 救回的不算。
            CaptionCut(start: 60, end: 70, reason: .pause, isEnabled: false)
        ])
        let facts = WrapUp(takes: 3, project: made, sound: nil)
        XCTAssertEqual(facts.items, [.takes, .cuts, .shorter])
        XCTAssertEqual(facts.cuts, made.cutSummary.count)
        XCTAssertEqual(facts.removed, made.cutSummary.removed, accuracy: accuracy)
        XCTAssertEqual(facts.value(.takes), "3 段")
        XCTAssertEqual(facts.value(.cuts), "3 處")
        XCTAssertEqual(facts.value(.shorter), "0:18")
        XCTAssertEqual(facts.label(.cuts), "剪掉停頓和重講")
        // 往上跳：從 0 開始，停在最後的值；超過範圍不會跳過頭。
        XCTAssertEqual(facts.value(.cuts, progress: 0), "0 處")
        XCTAssertEqual(facts.value(.shorter, progress: 0.5), "0:09")
        XCTAssertEqual(facts.value(.cuts, progress: 2), "3 處")
        XCTAssertEqual(facts.value(.takes, progress: 0), "3 段")
    }

    func testManualCutIsNotCalledPause() {
        let made = project(cuts: [
            CaptionCut(start: 20, end: 25, reason: .pause),
            CaptionCut(start: 40, end: 45, reason: .manual)
        ])
        XCTAssertEqual(WrapUp(takes: 1, project: made, sound: nil).label(.cuts), "剪掉")
    }

    func testTinyOrTooShortCutsAreLeftOut() {
        // 剪不到半秒會寫成 0:00，「變短了」不列。
        let tiny = project(cuts: [CaptionCut(start: 20, end: 20.4, reason: .pause)])
        XCTAssertEqual(WrapUp(takes: 1, project: tiny, sound: nil).items, [.takes, .cuts])
        // 剪完剩太短，整支沒剪：一列都不列，也沒有紙片。
        let gone = project(cuts: [CaptionCut(start: 0, end: 5, reason: .pause)], duration: 5)
        XCTAssertTrue(gone.cutSummary.isTooShort)
        XCTAssertEqual(WrapUp(takes: 1, project: gone, sound: nil).items, [.takes])
        XCTAssertTrue(CutSlip.make(from: gone).isEmpty)
    }

    func testPendingCaptionsChangeTheClosing() {
        var made = project()
        made.lines = [line("第一句", 1, 2), line("第二句", 3, 4, .uncertain)]
        // 沒要字幕不擋。
        XCTAssertEqual(WrapUp(takes: 1, project: made, sound: nil).closing, "可以出片了")
        made.wantsCaptions = true
        XCTAssertEqual(WrapUp(takes: 1, project: made, sound: nil).closing, "還有 1 句字幕沒確認")
    }

    func testTakeCount() {
        let url = URL(fileURLWithPath: "/a.mov")
        XCTAssertEqual(WrapUp.takeCount(RecordedVideo(url: url)), 1)
        XCTAssertEqual(WrapUp.takeCount(RecordedVideo(url: url, isStitched: true, takes: ["1", "2", "3"])), 3)
        // 重開 App 救回來的：各段已經不在，看當初由哪幾段接成。
        XCTAssertEqual(WrapUp.takeCount(RecordedVideo(url: url, isStitched: true, projectTakes: ["1", "2"])), 2)
    }

    func testSoundOnlyKeepsWhatWasDone() {
        var on = SoundSettings()
        on.isOn = true
        let good = result(denoise: .used, noiseDrop: 8, before: -30, after: -16)
        XCTAssertEqual(WrapUp.soundText(.ready(good), settings: on), "雜音已降低\n音量原本偏小，已拉高")
        // 降噪沒用上，只列音量。
        let loudOnly = result(denoise: .unavailable, noiseDrop: nil, before: -30, after: -16)
        XCTAssertEqual(WrapUp.soundText(.ready(loudOnly), settings: on), "音量原本偏小，已拉高")
        // 幾乎沒有聲音，什麼都沒做。
        let silent = result(denoise: .unavailable, noiseDrop: nil, before: nil, after: nil)
        XCTAssertNil(WrapUp.soundText(.ready(silent), settings: on))
        XCTAssertNil(WrapUp.soundText(.failed("壞了"), settings: on))
        XCTAssertEqual(WrapUp.soundText(.working(0.3), settings: on), "處理中")
        XCTAssertNil(WrapUp.soundText(.ready(good), settings: SoundSettings()), "聲音優化關著不列")
    }

    // MARK: - 補錄

    /// 太長又分回三句的補錄算三句；整句剪掉的不算。剛補錄的 id 就是那三句。
    func testPatchedLines() throws {
        var made = project(duration: 10)
        let texts = ["唸錯了不用重來同一句", "再唸一次就好講壞的那次", "之後可以剪掉"]
        let missing = texts.enumerated().map { index, text in
            line(text, 2 + Double(index) * 0.5, 2.5 + Double(index) * 0.5, .missing)
        }
        made.lines = [line("開頭", 0.2, 1.8)] + missing + [line("結尾", 4, 5)]
        let snapshot = try XCTUnwrap(made.applyPatch(file: "patch.mov", length: 9, for: missing.map(\.id),
                                                     offsets: [0], durations: [10]))
        let facts = WrapUp(takes: 1, project: made, sound: nil)
        XCTAssertEqual(facts.items, [.takes, .patched])
        XCTAssertEqual(facts.value(.patched), "3 句")
        XCTAssertEqual(made.patchedLineIDs([snapshot]), Set(missing.map(\.id)))
        // 校對頁把補錄的句子併進前一句，對不到自己的句子了，還是算救回一句。
        let patchedIDs = Set(missing.map(\.id))
        var merged = made
        merged.lines.removeAll { patchedIDs.contains($0.id) }
        XCTAssertEqual(WrapUp(takes: 1, project: merged, sound: nil).value(.patched), "1 句")

        let last = try XCTUnwrap(made.lines.first { $0.id == missing[2].id })
        made.cuts = [CaptionCut(start: last.start, end: last.end, reason: .manual, lineID: last.id)]
        XCTAssertEqual(WrapUp(takes: 1, project: made, sound: nil).value(.patched), "2 句")
    }

    /// 同一次在前面又插了一處，後面那處的時間往後挪了，照樣對得到是哪一句。
    func testFreshLinesSurviveEarlierInsert() throws {
        var made = project(duration: 10)
        let late = line("來開啟語音追蹤", 5, 5.5, .missing)
        let early = line("大家好", 2, 2.5, .missing)
        made.lines = [line("開頭", 0.5, 1.5), early, line("接著", 3, 4), late, line("最後", 6, 7)]
        let first = try XCTUnwrap(made.applyPatch(file: "patch.mov", range: 0...2, length: 2, for: [late.id],
                                                  offsets: [0], durations: [10]))
        let second = try XCTUnwrap(made.applyPatch(file: "patch.mov", range: 3...4, length: 1, for: [early.id],
                                                   offsets: [0, 5, 7], durations: [5, 2, 5]))
        XCTAssertEqual(made.patchedLineIDs([first, second]), [late.id, early.id])
        XCTAssertEqual(made.patchedLineIDs([first]), [late.id])
        XCTAssertTrue(made.patchedLineIDs([]).isEmpty)
    }

    func testFreshPatchStages() {
        let mine = UUID()
        var fresh = FreshPatch(ids: [mine], stage: .folded)
        XCTAssertTrue(fresh.isFolded(mine))
        XCTAssertFalse(fresh.isLit(mine))
        XCTAssertFalse(fresh.isFolded(UUID()), "別句不受影響")
        fresh.stage = .lit
        XCTAssertFalse(fresh.isFolded(mine))
        XCTAssertTrue(fresh.isLit(mine))
        // 減少動態效果：展開但不亮。
        fresh.stage = .plain
        XCTAssertFalse(fresh.isFolded(mine))
        XCTAssertFalse(fresh.isLit(mine))
    }

    // MARK: - 紙片

    func testSlipsFollowRealCuts() {
        let made = project(cuts: [
            CaptionCut(start: 70, end: 80, reason: .retake),
            CaptionCut(start: 20, end: 22, reason: .pause),
            CaptionCut(start: 40, end: 50, reason: .pause, isEnabled: false)
        ])
        let slips = CutSlip.make(from: made)
        XCTAssertEqual(slips.map(\.text), ["停頓 2.0 秒", "重講・留後面那次"])
        XCTAssertEqual(slips[0].place, 0.21, accuracy: accuracy)
        XCTAssertEqual(slips[1].place, 0.75, accuracy: accuracy)
        XCTAssertEqual(slips[0].delay, 0, accuracy: accuracy)
        XCTAssertEqual(slips[1].delay, CutSlip.spread, accuracy: accuracy)
        XCTAssertTrue(CutSlip.make(from: project()).isEmpty)
    }

    func testTooManySlipsKeepBothEnds() {
        let cuts = (0..<20).map { index in
            CaptionCut(start: Double(index) * 5 + 1, end: Double(index) * 5 + 2, reason: .pause)
        }
        let slips = CutSlip.make(from: project(cuts: cuts))
        XCTAssertEqual(slips.count, CutSlip.limit)
        XCTAssertEqual(slips.first?.place ?? 0, 0.015, accuracy: accuracy)
        XCTAssertEqual(slips.last?.place ?? 0, 0.965, accuracy: accuracy)
        XCTAssertEqual(Set(slips.map(\.place)).count, CutSlip.limit, "挑到重複的")
    }

    func testSlipFliesAwayAndDisappears() {
        let slip = CutSlip(id: 0, text: "停頓 2.0 秒", place: 0.2, delay: 0.1)
        XCTAssertEqual(slip.pose(at: 0).opacity, 0, accuracy: accuracy)
        let middle = slip.pose(at: 0.1 + CutSlip.flight / 2)
        XCTAssertEqual(middle.opacity, 1, accuracy: accuracy)
        XCTAssertLessThan(middle.x, 0, "左半邊的往左飛")
        XCTAssertLessThan(middle.y, 0, "往上飛")
        XCTAssertEqual(slip.pose(at: 0.1 + CutSlip.flight).opacity, 0, accuracy: accuracy)
        let right = CutSlip(id: 1, text: "", place: 0.8, delay: 0)
        XCTAssertGreaterThan(right.pose(at: CutSlip.flight / 2).x, 0, "右半邊的往右飛")
    }

    func testShowEndsInTime() {
        let began = Date(timeIntervalSinceReferenceDate: 1000)
        let show = TidyShow(began: began, slips: [])
        XCTAssertEqual(show.progress(at: began.addingTimeInterval(-1)), 0, accuracy: accuracy)
        XCTAssertEqual(show.progress(at: began.addingTimeInterval(TidyShow.counting)), 1, accuracy: accuracy)
        XCTAssertLessThan(show.progress(at: began.addingTimeInterval(0.3)),
                          show.progress(at: began.addingTimeInterval(0.6)))
        // 最後一張飛完、數字停下來，都在清掉之前。
        XCTAssertLessThanOrEqual(CutSlip.spread + CutSlip.flight, TidyShow.length)
        XCTAssertLessThanOrEqual(TidyShow.counting, TidyShow.length)
    }
}
