import XCTest

/// 12 月改版的幾個畫面只截圖、看版面有沒有破（文字被切、元件重疊），不按流程。
/// 用示範模式直接打開：home 相機主畫面（模擬器沒有鏡頭，預覽是黑的）、materials 素材頁、achievements 成就頁。
/// 截圖檔名 screen- 開頭。
final class ScreensUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ mode: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", mode] + extra
        app.launch()
        return app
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
            guard springboard.alerts.firstMatch.waitForExistence(timeout: 3) else { return }
            let alert = springboard.alerts.firstMatch
            let allow = ["Allow", "允許", "OK", "好", "Allow While Using App", "使用 App 期間允許"]
                .map { alert.buttons[$0] }
                .first { $0.exists }
            guard let allow else { return }
            allow.tap()
        }
    }

    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func testHomeSeparated() throws {
        let app = launch("home", ["-cameraLayout", "separated"])
        dismissPermissionAlerts()
        sleep(4)
        shot(app, "screen-01-home-b")
    }

    func testHomeOverlay() throws {
        let app = launch("home", ["-cameraLayout", "overlay"])
        dismissPermissionAlerts()
        sleep(4)
        shot(app, "screen-02-home-a")
    }

    func testMaterials() throws {
        let app = launch("materials")
        XCTAssertTrue(app.buttons["成就"].firstMatch.waitForExistence(timeout: 180), "素材頁沒打開")
        sleep(3)
        shot(app, "screen-03-materials")
    }

    func testAchievements() throws {
        let app = launch("achievements")
        XCTAssertTrue(text(app, "開錄了").waitForExistence(timeout: 30)
                      || app.staticTexts.count > 3, "成就頁沒打開")
        sleep(2)
        shot(app, "screen-04-achievements")
        app.swipeUp()
        sleep(1)
        shot(app, "screen-05-achievements-scrolled")
    }

    func testAchievementsLargeText() throws {
        let app = launch("achievements", ["-UIPreferredContentSizeCategoryName",
                                          "UICTContentSizeCategoryAccessibilityL"])
        sleep(4)
        shot(app, "screen-06-achievements-large")
    }
}
