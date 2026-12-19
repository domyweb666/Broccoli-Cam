import XCTest

/// 暫時的：從開場走到支援對話並截圖，不送出任何訊息。App 固定深色，所以只跑一般字級和最大字級
final class SupportShots: XCTestCase {
    private let app = XCUIApplication()
    private var prefix = ""

    private func shot(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = "support-\(prefix)-\(name)"
        item.lifetime = .keepAlways
        add(item)
    }

    private func element(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    /// 相機、麥克風、語音辨識的系統權限框，有就按允許
    private func dismissPermissionAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<5 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 4) else { return }
            let allow = ["Allow", "允許", "OK", "好", "Allow While Using App", "使用 App 期間允許"]
                .map { alert.buttons[$0] }
                .first { $0.exists }
            guard let allow else { return }
            allow.tap()
            sleep(1)
        }
    }

    func testDark() {
        walk("dark", [])
    }

    func testLarge() {
        walk("large", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    private func walk(_ name: String, _ extra: [String]) {
        continueAfterFailure = false
        prefix = name
        app.launchArguments += ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"] + extra
        app.launch()
        dismissPermissionAlerts()
        let start = app.buttons["繼續"].firstMatch
        if start.waitForExistence(timeout: 5) {
            shot("0-permission")
            start.tap()
            dismissPermissionAlerts()
        }
        let settings = app.buttons["設定"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "沒有到主畫面")
        sleep(3)
        shot("0-launch")
        settings.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 10), "設定頁沒打開")
        sleep(1)

        let row = element("支援對話")
        var tries = 0
        while !(row.exists && row.isHittable && row.frame.midY < app.frame.height * 0.75), tries < 60 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        sleep(1)
        shot("1-settings")
        row.tap()
        let new = element("回報新問題")
        XCTAssertTrue(new.waitForExistence(timeout: 10), "清單頁沒打開")
        sleep(2)
        shot("2-list")
        app.swipeUp()
        sleep(1)
        shot("2-list-scrolled")
        app.swipeDown()
        sleep(1)

        new.tap()
        sleep(2)
        shot("3-chat")
        app.swipeUp()
        sleep(1)
        shot("3-chat-scrolled")
        let field = app.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType IN {49, 52}")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "沒有輸入框")
        field.tap()
        sleep(1)
        field.typeText("提詞捲到一半會停下來，要再按一次才會動\n第二行")
        sleep(1)
        shot("4-typing")
        XCTAssertTrue((field.value as? String ?? "").contains("第二行"), "字沒有進到輸入框")
        // 只看按得下去，不按
        XCTAssertTrue(element("傳送").isEnabled, "打了字還不能送")
        XCTAssertTrue(element("附上截圖").exists, "沒有附圖鈕")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(new.waitForExistence(timeout: 10), "沒有回到清單頁")
        sleep(1)
        shot("5-back-list")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 10), "沒有回到設定頁")
        XCTAssertTrue(app.buttons["完成"].firstMatch.exists, "設定頁的完成不見了")
        sleep(1)
        shot("5-back-settings")
    }
}
