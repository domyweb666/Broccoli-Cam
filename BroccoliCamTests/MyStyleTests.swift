import SwiftUI
import XCTest
@testable import BroccoliCam

/// 「我的風格」：顏色怎麼存、設定存了讀不讀得回來、新影片一開始的「畫面」對不對。
final class MyStyleTests: XCTestCase {
    // MARK: 顏色

    func testHexRoundTrip() throws {
        for hex in ["#000000", "#FFFFFF", "#5C3824", "#1F3A5F", "#FFDB29"] {
            XCTAssertEqual(try XCTUnwrap(CaptionColor(hex: hex)).hex, hex)
        }
        XCTAssertEqual(CaptionColor(hex: "ffdb29")?.hex, "#FFDB29")
        for bad in ["", "#FFF", "#GGGGGG", "#FFDB2900"] {
            XCTAssertNil(CaptionColor(hex: bad), "\(bad) 不該讀得懂")
        }
    }

    func testPickedColorIsClampedAndSurvivesSaving() throws {
        let plain = try XCTUnwrap(CaptionColor(picked: Color(red: 1, green: 0.2, blue: 0)))
        XCTAssertEqual(plain.hex, "#FF3300")
        // 選色器會給比一般螢幕更鮮豔的顏色，數值超出 0…1。
        let vivid = try XCTUnwrap(CaptionColor(picked: Color(.displayP3, red: 1, green: 0, blue: 0, opacity: 1)))
        for value in [vivid.red, vivid.green, vivid.blue] {
            XCTAssertTrue((0...1).contains(value))
        }
        // 存了再讀要一模一樣，不然「以後的新字幕都用這個樣式」會一直以為還沒存。
        for color in [plain, vivid] {
            let style = CaptionStyle(look: .tint, textColor: color, markColor: color, boxColor: color, font: .songti)
            let read = try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(style))
            XCTAssertEqual(read, style)
        }
    }

    // MARK: 存讀

    func testPresetSavesAndLoads() throws {
        let name = "MyStyleTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(LookPreset.load(defaults), LookPreset(), "沒存過要是預設值")

        var preset = LookPreset()
        preset.pushIn = false
        preset.opener = true
        preset.nameTag = NameTag(isOn: true, name: "陳多米", role: "內容創作者")
        preset.save(defaults)
        XCTAssertEqual(LookPreset.load(defaults), preset)

        defaults.set(Data("壞掉的".utf8), forKey: LookPreset.key)
        XCTAssertEqual(LookPreset.load(defaults), LookPreset(), "讀壞了要回到預設值")
    }

    // MARK: 新影片一開始的樣子

    func testVisualsForNewVideo() {
        XCTAssertEqual(LookPreset().visuals(script: "今天聊一本書。很好看"), VisualSettings(), "什麼都沒開，新影片就照原樣")

        var preset = LookPreset()
        preset.opener = true
        preset.nameTag = NameTag(isOn: true, name: "多米", role: "")
        let made = preset.visuals(script: "今天聊一本書。很好看")
        XCTAssertEqual(made.opener.shown, "今天聊一本書")
        XCTAssertEqual(made.nameTag, preset.nameTag)
        XCTAssertFalse(made.pushIn, "推近要等一鍵整理才打開")

        // 沒有稿子就沒有標題可以放。
        XCTAssertNil(preset.visuals(script: "").opener.shown)
        XCTAssertFalse(preset.visuals(script: "").opener.isOn)
    }
}
