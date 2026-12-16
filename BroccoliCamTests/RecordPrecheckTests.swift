import CoreGraphics
import XCTest
@testable import BroccoliCam

/// 錄前檢查（RecordPrecheck）：用畫出來的假影格（灰色背景、方塊當臉）和假音量測門檻。
final class RecordPrecheckTests: XCTestCase {
    private let width = 72
    private let height = 128
    private let faceRect = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.25)

    /// 背景一個亮度、臉左右兩半各一個亮度（0…1，三個顏色一樣，所以就是亮度）。
    private func sample(background: Double, faceLeft: Double, faceRight: Double, face: CGRect?) -> LookSample {
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        let rect = faceRect
        let x0 = Int(rect.minX * CGFloat(width))
        let x1 = Int(rect.maxX * CGFloat(width))
        let y0 = Int(rect.minY * CGFloat(height))
        let y1 = Int(rect.maxY * CGFloat(height))
        let middle = (x0 + x1) / 2
        for y in 0..<height {
            for x in 0..<width {
                var value = background
                if x >= x0, x < x1, y >= y0, y < y1 {
                    value = x < middle ? faceLeft : faceRight
                }
                let byte = UInt8(max(0, min(255, (value * 255).rounded())))
                let base = (y * width + x) * 3
                pixels[base] = byte
                pixels[base + 1] = byte
                pixels[base + 2] = byte
            }
        }
        return LookSample(pixels: pixels, width: width, height: height, face: face)
    }

    private func issues(background: Double, face: Double, gainHigh: Bool = false) -> [PrecheckIssue] {
        let light = RecordPrecheck.light(sample(background: background, faceLeft: face, faceRight: face, face: faceRect),
                                         landscape: false, gainHigh: gainHigh)
        XCTAssertNotNil(light)
        return RecordPrecheck.issues(light: light, noise: nil)
    }

    func testGoodLightPasses() {
        XCTAssertEqual(issues(background: 0.5, face: 0.6), [])
        // 白牆前面、臉亮度正常：不算背光。
        XCTAssertEqual(issues(background: 0.9, face: 0.55), [])
    }

    func testBacklight() {
        XCTAssertEqual(issues(background: 0.95, face: 0.30), [.backlight])
        XCTAssertEqual(issues(background: 0.80, face: 0.40), [.backlight])
    }

    func testDarkFace() {
        XCTAssertEqual(issues(background: 0.15, face: 0.20), [.dark])
        // 有點暗、但相機還有餘裕：不吵人（膚色深的人也常落在這裡）。
        XCTAssertEqual(issues(background: 0.3, face: 0.35, gainHigh: false), [])
        // 一樣亮度，但感光度已經拉很高：房間本來就暗。
        XCTAssertEqual(issues(background: 0.3, face: 0.35, gainHigh: true), [.dark])
    }

    func testUnevenFace() {
        let lopsided = sample(background: 0.5, faceLeft: 0.65, faceRight: 0.25, face: faceRect)
        let upright = RecordPrecheck.light(lopsided, landscape: false, gainHigh: false)
        XCTAssertEqual(RecordPrecheck.issues(light: upright, noise: nil), [.uneven])
        XCTAssertLessThan(upright?.sideRatio ?? 1, RecordPrecheck.unevenRatio)
        // 手機橫放時臉是側的，要比上下兩半；這張圖上下兩半一樣亮。
        let sideways = RecordPrecheck.light(lopsided, landscape: true, gainHigh: false)
        XCTAssertEqual(RecordPrecheck.issues(light: sideways, noise: nil), [])
    }

    func testNoFaceSkipsLight() {
        let dark = sample(background: 0.05, faceLeft: 0.05, faceRight: 0.05, face: nil)
        XCTAssertNil(RecordPrecheck.light(dark, landscape: false, gainHigh: true))
        XCTAssertEqual(RecordPrecheck.issues(light: nil, noise: nil), [])
    }

    func testNoiseFloor() {
        // 安靜的房間，中間講了幾句：取小的那邊，不算吵。
        let quiet: [Float] = [-60, -58, -20, -22, -59, -61, -57, -25, -60, -62]
        let floor = RecordPrecheck.noiseFloor(quiet)
        XCTAssertNotNil(floor)
        XCTAssertLessThan(floor ?? 0, RecordPrecheck.noisyFloor)
        XCTAssertEqual(RecordPrecheck.issues(light: nil, noise: floor), [])

        let cafe: [Float] = [-34, -36, -31, -38, -35, -33, -37, -30, -36, -35]
        XCTAssertEqual(RecordPrecheck.issues(light: nil, noise: RecordPrecheck.noiseFloor(cafe)), [.noisy])

        // 量到的次數不夠（模擬器、沒有麥克風）：不判斷。
        XCTAssertNil(RecordPrecheck.noiseFloor([-30, -30]))
        XCTAssertNil(RecordPrecheck.noiseFloor([]))
        XCTAssertNil(RecordPrecheck.noiseFloor([-160, -160, -160, -160, -160, -160]))
    }

    func testLightAndSoundTogether() {
        let light = RecordPrecheck.light(sample(background: 0.95, faceLeft: 0.3, faceRight: 0.3, face: faceRect),
                                         landscape: false, gainHigh: false)
        XCTAssertEqual(RecordPrecheck.issues(light: light, noise: -30), [.backlight, .noisy])
    }

    func testTipsMentionTheFix() {
        XCTAssertTrue(RecordPrecheck.tip(.noisy, externalMic: false).contains("外接麥克風"))
        XCTAssertFalse(RecordPrecheck.tip(.noisy, externalMic: true).contains("接外接麥克風"))
        for issue in PrecheckIssue.allCases {
            XCTAssertFalse(RecordPrecheck.title(issue).isEmpty)
            XCTAssertFalse(RecordPrecheck.tip(issue, externalMic: false).isEmpty)
        }
    }
}
