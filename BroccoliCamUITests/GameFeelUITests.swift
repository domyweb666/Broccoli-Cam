import XCTest

/// 遊戲化手感的畫面截圖：完成頁一鍵整理之後的收工結算卡，一般字級和輔助使用的大字各一張。
/// 示範影片 1:44，一鍵整理剛好剪 6 處共 0:18（見 DemoProject）。截圖檔名 finish- 開頭。
/// 數字往上跳的時候，旁白和這裡讀到的一開始就是最後的值，所以不用等動畫。
final class GameFeelUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "finish", "-debugPhotoResult", "ok"] + extra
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

    private func expect(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    /// 往下捲到按得到為止。
    private func scrollDown(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<6 where !element.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
    }

    private func tidy(_ app: XCUIApplication) {
        let start = app.buttons["一鍵整理：剪掉停頓和重講、優化聲音"].firstMatch
        expect(start, "一鍵整理", timeout: 180)
        let ready = NSPredicate(format: "isEnabled == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: start)], timeout: slow(30))
        scrollDown(app, to: start)
        start.tap()
        let done = text(app, "已整理")
        if !done.waitForExistence(timeout: slow(20)), start.exists, start.isHittable { start.tap() }
        expect(done, "已整理", timeout: 120)
    }

    private func checkCard(_ app: XCUIApplication) {
        expect(text(app, "這支收工了"), "這支收工了")
        expect(text(app, "錄了 1 段"), "錄了 1 段")
        expect(text(app, "剪掉停頓和重講 6 處"), "剪掉停頓和重講 6 處")
        expect(text(app, "變短了 0:18"), "變短了 0:18")
        expect(text(app, "可以出片了"), "可以出片了")
        // 沒有補錄，不列。
        let patched = NSPredicate(format: "label BEGINSWITH %@", "補錄救回")
        XCTAssertEqual(app.descendants(matching: .any).matching(patched).count, 0, "沒補錄卻列了補錄救回")
        // 卡片裡那顆是唯一的一顆。
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "匯出到照片")).count, 1,
                       "匯出到照片應該只有一顆")
    }

    func testWrapUpCard() throws {
        let app = launch()
        expect(app.buttons["匯出到照片"].firstMatch, "匯出到照片", timeout: 180)
        XCTAssertFalse(text(app, "這支收工了").exists, "還沒整理就出了結算卡")
        tidy(app)
        checkCard(app)
        // 等紙片飛完再截。
        sleep(2)
        shot(app, "finish-07-wrapup")

        // 復原：卡片收掉，匯出到照片回到清單下面。
        app.buttons["復原"].firstMatch.tap()
        expect(app.buttons["剪輯：還沒剪"].firstMatch, "復原後剪輯回到還沒剪", timeout: 20)
        XCTAssertFalse(text(app, "這支收工了").exists, "復原之後結算卡還在")
        expect(app.buttons["匯出到照片"].firstMatch, "復原後還有匯出到照片")
    }

    func testWrapUpCardLargeText() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        expect(app.buttons["匯出到照片"].firstMatch, "匯出到照片", timeout: 180)
        tidy(app)
        checkCard(app)
        sleep(2)
        shot(app, "finish-08-wrapup-large-text")
        let export = app.buttons["匯出到照片"].firstMatch
        scrollDown(app, to: export)
        XCTAssertTrue(export.isHittable, "大字時捲不到匯出到照片")
        shot(app, "finish-08b-wrapup-large-text-bottom")
    }
}
