import XCTest
@testable import BroccoliCam

/// 一次補錄：一支錄完好幾處，照聽到的字切開（PatchSplit），再把同一個檔插成好幾段。都是純計算。
final class PatchSplitTests: XCTestCase {
    private let accuracy = 1e-6
    private let first = "早上起床先不要看手機"
    private let second = "中間有人找你先記下來"
    private let third = "做了一個禮拜之後變快了"

    /// 照唸的順序編聽到的字：每個字 0.2 秒、句子之間停 gap 秒。回聽到的字和每一句的起訖。
    private func speak(_ said: [String], gap: Double = 0.6, pace: Double = 0.2, from: Double = 0)
        -> (hearing: TakeHearing, spans: [ClosedRange<Double>]) {
        var words: [CaptionWord] = []
        var spans: [ClosedRange<Double>] = []
        var cursor: Double = from + 0.5
        for text in said {
            let start: Double = cursor
            for character in text {
                words.append(CaptionWord(text: String(character), start: cursor, end: cursor + pace))
                cursor += pace
            }
            spans.append(start...cursor)
            cursor += gap
        }
        let hearing = TakeHearing(words: words, failed: [], engine: "測試", onDevice: true, fileLength: cursor,
                                  from: from, to: cursor)
        return (hearing, spans)
    }

    private func split(_ scripts: [String], _ hearing: TakeHearing) -> [ClosedRange<Double>?] {
        PatchSplit.ranges(scripts: scripts, hearing: hearing, maxChars: 12)
    }

    /// range 蓋住 span，前後留的空不超過設定，也夠長、沒有跑出檔案。
    private func check(_ range: ClosedRange<Double>?, covers span: ClosedRange<Double>, in hearing: TakeHearing,
                       line: UInt = #line) throws {
        let range = try XCTUnwrap(range, line: line)
        XCTAssertLessThanOrEqual(range.lowerBound, span.lowerBound + 0.01, line: line)
        XCTAssertGreaterThanOrEqual(range.upperBound, span.upperBound - 0.01, line: line)
        XCTAssertGreaterThanOrEqual(range.lowerBound, span.lowerBound - PatchSplit.lead - 0.01, line: line)
        XCTAssertLessThanOrEqual(range.upperBound, span.upperBound + PatchSplit.tail + 0.01, line: line)
        XCTAssertGreaterThanOrEqual(range.upperBound - range.lowerBound, 0.59, line: line)
        XCTAssertGreaterThanOrEqual(range.lowerBound, hearing.from - 0.002, line: line)
        XCTAssertLessThanOrEqual(range.upperBound, hearing.to + 0.002, line: line)
    }

    // MARK: - 切段

    func testThreePlacesAllHeard() throws {
        let said = speak([first, second, third])
        let ranges = split([first, second, third], said.hearing)
        XCTAssertEqual(ranges.count, 3)
        for index in 0..<3 { try check(ranges[index], covers: said.spans[index], in: said.hearing) }
        // 前後留的空不會跨到隔壁。
        let whole = ranges.compactMap { $0 }
        XCTAssertLessThanOrEqual(whole[0].upperBound, whole[1].lowerBound + accuracy)
        XCTAssertLessThanOrEqual(whole[1].upperBound, whole[2].lowerBound + accuracy)
    }

    /// 一口氣唸完、中間幾乎沒停，也不能切到隔壁的字。
    func testNoPauseStillStaysInside() throws {
        let said = speak([first, second, third], gap: 0.1)
        let whole = split([first, second, third], said.hearing).compactMap { $0 }
        XCTAssertEqual(whole.count, 3)
        for index in 0..<2 {
            XCTAssertLessThanOrEqual(whole[index].upperBound, said.spans[index + 1].lowerBound + accuracy)
            XCTAssertGreaterThanOrEqual(whole[index + 1].lowerBound, said.spans[index].upperBound - accuracy)
        }
    }

    /// 聽的是檔案中間一段時，回來的是檔案自己的秒數。
    func testTimesAreFileTimes() throws {
        let said = speak([first, second], from: 3)
        let ranges = split([first, second], said.hearing)
        try check(ranges[0], covers: said.spans[0], in: said.hearing)
        try check(ranges[1], covers: said.spans[1], in: said.hearing)
    }

    func testMissedPlaceIsNil() throws {
        let said = speak([first, third])
        let ranges = split([first, second, third], said.hearing)
        try check(ranges[0], covers: said.spans[0], in: said.hearing)
        XCTAssertNil(ranges[1])
        try check(ranges[2], covers: said.spans[1], in: said.hearing)
    }

    /// 每處兩句：兩句都唸了才算，範圍從第一句蓋到第二句；只唸一句的不算。
    func testTwoLinesPerPlace() throws {
        let scripts = ["早上起床先不要看手機\n先想今天最重要的事", "書裡的例子我最喜歡這個\n下次再聊後半段的內容"]
        let lines = scripts.flatMap { $0.components(separatedBy: "\n") }
        let said = speak(lines)
        let both = split(scripts, said.hearing)
        try check(both[0], covers: said.spans[0].lowerBound...said.spans[1].upperBound, in: said.hearing)
        try check(both[1], covers: said.spans[2].lowerBound...said.spans[3].upperBound, in: said.hearing)

        let half = speak([lines[0], lines[1], lines[2]])
        let ranges = split(scripts, half.hearing)
        XCTAssertNotNil(ranges[0])
        XCTAssertNil(ranges[1])
    }

    /// 一處唸了兩次：用後面那次，前面唸的那次不能帶進來。
    func testSaidTwiceUsesLaterOne() throws {
        let said = speak([first, second, second, third])
        let ranges = split([first, second, third], said.hearing)
        try check(ranges[0], covers: said.spans[0], in: said.hearing)
        try check(ranges[1], covers: said.spans[2], in: said.hearing)
        try check(ranges[2], covers: said.spans[3], in: said.hearing)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(ranges[1]).lowerBound, said.spans[1].upperBound)
    }

    /// 太短的往兩邊擴到夠長；被夾在中間擴不開的當沒聽到。
    func testShortPlaceGrowsOrIsDropped() throws {
        let roomy = speak([first, "對啊", third], gap: 1, pace: 0.05)
        let grown = try XCTUnwrap(split([first, "對啊", third], roomy.hearing)[1])
        XCTAssertGreaterThanOrEqual(grown.upperBound - grown.lowerBound, 0.59)
        XCTAssertLessThanOrEqual(grown.lowerBound, roomy.spans[1].lowerBound)
        XCTAssertGreaterThanOrEqual(grown.upperBound, roomy.spans[1].upperBound)

        let tight = speak([first, "對啊", third], gap: 0.04, pace: 0.05)
        XCTAssertNil(split([first, "對啊", third], tight.hearing)[1])
    }

    func testNothingHeard() {
        let silent = TakeHearing(words: [], failed: [], engine: "測試", onDevice: true, fileLength: 8, from: 0, to: 8)
        XCTAssertEqual(split([first, second, third], silent), [nil, nil, nil])
        let other = speak(["今天天氣真好出去走走", "晚餐想吃牛肉麵"])
        XCTAssertEqual(split([first, second, third], other.hearing), [nil, nil, nil])
    }

    /// 錄的時候唸到第幾處。
    func testPlaceAtOffset() {
        let scripts = ["早安", "午安", "晚安"]
        XCTAssertEqual(PatchSplit.starts(of: scripts), [0, 3, 6])
        XCTAssertEqual(PatchSplit.place(at: 0, in: scripts), 0)
        XCTAssertEqual(PatchSplit.place(at: 1, in: scripts), 0)
        XCTAssertEqual(PatchSplit.place(at: 3, in: scripts), 1)
        XCTAssertEqual(PatchSplit.place(at: 7, in: scripts), 2)
        XCTAssertEqual(PatchSplit.place(at: 8, in: scripts), 3)
    }

    // MARK: - 同一個檔插成好幾段

    private func line(_ text: String, _ start: Double, _ end: Double,
                      _ status: CaptionStatus = .matched) -> CaptionLine {
        CaptionLine(text: text, scriptText: text, heardText: status == .missing ? nil : text,
                    start: start, end: end, status: status, isHidden: status == .missing)
    }

    /// 照接片的規則排時間軸（VideoStitcher.composition）：裁完不到 0.5 秒的整段保留。lengths 是每個檔多長。
    private func layout(_ project: CaptionProject, _ lengths: [String: Double]) throws
        -> (offsets: [Double], durations: [Double], total: Double) {
        var offsets: [Double] = []
        var durations: [Double] = []
        var cursor: Double = 0
        for clip in project.clips {
            let whole: Double = try XCTUnwrap(lengths[clip.file])
            let start: Double = max(0, clip.start ?? 0)
            let end: Double = min(whole, clip.end ?? whole)
            let kept: Double = end - start < 0.5 ? whole : end - start
            offsets.append(cursor)
            durations.append(kept)
            cursor += kept
        }
        return (offsets, durations, cursor)
    }

    private func insert(_ groups: [[CaptionLine]], _ ranges: [ClosedRange<Double>], into project: inout CaptionProject,
                        lengths: [String: Double]) throws -> [PatchSnapshot] {
        var snapshots: [PatchSnapshot] = []
        for (group, range) in zip(groups, ranges) {
            let now = try layout(project, lengths)
            let made = project.applyPatch(file: "one.mov", range: range, length: range.upperBound - range.lowerBound,
                                          for: group.map(\.id), offsets: now.offsets, durations: now.durations)
            snapshots.append(try XCTUnwrap(made))
        }
        return snapshots
    }

    private func sample() -> CaptionProject {
        var project = CaptionProject(isLandscape: false, duration: 12, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "")
        ])
        project.lines = [
            line("大家好", 0.6, 1.8), line(first, 1.9, 2.1, .missing), line("第二句講了", 2.4, 4.4),
            line(second, 4.5, 4.7, .missing), line("第三句講了", 5, 7), line(third, 7.1, 7.3, .missing),
            line("最後一句", 8, 11)
        ]
        return project
    }

    func testOneFileFillsThreePlacesAndUndoes() throws {
        var project = sample()
        let original = project
        let lengths: [String: Double] = ["a.mov": 12, "one.mov": 9]
        let ranges: [ClosedRange<Double>] = [0.25...2.75, 2.85...5.35, 5.5...8.2]
        let snapshots = try insert(project.missingGroups, ranges, into: &project, lengths: lengths)

        // 片段：同一個檔出現三次，各用自己那一段。
        XCTAssertEqual(project.clips.map(\.file),
                       ["a.mov", "one.mov", "a.mov", "one.mov", "a.mov", "one.mov", "a.mov"])
        let used = project.clips.filter { $0.file == "one.mov" }
        for (clip, range) in zip(used, ranges) {
            XCTAssertEqual(try XCTUnwrap(clip.start), range.lowerBound, accuracy: accuracy)
            XCTAssertEqual(try XCTUnwrap(clip.end), range.upperBound, accuracy: accuracy)
        }
        // 總長和真的接出來的一樣，每一段補錄都落在自己那個片段上。
        let added: Double = ranges.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        let now = try layout(project, lengths)
        XCTAssertEqual(project.duration, 12 + added, accuracy: accuracy)
        XCTAssertEqual(now.total, project.duration, accuracy: accuracy)
        XCTAssertEqual(project.unpatchedDuration, 12, accuracy: accuracy)
        let places: [Int] = project.clips.indices.filter { project.clips[$0].file == "one.mov" }
        for (place, patch) in zip(places, project.patches) {
            XCTAssertEqual(now.offsets[place], patch.time, accuracy: accuracy)
            XCTAssertEqual(now.durations[place], patch.length, accuracy: accuracy)
            let patched = try XCTUnwrap(project.lines.first { $0.id == patch.lineID })
            XCTAssertGreaterThanOrEqual(patched.start, patch.time)
            XCTAssertLessThanOrEqual(patched.end, patch.time + patch.length)
        }
        XCTAssertEqual(project.patches.map(\.script), [first, second, third])
        XCTAssertTrue(project.missingLines.isEmpty)
        XCTAssertEqual(project.lines.map(\.text), original.lines.map(\.text))
        XCTAssertEqual(try XCTUnwrap(project.lines.last).start, 8 + added, accuracy: accuracy)

        // 從最後一處往回退，還有別處在用的時候檔案不能刪。
        project.undoPatch(snapshots[2])
        XCTAssertEqual(project.patches.map(\.script), [first, second])
        XCTAssertTrue(project.usesFile("one.mov"))
        project.undoPatch(snapshots[1])
        XCTAssertTrue(project.usesFile("one.mov"))
        project.undoPatch(snapshots[0])
        XCTAssertFalse(project.usesFile("one.mov"))
        XCTAssertEqual(project.clips, original.clips)
        XCTAssertEqual(project.lines, original.lines)
        XCTAssertEqual(project.duration, original.duration, accuracy: accuracy)
        XCTAssertFalse(project.isPatched)
    }

    /// 漏的是開頭第一句，人 0.5 秒就開始講下一句：開頭那一小截不能切開，切開接片時會變回整支。
    func testPatchNearClipEdgeKeepsTimelineRight() throws {
        var project = CaptionProject(isLandscape: false, duration: 10, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "")
        ])
        let opening = line("大家好", 0, 0.2, .missing)
        let ending = line("下次見", 9.7, 9.8, .missing)
        project.lines = [opening, line("今天講這個", 0.5, 4), line("就到這裡", 5, 9.6), ending]
        let lengths: [String: Double] = ["a.mov": 10, "one.mov": 6]
        _ = try insert([[opening], [ending]], [0.2...2.2, 3...5], into: &project, lengths: lengths)
        XCTAssertEqual(try layout(project, lengths).total, project.duration, accuracy: accuracy)
        XCTAssertEqual(project.duration, 14, accuracy: accuracy)
        // 開頭、結尾都沒切：一支原片前後各接一段。
        XCTAssertEqual(project.clips.map(\.file), ["one.mov", "a.mov", "one.mov"])
        XCTAssertEqual(try XCTUnwrap(project.lines.first { $0.text == "今天講這個" }).start, 2.5, accuracy: accuracy)
    }

    /// 兩處漏講中間只夾著一句很短的：夾著的那一小段也不能短到變回整支。
    func testShortPieceBetweenPatches() throws {
        var project = CaptionProject(isLandscape: false, duration: 10, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "")
        ])
        let one = line(first, 2, 2.1, .missing)
        let two = line(second, 2.35, 2.4, .missing)
        project.lines = [line("開頭", 0.5, 2), one, line("對", 2.1, 2.3), two, line("接著講", 2.5, 9)]
        let lengths: [String: Double] = ["a.mov": 10, "one.mov": 6]
        _ = try insert([[one], [two]], [0.2...2.2, 3...5], into: &project, lengths: lengths)
        XCTAssertEqual(try layout(project, lengths).total, project.duration, accuracy: accuracy)
        XCTAssertEqual(project.lines.map(\.text), ["開頭", first, "對", second, "接著講"])
    }
}
