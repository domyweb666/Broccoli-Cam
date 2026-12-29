import XCTest
@testable import BroccoliCam

/// 稿子和範本的備份檔：寫出去讀得回來；匯入只會加，不蓋掉原本的，同一個檔匯入兩次不會變兩份。
final class ScriptBackupTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func library(_ name: String) -> TemplateLibrary {
        TemplateLibrary(fileURL: folder.appendingPathComponent("\(name).json"))
    }

    private func backup(scripts: [ScriptItem] = [], templates: [MyTemplate] = [],
                        edits: [String: TemplateEdit] = [:]) -> ScriptBackup {
        ScriptBackup(exportedAt: Date(timeIntervalSince1970: 1_798_600_000), scripts: scripts,
                     templates: templates, templateEdits: edits)
    }

    // MARK: - 檔案

    func testFileRoundTrip() throws {
        let day = Date(timeIntervalSince1970: 1_798_500_000)
        let script = ScriptItem(title: "開箱", body: "今天來開箱。\n第二行「引號」", createdAt: day, updatedAt: day)
        let made = backup(scripts: [script], templates: [MyTemplate(name: "每週看書", body: "我看完＿＿。")],
                          edits: ["howto": TemplateEdit(name: "教一招", body: "改過的字")])
        let url = try ScriptBackupFile(backup: made).write()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "json")
        XCTAssertTrue(url.lastPathComponent.hasPrefix(ScriptBackupFile.name))
        XCTAssertEqual(try ScriptBackup.read(url), made)
    }

    func testRejectsOtherFiles() throws {
        for text in ["", "不是 JSON", "{}", "[1, 2]", #"{"app": "doujian", "version": 1}"#,
                     #"{"app": "broccolicam", "version": 1}"#] {
            XCTAssertThrowsError(try ScriptBackup.decoded(Data(text.utf8)), text) { error in
                XCTAssertEqual(error as? ScriptBackup.ReadError, .notBackup, text)
            }
        }
        XCTAssertThrowsError(try ScriptBackup.read(folder.appendingPathComponent("沒有這個檔.json")))
    }

    func testNewerFileSaysSo() {
        let text = #"{"app": "broccolicam", "version": 99, "scripts": "看不懂的新格式"}"#
        XCTAssertThrowsError(try ScriptBackup.decoded(Data(text.utf8))) { error in
            XCTAssertEqual(error as? ScriptBackup.ReadError, .tooNew)
        }
    }

    // MARK: - 稿子

    func testNewScriptsKeepsBothVersions() throws {
        let mine = ScriptItem(title: "開箱", body: "手機裡改過的")
        var old = mine
        old.body = "備份裡的"
        let other = ScriptItem(title: "另一篇", body: "內文")
        let blank = ScriptItem(title: " ", body: "\n")

        let added = ScriptBackup.newScripts([old, other, blank], existing: [mine])
        XCTAssertEqual(added.map(\.body), ["備份裡的", "內文"], "空白的不收，順序照備份")
        XCTAssertNotEqual(added[0].id, mine.id, "編號撞到要換新的，不然列表會把兩篇當成同一篇")
        XCTAssertEqual(added[1].id, other.id)

        XCTAssertTrue(ScriptBackup.newScripts([old, other, blank], existing: added + [mine]).isEmpty, "匯入第二次不會再加")
    }

    func testSameWordsWithAnotherIDIsSkipped() {
        // 新手機自己也放了一篇教學稿，編號不同、字一樣。
        let here = ScriptItem(title: GuideScript.title, body: GuideScript.body)
        let there = ScriptItem(title: GuideScript.title, body: GuideScript.body)
        XCTAssertTrue(ScriptBackup.newScripts([there], existing: [here]).isEmpty)
        XCTAssertEqual(ScriptBackup.newScripts([here, there], existing: []).count, 1)
    }

    // MARK: - 範本

    func testTemplatesMoveToAnotherPhone() throws {
        let old = library("old")
        old.add(name: "每週看書", body: "我看完＿＿。")
        old.update(.builtin("howto"), name: "教一招", body: "改過的字")

        let new = library("new")
        XCTAssertEqual(new.merge(old.mine, edits: old.edits), 2)
        XCTAssertEqual(new.mine, old.mine)
        XCTAssertEqual(new.edits, old.edits)
        XCTAssertEqual(new.merge(old.mine, edits: old.edits), 0, "匯入第二次不會再加")

        new.flush()
        let reopened = library("new")
        XCTAssertEqual(reopened.mine, old.mine, "重開之後要還在")
        XCTAssertEqual(reopened.edits, old.edits)
    }

    func testEditedBuiltinIsNotOverwritten() throws {
        let here = library("here")
        here.update(.builtin("howto"), name: "我的教法", body: "手機裡改過的")
        let incoming = ["howto": TemplateEdit(name: "教一招", body: "備份裡改過的"),
                        "以後才有的範本": TemplateEdit(name: "新範本", body: "新的字")]

        XCTAssertEqual(here.merge([], edits: incoming), 2)
        XCTAssertEqual(here.edits["howto"]?.body, "手機裡改過的", "原本改過的不能被蓋掉")
        XCTAssertNil(here.edits["以後才有的範本"], "這一版沒有的，不能留在看不到的地方")
        XCTAssertEqual(Set(here.mine.map(\.name)), ["教一招", "新範本"])
        XCTAssertEqual(here.merge([], edits: incoming), 0, "匯入第二次不會再加")
    }

    // MARK: - 連結

    func testLinksAreUsable() {
        let links: [URL?] = [AppInfo.storeURL, AppInfo.reviewURL, AppInfo.helpURL, AppInfo.privacyURL]
            + AppLink.all.map(\.url) + OtherApp.all.map { AppInfo.storePage(id: $0.storeID) }
        for link in links {
            XCTAssertEqual(link?.scheme, "https")
        }
        XCTAssertFalse(OtherApp.all.contains { $0.storeID == AppInfo.storeID }, "清單裡不能有自己")
    }
}
