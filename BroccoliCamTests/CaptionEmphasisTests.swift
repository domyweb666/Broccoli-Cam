import CoreGraphics
import XCTest
@testable import BroccoliCam

/// 重點字放大（CaptionEmphasis）：每句挑哪個詞、自己選的怎麼存、畫出來會不會超出字幕框。
/// 斷詞用系統的 NLTokenizer，例句挑斷法不會有爭議的詞（字幕、手機、咖啡、時間）。
final class CaptionEmphasisTests: XCTestCase {
    private func pick(_ text: String, _ keywords: [String: Int] = [:]) -> String? {
        CaptionEmphasis.autoPick(in: text, keywords: keywords)
    }

    // MARK: - 數字與數量詞

    func testArabicNumberWithUnit() {
        XCTAssertEqual(pick("今天教你 3 個技巧"), "3 個")
        XCTAssertEqual(pick("轉換率提高了 50%"), "50%")
        XCTAssertEqual(pick("我已經拍了 2024 年的最後一支"), "2024 年")
    }

    func testOrdinal() {
        XCTAssertEqual(pick("第一步先打開相機"), "第一步")
        XCTAssertEqual(pick("這是第 3 名的作品"), "第 3 名")
    }

    func testChineseQuantity() {
        XCTAssertEqual(pick("接下來的兩個小時只做這件事"), "兩個小時")
        XCTAssertEqual(pick("但做了一個禮拜之後"), "一個禮拜")
        XCTAssertEqual(pick("百分之三十的人會放棄"), "百分之三十")
        XCTAssertEqual(pick("八成的新手都卡在這裡"), "八成")
        XCTAssertEqual(pick("十幾個人一起看"), "十幾個")
    }

    func testCommonOnesAreNotNumbers() {
        // 單獨的「一」加量詞、「幾個」、「萬一」「十分」都不算。
        XCTAssertNil(pick("我等一下再跟你說"))
        XCTAssertNil(pick("一個人也可以拍"))
        XCTAssertNil(pick("萬一下雨怎麼辦"))
        XCTAssertNil(pick("這件事十分重要"))
        XCTAssertNil(pick("找幾個朋友幫忙"))
    }

    func testSeveralNumbersTakesTheFirst() {
        XCTAssertEqual(CaptionEmphasis.numberWords(in: "早上 7 點起床，跑 5 公里"), ["7 點", "5 公里"])
        XCTAssertEqual(pick("早上 7 點起床，跑 5 公里"), "7 點")
    }

    func testNumberBeatsRepeatedWord() {
        XCTAssertEqual(pick("這支手機用了 3 年", ["手機": 4]), "3 年")
    }

    // MARK: - 重複的詞

    func testRepeatedWordInCaptions() {
        let keywords = CaptionEmphasis.keywords(script: "", captions: ["字幕要放在下面", "字幕太小看不清楚", "記得開字幕"])
        XCTAssertEqual(keywords["字幕"], 3)
        XCTAssertEqual(pick("字幕太小看不清楚", keywords), "字幕")
    }

    func testRepeatedWordInScript() {
        let keywords = CaptionEmphasis.keywords(script: "早上先喝咖啡\n咖啡要喝熱的", captions: ["早上先喝咖啡"])
        XCTAssertEqual(keywords["咖啡"], 2)
        XCTAssertEqual(pick("早上先喝咖啡", keywords), "咖啡")
    }

    func testScriptAndCaptionsAreCountedSeparately() {
        // 字幕照稿子唸，同一個詞各出現一次，不算重複。
        let keywords = CaptionEmphasis.keywords(script: "早上先喝咖啡", captions: ["早上先喝咖啡"])
        XCTAssertNil(keywords["咖啡"])
        XCTAssertNil(pick("早上先喝咖啡", keywords))
    }

    func testPronounsAndFillersAreSkippedEvenWhenRepeated() {
        let keywords = CaptionEmphasis.keywords(script: "", captions: ["我們然後就是說", "我們然後就是說", "然後我們"])
        XCTAssertNil(keywords["我們"])
        XCTAssertNil(keywords["然後"])
        XCTAssertNil(pick("然後我們", keywords))
    }

    func testNothingToEmphasize() {
        XCTAssertNil(pick("謝謝你聽到最後"))
        XCTAssertNil(pick(""))
        XCTAssertNil(pick("   "))
    }

    func testWholeLineIsNotEmphasized() {
        XCTAssertNil(pick("時間", ["時間": 3]))
        XCTAssertNil(pick("50%"))
    }

    func testContentWordRules() {
        XCTAssertTrue(CaptionEmphasis.isContentWord("時間"))
        XCTAssertTrue(CaptionEmphasis.isContentWord("iPhone"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("我們"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("然後"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("好了"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("這本"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("書"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("OK"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("a1"))
        XCTAssertFalse(CaptionEmphasis.isContentWord("兩個"))
    }

    // MARK: - 自己選的

    func testResolveManualPick() {
        let keywords: [String: Int] = ["手機": 3]
        XCTAssertEqual(CaptionEmphasis.resolve(text: "這支手機很好拍", pick: nil, keywords: keywords), "手機")
        XCTAssertNil(CaptionEmphasis.resolve(text: "這支手機很好拍", pick: "", keywords: keywords))
        XCTAssertEqual(CaptionEmphasis.resolve(text: "這支手機很好拍", pick: "好拍", keywords: keywords), "好拍")
        // 選的詞改字之後不在句子裡了，回到自動挑。
        XCTAssertEqual(CaptionEmphasis.resolve(text: "這支手機很好拍", pick: "相機", keywords: keywords), "手機")
    }

    func testChoicesPutNumbersFirst() {
        let choices = CaptionEmphasis.choices(in: "手機用了 3 年")
        XCTAssertEqual(choices.first, "3 年")
        XCTAssertTrue(choices.contains("手機"))
        XCTAssertEqual(Set(choices).count, choices.count)
    }

    // MARK: - 專案

    private func project(_ texts: [String], script: String = "") -> CaptionProject {
        var project = CaptionProject(isLandscape: false, duration: 60, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: script)
        ])
        project.lines = texts.enumerated().map { index, text in
            CaptionLine(text: text, start: Double(index * 3), end: Double(index * 3 + 2), status: .matched)
        }
        return project
    }

    func testProjectStampsEveryLine() {
        var made = project(["字幕要放在下面", "字幕太小看不清楚", "謝謝你聽到最後"])
        made.lines[2].emphasis = nil
        let stamped = made.withEmphasis(made.lines)
        XCTAssertEqual(stamped.map(\.emphasis), ["字幕", "字幕", ""])
        // 原本的句子不動（自己沒選過的還是 nil）。
        XCTAssertNil(made.lines[0].emphasis)
    }

    func testStyleOffStampsNothing() {
        var made = project(["今天教你 3 個技巧"])
        made.lines[0].emphasis = "技巧"
        made.style.emphasize = false
        XCTAssertEqual(made.withEmphasis(made.lines).map(\.emphasis), [""])
        XCTAssertNil(made.emphasisWord(of: made.lines[0]))
    }

    func testHiddenLinesDoNotCount() {
        var made = project(["字幕要放在下面", "字幕太小看不清楚"])
        made.lines[1].isHidden = true
        XCTAssertNil(made.emphasisWord(of: made.lines[0]))
    }

    func testOldProjectWithoutEmphasisReads() throws {
        let json = """
        {
          "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
          "createdAt": 786000000, "updatedAt": 786000100, "isLandscape": false, "duration": 10,
          "clips": [{"file": "a.mov", "script": ""}],
          "lines": [{"id": "11111111-2222-3333-4444-555555555555", "text": "今天教你 3 個技巧",
                     "start": 0.5, "end": 1.5, "status": "matched", "isHidden": false, "isConfirmed": true,
                     "words": []}],
          "style": {"look": "outline", "size": "medium", "position": "bottom"},
          "isBurnStale": false
        }
        """
        let loaded = try JSONDecoder().decode(CaptionProject.self, from: Data(json.utf8))
        XCTAssertNil(loaded.lines[0].emphasis)
        XCTAssertTrue(loaded.style.emphasize)
        XCTAssertEqual(loaded.emphasisWord(of: loaded.lines[0]), "3 個")
    }

    func testManualPickAndStyleSurviveSaving() throws {
        var made = project(["今天教你 3 個技巧", "謝謝你聽到最後"])
        made.lines[0].emphasis = "技巧"
        made.lines[1].emphasis = ""
        made.style.emphasize = false
        let loaded = try JSONDecoder().decode(CaptionProject.self, from: try JSONEncoder().encode(made))
        XCTAssertEqual(loaded.lines.map(\.emphasis), ["技巧", ""])
        XCTAssertFalse(loaded.style.emphasize)
    }

    func testExportLinesCarryEmphasisButSRTDoesNot() {
        var made = project(["今天教你 3 個技巧"])
        made.wantsCaptions = true
        XCTAssertEqual(ExportPlan.captionLines(made).map(\.emphasis), ["3 個"])
        XCTAssertTrue(SubtitleLines.srt(made.burnLines).contains("今天教你 3 個技巧"))
    }

    // MARK: - 畫

    func testEmphasisFitsInsideTheBox() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let style = CaptionStyle()
        let long = "今天教你 3 個技巧，讓你的影片看起來更專業也更好看"
        let marked = try XCTUnwrap(CaptionRenderer.preview(text: long, emphasis: "3 個", style: style, canvas: canvas))
        XCTAssertLessThanOrEqual(marked.block.width, marked.boxWidth + 1)
        XCTAssertGreaterThanOrEqual(marked.block.minX, 0)
        XCTAssertLessThanOrEqual(marked.block.maxX, canvas.width)
    }

    func testEmphasisMakesTheLineTaller() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let style = CaptionStyle()
        let plain = try XCTUnwrap(CaptionRenderer.preview(text: "今天教你 3 個技巧", style: style, canvas: canvas))
        let marked = try XCTUnwrap(CaptionRenderer.preview(text: "今天教你 3 個技巧", emphasis: "3 個",
                                                           style: style, canvas: canvas))
        XCTAssertGreaterThan(marked.block.height, plain.block.height + 5)
        XCTAssertGreaterThan(marked.block.width, plain.block.width)
        // 樣式關掉就跟沒放大一模一樣。
        var off = style
        off.emphasize = false
        let ignored = try XCTUnwrap(CaptionRenderer.preview(text: "今天教你 3 個技巧", emphasis: "3 個",
                                                            style: off, canvas: canvas))
        XCTAssertEqual(ignored.block, plain.block)
    }
}
