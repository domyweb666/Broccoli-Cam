import XCTest

/// 12 月改版的幾個畫面只截圖、看版面有沒有破（文字被切、元件重疊），不按流程。
/// 用示範模式直接打開：home 相機主畫面（模擬器沒有鏡頭，預覽是黑的）、materials 素材頁、achievements 成就頁、
/// settings 設定頁（最上面是成就卡，往下捲兩次截到底）。素材頁另外截一張字放大（XXL）的。
/// 錄前檢查的小卡用 home 加 -debugPrecheck（假裝量到背光和太吵），按錄影鍵等小卡出來，一般字級和大字各一張。
/// 錄前暖身用 home 按「暖身」，呼吸那步和最後一頁各截一張。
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
        // 提詞要緊靠鏡頭：狀態排（麥克風、比例、優化、暖身）都在畫面下半部。
        let warm = app.buttons["暖身"].firstMatch
        XCTAssertTrue(warm.exists, "主畫面沒有暖身鈕")
        XCTAssertGreaterThan(warm.frame.minY, app.frame.height * 0.6, "狀態排還在上面")
        let record = app.buttons["開始錄影"].firstMatch
        XCTAssertLessThanOrEqual(warm.frame.maxY, record.frame.minY + 8, "狀態排壓到錄影鍵")
    }

    /// 整篇漏講的補錄：字再多，錄影鍵、重錄、用這段都要在螢幕裡。
    func testLongPatchKeepsControlsOnScreen() throws {
        let app = launch("patch")
        dismissPermissionAlerts()
        let record = app.buttons["開始補錄"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 30), "沒有補錄的錄影鍵")
        sleep(1)
        shot(app, "screen-16-patch-long")
        for name in ["開始補錄", "重錄", "用這段", "取消補錄"] {
            let frame = app.buttons[name].firstMatch.frame
            XCTAssertFalse(frame.isEmpty, "沒有：\(name)")
            XCTAssertTrue(app.frame.contains(frame), "\(name) 跑出螢幕：\(frame)")
        }
    }

    /// 一次補三處：留用就到下一處，可以前後換；先離開會問錄好的要不要補進去；三處都留用就一起交出去。
    func testPatchManyLikeSegments() throws {
        let app = launch("patches", ["-debugFakePatch", "YES"])
        func recordOne() {
            app.buttons["開始補錄"].firstMatch.tap()
            let stop = app.buttons["停"].firstMatch
            XCTAssertTrue(stop.waitForExistence(timeout: 5), "沒有開始錄")
            stop.tap()
            let keep = app.buttons["留用"].firstMatch
            XCTAssertTrue(keep.waitForExistence(timeout: 5), "錄完沒有留用")
            keep.tap()
        }
        XCTAssertTrue(text(app, "第 1／3 處").waitForExistence(timeout: 30), "沒有寫第幾處")
        recordOne()
        XCTAssertTrue(text(app, "第 2／3 處").waitForExistence(timeout: 5), "留用之後沒到下一處")
        XCTAssertTrue(app.buttons["補這 1 處"].firstMatch.exists, "不能先補錄好的")
        shot(app, "screen-20-patch-many")
        app.buttons["下一處"].firstMatch.tap()
        XCTAssertTrue(text(app, "第 3／3 處").waitForExistence(timeout: 5), "不能往下換")
        recordOne()
        XCTAssertTrue(text(app, "第 2／3 處").waitForExistence(timeout: 5), "沒有回到還沒錄的那處")
        app.buttons["取消補錄"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "錄好兩處就離開，沒有先問")
        app.alerts.buttons["繼續錄"].firstMatch.tap()
        recordOne()
        XCTAssertTrue(text(app, "收到 3 處").waitForExistence(timeout: 10), "三處沒有一起交出去")
    }

    /// 漏講五處：先列三處，點「還有 2 處」全部展開，每處都有補錄鍵；收起又回到三處。
    func testEveryMissCanBePatched() throws {
        let app = launch("misses")
        let patches = app.buttons.matching(NSPredicate(format: "label == %@", "補錄"))
        let more = app.buttons["還有 2 處"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 30), "沒有「還有 2 處」")
        XCTAssertEqual(patches.count, 3)
        more.tap()
        let fold = app.buttons["收起"].firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: 5), "沒有展開")
        XCTAssertEqual(patches.count, 5, "展開之後有漏講沒有補錄鍵")
        XCTAssertTrue(app.buttons["一次補錄 5 處"].firstMatch.exists, "沒有「一次補錄 5 處」")
        shot(app, "screen-19-misses-all")
        fold.tap()
        XCTAssertTrue(more.waitForExistence(timeout: 5), "沒有收起來")
        XCTAssertEqual(patches.count, 3)
    }

    /// 編輯到一半 App 被關掉（而且已經存過照片）：重開有「接著編輯」，按了回到完成頁，剪掉的那段還在。
    func testResumeEditing() throws {
        let app = launch("resume")
        dismissPermissionAlerts()
        let resume = app.buttons["接著編輯"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 180), "重開沒有「接著編輯」")
        // 示範影片做好之後才進主畫面，權限框這時才會出來。
        dismissPermissionAlerts()
        shot(app, "screen-17-resume-notice")
        resume.tap()
        XCTAssertTrue(app.buttons["匯出到照片"].firstMatch.waitForExistence(timeout: 30), "沒有回到完成頁")
        let facts = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "原本 1:44")).firstMatch
        XCTAssertTrue(facts.waitForExistence(timeout: 30), "剪掉的那段不見了")
        XCTAssertTrue(app.buttons["再錄一支"].firstMatch.exists, "存過照片的不該再問要不要丟掉")
        shot(app, "screen-18-resume-finish")
        // 離開完成頁就不算編輯中了，提示條不該再出（也免得留到別的測試的主畫面截圖裡）。
        app.buttons["再錄一支"].firstMatch.tap()
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: 15), "沒有回到主畫面")
        XCTAssertFalse(app.buttons["接著編輯"].firstMatch.exists, "離開之後還在問要不要接著編輯")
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

    func testSettings() throws {
        let app = launch("settings")
        XCTAssertTrue(text(app, "所有成就").waitForExistence(timeout: 30), "設定頁沒打開")
        sleep(1)
        shot(app, "screen-07-settings")
        app.swipeUp()
        sleep(1)
        shot(app, "screen-08-settings-scrolled")
        app.swipeUp()
        sleep(1)
        shot(app, "screen-09-settings-bottom")
    }

    /// 按錄影鍵，等錄前檢查的小卡。清單剛開時還在讀，錄影鍵會先不理人，沒出來就再按一次。
    private func openPrecheckCard(_ app: XCUIApplication) -> Bool {
        let record = app.buttons["開始錄影"].firstMatch
        guard record.waitForExistence(timeout: 30) else { return false }
        for _ in 0..<5 {
            if record.exists, record.isHittable { record.tap() }
            if app.buttons["照樣錄"].firstMatch.waitForExistence(timeout: 4) { return true }
        }
        return false
    }

    func testPrecheckCard() throws {
        let app = launch("home", ["-cameraLayout", "separated", "-debugPrecheck", "backlight,noisy"])
        dismissPermissionAlerts()
        sleep(2)
        XCTAssertTrue(openPrecheckCard(app), "錄前檢查的小卡沒出來")
        sleep(1)
        shot(app, "screen-11-precheck")
        // 「我改一下」：小卡收掉、回到待機，錄影鍵還是「開始錄影」。
        app.buttons["我改一下"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(app.buttons["照樣錄"].firstMatch.exists, "按了我改一下，小卡沒收掉")
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: 5), "小卡收掉後沒回到待機")
        shot(app, "screen-12-precheck-closed")
    }

    func testPrecheckCardLargeText() throws {
        let app = launch("home", ["-cameraLayout", "overlay", "-debugPrecheck", "dark,noisy",
                                  "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"])
        dismissPermissionAlerts()
        sleep(2)
        XCTAssertTrue(openPrecheckCard(app), "錄前檢查的小卡沒出來（大字）")
        sleep(1)
        shot(app, "screen-13-precheck-large")
    }

    /// 錄前暖身：主畫面狀態排的「暖身」按下去，呼吸那步截一張；繞口令按「下一步」，等到最後一頁再截一張。
    /// 按「好了」回到待機，錄影鍵還是「開始錄影」。
    func testWarmup() throws {
        let app = launch("home", ["-cameraLayout", "separated"])
        dismissPermissionAlerts()
        sleep(2)
        let warm = app.buttons["暖身"].firstMatch
        XCTAssertTrue(warm.waitForExistence(timeout: 10), "主畫面沒有暖身鈕")
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: warm)], timeout: 10)
        warm.tap()
        let breathe = text(app, "先呼吸兩次")
        if !breathe.waitForExistence(timeout: 5), warm.exists, warm.isHittable {
            warm.tap()
        }
        XCTAssertTrue(breathe.waitForExistence(timeout: 5), "暖身沒有開始")
        XCTAssertTrue(app.buttons["跳過"].firstMatch.exists, "暖身右上角沒有跳過")
        sleep(1)
        shot(app, "screen-14-warmup-breathe")

        let next = app.buttons["下一步"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 30), "沒有走到繞口令")
        next.tap()
        let record = app.buttons["開始錄"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 15), "沒有走到最後一頁")
        XCTAssertTrue(app.buttons["好了"].firstMatch.exists, "最後一頁沒有「好了」")
        sleep(1)
        shot(app, "screen-15-warmup-done")

        app.buttons["好了"].firstMatch.tap()
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: 5), "按了好了沒回到待機")
        XCTAssertFalse(record.exists, "按了好了，暖身沒收掉")
    }

    /// 設定關掉錄前暖身，主畫面就沒有暖身鈕。
    func testWarmupOff() throws {
        let app = launch("home", ["-cameraLayout", "separated", "-recordWarmup", "<false/>"])
        dismissPermissionAlerts()
        sleep(3)
        XCTAssertFalse(app.buttons["暖身"].firstMatch.exists, "關掉錄前暖身還看得到暖身鈕")
    }

    func testMaterialsLargeText() throws {
        let app = launch("materials", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"])
        XCTAssertTrue(app.buttons["成就"].firstMatch.waitForExistence(timeout: 180), "素材頁沒打開")
        sleep(3)
        shot(app, "screen-10-materials-large")
    }
}
