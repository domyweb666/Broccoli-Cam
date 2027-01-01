import XCTest

/// 收費畫面：匯出半頁那行小字、付費頁、按下買斷的幾種結果、設定頁那一列和「後製全開」內頁。
/// 額度和買斷的結果用 -debugPass、-debugPurchase 指定（見 PassDemo），不連 App Store，價格 NT$123 是假的。
/// 截圖檔名 screen-7x- 開頭。
final class PaywallUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private let price = "NT$123 買斷"
    private let original = "這次先存原片"
    private let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private func launch(_ mode: String, pass: String, purchase: String = "success",
                        _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", mode, "-debugPhotoResult", "ok",
                               "-debugPass", pass, "-debugPurchase", purchase] + extra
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

    private func textStarting(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func containing(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    /// 存好頁的標題，旁白念「1:26・已存到照片」。
    private func savedTitle(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", "・已存到照片")).firstMatch
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    private func expect(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    /// 往下捲到按得到為止。
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 {
            if element.exists, element.isHittable { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.8))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.45))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
    }

    private func tidy(_ app: XCUIApplication) {
        let start = button(app, "一鍵整理：剪掉停頓和重講、優化聲音")
        expect(start, "一鍵整理", timeout: 180)
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: start)], timeout: slow(30))
        let go = button(app, "開始整理")
        start.tap()
        if !go.waitForExistence(timeout: slow(20)), start.exists, start.isHittable { start.tap() }
        expect(go, "開始整理")
        go.tap()
        expect(textStarting(app, "已整理"), "已整理", timeout: 120)
        sleep(2)
    }

    /// 打開匯出半頁，按其中一顆。
    private func exportAs(_ app: XCUIApplication, _ name: String) {
        button(app, "匯出").tap()
        let key = button(app, name)
        expect(key, name)
        key.tap()
    }

    // MARK: - 從完成頁一路走

    /// 額度用完：沒加工的原片照樣存得出來；字幕檔和加工過的都跳付費頁；買好了自己接著匯出。
    func testUsedUpThenBuyContinuesExport() throws {
        let app = launch("finish", pass: "usedUp")
        let export = button(app, "匯出")
        expect(export, "匯出", timeout: 180)

        // 沒加工：直接存原片，不跳付費頁。
        exportAs(app, "存到照片")
        expect(savedTitle(app), "沒加工的原片照樣存", timeout: 60)
        button(app, "回去再改").tap()
        expect(export, "回到完成頁")

        // 字幕檔：先跳付費頁。往下拖關掉，什麼都沒少。
        exportAs(app, "產生字幕檔（SRT）")
        let title = text(app, "3 支免費的用完了")
        expect(title, "字幕檔要跳付費頁", timeout: 20)
        sleep(1)
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: title)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: slow(10)), .completed, "往下拖關不掉付費頁")
        expect(export, "關掉付費頁回到完成頁")
        sleep(1)
        tidy(app)
        exportAs(app, "存到照片")
        expect(text(app, "3 支免費的用完了"), "加工過的要跳付費頁", timeout: 20)
        XCTAssertFalse(text(app, "正在匯出").exists, "還沒買就開始算了")
        let buy = button(app, price)
        expect(buy, "買斷鍵")
        buy.tap()
        expect(text(app, "買好了，以後都不用再付錢"), "買好了接著匯出", timeout: 20)
        expect(text(app, "這支影片正在存，你不用再按一次。"), "買好了的說明")
        shot(app, "screen-72-bought-exporting")
        expect(savedTitle(app), "已存到照片", timeout: 240)
    }

    /// 剩最後一支：匯出成功才扣，同一支再匯出不會被擋。
    func testLastFreeVideoCanBeExportedAgain() throws {
        let app = launch("finish", pass: "last")
        let export = button(app, "匯出")
        expect(export, "匯出", timeout: 180)
        tidy(app)
        export.tap()
        expect(button(app, "存到照片"), "存到照片")
        XCTAssertFalse(containing(app, "免費").exists, "匯出的時候不該提還剩幾支")
        sleep(1)
        shot(app, "screen-70-finish-note")
        button(app, "存到照片").tap()
        expect(savedTitle(app), "已存到照片", timeout: 240)
        button(app, "回去再改").tap()
        expect(export, "回到完成頁")
        exportAs(app, "存到照片")
        expect(text(app, "正在匯出"), "同一支再匯出不擋", timeout: 20)
        XCTAssertFalse(text(app, "3 支免費的用完了").exists, "同一支再匯出跳了付費頁")
        button(app, "取消").tap()
    }

    /// 第一支練習：先提示一鍵整理，整理好提示匯出，匯出半頁寫著不算在 3 支裡；匯出之後提示都不再出現。
    func testPracticeVideoShowsTipsAndIsFree() throws {
        let app = launch("finish", pass: "fresh", ["-debugPractice", "YES", "-debugTips", "YES"])
        let first = text(app, "先按這裡。停下來和重講的地方，會幫你剪掉。")
        let second = text(app, "剪好了！按這裡存進照片。")
        let note = text(app, "這支是練習，不算在免費的 3 支裡")
        expect(first, "一鍵整理的提示", timeout: 180)
        XCTAssertFalse(second.exists, "還沒整理就提示匯出")
        sleep(1)
        shot(app, "screen-80-tip-tidy")
        tidy(app)
        expect(second, "匯出的提示")
        XCTAssertFalse(first.exists, "整理完第一個提示還在")
        shot(app, "screen-81-tip-export")
        let export = button(app, "匯出")
        export.tap()
        expect(note, "練習不算的小字")
        button(app, "存到照片").tap()
        expect(savedTitle(app), "已存到照片", timeout: 240)
        button(app, "回去再改").tap()
        expect(export, "回到完成頁")
        XCTAssertFalse(second.exists, "匯出過了提示還在")
        export.tap()
        expect(note, "匯出之後，練習這支還是不算")
    }

    /// 最大字級：提示放得下，按叉叉關得掉。
    func testTipLargeText() throws {
        let app = launch("finish", pass: "fresh", ["-debugPractice", "YES", "-debugTips", "YES"] + largeText)
        let tip = text(app, "先按這裡。停下來和重講的地方，會幫你剪掉。")
        expect(tip, "一鍵整理的提示", timeout: 180)
        let close = button(app, "關掉提示")
        for _ in 0..<4 where !close.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        shot(app, "screen-80b-tip-large")
        close.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: tip)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: slow(5)), .completed, "按了叉叉提示還在")
    }

    /// 付費頁的「這次先存原片」直接存。
    func testSaveOriginalFromPaywall() throws {
        let app = launch("finish", pass: "usedUp")
        let export = button(app, "匯出")
        expect(export, "匯出", timeout: 180)
        tidy(app)
        exportAs(app, "存到照片")
        let save = button(app, original)
        expect(save, original, timeout: 20)
        save.tap()
        // 付費頁收掉要一下，匯出鍵按得到了再打開看。
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: export)], timeout: slow(20))
        export.tap()
        expect(button(app, "原片已存到照片"), "原片存好了", timeout: 20)
    }

    // MARK: - 付費頁

    func testPaywallScreens() throws {
        let app = launch("paywall", pass: "usedUp")
        expect(text(app, "3 支免費的用完了"), "標題", timeout: 30)
        expect(text(app, "剪掉停住和重講的地方，27 處"), "剪掉幾處")
        expect(text(app, "影片變短了這麼多，2 分 14 秒"), "少了多久")
        for name in ["關閉", price, original, "恢復購買", "輸入優惠代碼"] {
            let one = button(app, name)
            expect(one, name)
            XCTAssertTrue(one.isHittable, "\(name) 按不到")
        }
        expect(text(app, "付錢是透過 Apple。想退錢的話，要找 Apple。"), "退款說明")
        sleep(1)
        shot(app, "screen-71-paywall")
        button(app, "關閉").tap()
        expect(text(app, "接著做：直接關掉"), "按關閉什麼都不做")
        button(app, "打開付費頁").tap()
        expect(button(app, original), original)
        button(app, original).tap()
        expect(text(app, "接著做：存原片"), "按了存原片")
    }

    func testPaywallWithoutCutsHidesCard() throws {
        let app = launch("paywall", pass: "usedUpNoCuts")
        expect(text(app, "3 支免費的用完了"), "標題", timeout: 30)
        XCTAssertFalse(textStarting(app, "剪掉停住和重講的地方").exists, "都沒剪過還放數字卡")
        sleep(1)
        shot(app, "screen-71b-paywall-no-cuts")
    }

    func testPaywallLargeText() throws {
        let app = launch("paywall", pass: "usedUp", purchase: "cancelled", largeText)
        expect(text(app, "3 支免費的用完了"), "標題", timeout: 30)
        sleep(1)
        shot(app, "screen-71c-paywall-large")
        let buy = button(app, price)
        scrollTo(buy, in: app)
        XCTAssertTrue(buy.isHittable, "最大字級捲不到買斷鍵")
        shot(app, "screen-71d-paywall-large-buttons")
        buy.tap()
        let result = text(app, "沒有付錢")
        expect(result, "取消的結果")
        sleep(1)
        XCTAssertTrue(result.isHittable, "結果出來了，畫面沒有捲回去給人看")
        shot(app, "screen-74b-cancelled-large")
        for name in [original, "輸入優惠代碼"] {
            let one = button(app, name)
            scrollTo(one, in: app)
            XCTAssertTrue(one.isHittable, "最大字級捲不到\(name)")
        }
    }

    func testPendingResult() throws {
        let app = launch("paywall", pass: "usedUp", purchase: "pending")
        let buy = button(app, price)
        expect(buy, "買斷鍵", timeout: 30)
        buy.tap()
        expect(text(app, "已經通知家長了"), "等家長同意")
        expect(text(app, "家長按同意之後就可以用了。這支剪好的影片會幫你留著，到時候再存。"), "等家長同意的說明")
        XCTAssertFalse(buy.exists, "等家長時不該再有買斷鍵")
        XCTAssertTrue(button(app, original).exists)
        sleep(1)
        shot(app, "screen-73-pending")
    }

    func testCancelledResult() throws {
        let app = launch("paywall", pass: "usedUp", purchase: "cancelled")
        let buy = button(app, price)
        expect(buy, "買斷鍵", timeout: 30)
        buy.tap()
        expect(text(app, "沒有付錢"), "自己按了取消")
        XCTAssertTrue(button(app, price).exists, "取消之後留在付費頁")
        XCTAssertTrue(button(app, original).exists)
        sleep(1)
        shot(app, "screen-74-cancelled")
    }

    func testFailedResult() throws {
        let app = launch("paywall", pass: "usedUp", purchase: "failed")
        let buy = button(app, price)
        expect(buy, "買斷鍵", timeout: 30)
        buy.tap()
        expect(text(app, "沒有買成功，也沒有扣到錢"), "沒買成功")
        XCTAssertTrue(button(app, "再試一次").exists)
        XCTAssertTrue(button(app, original).exists)
        sleep(1)
        shot(app, "screen-75-failed")
    }

    func testUnclearResultDoesNotPromiseNoCharge() throws {
        let app = launch("paywall", pass: "usedUp", purchase: "unclear")
        let buy = button(app, price)
        expect(buy, "買斷鍵", timeout: 30)
        buy.tap()
        expect(text(app, "還不確定有沒有買成功"), "回報不明")
        XCTAssertFalse(containing(app, "沒有扣到錢").exists, "不確定時不能說沒扣錢")
        XCTAssertFalse(buy.exists, "不確定時不該讓人再買一次")
        sleep(1)
        shot(app, "screen-76-unclear")
    }

    func testMissingProductShowsNoPrice() throws {
        let app = launch("paywall", pass: "usedUp", purchase: "noProduct")
        expect(button(app, "再試一次"), "抓不到商品要能重試", timeout: 30)
        XCTAssertFalse(containing(app, "NT$").exists, "抓不到商品還寫價格")
        XCTAssertTrue(button(app, original).isHittable, "抓不到商品也要能存原片")
        sleep(1)
        shot(app, "screen-76b-no-product")
    }

    // MARK: - 設定

    func testSettingsRowOpensPass() throws {
        let app = launch("settings", pass: "one")
        let row = containing(app, "還能免費匯出 2 支")
        expect(row, "設定頁那一列", timeout: 30)
        sleep(1)
        shot(app, "screen-77-settings-row")
        row.tap()
        expect(containing(app, "已經用掉 1 支。"), "內頁的狀態卡")
        expect(button(app, price), "內頁的買斷鍵")
        sleep(1)
        shot(app, "screen-78-pass")
        let restore = button(app, "恢復購買")
        scrollTo(restore, in: app)
        XCTAssertTrue(restore.isHittable, "捲不到恢復購買")
        shot(app, "screen-78a-pass-bottom")
    }

    func testPassUsedUp() throws {
        let app = launch("pass", pass: "usedUp", purchase: "cancelled")
        expect(text(app, "3 支免費的用完了"), "用完了", timeout: 30)
        sleep(1)
        shot(app, "screen-78b-pass-used-up")
        let restore = button(app, "恢復購買")
        scrollTo(restore, in: app)
        restore.tap()
        expect(containing(app, "沒有找到買過的紀錄。"), "沒買過，恢復購買要說")
    }

    func testBuyInSettingsTurnsOwned() throws {
        let app = launch("pass", pass: "one")
        let buy = button(app, price)
        expect(buy, "買斷鍵", timeout: 30)
        scrollTo(buy, in: app)
        buy.tap()
        expect(text(app, "已買斷"), "買好了狀態要換")
        XCTAssertFalse(buy.exists, "買了還有買斷鍵")
        XCTAssertFalse(button(app, "輸入優惠代碼").exists, "買了還有優惠代碼")
        for _ in 0..<3 { app.swipeDown() }
        sleep(1)
        shot(app, "screen-78c-pass-owned")
    }

    func testPassLargeText() throws {
        let app = launch("pass", pass: "usedUp", largeText)
        expect(text(app, "3 支免費的用完了"), "用完了", timeout: 30)
        sleep(1)
        shot(app, "screen-79-pass-large")
        let buy = button(app, price)
        scrollTo(buy, in: app)
        XCTAssertTrue(buy.isHittable, "最大字級捲不到買斷鍵")
        shot(app, "screen-79b-pass-large-buy")
    }
}
