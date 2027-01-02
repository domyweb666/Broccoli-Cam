import XCTest
@testable import BroccoliCam

/// 日文、韓文那幾份內容：開場稿、範本、暖身、新功能。單元測試都在中文版跑，所以直接拿 byLanguage 裡的來對。
/// 英文的在 EnglishContentTests，規則一樣。
final class JapaneseKoreanContentTests: XCTestCase {
    /// 一種語言的寫法：開頭和結尾的提示怎麼寫、口播是哪種語言。
    private struct Rules {
        let code: String
        let opening: String
        let ending: String
        let spoken: SpokenLanguage
    }

    private let all: [Rules] = [
        Rules(code: "ja", opening: "（出だし：", ending: "（しめ：", spoken: .japanese),
        Rules(code: "ko", opening: "（시작: ", ending: "（마무리: ", spoken: .korean)
    ]

    /// 中文這樣寫、日文不這樣寫的字。漢字大多兩邊都有，只能挑這種的認。
    private static let chineseOnly = Set(
        "來們傳價兩區單嗎國圍圓壞學實寫專對幫應擔擴攝數會條樣橫檔權氣沒淺滿為燈燒獨產畫當疊發禪經綠繼聲腦與舊處"
        + "號螢裝覽觀說譯讀變讓輯轉這還邊錄錢錯關隱雙靜顆顯體麥麼黃點你您她呢吧啦喔哪誰歡樂藝濟廣鐵龍齊齒醫藥圖歲")

    /// App 現在和以前的名字照寫。
    private func withoutNames(_ text: String) -> String {
        ["河馬相機", "花椰菜相機"].reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
    }

    /// 還有沒翻的中文嗎。韓文不准有漢字、全形標點；日文認中文才有的字、中文逗號和注音。
    private func leftover(_ text: String, _ code: String) -> String {
        String(withoutNames(text).filter { character in
            guard let value = character.unicodeScalars.first?.value else { return false }
            if code == "ja" {
                return Self.chineseOnly.contains(character) || character == "，" || (0x3105...0x312F).contains(value)
            }
            switch value {
            case 0x3000...0x303F, 0x3105...0x312F, 0x3400...0x9FFF: return true
            // 全形符號只准範本認的三個。
            case 0xFF00...0xFFEF: return !"（）＿".contains(character)
            default: return false
            }
        })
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
        for rules in all {
            let guide = try XCTUnwrap(GuideScript.byLanguage[rules.code])
            XCTAssertTrue(GuideScript.isPractice(guide.body), rules.code)
            XCTAssertTrue(GuideScript.isPractice(guide.body.replacingOccurrences(of: "\n", with: " ") + "  "),
                          "\(rules.code) 換行、空白不影響")
            XCTAssertTrue(GuideScript.isPractice(guide.body.decomposedStringWithCanonicalMapping),
                          "\(rules.code) 濁點、諺文拆開存也算同一篇")
            XCTAssertFalse(GuideScript.isPractice(guide.body + "123"), "\(rules.code) 加了自己的內容就不是練習")
            XCTAssertFalse(GuideScript.isPractice(String(guide.body.prefix(60))), rules.code)
        }
    }

    /// 照預設語速，加上停的三秒，大約 30 到 55 秒。口播語言是自動時，也要認得出是哪種語言。
    func testGuideLength() throws {
        for rules in all {
            let guide = try XCTUnwrap(GuideScript.byLanguage[rules.code])
            let seconds: Double = 3 + ScriptSegments.estimatedSeconds(
                guide.body, charsPerMinute: SpokenLanguage.settingRate, language: rules.spoken)
            XCTAssertGreaterThanOrEqual(seconds, 30, rules.code)
            XCTAssertLessThanOrEqual(seconds, 55, rules.code)
            XCTAssertEqual(leftover(guide.title, rules.code), "")
            XCTAssertEqual(leftover(guide.body, rules.code), "")
            XCTAssertEqual(SpokenLanguage.guess(guide.body)?.id, rules.spoken.id)
        }
    }

    // MARK: - 範本

    func testEveryTemplateIsThere() throws {
        for rules in all {
            let bodies = try XCTUnwrap(ScriptTemplates.byLanguage[rules.code]).bodies
            XCTAssertEqual(Set(bodies.keys), Set(ScriptTemplates.all.map(\.id)), rules.code)
            XCTAssertEqual(Set(bodies.values).count, bodies.count, "\(rules.code) 有兩份貼成一樣的")
        }
    }

    /// 提示行數跟中文那份一樣，要填的地方差不多，括號有關好。
    func testTemplatesKeepTheirMarks() throws {
        let chinese = try XCTUnwrap(ScriptTemplates.byLanguage[AppLanguage.source])
        for rules in all {
            let writing = try XCTUnwrap(ScriptTemplates.byLanguage[rules.code])
            XCTAssertEqual(hintCount(writing.note), 1, "\(rules.code) 第一行說明要認得出是提示")
            XCTAssertEqual(leftover(writing.note, rules.code), "")
            for (id, body) in writing.bodies {
                let name: String = rules.code + " " + id
                let original: String = try XCTUnwrap(chinese.bodies[id])
                XCTAssertEqual(hintCount(body), hintCount(original), "\(name) 的提示行數不一樣")
                XCTAssertGreaterThan(blankCount(body), 0, "\(name) 沒有要填的地方")
                XCTAssertLessThanOrEqual(abs(blankCount(body) - blankCount(original)), 2, "\(name) 要填的地方差太多")
                XCTAssertFalse(body.replacingOccurrences(of: "＿＿", with: "").contains("＿"), "\(name) 的底線不是兩個一組")
                let lines: [String] = body.components(separatedBy: "\n")
                XCTAssertTrue(lines.contains { $0.hasPrefix(rules.opening) }, "\(name) 沒有開頭")
                XCTAssertTrue(lines.contains { $0.hasPrefix(rules.ending) }, "\(name) 沒有結尾")
                for line in lines {
                    XCTAssertEqual(line.hasPrefix("（"), line.hasSuffix("）"), "\(name) 的括號沒關好：\(line)")
                    XCTAssertFalse(line.contains("(") || line.contains(")"), "\(name) 用到半形括號，認不出是提示：\(line)")
                }
                XCTAssertEqual(ScriptSegments.split(body).count, 1, "\(name) 被切成好幾段")
                XCTAssertEqual(leftover(body, rules.code), "", name)
                XCTAssertEqual(SpokenLanguage.guess(body)?.id, rules.spoken.id, "\(name) 猜不出是哪種語言")
            }
        }
    }

    // MARK: - 暖身

    func testWarmup() throws {
        let chinese = try XCTUnwrap(Warmup.byLanguage[AppLanguage.source])
        for rules in all {
            let writing = try XCTUnwrap(Warmup.byLanguage[rules.code])
            XCTAssertEqual(writing.vowels.count, chinese.vowels.count, "拍數不一樣，總長就不一樣")
            XCTAssertEqual(Set(writing.vowels).count, writing.vowels.count)
            XCTAssertEqual(Set(writing.twisters).count, writing.twisters.count, "\(rules.code) 繞口令有重複")
            XCTAssertGreaterThanOrEqual(writing.twisters.count, 5)
            for text in writing.vowels + writing.twisters {
                XCTAssertFalse(text.isEmpty)
                XCTAssertEqual(leftover(text, rules.code), "", text)
            }
            for twister in writing.twisters {
                XCTAssertLessThanOrEqual(twister.filter { $0.isLetter }.count, 32, "繞口令太長：\(twister)")
            }
        }
    }

    // MARK: - 新功能

    func testWhatsNewMatchesChinese() throws {
        let chinese = try XCTUnwrap(WhatsNew.byLanguage[AppLanguage.source])
        for rules in all {
            let notes = try XCTUnwrap(WhatsNew.byLanguage[rules.code])
            XCTAssertEqual(notes.map(\.key), chinese.map(\.key), "\(rules.code) 版本對不上")
            XCTAssertEqual(notes.map(\.value.count), chinese.map(\.value.count), "\(rules.code) 條數對不上")
            for line in notes.flatMap(\.value) {
                XCTAssertEqual(leftover(line, rules.code), "", line)
            }
        }
    }
}
