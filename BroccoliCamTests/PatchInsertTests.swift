import XCTest
@testable import BroccoliCam

/// 補錄插進專案、復原。完成頁和剪一剪頁共用 CaptionProject.applyPatch，這裡測那一套純計算。
/// 秒數挑 1/600 秒格子上的值，比較時留一點誤差。
final class PatchInsertTests: XCTestCase {
    private let accuracy = 1e-9

    private func line(_ text: String, _ start: Double, _ end: Double,
                      _ status: CaptionStatus = .matched) -> CaptionLine {
        CaptionLine(text: text, scriptText: text, heardText: status == .missing ? nil : text,
                    start: start, end: end, status: status, isHidden: status == .missing)
    }

    /// 兩段各 5 秒：第一段「開頭」「（漏講）」「接著」，第二段「最後」。第二段有一條剪法。
    private func sample() -> (project: CaptionProject, missing: CaptionLine) {
        let missing = line("來開啟語音追蹤", 2.2, 2.8, .missing)
        var project = CaptionProject(isLandscape: false, duration: 10, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "開頭來開啟語音追蹤接著"),
            CaptionClip(file: "b.mov", start: 1, end: 6, script: "最後")
        ])
        project.lines = [line("開頭", 0.5, 2.0), missing, line("接著", 3.0, 4.5), line("最後", 6, 7)]
        project.cuts = [CaptionCut(start: 6.5, end: 6.8, reason: .manual, isEnabled: true)]
        return (project, missing)
    }

    /// 補錄畫面照原稿的標點和換行排，分段線不要，找不到就回 nil。
    func testPassageKeepsPunctuationAndLines() {
        let script = "開頭。\n「你有沒有想過，\n時間去哪了？」\n---\n第二段，接著講。\n結尾。"
        XCTAssertEqual(CaptionProject.passage(of: "你有沒有想過時間去哪了", in: script),
                       "「你有沒有想過，\n時間去哪了？」")
        XCTAssertEqual(CaptionProject.passage(of: "時間去哪了第二段接著講", in: script),
                       "時間去哪了？」\n第二段，接著講。")
        XCTAssertNil(CaptionProject.passage(of: "稿子裡沒有這句", in: script))
        XCTAssertNil(CaptionProject.passage(of: "", in: script))
    }

    /// 漏掉一大段的寫出字數，短的照樣整句寫。
    func testLongMissingSaysHowMuch() {
        let short = TakeIssue(kind: .missing, script: "來開啟語音追蹤", heard: nil, time: 1)
        XCTAssertEqual(short.text, "漏講「來開啟語音追蹤」")
        let long = TakeIssue(kind: .missing, script: String(repeating: "一二三四五", count: 10), heard: nil, time: 1)
        XCTAssertEqual(long.text, "漏講一大段（50 字），從「一二三四五一二三…」開始")
    }

    func testFinishPagePatchPutsClipsAndLinesInPlace() throws {
        let made = sample()
        var project = made.project
        let missing = made.missing
        let original = project
        // 檢查小卡記的是「a.mov 的第 2.3 秒」，換成整支影片的時間。
        let near = project.wholeTime(file: "a.mov", fileTime: 2.3, offsets: [0, 5])
        XCTAssertEqual(try XCTUnwrap(near), 2.3, accuracy: accuracy)
        let ids = project.missingLineIDs(for: "來開啟「語音追蹤」", near: near)
        XCTAssertEqual(ids, [missing.id])

        let snapshot = try XCTUnwrap(project.applyPatch(file: "patch-1.mov", length: 2, for: ids,
                                                        offsets: [0, 5], durations: [5, 5]))
        // 插在「開頭」講完（2.0）和「接著」開始（3.0）中間。
        XCTAssertEqual(snapshot.patch.time, 2.5, accuracy: accuracy)
        XCTAssertEqual(snapshot.patch.length, 2, accuracy: accuracy)

        // 第一段在 2.5 秒切開，補錄插在中間。
        XCTAssertEqual(project.clips.map(\.file), ["a.mov", "patch-1.mov", "a.mov", "b.mov"])
        XCTAssertNil(project.clips[0].start)
        XCTAssertEqual(try XCTUnwrap(project.clips[0].end), 2.5, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(project.clips[2].start), 2.5, accuracy: accuracy)
        XCTAssertNil(project.clips[1].start)
        XCTAssertEqual(project.clips[3], original.clips[1])
        XCTAssertEqual(project.originClips, original.clips)
        XCTAssertTrue(project.isPatched)
        XCTAssertEqual(project.duration, 12, accuracy: accuracy)

        // 漏講那句變成講了的，落在補錄那段裡；後面的句子和剪法往後挪 2 秒，前面的不動。
        let patched = try XCTUnwrap(project.lines.first { $0.id == missing.id })
        XCTAssertEqual(patched.status, .matched)
        XCTAssertFalse(patched.isHidden)
        XCTAssertFalse(patched.blocksBurning)
        XCTAssertEqual(patched.start, 2.6, accuracy: accuracy)
        XCTAssertEqual(patched.end, 4.4, accuracy: accuracy)
        let byText = Dictionary(uniqueKeysWithValues: project.lines.map { ($0.text, $0) })
        XCTAssertEqual(try XCTUnwrap(byText["開頭"]).start, 0.5, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(byText["接著"]).start, 5.0, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(byText["接著"]).end, 6.5, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(byText["最後"]).start, 8, accuracy: accuracy)
        XCTAssertEqual(project.cuts.count, 1)
        XCTAssertEqual(project.cuts[0].start, 8.5, accuracy: accuracy)
        XCTAssertEqual(project.cuts[0].end, 8.8, accuracy: accuracy)

        // 補錄紀錄：檢查小卡用字對得到，匯出一定要重做（不能直接存原片）。
        XCTAssertEqual(project.patches.count, 1)
        XCTAssertEqual(project.patch(for: "來開啟「語音追蹤」")?.file, "patch-1.mov")
        XCTAssertTrue(ExportPlan.hasPatch(project))
        XCTAssertTrue(project.missingLines.isEmpty)
    }

    func testUndoGoesBackToBeforePatch() throws {
        let made = sample()
        var project = made.project
        let missing = made.missing
        let original = project
        let snapshot = try XCTUnwrap(project.applyPatch(file: "patch-1.mov", length: 2, for: [missing.id],
                                                        offsets: [0, 5], durations: [5, 5]))
        project.undoPatch(snapshot)
        XCTAssertEqual(project.clips, original.clips)
        XCTAssertNil(project.originClips)
        XCTAssertEqual(project.lines, original.lines)
        XCTAssertEqual(project.cuts, original.cuts)
        XCTAssertEqual(project.duration, original.duration, accuracy: accuracy)
        XCTAssertTrue(project.patches.isEmpty)
        XCTAssertFalse(project.isPatched)
        XCTAssertFalse(ExportPlan.hasPatch(project))
        XCTAssertNil(project.patch(for: "來開啟語音追蹤"))
    }

    func testConsecutiveMissingLinesBecomeOnePatch() throws {
        var project = CaptionProject(isLandscape: false, duration: 10, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "")
        ])
        let first = line("輕點角落的波形按鈕", 2.0, 2.5, .missing)
        let second = line("來開啟語音追蹤", 2.5, 3.0, .missing)
        project.lines = [line("歡迎使用", 0.2, 1.8), first, second, line("接著讀下去", 4, 5)]
        // 檢查小卡把連著漏掉的兩行併成一處。
        let ids = project.missingLineIDs(for: "輕點角落的波形按鈕來開啟語音追蹤", near: nil)
        XCTAssertEqual(ids, [first.id, second.id])

        let snapshot = try XCTUnwrap(project.applyPatch(file: "patch-2.mov", length: 3, for: ids,
                                                        offsets: [0], durations: [10]))
        XCTAssertEqual(project.lines.count, 3)
        let merged = try XCTUnwrap(project.lines.first { $0.id == first.id })
        XCTAssertEqual(merged.text, "輕點角落的波形按鈕來開啟語音追蹤")
        XCTAssertEqual(merged.status, .matched)
        XCTAssertEqual(snapshot.patch.time, 2.9, accuracy: accuracy)
        XCTAssertEqual(project.clips.map(\.file), ["a.mov", "patch-2.mov", "a.mov"])
        // 沒剪、沒聲音、沒字幕，只補錄過也要重做成品，不能直接存原片。
        XCTAssertTrue(ExportPlan.hasWork(project, captions: true))

        project.undoPatch(snapshot)
        XCTAssertEqual(project.lines.count, 4)
        XCTAssertEqual(project.clips.count, 1)
        XCTAssertFalse(ExportPlan.hasWork(project, captions: true))
    }

    private func missing(_ parts: [(text: String, heard: Bool)]) -> [String] {
        DemoProject.report(parts).issues.filter { $0.kind == .missing }.map { CaptionProject.patchKey($0.script) }
    }

    /// 三段只錄到中間：前後各一處，各自把那一段連著漏掉的句子併在一起。
    func testOnlyMiddleRecordedGivesTwoPatches() {
        let found = missing([
            ("早上起床先不要看手機", false), ("先想今天最重要的事", false),
            ("把它寫在紙上放在桌子旁邊", true), ("中間有人找你先記下來", true),
            ("書裡的例子我最喜歡這個", false), ("下次再聊後半段的內容", false)
        ])
        XCTAssertEqual(found, ["早上起床先不要看手機先想今天最重要的事", "書裡的例子我最喜歡這個下次再聊後半段的內容"])
    }

    /// 中間隔著一句有講到的就斷開；連著漏的不管在哪一段都併成一處。
    func testSpokenLineSplitsPatches() {
        XCTAssertEqual(missing(DemoProject.fiveMisses).count, 5)
        let joined = missing([
            ("早上起床先不要看手機", false), ("先想今天最重要的事", false),
            ("把它寫在紙上放在桌子旁邊", true), ("中間有人找你先記下來", true)
        ])
        XCTAssertEqual(joined, ["早上起床先不要看手機先想今天最重要的事"])
    }

    func testProgressJumpsToNextOpenPlace() {
        func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name).mov") }
        var progress = PatchProgress(count: 3)
        XCTAssertNil(progress.keep(url("a")))
        XCTAssertEqual(progress.index, 1)
        progress.step(1)
        XCTAssertNil(progress.keep(url("c")))
        // 後面沒有了，回到中間還沒錄的。
        XCTAssertEqual(progress.index, 1)
        progress.step(-5)
        XCTAssertEqual(progress.index, 0)
        // 重錄換掉：回舊的檔，跳到還沒錄的。
        XCTAssertEqual(progress.keep(url("a2")), url("a"))
        XCTAssertEqual(progress.index, 1)
        XCTAssertFalse(progress.isAllKept)
        XCTAssertNil(progress.keep(url("b")))
        XCTAssertTrue(progress.isAllKept)
    }

    /// 剪一剪頁：連著漏的併成一處，有講到的句子把它們隔開。
    func testMissingGroupsJoinNeighbours() {
        var project = sample().project
        let first = line("第一句", 0, 0.2, .missing)
        let second = line("第二句", 0.2, 0.4, .missing)
        project.lines.insert(contentsOf: [first, second], at: 0)
        XCTAssertEqual(project.missingGroups.map { $0.map(\.text) }, [["第一句", "第二句"], ["來開啟語音追蹤"]])
    }

    /// 一次補兩處，再從最後一處往回退兩次，回到原樣。
    func testTwoPatchesUndoOneByOne() throws {
        var project = sample().project
        let extra = line("大家好", 0, 0.2, .missing)
        project.lines.insert(extra, at: 0)
        let original = project
        let groups: [[UUID]] = project.missingGroups.map { $0.map(\.id) }
        XCTAssertEqual(groups.count, 2)
        let first = try XCTUnwrap(project.applyPatch(file: "patch-0.mov", length: 1, for: groups[0],
                                                     offsets: [0, 5], durations: [5, 5]))
        let middle = project
        let second = try XCTUnwrap(project.applyPatch(file: "patch-1.mov", length: 2, for: groups[1],
                                                      offsets: [0, 1, 6], durations: [1, 5, 5]))
        XCTAssertTrue(project.missingLines.isEmpty)
        XCTAssertEqual(project.duration, 13, accuracy: accuracy)
        project.undoPatch(second)
        XCTAssertEqual(project.lines, middle.lines)
        XCTAssertEqual(project.clips, middle.clips)
        project.undoPatch(first)
        XCTAssertEqual(project.lines, original.lines)
        XCTAssertEqual(project.clips, original.clips)
    }

    /// 漏講一大段：補一次，字幕還是一句一句，不會變成一句塞滿畫面。
    func testLongPatchKeepsSeparateLines() throws {
        var project = CaptionProject(isLandscape: false, duration: 10, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "")
        ])
        let texts = ["唸錯了不用重來同一句", "再唸一次就好講壞的那次", "之後可以剪掉"]
        let missing = texts.enumerated().map { index, text in
            line(text, 2 + Double(index) * 0.5, 2.5 + Double(index) * 0.5, .missing)
        }
        project.lines = [line("開頭", 0.2, 1.8)] + missing + [line("結尾", 4, 5)]
        let original = project
        let snapshot = try XCTUnwrap(project.applyPatch(file: "patch-3.mov", length: 9, for: missing.map(\.id),
                                                        offsets: [0], durations: [10]))
        XCTAssertEqual(project.lines.map(\.text), ["開頭"] + texts + ["結尾"])
        XCTAssertTrue(project.missingLines.isEmpty)
        let patched = Array(project.lines[1...3])
        for (index, item) in patched.enumerated() {
            XCTAssertEqual(item.id, missing[index].id)
            XCTAssertFalse(item.isHidden)
            XCTAssertLessThan(item.start, item.end)
            if index > 0 { XCTAssertEqual(item.start, patched[index - 1].end, accuracy: accuracy) }
        }
        XCTAssertGreaterThanOrEqual(patched[0].start, snapshot.patch.time)
        XCTAssertLessThanOrEqual(patched[2].end, snapshot.patch.time + 9)
        // 檢查小卡還是對得到這一處。
        XCTAssertNotNil(project.patch(for: texts.joined()))
        project.undoPatch(snapshot)
        XCTAssertEqual(project.lines, original.lines)
    }

    /// 補錄過的專案比影片檔長，認專案要扣掉補錄的部分。
    func testUnpatchedDurationIgnoresPatches() throws {
        let made = sample()
        var project = made.project
        XCTAssertEqual(project.unpatchedDuration, 10, accuracy: accuracy)
        _ = try XCTUnwrap(project.applyPatch(file: "patch-1.mov", length: 2, for: [made.missing.id],
                                             offsets: [0, 5], durations: [5, 5]))
        XCTAssertEqual(project.duration, 12, accuracy: accuracy)
        XCTAssertEqual(project.unpatchedDuration, 10, accuracy: accuracy)
    }

    func testLaterPatchMovesEarlierRecord() throws {
        let made = sample()
        var project = made.project
        let missing = made.missing
        _ = try XCTUnwrap(project.applyPatch(file: "patch-1.mov", length: 2, for: [missing.id],
                                             offsets: [0, 5], durations: [5, 5]))
        // 開頭前面再補一句：已經補好的那段跟著往後挪。
        let extra = line("大家好", 0, 0.2, .missing)
        project.lines.insert(extra, at: 0)
        _ = try XCTUnwrap(project.applyPatch(file: "patch-0.mov", length: 1, for: [extra.id],
                                             offsets: [0, 2.5, 4.5, 7], durations: [2.5, 2, 2.5, 5]))
        // 「開頭」前面只有 0.25 秒沒講話，切開會太短（接片時變回整段），新的一段直接插在最前面。
        let moved = try XCTUnwrap(project.patches.first { $0.file == "patch-1.mov" })
        XCTAssertEqual(moved.time, 3.5, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(project.patches.first).time, 0, accuracy: accuracy)
        XCTAssertEqual(project.patches.map(\.file), ["patch-0.mov", "patch-1.mov"])
    }

    func testHiddenLinesDoNotBlockBurning() {
        var hidden = line("漏講", 1, 2, .missing)
        XCTAssertTrue(hidden.isHidden)
        XCTAssertFalse(hidden.blocksBurning)
        hidden.isHidden = false
        XCTAssertTrue(hidden.blocksBurning)
    }
}
