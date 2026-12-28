import AVFoundation
import CoreGraphics
import UIKit
import XCTest
@testable import BroccoliCam

/// 「畫面」：推近怎麼排、配圖跟標題的時間、舊專案讀不讀得進來、圖畫不畫得出來。
final class LookPlanTests: XCTestCase {
    private func line(_ text: String, _ start: Double, _ end: Double, emphasis: String? = nil, pushIn: Bool? = nil,
                      picture: LinePicture? = nil) -> CaptionLine {
        var made = CaptionLine(text: text, start: start, end: end, status: .matched, isConfirmed: true)
        made.emphasis = emphasis
        made.pushIn = pushIn
        made.picture = picture
        return made
    }

    // MARK: 推近

    func testSizeFlipsAtEverySeam() {
        let pushes = LookPlan.pushes(lines: [], seams: [3, 7, 9], duration: 12)
        XCTAssertEqual(pushes.map(\.start), [3, 9])
        XCTAssertEqual(pushes.map(\.end), [7, 12])
        XCTAssertTrue(pushes.allSatisfy { !$0.easesIn && !$0.easesOut }, "剪接點上要直接切，不能慢慢推")
    }

    func testKeywordLinePushesSlowlyAndRests() {
        let lines = [line("第一件事", 2, 4, emphasis: "第一件"), line("兩個重點", 5, 7, emphasis: "兩個"),
                     line("三個月", 10, 12, emphasis: "三個月")]
        let pushes = LookPlan.pushes(lines: lines, seams: [], duration: 15)
        XCTAssertEqual(pushes.map(\.start), [2, 10], "離上一次推近不到 5 秒的那句不推")
        XCTAssertTrue(pushes.allSatisfy { $0.easesIn && $0.easesOut })
    }

    func testUserChoiceWins() {
        let lines = [line("不要推", 3, 5, pushIn: false), line("要推", 8, 9, pushIn: true)]
        let pushes = LookPlan.pushes(lines: lines, seams: [3, 7], duration: 12)
        XCTAssertEqual(pushes.map(\.start), [5, 8])
        XCTAssertEqual(pushes.map(\.end), [7, 9])
    }

    func testScaleIsSmoothAndNeverBelowOne() {
        var plan = LookPlan()
        plan.pushes = [LookPlan.Push(start: 2, end: 4, easesIn: true, easesOut: false)]
        XCTAssertEqual(plan.scale(at: 1.9), 1)
        XCTAssertEqual(plan.scale(at: 2), 1, accuracy: 0.0001)
        XCTAssertEqual(plan.scale(at: 3), LookPlan.scale, accuracy: 0.0001)
        XCTAssertEqual(plan.scale(at: 3.99), LookPlan.scale, accuracy: 0.0001)
        XCTAssertEqual(plan.scale(at: 4), 1)
    }

    // MARK: 計畫

    private func project(_ lines: [CaptionLine], visuals: VisualSettings = VisualSettings(),
                         cuts: [CaptionCut] = []) -> CaptionProject {
        var made = CaptionProject(isLandscape: false, duration: 10,
                                  clips: [CaptionClip(file: "a.mov", start: nil, end: nil, script: "")])
        made.lines = lines
        made.cuts = cuts
        made.visuals = visuals
        return made
    }

    func testPictureFollowsCutsAndGoesWithCutLine() {
        let picture = LinePicture(file: "picture-1.jpg", layout: .card)
        let cuts = [CaptionCut(start: 0, end: 2, reason: .manual)]
        let kept = project([line("留", 4, 6, picture: picture)], cuts: cuts).lookPlan
        XCTAssertEqual(kept.pictures.first?.start ?? 0, 2, accuracy: 0.01)
        XCTAssertEqual(kept.pictures.first?.layout, .card)
        let gone = project([line("剪掉", 0.5, 1.5, picture: picture)], cuts: cuts)
        XCTAssertTrue(gone.lookPlan.isEmpty)
        XCTAssertFalse(ExportPlan.hasLook(gone))
    }

    func testCardsCountAsWorkAndDoNotOverlap() {
        let visuals = VisualSettings(opener: OpenerCard(isOn: true, text: "三個方法"),
                                     nameTag: NameTag(isOn: true, name: "多米", role: "講師"))
        let made = project([], visuals: visuals)
        XCTAssertTrue(ExportPlan.hasWork(made, captions: false))
        let plan = made.lookPlan
        XCTAssertGreaterThan(plan.nameTag?.start ?? 0, plan.opener?.end ?? 99)
        XCTAssertFalse(ExportPlan.hasWork(project([line("只有一句", 1, 2)]), captions: false))
    }

    // MARK: 存檔

    func testOldProjectReadsAndNewFieldsRoundTrip() throws {
        var made = project([line("一", 1, 2, pushIn: false, picture: LinePicture(file: "picture-1.jpg"))],
                           visuals: VisualSettings(pushIn: true, face: CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.2)))
        made.style = CaptionStyle(look: .tint, textColor: CaptionColor(hex: "#112233"), boxColor: CaptionColor(hex: "FFCC00"),
                                  font: .kaiti)
        let data = try JSONEncoder().encode(made)
        XCTAssertEqual(try JSONDecoder().decode(CaptionProject.self, from: data), made)

        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["visuals"] = nil
        old["style"] = ["look": "outline", "size": "medium", "position": "bottom"]
        let read = try JSONDecoder().decode(CaptionProject.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(read.visuals, VisualSettings())
        XCTAssertEqual(read.style, CaptionStyle())
    }

    func testPicturesSurviveRecognizingAgain() {
        let old = [line("舊", 1, 3, picture: LinePicture(file: "picture-1.jpg"))]
        let fresh = LinePicture.carry(from: old, to: [line("新一", 0, 1.5), line("新二", 1.5, 4)])
        XCTAssertNil(fresh[0].picture)
        XCTAssertEqual(fresh[1].picture?.file, "picture-1.jpg")
    }

    // MARK: 畫

    func testCardsAndPicturesDraw() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let folder = FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent("picture-test-\(UUID().uuidString).jpg")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let full = LookRenderer.picture(.init(start: 0, end: 1, url: url, layout: .full), canvas: canvas)
        XCTAssertEqual(full?.frame, CGRect(origin: .zero, size: canvas))
        let card = try XCTUnwrap(LookRenderer.picture(.init(start: 0, end: 1, url: url, layout: .card), canvas: canvas))
        XCTAssertLessThan(card.frame.maxY, canvas.height / 2)
        XCTAssertNil(LookRenderer.picture(.init(start: 0, end: 1, url: folder.appendingPathComponent("no.jpg"), layout: .full),
                                          canvas: canvas))
        let tag = try XCTUnwrap(LookRenderer.nameTag(NameTag(isOn: true, name: "陳多米", role: "內容創作者"),
                                                     style: CaptionStyle(), canvas: canvas))
        let caption = try XCTUnwrap(CaptionRenderer.bitmap(text: "這是兩行字幕\n會排在下面", style: CaptionStyle(), canvas: canvas))
        XCTAssertFalse(tag.frame.intersects(caption.frame), "人名條不能壓到字幕")
        for look in CaptionStyle.Look.allCases {
            XCTAssertNotNil(CaptionRenderer.bitmap(text: "字幕 50%", emphasis: "50%", style: CaptionStyle(look: look), canvas: canvas))
        }
    }

    /// 沒有網路也不能失敗，只把這台系統給得出來的字型印出來看。
    func testFontsOffered() {
        let offered = CaptionFontStore.shared.offered()
        print("[字型] 系統給得出來的：\(offered.map(\.label).joined(separator: "、"))")
        XCTAssertTrue(offered.contains(.pingfang))
        XCTAssertEqual(CaptionFontStore.shared.usableName(.pingfang), CaptionFontStore.fallback)
    }
}
