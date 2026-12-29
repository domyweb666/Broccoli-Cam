import XCTest
@testable import BroccoliCam

/// 範本頁的存檔：自己的範本、內建範本被改過的內容，重開還在；讀不到或壞掉的檔不能被蓋掉。
/// 每條測試用自己的暫存資料夾，不碰 App 的 templates.json。
final class TemplateLibraryTests: XCTestCase {
    private var folder: URL!
    private var file: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("templates-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("templates.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 存完、重新讀一份，等於重開 App。
    private func reopened(_ library: TemplateLibrary) -> TemplateLibrary {
        library.flush()
        return TemplateLibrary(fileURL: file)
    }

    private func builtin(_ library: TemplateLibrary, _ id: String) throws -> TemplateEntry {
        try XCTUnwrap(library.entry(.builtin(id)))
    }

    // MARK: - 自己的範本

    func testStartsWithOnlyBuiltins() {
        let library = TemplateLibrary(fileURL: file)
        XCTAssertTrue(library.mine.isEmpty)
        XCTAssertNil(library.errorMessage)
        XCTAssertEqual(library.builtinEntries.map(\.name), ScriptTemplates.all.map(\.name))
        XCTAssertFalse(library.builtinEntries.contains { $0.isChanged || $0.isMine })
        library.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "什麼都沒改就不寫檔")
    }

    func testMineSurviveReopen() throws {
        let library = TemplateLibrary(fileURL: file)
        let first = library.add(name: "每週看書", body: "（看了哪本）\n這禮拜我看完＿＿。")
        let second = library.add(name: "去一間店", body: "我今天來＿＿。")
        library.update(.mine(first), name: "每週一本書", body: "這禮拜我看完＿＿，很好看。")

        let again = reopened(library)
        XCTAssertEqual(again.mine.map(\.id), [second, first], "新的在最上面")
        XCTAssertEqual(again.mine.last?.name, "每週一本書")
        XCTAssertEqual(again.mine.last?.body, "這禮拜我看完＿＿，很好看。")

        again.delete(second)
        XCTAssertEqual(reopened(again).mine.map(\.id), [first])
    }

    func testSubtitleIsFirstSpokenLine() throws {
        let library = TemplateLibrary(fileURL: file)
        let id = library.add(name: "每週看書", body: "（看了哪本）\n\n這禮拜我看完＿＿。\n（結尾）")
        XCTAssertEqual(library.entry(.mine(id))?.subtitle, "這禮拜我看完＿＿。")
        let hints = library.add(name: "只有提示", body: "（先想好）\n（再開始）")
        XCTAssertEqual(library.entry(.mine(hints))?.subtitle, "（先想好）")
    }

    // MARK: - 內建範本

    func testEditedBuiltinSurvivesReopen() throws {
        let library = TemplateLibrary(fileURL: file)
        let before = try builtin(library, "howto")
        library.update(.builtin("howto"), name: "教做菜", body: "先洗菜，再＿＿。")

        let again = reopened(library)
        let after = try builtin(again, "howto")
        XCTAssertEqual(after.name, "教做菜")
        XCTAssertEqual(after.body, "先洗菜，再＿＿。")
        XCTAssertTrue(after.isChanged)
        XCTAssertEqual(after.subtitle, before.subtitle)
        // 改的只有這一份，位置也沒動。
        XCTAssertEqual(again.builtinEntries.filter(\.isChanged).map(\.ref), [.builtin("howto")])
        XCTAssertEqual(again.builtinEntries.map(\.ref), ScriptTemplates.all.map { TemplateRef.builtin($0.id) })
    }

    func testRevertGivesOriginalBackAndCanBeUndone() throws {
        let library = TemplateLibrary(fileURL: file)
        let original = try builtin(library, "book")
        library.update(.builtin("book"), name: "說書", body: "這本書＿＿。")
        let old = try XCTUnwrap(library.revert("book"))
        XCTAssertEqual(try builtin(library, "book"), original)
        XCTAssertEqual(try builtin(reopened(library), "book"), original)
        XCTAssertNil(library.revert("book"), "沒改過就沒有東西可以還原")

        library.update(.builtin("book"), name: old.name, body: old.body)
        XCTAssertEqual(try builtin(reopened(library), "book").name, "說書")
    }

    func testTypingTheOriginalBackIsNotAChange() throws {
        let library = TemplateLibrary(fileURL: file)
        let original = try builtin(library, "news")
        library.update(.builtin("news"), name: original.name, body: original.body)
        XCTAssertTrue(library.edits.isEmpty)
        library.update(.builtin("news"), name: "新聞", body: original.body)
        XCTAssertTrue(try builtin(library, "news").isChanged)
        library.update(.builtin("news"), name: original.name, body: original.body)
        XCTAssertFalse(try builtin(library, "news").isChanged)
        XCTAssertTrue(library.edits.isEmpty)
    }

    /// 以後拿掉某一份內建範本，別份改過的內容不能跟著不見，那一筆也先留著。
    func testEditOfUnknownBuiltinIsKept() throws {
        let stored = #"{"version":1,"mine":[],"edits":{"gone":{"name":"舊的","body":"舊內文"},"story":{"name":"我的故事","body":"那天我＿＿"}}}"#
        try Data(stored.utf8).write(to: file)
        let library = TemplateLibrary(fileURL: file)
        XCTAssertEqual(try builtin(library, "story").name, "我的故事")
        XCTAssertEqual(library.builtinEntries.count, ScriptTemplates.all.count)
        library.add(name: "新的", body: "內文")
        XCTAssertEqual(reopened(library).edits["gone"]?.body, "舊內文")
    }

    // MARK: - 複製、刪除

    func testDuplicate() throws {
        let library = TemplateLibrary(fileURL: file)
        let bottom = library.add(name: "下面", body: "一")
        let top = library.add(name: "上面", body: "二")
        let copy = try XCTUnwrap(library.duplicate(.mine(top)))
        XCTAssertEqual(library.mine.map(\.id), [top, copy, bottom], "複本排在原本那份下面")
        XCTAssertEqual(library.mine[1].name, "上面 複本")
        XCTAssertEqual(library.mine[1].body, "二")

        // 內建的複製成自己的，改過的話複製改過的字；內建那份不動。
        library.update(.builtin("intro"), name: "我是誰", body: "我是＿＿。")
        let mine = try XCTUnwrap(library.duplicate(.builtin("intro")))
        XCTAssertEqual(library.mine.first?.id, mine)
        XCTAssertEqual(library.mine.first?.name, "我是誰 複本")
        XCTAssertEqual(library.mine.first?.body, "我是＿＿。")
        XCTAssertEqual(try builtin(library, "intro").name, "我是誰")
        XCTAssertEqual(reopened(library).mine.map(\.id), [mine, top, copy, bottom])
        XCTAssertNil(library.duplicate(.mine(UUID())))
    }

    // MARK: - 檔案壞掉、讀不到

    func testBrokenFileIsKeptAside() throws {
        let broken = Data("這不是範本檔".utf8)
        try broken.write(to: file)
        let library = TemplateLibrary(fileURL: file)
        XCTAssertNotNil(library.errorMessage)
        XCTAssertTrue(library.mine.isEmpty)
        library.add(name: "新的", body: "內文")
        XCTAssertEqual(reopened(library).mine.map(\.name), ["新的"])

        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("templates-bad-") }
        XCTAssertEqual(kept.count, 1, "壞檔要改名留底")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(kept.first)), broken)
    }

    /// 手機重開機後還沒解鎖過，檔案在、但是讀不到。這裡放一個同名資料夾來代替。
    func testUnreadableFileIsNotOverwritten() throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let library = TemplateLibrary(fileURL: file)
        XCTAssertNotNil(library.errorMessage)
        let added = library.add(name: "等的時候加的", body: "內文")
        library.update(.builtin("trial"), name: "我試了十天", body: "我試了＿＿。")
        library.flush()
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder))
        XCTAssertTrue(isFolder.boolValue, "讀不到的時候寫進去了")

        library.retryLoad()
        XCTAssertNotNil(library.errorMessage, "還是讀不到就繼續等")

        // 解鎖了：原本存的要在，等的時候加的、改的也要在。
        try FileManager.default.removeItem(at: file)
        let old = UUID()
        let stored = """
        {"version":1,"mine":[{"id":"\(old.uuidString)","name":"原本的","body":"舊內文"}],
        "edits":{"trial":{"name":"舊名字","body":"舊"},"event":{"name":"我的活動","body":"時間是＿＿"}}}
        """
        try Data(stored.utf8).write(to: file)
        library.retryLoad()
        XCTAssertNil(library.errorMessage)
        let again = reopened(library)
        XCTAssertEqual(again.mine.map(\.id), [added, old])
        XCTAssertEqual(try builtin(again, "trial").name, "我試了十天")
        XCTAssertEqual(try builtin(again, "event").name, "我的活動")
    }

    // MARK: - 全文頁的排版

    func testLinesSplitHintsAndBlanks() {
        let lines = TemplateLine.lines(of: "（開頭）\n我＿＿了＿＿年。\n\n---\n講完了")
        XCTAssertEqual(lines, [
            .hint("（開頭）"),
            .say([
                TemplateLine.Piece(text: "我", isBlank: false),
                TemplateLine.Piece(text: "＿＿", isBlank: true),
                TemplateLine.Piece(text: "了", isBlank: false),
                TemplateLine.Piece(text: "＿＿", isBlank: true),
                TemplateLine.Piece(text: "年。", isBlank: false)
            ]),
            .gap,
            .divider,
            .say([TemplateLine.Piece(text: "講完了", isBlank: false)])
        ])
    }
}
