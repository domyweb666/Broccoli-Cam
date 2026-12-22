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
