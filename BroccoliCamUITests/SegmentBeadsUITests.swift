import XCTest

/// 分段列上面的進度珠：一般字級、大字各截一張，看版面有沒有破。
/// 示範稿沒有分段線，用 -debugDemoSegments 把空行換成分段線、打開分段錄影（一共 6 段）。
/// 模擬器沒有相機、錄不了，「已留用」的綠珠子靠 StopMarkTests。珠子對旁白隱藏，這裡也找不到，只能看截圖。
/// 截圖檔名 screen- 開頭。
final class SegmentBeadsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "home", "-debugDemoScript", "time",
                               "-debugDemoSegments", "YES", "-promptAmount", "full"] + extra
        app.launch()
        return app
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

    /// 分段列的字在螢幕裡、沒有壓到錄影鍵。
    private func check(_ app: XCUIApplication, _ name: String) {
        dismissPermissionAlerts()
        let position = app.staticTexts["第 1／6 段"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: slow(30)), "沒有分段列")
        let record = app.buttons["開始錄影"].firstMatch
        XCTAssertTrue(record.exists, "沒有錄影鍵")
        XCTAssertTrue(record.isEnabled, "錄影鍵不能按")
        XCTAssertTrue(app.frame.contains(position.frame), "分段列跑出螢幕：\(position.frame)")
        XCTAssertLessThanOrEqual(position.frame.maxY, record.frame.minY, "分段列壓到錄影鍵")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testBeads() throws {
        check(launch(["-debugFakePreview", "YES"]), "screen-40-beads")
    }

    func testBeadsLargeText() throws {
        check(launch(["-debugFakePreview", "YES",
                      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
              "screen-42-beads-large")
    }

    /// 錄影中分段列收起來，時間旁邊要看得到錄到第幾段，而且不能壓到停止鍵。
    private func checkRolling(_ extra: [String], _ name: String) {
        let app = launch(["-debugFakePreview", "YES", "-debugFakeRolling", "YES",
                          "-countdown", "<integer>0</integer>", "-recordPrecheck", "<false/>"] + extra)
        dismissPermissionAlerts()
        let record = app.buttons["開始錄影"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: slow(30)), "沒有錄影鍵")
        let stop = app.buttons["停止"].firstMatch
        // 剛打開時還在讀段落，錄影鍵會先不理人。
        for _ in 0..<5 where !stop.exists {
            if record.exists, record.isHittable { record.tap() }
            _ = stop.waitForExistence(timeout: slow(3))
        }
        XCTAssertTrue(stop.exists, "沒有開始錄")
        let clock = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "錄了 0:", "第 1 段，共 6 段"))
            .firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: slow(5)), "時間旁邊沒有第幾段")
        if clock.exists, stop.exists {
            XCTAssertLessThanOrEqual(clock.frame.maxX, stop.frame.minX, "第幾段壓到停止鍵")
        }
        sleep(1)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRollingShowsPiece() throws {
        checkRolling([], "screen-43-rolling-piece")
    }

    func testRollingShowsPieceLargeText() throws {
        checkRolling(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"],
                     "screen-44-rolling-piece-large")
    }
}
