import XCTest
@testable import BroccoliCam

/// 12-23 這一批：字幕檔的字和時間、補錄復原、提詞下面那排鍵的位置、素材頁打開專案、支援對話的草稿。
final class Fixes1223Tests: XCTestCase {
    private let accuracy = 1e-6

    private func line(_ text: String, _ start: Double, _ end: Double, _ status: CaptionStatus = .matched,
                      confirmed: Bool = true, hidden: Bool = false) -> CaptionLine {
        CaptionLine(text: text, scriptText: text, start: start, end: end, status: status,
                    isHidden: hidden, isConfirmed: confirmed)
    }

    private func project(_ lines: [CaptionLine], cuts: [CaptionCut] = [], wants: Bool = true) -> CaptionProject {
        var made = CaptionProject(isLandscape: false, duration: 30, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "稿子")
        ])
        made.lines = lines
        made.cuts = cuts
        made.wantsCaptions = wants
        return made
    }

    // MARK: - 字幕檔

    func testSubtitleFileFollowsTheCut() {
        let made = project([line("開頭", 1, 3), line("剪掉的", 5, 7), line("改過的字", 10, 12),
                            line("藏起來的", 14, 15, hidden: true)],
                           cuts: [CaptionCut(start: 4, end: 8, reason: .manual)])
        XCTAssertEqual(CaptionBridge.srt(made),
                       "1\n00:00:01,000 --> 00:00:03,000\n開頭\n\n2\n00:00:06,000 --> 00:00:08,000\n改過的字\n\n")
        let lines = SubtitleMaker.lines(for: made)
        XCTAssertEqual(lines.map(\.text), ["開頭", "改過的字"])
        XCTAssertEqual(lines[1].start, 6, accuracy: accuracy)
    }

    func testSubtitleFileWithoutCutsKeepsTimes() {
        let made = project([line("開頭", 1, 3), line("接著", 10, 12)])
        XCTAssertEqual(SubtitleMaker.lines(for: made).map(\.start), [1, 10])
    }

    /// 沒進過校對頁的，沒辨識到而先藏著的句子要放回來；漏講的照樣不寫。進過的照頁面上的寫。
    func testUnseenHiddenLinesComeBack() {
        let lines = [line("開頭", 1, 3), line("沒辨識到", 4, 6, .unrecognized, confirmed: false, hidden: true),
                     line("漏講", 6, 7, .missing, confirmed: false, hidden: true), line("接著", 10, 12)]
        XCTAssertEqual(SubtitleMaker.lines(for: project(lines, wants: false)).map(\.text), ["開頭", "沒辨識到", "接著"])
        XCTAssertEqual(SubtitleMaker.lines(for: project(lines)).map(\.text), ["開頭", "接著"])
    }

    func testWhichProjectsCanBeWrittenDirectly() {
        XCTAssertFalse(SubtitleMaker.canUse(project([], wants: true)))
        let guessed = [line("沒聽到", 1, 3, .unrecognized, confirmed: false)]
        XCTAssertFalse(SubtitleMaker.canUse(project(guessed, wants: false)), "整支沒聽到的重新聽一次")
        XCTAssertTrue(SubtitleMaker.canUse(project(guessed)), "看過的就照看過的寫")
        XCTAssertTrue(SubtitleMaker.canUse(project([line("開頭", 1, 3)], wants: false)))
    }

    /// 只剩剪掉的句子沒確認：不用確認，也能燒。
    func testCutLineNeedsNoCheck() {
        let made = project([line("留著", 1, 3), line("講壞的", 5, 7, .extra, confirmed: false)],
                           cuts: [CaptionCut(start: 4, end: 8, reason: .retake)])
        XCTAssertEqual(made.pendingCount, 0)
        XCTAssertTrue(made.canBurn)
        let gone = project([line("講壞的", 5, 7)], cuts: [CaptionCut(start: 4, end: 8, reason: .manual)])
        XCTAssertFalse(gone.canBurn, "句子全剪掉了就沒有字幕可燒")
    }

    // MARK: - 補錄復原

    func testUndoingPatchKeepsLaterEdits() throws {
        let missing = line("漏掉的", 4, 4.5, .missing, confirmed: false, hidden: true)
        var made = project([line("開頭", 1, 3), missing, line("接著", 6, 8)],
                           cuts: [CaptionCut(start: 10, end: 12, reason: .manual)])
        let before = made
        let snapshot = try XCTUnwrap(made.applyPatch(file: "patch.mov", length: 2, for: [missing.id],
                                                     offsets: [0], durations: [30]))
        let after: [CaptionLine] = made.lines
        let index = try XCTUnwrap(made.lines.firstIndex { $0.text == "接著" })
        made.lines[index].text = "接著改過"
        made.undoPatches([snapshot], after: after)
        XCTAssertEqual(made.clips, before.clips)
        XCTAssertEqual(made.cuts, before.cuts)
        XCTAssertEqual(made.duration, before.duration, accuracy: accuracy)
        XCTAssertFalse(made.isPatched)
        XCTAssertEqual(made.lines.map(\.text), ["開頭", "漏掉的", "接著改過"])
        XCTAssertEqual(made.lines[1].status, .missing)
        XCTAssertEqual(made.lines[2].start, 6, accuracy: accuracy)
    }

    func testUndoingTwoPatchesAtOnce() throws {
        let first = line("第一處", 4, 4.5, .missing, confirmed: false, hidden: true)
        let second = line("第二處", 12, 12.5, .missing, confirmed: false, hidden: true)
        var made = project([line("開頭", 1, 3), first, line("中間", 6, 8), second, line("最後", 14, 16)])
        let before = made
        let one = try XCTUnwrap(made.applyPatch(file: "p.mov", range: 0...2, length: 2, for: [first.id],
                                                offsets: [0], durations: [30]))
        let offsets: [Double] = [0, one.patch.time, one.patch.time + 2]
        let durations: [Double] = [one.patch.time, 2, 30 - one.patch.time]
        let two = try XCTUnwrap(made.applyPatch(file: "p.mov", range: 2...5, length: 3, for: [second.id],
                                                offsets: offsets, durations: durations))
        made.undoPatches([one, two], after: made.lines)
        XCTAssertEqual(made.lines, before.lines)
        XCTAssertEqual(made.clips, before.clips)
        XCTAssertTrue(made.patches.isEmpty)
    }

    // MARK: - 提詞下面那排鍵

    /// 不管框拉到哪、控制列蓋掉多少，那排鍵都要在看得到的範圍裡。
    func testPromptKeysNeverHidden() {
        let preview = CGSize(width: 380, height: 640)
        for reserved: CGFloat in [0, 170] {
            for top in stride(from: CGFloat(8), through: 420, by: 20) {
                for height in stride(from: CGFloat(80), through: 490, by: 40) {
                    let prompt = PromptFrame.constrain(CGRect(x: 30, y: top, width: 320, height: height),
                                                       in: preview, listener: false)
                    let bar = PromptFrame.toolbarFrame(below: prompt, in: preview, reserved: reserved)
                    XCTAssertLessThanOrEqual(bar.maxY, preview.height - reserved, "那排鍵被蓋住：\(prompt)")
                    XCTAssertGreaterThanOrEqual(bar.minY, 0, "\(prompt)")
                }
            }
        }
    }

    /// 框拉到最低也不被下面那一疊和右邊那排鍵蓋住；碰不到鍵的位置照原樣。
    func testPromptStaysClearOfKeys() {
        let preview = CGSize(width: 390, height: 763)
        let keys = PromptObstacles(controls: 260, railTop: 320)
        for listener in [false, true] {
            for top in stride(from: CGFloat(8), through: 700, by: 20) {
                for width: CGFloat in [160, 328, 378] {
                    let rect = PromptFrame.constrain(CGRect(x: 31, y: top, width: width, height: 200),
                                                     in: preview, listener: listener, avoiding: keys)
                    XCTAssertLessThanOrEqual(rect.maxY, preview.height - keys.controls, "壓到分段列：\(rect)")
                    XCTAssertGreaterThanOrEqual(rect.minX, PromptFrame.edge, "\(rect)")
                    if rect.maxY > keys.railTop {
                        XCTAssertLessThanOrEqual(rect.maxX, preview.width - PromptFrame.railWidth, "壓到右邊那排：\(rect)")
                    }
                    if listener {
                        XCTAssertEqual(rect.midX, preview.width / 2, accuracy: 0.01, "有人聽時沒有置中")
                    }
                    // 再收一次不能又移動，拖完放開才不會跳。
                    let again = PromptFrame.constrain(rect, in: preview, listener: listener, avoiding: keys)
                    XCTAssertEqual(again.minX, rect.minX, accuracy: 0.01)
                    XCTAssertEqual(again.width, rect.width, accuracy: 0.01)
                    XCTAssertEqual(again.minY, rect.minY, accuracy: 0.01)
                }
            }
        }
        let high = CGRect(x: 31, y: 8, width: 328, height: 244)
        XCTAssertEqual(PromptFrame.constrain(high, in: preview, listener: false, avoiding: keys), high)
        // 鍵高到幾乎沒地方，還是留得下最小的框。
        let tight = PromptFrame.constrain(high, in: preview, listener: false,
                                          avoiding: PromptObstacles(controls: 740, railTop: 0))
        XCTAssertGreaterThanOrEqual(tight.height, PromptFrame.minimumSize(in: preview).height - 0.01)
        XCTAssertEqual(tight.minY, PromptFrame.topInset, accuracy: 0.01)
    }

    // MARK: - 素材頁打開專案

    func testMaterialsOpensProjectAsVideo() throws {
        let single = try XCTUnwrap(FinishModel.video(for: project([line("開頭", 1, 3)])))
        XCTAssertNotNil(single.projectID)
        XCTAssertEqual(single.url.lastPathComponent, "a.mov")
        XCTAssertTrue(single.parts.isEmpty, "整支一段的不用接")

        var many = project([line("開頭", 1, 3)])
        many.originClips = [CaptionClip(file: "a.mov", start: nil, end: nil, script: "一"),
                            CaptionClip(file: "b.mov", start: 1, end: 6, script: "二")]
        let joined = try XCTUnwrap(FinishModel.video(for: many))
        XCTAssertEqual(joined.parts.map(\.url.lastPathComponent), ["a.mov", "b.mov"], "補錄過的用補錄前的片段")
        XCTAssertEqual(joined.parts.last?.start, 1)

        many.originClips = nil
        many.clips = []
        XCTAssertNil(FinishModel.video(for: many))
    }

    // MARK: - 支援對話草稿

    func testSupportDraftIsKeptPerTicket() throws {
        let suite = "Fixes1223Tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let box = SupportChatDraftBox(appSlug: "test", defaults: defaults)
        box.save("新的問題", for: nil)
        box.save("補充一句", for: "ticket-2")
        XCTAssertEqual(box.text(for: nil), "新的問題")
        XCTAssertEqual(box.text(for: "ticket-2"), "補充一句")
        XCTAssertEqual(box.text(for: "ticket-3"), "")
        box.save("  \n", for: nil)
        XCTAssertEqual(box.text(for: nil), "")
        XCTAssertEqual(box.text(for: "ticket-2"), "補充一句")
    }

    func testUnsentMessagesStayInDraft() {
        XCTAssertEqual(SupportChatDraftBox.pending(outgoing: ["沒送出去"], draft: "還在打"), "沒送出去\n還在打")
        XCTAssertEqual(SupportChatDraftBox.pending(outgoing: [""], draft: "還在打"), "還在打")
        XCTAssertEqual(SupportChatDraftBox.pending(outgoing: [], draft: ""), "")
    }
}
