import XCTest

/// 「畫面」頁的截圖和操作：推近、配圖、開場大標題、人名條。用模擬器版才有的示範專案（-debugDemoProject look）直接打開，
/// lookFinish 是同一份專案的完成頁（見 DemoProject.makeLook）。截圖檔名 screen-look- 開頭。
final class LookEditorUITests: XCTestCase {
    override func setUpWithError() throws {
        // 一步沒過也繼續截後面的圖，才看得到整串畫面。
        continueAfterFailure = true
    }

    private func launch(_ mode: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", mode, "-debugPhotoResult", "ok"] + extra
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    private func buttonStarting(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func expect(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    private func expectValue(_ element: XCUIElement, _ value: String, _ what: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let same = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [same], timeout: slow(10)), .completed, what, file: file, line: line)
    }

    /// 等按得到再點；第一下沒反應（CI 上剛開頁偶爾會）再點一次。
    private func tapWhenReady(_ element: XCUIElement, until next: XCUIElement, timeout: TimeInterval) {
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: element)], timeout: slow(30))
        element.tap()
        if !next.waitForExistence(timeout: slow(20)), element.exists, element.isHittable {
            element.tap()
        }
        _ = next.waitForExistence(timeout: slow(timeout))
    }

    /// 影片固定在上面，只有下半部會捲。從最左邊的空白慢慢拖，不會按到開關。up 是往下看。
    private func drag(_ app: XCUIApplication, up: Bool) {
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.80))
        let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.60))
        let from = up ? low : high
        from.press(forDuration: 0.05, thenDragTo: up ? high : low, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, up: Bool = true, times: Int = 12) {
        for _ in 0..<times {
            if element.exists, element.isHittable { return }
            drag(app, up: up)
        }
    }

    /// 開關在整列的最右邊，點正中間只會點到字。
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    func testLookScreens() throws {
        let app = launch("look")

        // 1. 打開：三個開關都開著
        let push = app.switches["自動推近"].firstMatch
        expect(push, "自動推近", timeout: 420)
        expectValue(push, "1", "自動推近應該開著")
        expect(text(app, "剪掉的地方和重點句，畫面會稍微放大。"), "自動推近的說明")
        let count = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "現在有 ")).firstMatch
        expect(count, "現在有 N 處")
        XCTAssertFalse(button(app, "復原").isEnabled, "還沒改過，復原應該是停用的")
        expect(button(app, "完成"), "完成")
        sleep(1)
        shot(app, "screen-look-01-open")

        // 2. 開場大標題：關掉再打開，影片會停在標題那幾秒
        let opener = app.switches["開場大標題"].firstMatch
        scrollTo(opener, in: app)
        flip(opener)
        expectValue(opener, "0", "開場大標題關不掉")
        flip(opener)
        expectValue(opener, "1", "開場大標題打不開")
        expect(app.textFields["大標題"].firstMatch, "大標題的欄位")
        sleep(2)
        shot(app, "screen-look-02-opener")

        // 3. 三個開關全開的樣子
        let name = app.textFields["名字"].firstMatch
        scrollTo(name, in: app)
        expect(name, "名字的欄位")
        expect(app.textFields["身分"].firstMatch, "身分的欄位")
        sleep(1)
        shot(app, "screen-look-03-switches")

        // 4. 第一句的推近鍵：按了會變，復原會退回
        let first = app.buttons.matching(NSPredicate(format: "label == %@", "推近")).firstMatch
        scrollTo(first, in: app)
        expect(first, "推近鍵")
        expectValue(first, "關", "第一句一開始沒有推近")
        first.tap()
        expectValue(first, "開", "按了推近鍵沒有變")
        sleep(1)
        shot(app, "screen-look-04-pushed")
        button(app, "復原").tap()
        expectValue(first, "關", "復原沒有退回推近")

        // 5. 有配圖的兩句
        let full = text(app, "配圖・全螢幕")
        let card = text(app, "配圖・上方小卡")
        scrollTo(card, in: app, times: 20)
        expect(full, "配圖・全螢幕")
        expect(card, "配圖・上方小卡")
        sleep(1)
        shot(app, "screen-look-05-picture-rows")

        // 6. 點有配圖的句子，影片跳到那裡
        let fullLine = text(app, "我們先從一天的開頭講起")
        scrollTo(fullLine, in: app, up: false, times: 4)
        fullLine.tap()
        sleep(2)
        shot(app, "screen-look-06-picture-full")
        let cardLine = text(app, "早上起床先不要看手機")
        scrollTo(cardLine, in: app, times: 4)
        cardLine.tap()
        sleep(2)
        shot(app, "screen-look-07-picture-card")

        // 7. 點縮圖換放法，再復原
        let thumbnail = button(app, "這句的配圖")
        scrollTo(thumbnail, in: app, up: false, times: 4)
        thumbnail.tap()
        expect(button(app, "換一張"), "換一張")
        expect(button(app, "拿掉"), "拿掉")
        sleep(1)
        shot(app, "screen-look-08-picture-menu")
        button(app, "上方小卡").tap()
        let changed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: full)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: slow(10)), .completed, "換成上方小卡，還寫著全螢幕")
        button(app, "復原").tap()
        expect(full, "復原後回到全螢幕", timeout: 10)

        // 8. 以後每支都這樣（每次做示範專案都會清掉，不會留給別的測試）
        let remember = button(app, "以後每支都這樣")
        scrollTo(remember, in: app, times: 40)
        expect(remember, "以後每支都這樣")
        remember.tap()
        expect(button(app, "記住了"), "記住了")
        shot(app, "screen-look-09-remembered")
    }

    /// 完成頁的「畫面」列：寫做了什麼，點了打開「畫面」頁，完成回來。
    func testFinishRow() throws {
        let app = launch("lookFinish")
        // 整輪第一條，模擬器剛開機；Intel 的機器做示範影片量到過八分多鐘。
        expect(button(app, "匯出到照片"), "匯出到照片", timeout: 900)
        let row = buttonStarting(app, "畫面：推近 ")
        expect(row, "畫面：推近 N 處", timeout: 30)
        XCTAssertTrue(row.label.hasSuffix("・配圖 2 張・大標題・人名條"), "畫面列寫的不對：\(row.label)")
        sleep(2)
        shot(app, "screen-look-10-finish-row")

        let push = app.switches["自動推近"].firstMatch
        tapWhenReady(row, until: push, timeout: 60)
        expect(push, "從完成頁打開「畫面」")
        button(app, "完成").tap()
        expect(button(app, "匯出到照片"), "回到完成頁", timeout: 20)
        expect(row, "回來之後畫面列還在", timeout: 10)
    }

    /// 剛錄完、什麼都還沒加：點進去打開大標題，字先用稿子第一句，回完成頁寫著大標題。
    func testFromFreshFinish() throws {
        let app = launch("finish")
        let row = button(app, "畫面：還沒加")
        expect(row, "畫面：還沒加", timeout: 420)
        let opener = app.switches["開場大標題"].firstMatch
        tapWhenReady(row, until: opener, timeout: 60)
        expect(opener, "開場大標題")
        XCTAssertFalse(app.buttons["推近"].firstMatch.exists, "自動推近關著，不該有推近鍵")
        shot(app, "screen-look-11-fresh")
        flip(opener)
        expect(app.textFields["大標題"].firstMatch, "大標題的欄位")
        expectValue(app.textFields["大標題"].firstMatch, "大家好，今天想跟你聊一本書", "大標題沒有先帶稿子第一句")
        button(app, "完成").tap()
        expect(button(app, "畫面：大標題"), "畫面：大標題", timeout: 20)
    }

    /// 系統字級放大到輔助使用的大字：要能捲、不爆版。
    func testLargeText() throws {
        let app = launch("look", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        expect(app.switches["自動推近"].firstMatch, "自動推近", timeout: 420)
        sleep(1)
        shot(app, "screen-look-12-large")
        let first = app.buttons.matching(NSPredicate(format: "label == %@", "推近")).firstMatch
        scrollTo(first, in: app, times: 20)
        XCTAssertTrue(first.isHittable, "大字捲不到推近鍵")
        shot(app, "screen-look-13-large-rows")
    }
}
