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

    func testPictureWithoutMatchGoesToNearestFreeLine() {
        let old = [line("舊一", 1, 2, picture: LinePicture(file: "picture-1.jpg")),
                   line("舊二", 5, 6, picture: LinePicture(file: "picture-2.jpg")),
                   line("舊三", 2, 3, pushIn: true, picture: LinePicture(file: "picture-3.jpg"))]
        var missing = line("漏講", 5, 6)
        missing.status = .missing
        // 舊二落在空檔，最近的新二已經給了舊三，改放新三；漏講的那句不能放。
        let fresh = [line("新一", 0, 2), line("新二", 2, 4.8), missing, line("新三", 7, 8), line("新四", 9, 10)]
        let made = LinePicture.carry(from: old, to: fresh)
        XCTAssertEqual(made.map { $0.picture?.file },
                       ["picture-1.jpg", "picture-3.jpg", nil, "picture-2.jpg", nil])
        XCTAssertEqual(made[1].pushIn, true)
        XCTAssertNil(made[3].pushIn)
        // 兩張擠到同一句的，第二張也不能弄丟。
        let merged = LinePicture.carry(from: Array(old.prefix(2)), to: [line("併成一句", 0, 7), line("後面", 7, 8)])
        XCTAssertEqual(merged.map { $0.picture?.file }, ["picture-1.jpg", "picture-2.jpg"])
    }

    // MARK: 少算、少換

    func testKeywordsArePickedOnlyWhenPushing() {
        let folder = FileManager.default.temporaryDirectory
        let lines = [line("成長 50% 的方法", 1, 3)]
        let off = LookSource(project: project(lines), folder: folder)
        XCTAssertNil(off.lines.first?.emphasis, "推近關著就不用挑重點字")
        let on = LookSource(project: project(lines, visuals: VisualSettings(pushIn: true)), folder: folder)
        XCTAssertFalse((on.lines.first?.emphasis ?? "").isEmpty)
    }

    func testStoppedFrameChangesOnlyWhenLookNearbyChanges() throws {
        let overlay = CaptionOverlay()
        XCTAssertNil(overlay.setPlan(project([], visuals: VisualSettings(pushIn: true)).lookPlan), "都是空的不算變")
        let tag = project([], visuals: VisualSettings(nameTag: NameTag(isOn: true, name: "多米"))).lookPlan
        let before = try XCTUnwrap(overlay.setPlan(tag))
        XCTAssertNil(overlay.setPlan(tag), "一樣的不算變")
        XCTAssertTrue(overlay.differs(from: before, near: 2), "只有「畫面」變了，停著的那格也要換")
        XCTAssertFalse(overlay.differs(from: before, near: 9), "人名條早就收掉了")
        let renamed = project([], visuals: VisualSettings(nameTag: NameTag(isOn: true, name: "陳多米"))).lookPlan
        let named = try XCTUnwrap(overlay.setPlan(renamed))
        XCTAssertTrue(overlay.differs(from: named, near: 2))
    }

    // MARK: 為什麼算後製

    func testOnlyCardsSaysWhy() {
        let cards = VisualSettings(opener: OpenerCard(isOn: true, text: "三個方法"))
        var made = project([line("成長 50% 的方法", 2, 4)], visuals: cards)
        XCTAssertTrue(ExportPlan.hasOnlyCards(made, plan: made.lookPlan))
        made.sound.isOn = true
        XCTAssertFalse(ExportPlan.hasOnlyCards(made, plan: made.lookPlan), "聲音也做了，本來就算後製")
        made.sound.isOn = false
        made.visuals.pushIn = true
        XCTAssertFalse(ExportPlan.hasOnlyCards(made, plan: made.lookPlan))
        XCTAssertEqual(PassText.cardsNote(title: true, nameTag: false), "這支有加大標題，算後製")
        XCTAssertEqual(PassText.cardsNote(title: true, nameTag: true), "這支有加大標題和人名條，算後製")
        XCTAssertNil(PassText.cardsNote(title: false, nameTag: false))
    }

    @MainActor
    func testCardsNoteHidesAfterBuyingOrCounting() {
        let made = project([], visuals: VisualSettings(opener: OpenerCard(isOn: true, text: "三個方法")))
        let store = PurchaseStore(vault: MemoryPassVault(PassLedger(standing: .notOwned)))
        XCTAssertEqual(store.cardsNote(for: made), "這支有加大標題，算後製")
        store.count(made)
        XCTAssertNil(store.cardsNote(for: made), "這支算過了")
        let owned = PurchaseStore(vault: MemoryPassVault(PassLedger(standing: .owned)))
        XCTAssertNil(owned.cardsNote(for: made))
    }

    // MARK: 推近的方向

    private func makeBuffer(_ size: CGSize) throws -> CVPixelBuffer {
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: NSNumber(value: true)
        ]
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height), CaptionFrameMaker.pixelFormat,
                            attributes as CFDictionary, &made)
        let buffer = try XCTUnwrap(made)
        CaptionFrameMaker.clear(buffer)
        return buffer
    }

    /// 正中間那一直排，從上往下第一個暗的在第幾列。
    private func darkRow(_ buffer: CVPixelBuffer) throws -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
        let rowBytes: Int = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let middle: Int = CVPixelBufferGetWidthOfPlane(buffer, 0) / 2
        let rows: Int = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let found: Int? = (0..<rows).first { base.load(fromByteOffset: $0 * rowBytes + middle, as: UInt8.self) < 126 }
        return found ?? rows
    }

    /// 切到背景時不能用顯示晶片，那條路推近的方向和位置要跟平常一樣，不能上下顛倒。
    func testBothWaysPushTowardTheSamePlace() throws {
        let size = CGSize(width: 320, height: 480)
        let overlay = CaptionOverlay()
        var plan = LookPlan()
        plan.pushes = [LookPlan.Push(start: 0, end: 10, easesIn: false, easesOut: false)]
        plan.center = CGPoint(x: 0.5, y: 0.2)
        overlay.setPlan(plan)

        func boundary(usesGPU: Bool) throws -> Int {
            // 上半白、下半黑。
            let source = try makeBuffer(size)
            CVPixelBufferLockBaseAddress(source, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(source, 0))
            memset(base, 235, CVPixelBufferGetBytesPerRowOfPlane(source, 0) * Int(size.height) / 2)
            CVPixelBufferUnlockBaseAddress(source, [])
            let target = try makeBuffer(size)
            let maker = CaptionFrameMaker(size: size, placements: [], overlay: overlay, isPreview: false,
                                          usesGPU: usesGPU)
            return try darkRow(maker.frame(from: source, at: 5) { target })
        }

        // 中心在上面，黑白的交界會往下推：0.2 + 0.3 × 1.14 = 0.542。上下弄反的話會在 0.458。
        let wanted: Double = Double(size.height) * (0.2 + 0.3 * LookPlan.scale)
        let slow: Int = try boundary(usesGPU: false)
        XCTAssertEqual(Double(slow), wanted, accuracy: 4, "不用顯示晶片那條")
        try XCTSkipUnless(CaptionGPUAccess.shared.isAllowed, "這台不能用顯示晶片，沒得比")
        let fast: Int = try boundary(usesGPU: true)
        XCTAssertEqual(Double(fast), wanted, accuracy: 4, "用顯示晶片那條")
        XCTAssertEqual(Double(slow), Double(fast), accuracy: 4)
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

    /// 臉還沒量到時，直式的大標題要在一般自拍的臉下面，不能蓋住嘴巴。
    func testOpenerKeepsOffTheMouthBeforeFaceIsMeasured() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let made = try XCTUnwrap(CaptionRenderer.opener(text: "時間不夠用？", style: CaptionStyle(), canvas: canvas,
                                                        avoiding: nil))
        XCTAssertGreaterThan(made.frame.midY, canvas.height * 0.45)
        XCTAssertLessThan(made.frame.maxY, canvas.height * 0.58, "不能擠到字幕")
    }

    /// 不透明的圖整排蓋過去，顏色要跟一點一點算的一樣：只差一個角落透明的那張走原本的路，拿來對。
    func testOpaquePictureMatchesSlowPath() throws {
        let size = 32
        func blended(cornerAlpha: UInt8) throws -> [UInt8] {
            var pixels: [UInt8] = []
            for index in 0..<(size * size) {
                pixels += [UInt8(index % 256), UInt8((index * 3) % 256), UInt8((index * 7) % 256), 255]
            }
            if cornerAlpha == 0 { pixels.replaceSubrange((pixels.count - 4)..., with: [0, 0, 0, 0]) }
            let bitmap = CaptionBitmap(pixels: pixels, x: 2, y: 4, width: size, height: size,
                                       canvasWidth: 64, canvasHeight: 64)
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, CaptionFrameMaker.pixelFormat, nil, &made)
            let buffer = try XCTUnwrap(made)
            CaptionFrameMaker.clear(buffer)
            XCTAssertTrue(bitmap.blend(onto: buffer))
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            var seen: [UInt8] = []
            for plane in 0..<2 {
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, plane))
                    .assumingMemoryBound(to: UInt8.self)
                let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
                // 透明的角落在最後兩排，不比。
                for row in 0..<(plane == 0 ? 34 : 17) {
                    for column in 0..<64 { seen.append(base[row * rowBytes + column]) }
                }
            }
            return seen
        }
        XCTAssertEqual(try blended(cornerAlpha: 255), try blended(cornerAlpha: 0))
    }

    /// 沒有網路也不能失敗，只把這台系統給得出來的字型印出來看。
    func testFontsOffered() {
        let offered = CaptionFontStore.shared.offered()
        print("[字型] 系統給得出來的：\(offered.map(\.label).joined(separator: "、"))")
        XCTAssertTrue(offered.contains(.pingfang))
        XCTAssertEqual(CaptionFontStore.shared.usableName(.pingfang), CaptionFontStore.fallback)
    }
}
