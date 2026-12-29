import XCTest
@testable import BroccoliCam

/// 腳本範本的內容，和「空白稿」怎麼算。
final class ScriptTemplateTests: XCTestCase {
    func testTemplatesHaveNamesAndText() {
        XCTAssertFalse(ScriptTemplates.all.isEmpty)
        let ids: [String] = ScriptTemplates.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "範本的 id 重複")
        let names: [String] = ScriptTemplates.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "範本的名字重複")
        for template in ScriptTemplates.all {
            XCTAssertFalse(template.name.trimmingCharacters(in: .whitespaces).isEmpty, "\(template.id) 沒有名字")
            XCTAssertTrue(template.body.hasPrefix(ScriptTemplates.note), "\(template.id) 開頭少了說明")
            XCTAssertTrue(template.body.contains("＿＿"), "\(template.id) 沒有要填的地方")
            XCTAssertGreaterThan(ScriptSegments.spokenCount(template.body), 50, "\(template.id) 太短")
        }
    }

    /// 使用者改過的內容是照 id 對回來的：id 改了或換給別份用，他改的字就會不見或跑到別份去。
    /// 字數一起對，少貼一段會發現；真的要改內文時，這裡的數字跟著改。
    func testBuiltinIdsAndLengthsAreFixed() {
        let expected: [String: Int] = [
            "howto": 210, "review": 225, "opinion": 167, "story": 177, "three": 197, "mistake": 172, "answer": 157,
            "compare": 184, "book": 215, "trial": 183, "news": 147, "intro": 167, "event": 200
        ]
        XCTAssertEqual(ScriptTemplates.all.count, 13)
        var found: [String: Int] = [:]
        for template in ScriptTemplates.all { found[template.id] = template.body.count }
        XCTAssertEqual(found, expected)
    }

    /// 每一份都有分類和小字，頭尾都在，提示的括號有關好。
    func testTemplatesAreComplete() {
        for category in TemplateCategory.allCases {
            XCTAssertTrue(ScriptTemplates.all.contains { $0.category == category }, "\(category.title) 是空的")
        }
        for template in ScriptTemplates.all {
            XCTAssertFalse(template.subtitle.isEmpty, "\(template.id) 沒有小字")
            let lines: [String] = template.body.components(separatedBy: "\n")
            XCTAssertTrue(lines.contains { $0.hasPrefix("（開頭：") }, "\(template.id) 沒有開頭")
            XCTAssertTrue(lines.contains { $0.hasPrefix("（結尾：") }, "\(template.id) 沒有結尾")
            for line in lines {
                XCTAssertEqual(line.hasPrefix("（"), line.hasSuffix("）"), "\(template.id) 的括號沒關好：\(line)")
            }
        }
    }

    /// 範本不自己切段：套用之後要不要分段錄，使用者自己插分段線。
    func testTemplatesHaveNoDividerLines() {
        for template in ScriptTemplates.all {
            let lines: [Substring] = template.body.split(whereSeparator: { $0.isNewline })
            XCTAssertFalse(lines.contains { ScriptSegments.isDivider(String($0)) }, "\(template.id) 裡有分段線")
            XCTAssertEqual(ScriptSegments.split(template.body).count, 1, "\(template.id) 被切成好幾段")
        }
    }

    /// 套用範本的那篇不算空白，返回時不會被收掉。
    func testAppliedTemplateIsNotBlank() throws {
        let template: ScriptTemplate = try XCTUnwrap(ScriptTemplates.all.first)
        XCTAssertFalse(ScriptItem(title: template.name, body: template.body).isBlank)
        XCTAssertFalse(ScriptItem(title: "", body: template.body).isBlank)
    }

    func testBlankMeansNoTitleAndNoBody() {
        XCTAssertTrue(ScriptItem().isBlank)
        XCTAssertTrue(ScriptItem(title: "  ", body: "\n \n").isBlank)
        XCTAssertFalse(ScriptItem(title: "標題", body: "").isBlank)
        XCTAssertFalse(ScriptItem(title: "", body: "一句話").isBlank)
    }
}
