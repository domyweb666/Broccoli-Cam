import XCTest

/// 腳本頁：新增後沒打字就返回，不留空白的一篇；內文空著時可以套範本。
/// 截圖檔名 screen- 開頭：60 是剛新增、範本那一排還在，61 是套用之後，62 是分好三段的預覽。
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
}
