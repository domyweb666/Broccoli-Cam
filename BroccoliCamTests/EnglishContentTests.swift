import UIKit
import XCTest
@testable import BroccoliCam

/// 英文那幾份內容：開場稿、範本、暖身、新功能。單元測試都在中文版跑，所以直接拿 byLanguage 裡的英文來對。
final class EnglishContentTests: XCTestCase {
    private func scripts() throws -> ScriptTemplates.Writing {
        try XCTUnwrap(ScriptTemplates.byLanguage["en"])
    }

    private func chineseScripts() throws -> ScriptTemplates.Writing {
        try XCTUnwrap(ScriptTemplates.byLanguage[AppLanguage.source])
    }

    /// App 的名字以外，不能有中文字、注音和中文標點。
    private func hasChinese(_ text: String) -> Bool {
        text.replacingOccurrences(of: "河馬相機", with: "").unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x303F, 0x3105...0x312F, 0x3400...0x9FFF: return true
            // 全形符號只准範本認的三個：（ ） ＿
            case 0xFF00...0xFFEF: return !"（）＿".unicodeScalars.contains(scalar)
            default: return false
            }
        }
    }

    private func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private func hintCount(_ body: String) -> Int {
        TemplateLine.lines(of: body).filter { line in
            if case .hint = line { return true }
            return false
        }.count
    }

    private func blankCount(_ body: String) -> Int {
        TemplateLine.lines(of: body).reduce(0) { total, line in
            guard case .say(let pieces) = line else { return total }
            return total + pieces.filter(\.isBlank).count
        }
    }

    // MARK: - 開場稿

    func testGuideIsPractice() throws {
        let guide = try XCTUnwrap(GuideScript.byLanguage["en"])
        XCTAssertTrue(GuideScript.isPractice(guide.body))
        XCTAssertTrue(GuideScript.isPractice(guide.body.replacingOccurrences(of: "\n", with: " ") + "  "),
                      "換行、空白不影響")
        XCTAssertTrue(GuideScript.isPractice(guide.body.replacingOccurrences(of: "'", with: "\u{2019}")),
                      "鍵盤換成彎的撇號不影響")
        XCTAssertFalse(GuideScript.isPractice(guide.body + " Hi everyone"), "加了自己的內容就不是練習")
        XCTAssertFalse(GuideScript.isPractice("Hi everyone, today I want to talk about a book."))
    }

    /// 一分鐘唸 150 個字來算，加上停的三秒，大約 30 到 45 秒。
    func testGuideLength() throws {
        let guide = try XCTUnwrap(GuideScript.byLanguage["en"])
        let seconds: Double = Double(wordCount(guide.body)) / 150 * 60 + 3
        XCTAssertGreaterThanOrEqual(seconds, 30)
        XCTAssertLessThanOrEqual(seconds, 45)
        XCTAssertFalse(hasChinese(guide.title), guide.title)
        XCTAssertFalse(hasChinese(guide.body))
    }

    // MARK: - 範本

    func testEveryTemplateHasEnglish() throws {
        let english = try scripts()
        let chinese = try chineseScripts()
        XCTAssertEqual(Set(english.bodies.keys), Set(ScriptTemplates.all.map(\.id)))
        XCTAssertEqual(Set(english.bodies.keys), Set(chinese.bodies.keys))
        XCTAssertEqual(Set(english.bodies.values).count, english.bodies.count, "有兩份貼成一樣的")
    }

    /// 段落跟中文那份一樣多，要填的地方差不多，括號有關好。
    func testTemplatesKeepTheirMarks() throws {
        let english = try scripts()
        let chinese = try chineseScripts()
        XCTAssertEqual(hintCount(english.note), 1, "第一行說明要認得出是提示")
        for (id, body) in english.bodies {
            let original: String = try XCTUnwrap(chinese.bodies[id])
            XCTAssertEqual(hintCount(body), hintCount(original), "\(id) 的提示行數不一樣")
            XCTAssertGreaterThan(blankCount(body), 0, "\(id) 沒有要填的地方")
            XCTAssertLessThanOrEqual(abs(blankCount(body) - blankCount(original)), 2, "\(id) 要填的地方差太多")
            XCTAssertFalse(body.replacingOccurrences(of: "＿＿", with: "").contains("＿"), "\(id) 的底線不是兩個一組")
            let lines: [String] = body.components(separatedBy: "\n")
            XCTAssertTrue(lines.contains { $0.hasPrefix("（Opening: ") }, "\(id) 沒有開頭")
            XCTAssertTrue(lines.contains { $0.hasPrefix("（Ending: ") }, "\(id) 沒有結尾")
            for line in lines {
                XCTAssertEqual(line.hasPrefix("（"), line.hasSuffix("）"), "\(id) 的括號沒關好：\(line)")
                XCTAssertFalse(line.contains("(") || line.contains(")"), "\(id) 用到半形括號，認不出是提示：\(line)")
            }
            XCTAssertEqual(ScriptSegments.split(body).count, 1, "\(id) 被切成好幾段")
        }
    }

    func testTemplatesHaveNoChinese() throws {
        let english = try scripts()
        XCTAssertFalse(hasChinese(english.note), english.note)
        for (id, body) in english.bodies {
            XCTAssertFalse(hasChinese(body), "\(id) 裡有中文")
        }
    }

    // MARK: - 暖身

    func testWarmup() throws {
        let english = try XCTUnwrap(Warmup.byLanguage["en"])
        let chinese = try XCTUnwrap(Warmup.byLanguage[AppLanguage.source])
        XCTAssertEqual(english.vowels.count, chinese.vowels.count, "拍數不一樣，總長就不一樣")
        XCTAssertEqual(Set(english.vowels).count, english.vowels.count)
        XCTAssertEqual(Set(english.twisters).count, english.twisters.count, "繞口令有重複")
        XCTAssertGreaterThanOrEqual(english.twisters.count, 5)
        for text in english.vowels + english.twisters {
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(hasChinese(text), text)
        }
        // 10 秒慢慢唸得完。
        for twister in english.twisters {
            XCTAssertLessThanOrEqual(wordCount(twister), 14, "繞口令太長：\(twister)")
        }
    }

    // MARK: - 新功能

    func testWhatsNewMatchesChinese() throws {
        let english = try XCTUnwrap(WhatsNew.byLanguage["en"])
        let chinese = try XCTUnwrap(WhatsNew.byLanguage[AppLanguage.source])
        XCTAssertEqual(english.map(\.key), chinese.map(\.key), "版本對不上")
        XCTAssertEqual(english.map(\.value.count), chinese.map(\.value.count), "條數對不上")
        for line in english.flatMap(\.value) {
            XCTAssertFalse(hasChinese(line), line)
        }
    }

    // MARK: - 成就

    /// 郵票左上角的單位畫在圖裡，每種語言一套圖。12 個拿到和沒拿到的都要有，形狀跟中文的一樣。
    func testEveryStampHasImageInEachLanguage() {
        for language in ["en", "ja", "ko"] {
            for item in Achievement.all {
                for locked in [false, true] {
                    let name: String = Achievement.stampImage(item.id, locked: locked, language: language)
                    XCTAssertTrue(name.hasSuffix("-" + language), name)
                    guard let foreign = UIImage(named: name),
                          let chinese = UIImage(named: Achievement.stampImage(item.id, locked: locked, language: "zh-Hant")) else {
                        XCTFail("少了 \(name) 或中文那張")
                        continue
                    }
                    XCTAssertEqual(foreign.size, chinese.size, name)
                }
            }
        }
        XCTAssertEqual(Achievement.stampImage("days7", locked: true, language: "fr"), "sticker-days7-locked-en")
    }
}
