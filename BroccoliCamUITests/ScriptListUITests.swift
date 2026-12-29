import XCTest

/// 腳本頁：新增後沒打字就返回，不留空白的一篇；內文空著時可以套範本。
/// 截圖檔名 screen- 開頭：60 是剛新增、範本那一排還在，61 是套用之後，62 是分好三段的預覽。
/// 100 到 109 是範本頁。範本頁的測試用 -debugTemplates 存在另外一個檔，別的測試看不到它加的範本。
final class ScriptListUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 相機、麥克風、語音辨識的系統權限框會蓋在畫面上，有就按允許。
    private func dismissPermissionAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 {
            guard springboard.alerts.firstMatch.waitForExistence(timeout: slow(3)) else { return }
            let alert = springboard.alerts.firstMatch
            let allow = ["Allow", "允許", "OK", "好", "Allow While Using App", "使用 App 期間允許"]
                .map { alert.buttons[$0] }
                .first { $0.exists }
            guard let allow else { return }
            allow.tap()
        }
    }

    /// 編輯頁左上角的返回鈕。
    private func goBack(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    func testBlankScriptIsDroppedAndTemplateFills() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "home"]
        app.launch()
        dismissPermissionAlerts()

        let open = app.buttons["腳本"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: slow(30)), "主畫面沒有腳本鈕")
        sleep(3)
        open.tap()
        let add = app.buttons["新增腳本"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: slow(10)), "腳本頁沒打開")
        sleep(1)
        let before: Int = app.cells.count

        // 新增後什麼都不打就返回：列表不多一篇。
        add.tap()
        let template = app.buttons["script-template-howto"].firstMatch
        XCTAssertTrue(template.waitForExistence(timeout: slow(10)), "空白稿沒有範本那一排")
        sleep(2)
        shot(app, "screen-60-script-templates")
        // 「插入分段」以前是浮在鍵盤上的圓鈕，會壓住「使用這篇」。
        let insert = app.buttons["插入分段"].firstMatch
        let use = app.buttons["使用這篇"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: slow(10)), "打內文時沒有插入分段")
        XCTAssertTrue(use.exists, "底部列沒有使用這篇")
        XCTAssertFalse(insert.frame.intersects(use.frame), "插入分段壓到使用這篇")
        goBack(app)
        XCTAssertTrue(add.waitForExistence(timeout: slow(10)), "沒有回到列表")
        sleep(2)
        XCTAssertEqual(app.cells.count, before, "空白稿沒有收掉")

        // 套了範本就有字，返回後留著。
        add.tap()
        XCTAssertTrue(template.waitForExistence(timeout: slow(10)), "第二次新增沒有範本那一排")
        sleep(1)
        template.tap()
        sleep(2)
        shot(app, "screen-61-script-template-filled")
        XCTAssertFalse(template.exists, "套用之後範本那一排還在")
        goBack(app)
        XCTAssertTrue(add.waitForExistence(timeout: slow(10)), "沒有回到列表")
        sleep(2)
        XCTAssertEqual(app.cells.count, before + 1, "套了範本的那篇不見了")
    }

    /// 打字、插兩條分段線，再切到預覽看三段。
    func testInsertDividerSplitsScript() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "home"]
        app.launch()
        dismissPermissionAlerts()

        let open = app.buttons["腳本"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: slow(30)), "主畫面沒有腳本鈕")
        sleep(3)
        open.tap()
        let add = app.buttons["新增腳本"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: slow(10)), "腳本頁沒打開")
        sleep(1)
        add.tap()
        let insert = app.buttons["插入分段"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: slow(10)), "打內文時沒有插入分段")
        // 鍵盤還沒出來就打字，字會沒地方去。
        _ = app.keyboards.firstMatch.waitForExistence(timeout: slow(10))
        sleep(1)
        app.typeText("大家好，今天想跟你聊一本書。\n這本書改變了我看時間的方式。")
        insert.tap()
        app.typeText("第一個方法很簡單：\n每天早上先寫下三件事。")
        insert.tap()
        app.typeText("最後，記得每週回頭看一次。")
        sleep(1)

        let preview = app.buttons["預覽分段"].firstMatch
        XCTAssertTrue(preview.exists, "沒有預覽分段")
        preview.tap()
        sleep(2)
        shot(app, "screen-62-script-preview")
        // 沒插進去就只有一段，不會有「第 3 段」。
        let third = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '第 3 段'")).firstMatch
        XCTAssertTrue(third.exists, "兩條分段線沒有切成三段")
        XCTAssertFalse(insert.exists, "收起鍵盤後插入分段還在")
    }

    // MARK: - 範本頁

    /// 打開腳本頁、新增一篇，停在編輯頁。
    private func openNewScript(_ templates: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "home", "-debugTemplates", templates]
        app.launch()
        dismissPermissionAlerts()
        let open = app.buttons["腳本"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: slow(30)), "主畫面沒有腳本鈕")
        sleep(3)
        open.tap()
        let add = app.buttons["新增腳本"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: slow(10)), "腳本頁沒打開")
        sleep(1)
        add.tap()
        XCTAssertTrue(app.buttons["script-template-all"].firstMatch.waitForExistence(timeout: slow(10)), "沒有「全部範本」")
        sleep(2)
        return app
    }

    private func openLibrary(_ app: XCUIApplication) {
        app.buttons["script-template-all"].firstMatch.tap()
        XCTAssertTrue(app.buttons["template-add"].firstMatch.waitForExistence(timeout: slow(10)), "範本頁沒打開")
        sleep(1)
    }

    /// 範本頁裡內建的那一列。
    private func builtinRow(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "template-" + id).firstMatch
    }

    /// 範本頁裡自己的那一列：整列唸起來是「名字, 小字」。
    private func myRow(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'template-' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func waitUntil(_ element: XCUIElement, _ format: String, _ message: String) {
        let done = expectation(for: NSPredicate(format: format), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: slow(10)), .completed, message)
    }

    /// 填名字和內文，按儲存。
    private func fillTemplate(_ app: XCUIApplication, name: String) {
        let field = app.textFields["template-name"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: slow(10)), "新增範本沒打開")
        XCTAssertFalse(app.buttons["儲存"].firstMatch.isEnabled, "什麼都沒寫就能存")
        field.tap()
        _ = app.keyboards.firstMatch.waitForExistence(timeout: slow(10))
        sleep(1)
        field.typeText(name)
        let body = app.textViews["template-body"].firstMatch
        body.tap()
        sleep(1)
        app.typeText("這禮拜我看完")
        app.buttons["插入空格"].firstMatch.tap()
        app.typeText("。\n")
        app.buttons["插入提示"].firstMatch.tap()
        // 游標要停在括號裡面。
        app.typeText("講一句就好")
        sleep(1)
        let typed: String = (body.value as? String) ?? ""
        XCTAssertTrue(typed.contains("這禮拜我看完＿＿。"), "空格沒插對：\(typed)")
        XCTAssertTrue(typed.contains("（講一句就好）"), "提示沒插對：\(typed)")
    }

    /// 自己新增一份、改一份內建的再還原、刪掉自己的。
    func testTemplateLibraryAddEditRevertDelete() throws {
        let app = openNewScript("fresh")
        shot(app, "screen-100-all-templates-button")
        openLibrary(app)
        let empty = app.staticTexts["還沒有自己的範本"].firstMatch
        XCTAssertTrue(empty.exists, "沒有自己的範本時沒有說明")
        shot(app, "screen-101-templates-empty")

        // 新增。
        app.buttons["template-add"].firstMatch.tap()
        fillTemplate(app, name: "每週看書")
        shot(app, "screen-102-template-new")
        app.buttons["儲存"].firstMatch.tap()
        let mine = myRow(app, "每週看書")
        XCTAssertTrue(mine.waitForExistence(timeout: slow(10)), "新增的範本沒有出現")
        XCTAssertFalse(empty.exists, "有自己的範本了，說明還在")

        // 看全文、修改；按取消要先問。
        let three = builtinRow(app, "three")
        XCTAssertTrue(three.waitForExistence(timeout: slow(10)), "沒有整理三個重點")
        three.tap()
        let use = app.buttons["用這個範本"].firstMatch
        XCTAssertTrue(use.waitForExistence(timeout: slow(10)), "全文頁沒打開")
        sleep(1)
        shot(app, "screen-103-template-detail")
        app.buttons["修改"].firstMatch.tap()
        let name = app.textFields["template-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: slow(10)), "修改頁沒打開")
        sleep(1)
        name.tap()
        _ = app.keyboards.firstMatch.waitForExistence(timeout: slow(10))
        sleep(1)
        name.typeText("加長")
        sleep(1)
        shot(app, "screen-104-template-edit")
        app.buttons["取消"].firstMatch.tap()
        let stay = app.alerts.buttons["繼續寫"].firstMatch
        XCTAssertTrue(stay.waitForExistence(timeout: slow(5)), "改到一半按取消，沒有先問")
        stay.tap()
        sleep(1)
        app.buttons["儲存"].firstMatch.tap()
        XCTAssertTrue(use.waitForExistence(timeout: slow(10)), "存完沒有回到全文頁")
        sleep(1)
        // 範本頁疊在腳本頁上面，底下的導覽列可能也找得到，挑按得到的那一顆。
        let back = app.navigationBars.buttons.allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(back, "全文頁沒有返回鈕").tap()
        XCTAssertTrue(three.waitForExistence(timeout: slow(10)), "回不到範本頁")
        waitUntil(three, "label CONTAINS '改過'", "改過的沒有標出來")
        sleep(1)
        shot(app, "screen-105-templates-filled")

        // 長按內建的：還原成原本的。
        three.press(forDuration: 1.2)
        let revert = app.buttons["還原成原本的"].firstMatch
        XCTAssertTrue(revert.waitForExistence(timeout: slow(5)), "改過的長按沒有還原")
        XCTAssertFalse(app.buttons["刪除"].firstMatch.exists, "內建的不能刪")
        sleep(1)
        shot(app, "screen-106-template-menu-builtin")
        revert.tap()
        waitUntil(three, "NOT (label CONTAINS '改過')", "還原之後還寫改過")

        // 長按自己的：刪除要先問。
        sleep(1)
        mine.press(forDuration: 1.2)
        let delete = app.buttons["刪除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: slow(5)), "自己的長按沒有刪除")
        sleep(1)
        shot(app, "screen-107-template-menu-mine")
        delete.tap()
        let confirm = app.alerts.buttons["刪除"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: slow(5)), "刪除沒有先問")
        confirm.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: slow(10)), "刪掉了還在")
    }

    /// 把寫好的稿子存成範本；重開 App 還在，拿來用會填進新的一篇。
    func testSaveScriptAsTemplateAndUseAfterRelaunch() throws {
        var app = openNewScript("fresh")
        _ = app.keyboards.firstMatch.waitForExistence(timeout: slow(10))
        sleep(1)
        app.typeText("我今天來＿＿，這間店賣＿＿。")
        sleep(1)
        app.navigationBars.buttons["更多"].firstMatch.tap()
        let saveAs = app.buttons["存成範本"].firstMatch
        XCTAssertTrue(saveAs.waitForExistence(timeout: slow(5)), "更多裡沒有存成範本")
        sleep(1)
        shot(app, "screen-108-save-as-template")
        saveAs.tap()
        let name = app.textFields["template-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: slow(10)), "存成範本沒打開")
        // 稿子沒有標題，要先取名字才能存。
        XCTAssertFalse(app.buttons["儲存"].firstMatch.isEnabled, "沒有名字就能存")
        name.tap()
        _ = app.keyboards.firstMatch.waitForExistence(timeout: slow(10))
        sleep(1)
        name.typeText("去一間店")
        app.buttons["儲存"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.buttons["更多"].firstMatch.waitForExistence(timeout: slow(10)), "存完沒有回到稿子")
        sleep(2)
        app.terminate()

        app = openNewScript("keep")
        openLibrary(app)
        let mine = myRow(app, "去一間店")
        XCTAssertTrue(mine.waitForExistence(timeout: slow(10)), "重開 App，存的範本不見了")
        mine.tap()
        let use = app.buttons["用這個範本"].firstMatch
        XCTAssertTrue(use.waitForExistence(timeout: slow(10)), "全文頁沒打開")
        use.tap()
        waitUntil(app.buttons["template-add"].firstMatch, "exists == false", "用了範本，範本頁沒收起來")
        sleep(1)
        shot(app, "screen-109-template-applied")
        XCTAssertFalse(app.buttons["script-template-all"].firstMatch.exists, "套用之後範本那一排還在")
        let filled = app.textViews.matching(NSPredicate(format: "value CONTAINS '這間店賣'")).firstMatch
        XCTAssertTrue(filled.exists, "範本的字沒有填進稿子")
    }
}
