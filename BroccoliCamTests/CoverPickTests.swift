import CoreGraphics
import UIKit
import XCTest
@testable import BroccoliCam

/// 自動挑封面（CoverPick）：取樣避開接縫、眼睛和清晰度怎麼量、怎麼挑三張、標題放哪、預設標題。
final class CoverPickTests: XCTestCase {
    private func frame(_ time: Double, face: CGRect? = nil, quality: Double? = nil, eyes: Double? = nil,
                       sharpness: Double = 100, brightness: Double = 0.5) -> CoverPick.Frame {
        CoverPick.Frame(time: time, face: face, quality: quality, eyes: eyes, sharpness: sharpness,
                        brightness: brightness)
    }

    private let centerFace = CGRect(x: 0.35, y: 0.25, width: 0.3, height: 0.2)

    // MARK: - 取樣

    func testSampleTimesAvoidEdgesAndSeams() {
        let times = CoverPick.sampleTimes(duration: 100, avoiding: [50], count: 24)
        XCTAssertGreaterThan(times.count, 20)
        XCTAssertGreaterThanOrEqual(times.first ?? 0, 0.6)
        XCTAssertLessThanOrEqual(times.last ?? 100, 99.4)
        XCTAssertFalse(times.contains { abs($0 - 50) < CoverPick.seamMargin })
    }

    func testShortClipStillGivesFrames() {
        XCTAssertFalse(CoverPick.sampleTimes(duration: 1, avoiding: [], count: 24).isEmpty)
        XCTAssertTrue(CoverPick.sampleTimes(duration: 0, avoiding: [], count: 24).isEmpty)
    }

    func testSeamsIncludeCutsAndClipStarts() {
        let timeline = EditTimeline(duration: 60, cuts: [CaptionCut(start: 10, end: 15, reason: .pause)])
        XCTAssertEqual(CoverPick.seams(timeline: timeline, clipStarts: [0, 30]), [10, 30])
    }

    // MARK: - 量

    func testEyeOpenness() {
        let open = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 5, y: 4), CGPoint(x: 5, y: -0.5)]
        let closed = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 5, y: 0.5), CGPoint(x: 5, y: -0.4)]
        XCTAssertEqual(CoverPick.eyeOpenness(open) ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(CoverPick.eyeOpenness(closed) ?? 1, 0, accuracy: 0.001)
        XCTAssertNil(CoverPick.eyeOpenness([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]))
        // 一隻閉一隻開，算閉的那隻。
        XCTAssertEqual(CoverPick.eyes(left: open, right: closed) ?? 1, 0, accuracy: 0.001)
        XCTAssertNil(CoverPick.eyes(left: nil, right: nil))
    }

    func testSharpnessAndBrightness() {
        let flat = [UInt8](repeating: 128, count: 16 * 16)
        var checker = [UInt8](repeating: 0, count: 16 * 16)
        for y in 0..<16 {
            for x in 0..<16 where (x + y) % 2 == 0 { checker[y * 16 + x] = 255 }
        }
        XCTAssertEqual(CoverPick.sharpness(gray: flat, width: 16, height: 16), 0, accuracy: 0.001)
        XCTAssertGreaterThan(CoverPick.sharpness(gray: checker, width: 16, height: 16), 1000)
        XCTAssertEqual(CoverPick.brightness(gray: flat), 128.0 / 255, accuracy: 0.001)
    }

    // MARK: - 挑

    func testFaceBeatsSharperFrameWithoutFace() {
        let withFace = frame(10, face: centerFace, quality: 0.3, eyes: 0.5, sharpness: 40)
        let noFace = frame(20, sharpness: 100)
        XCTAssertGreaterThan(CoverPick.score(withFace, sharpest: 100), CoverPick.score(noFace, sharpest: 100))
    }

    func testOpenEyesAndQualityWin() {
        let blink = frame(10, face: centerFace, quality: 0.6, eyes: 0)
        let open = frame(20, face: centerFace, quality: 0.6, eyes: 1)
        let blurry = frame(30, face: centerFace, quality: 0.1, eyes: 1)
        XCTAssertGreaterThan(CoverPick.score(open, sharpest: 100), CoverPick.score(blink, sharpest: 100))
        XCTAssertGreaterThan(CoverPick.score(open, sharpest: 100), CoverPick.score(blurry, sharpest: 100))
    }

    func testTinyFaceDoesNotCount() {
        let poster = frame(10, face: CGRect(x: 0.1, y: 0.1, width: 0.03, height: 0.03), quality: 0.9, eyes: 1)
        XCTAssertFalse(CoverPick.hasFace(poster))
    }

    func testTooDarkLosesWithoutFaces() {
        let dark = frame(10, sharpness: 100, brightness: 0.02)
        let normal = frame(20, sharpness: 90, brightness: 0.5)
        XCTAssertGreaterThan(CoverPick.score(normal, sharpest: 100), CoverPick.score(dark, sharpest: 100))
    }

    func testChooseSpreadsOut() {
        // 最好的三格擠在 10 秒附近，挑的時候要分開。
        let frames = [
            frame(10, face: centerFace, quality: 0.9, eyes: 1),
            frame(10.5, face: centerFace, quality: 0.89, eyes: 1),
            frame(11, face: centerFace, quality: 0.88, eyes: 1),
            frame(40, face: centerFace, quality: 0.5, eyes: 1),
            frame(80, face: centerFace, quality: 0.4, eyes: 1)
        ]
        let chosen = CoverPick.choose(frames, count: 3, duration: 100)
        XCTAssertEqual(chosen.map(\.time), [10, 40, 80])
    }

    func testChooseWithoutFacesUsesSharpness() {
        let frames = [frame(5, sharpness: 10), frame(30, sharpness: 300), frame(60, sharpness: 200),
                      frame(90, sharpness: 50)]
        XCTAssertEqual(CoverPick.choose(frames, count: 3, duration: 100).map(\.time), [30, 60, 90])
    }

    func testChooseFillsUpWhenTooClose() {
        let frames = [frame(1), frame(1.2), frame(1.4)]
        XCTAssertEqual(CoverPick.choose(frames, count: 3, duration: 2).count, 3)
        XCTAssertTrue(CoverPick.choose([], count: 3, duration: 10).isEmpty)
    }

    // MARK: - 標題

    func testGridSafeRect() {
        XCTAssertEqual(CoverPick.gridSafeRect(canvas: CGSize(width: 1080, height: 1920)),
                       CGRect(x: 0, y: 240, width: 1080, height: 1440))
        XCTAssertEqual(CoverPick.gridSafeRect(canvas: CGSize(width: 1920, height: 1080)),
                       CGRect(x: 555, y: 0, width: 810, height: 1080))
    }

    func testTitleStaysInsideGridCrop() {
        let canvas = CGSize(width: 1080, height: 1920)
        let safe = CoverPick.gridSafeRect(canvas: canvas)
        let block = CoverPick.titleBlock(size: CGSize(width: 900, height: 600), canvas: canvas)
        XCTAssertTrue(safe.contains(block))
        // 中間偏上：塊的中心在畫面上半。
        XCTAssertLessThan(CoverPick.titleBlock(size: CGSize(width: 600, height: 150), canvas: canvas).midY, 960)
    }

    func testTitleMovesOffTheFace() {
        let canvas = CGSize(width: 1080, height: 1920)
        let safe = CoverPick.gridSafeRect(canvas: canvas)
        let face = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.25)
        let block = CoverPick.titleBlock(size: CGSize(width: 900, height: 250), canvas: canvas, avoiding: face)
        let spot = CGRect(x: 324, y: 384, width: 432, height: 480)
        XCTAssertFalse(block.intersects(spot), "標題擋到臉")
        XCTAssertTrue(safe.contains(block))
        // 臉不在標題的位置就不動。
        let low = CGRect(x: 0.3, y: 0.6, width: 0.3, height: 0.1)
        XCTAssertEqual(CoverPick.titleBlock(size: CGSize(width: 900, height: 250), canvas: canvas, avoiding: low),
                       CoverPick.titleBlock(size: CGSize(width: 900, height: 250), canvas: canvas))
    }

    func testRenderedTitleStaysInsideGridCrop() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let safe = CoverPick.gridSafeRect(canvas: canvas)
        for look in CaptionStyle.Look.allCases {
            let drawn = try XCTUnwrap(CaptionRenderer.cover(text: "大家好，今天想跟你聊一本書", style: CaptionStyle(look: look),
                                                            canvas: canvas))
            XCTAssertTrue(safe.contains(drawn.block), "\(look) 的標題超出 3:4")
            XCTAssertGreaterThan(drawn.block.height, 100, "封面字要夠大")
        }
        let long = try XCTUnwrap(CaptionRenderer.cover(text: String(repeating: "很長的標題", count: 6), style: CaptionStyle(),
                                                       canvas: canvas))
        XCTAssertTrue(safe.contains(long.block))
    }

    /// 封面標題要跟著自己選的顏色，存出來的圖才會不一樣。
    func testRenderedCoverUsesPickedColors() throws {
        let size = CGSize(width: 360, height: 640)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let gray = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let frame = try XCTUnwrap(gray.cgImage)
        let plain = try XCTUnwrap(CoverMaker.render(frame: frame, title: "一本書", style: CaptionStyle(look: .tint), size: size))
        let blue = CaptionStyle(look: .tint, boxColor: CaptionColor(hex: "#1F3A8F"))
        let picked = try XCTUnwrap(CoverMaker.render(frame: frame, title: "一本書", style: blue, size: size))
        XCTAssertNotEqual(plain, picked, "選了底色，封面沒有跟著變")
        // 沒有標題就跟樣式無關。
        XCTAssertEqual(CoverMaker.render(frame: frame, title: nil, style: CaptionStyle(), size: size),
                       CoverMaker.render(frame: frame, title: nil, style: blue, size: size))
    }

    func testDefaultTitle() {
        XCTAssertEqual(CoverPick.defaultTitle(script: "大家好，今天想跟你聊一本書。這本書改變了我", captions: []),
                       "大家好，今天想跟你聊一本書")
        XCTAssertEqual(CoverPick.defaultTitle(script: "", captions: ["", "第一句字幕", "第二句"]), "第一句字幕")
        XCTAssertEqual(CoverPick.defaultTitle(script: "---\n・早上先想今天最重要的事\n・再來", captions: []),
                       "早上先想今天最重要的事")
        XCTAssertEqual(CoverPick.defaultTitle(script: "", captions: []), "")
        // 太長：在前 18 個字裡最後一個逗號斷開。
        XCTAssertEqual(CoverPick.defaultTitle(script: "新手拍短影音最常犯的錯，就是一開口就在講自己的故事", captions: []),
                       "新手拍短影音最常犯的錯")
        XCTAssertEqual(CoverPick.defaultTitle(script: String(repeating: "字", count: 30), captions: []).count, 18)
    }
}
