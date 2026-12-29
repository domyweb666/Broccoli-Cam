import XCTest

/// 剪一剪頁（F2 A 版）的畫面截圖。用模擬器版才有的示範專案（-debugDemoProject cut）打開，
/// 每一步截一張圖、檢查關鍵文案在畫面上。截圖留在 xcresult 裡，CI 匯出成 png 上傳成 screenshots。
/// 示範專案的時間設計成一鍵剪剛好剪 6 處、1:44 → 1:26（見 DemoProject）。
final class CutEditorUITests: XCTestCase {
    override func setUpWithError() throws {
        // 一步沒過也繼續截後面的圖，才看得到整串畫面。
        continueAfterFailure = true
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "cut"] + extra
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 字可能被包在可以點的列裡（帶按鈕特性），不限定元素種類，照字找。
    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func textStarting(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    private func expect(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    /// 摘要列現在寫什麼，記在測試紀錄裡。
    private func noteSummary(_ app: XCUIApplication, _ step: String) {
        let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                                           "剪掉 ", "還沒剪")).firstMatch
        let attachment = XCTAttachment(string: summary.exists ? summary.label : "（找不到摘要列）")
        attachment.name = "\(step)-摘要列"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCutFlowScreens() throws {
        let app = launch()

        // 1. 還沒剪
        expect(text(app, "剪一剪"), "剪一剪", timeout: 420)
        expect(button(app, "一鍵剪"), "一鍵剪", timeout: 30)
        expect(text(app, "還沒剪・全長 1:44"), "還沒剪・全長 1:44")
        expect(text(app, "剪開頭結尾空白、太長的停頓、重講的句子"), "一鍵剪的說明")
        expect(text(app, "大家好，今天想跟你聊一本書"), "第一句")
        expect(button(app, "剪掉這句"), "剪刀鈕")
        XCTAssertFalse(button(app, "復原").isEnabled, "還沒剪時復原應該是停用的")
        shot(app, "cut-01-fresh")

        // 2. 按一鍵剪
        // 剛開好頁面的第一下，CI 上會整個沒進到 App（12/16 兩次：按完 90 秒摘要列還是「還沒剪」）。
        // 同一份程式加上觸碰紀錄跑兩次，按下去都有收到、掃音量 3 秒、剪 6 處，一鍵剪本身沒壞。
        // 照大字測試、回歸測試的做法：等按得到再點，20 秒沒反應而且鈕還是「一鍵剪」（不是掃描中的「取消」）就再點一次，
        // 補點過的話留一行紀錄。
        let oneTap = button(app, "一鍵剪")
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: oneTap)], timeout: slow(30))
        oneTap.tap()
        if !button(app, "全部救回").waitForExistence(timeout: slow(20)), oneTap.exists {
            let retried = XCTAttachment(string: "第一下按了 20 秒沒反應，補點一次")
            retried.name = "cut-02-retap"
            retried.lifetime = .keepAlways
            add(retried)
            oneTap.tap()
        }
        expect(button(app, "全部救回"), "全部救回", timeout: 90)
        expect(textStarting(app, "剪掉 "), "剪掉 N 處")
        expect(text(app, "剪掉 6 處・1:44 → 1:26"), "剪掉 6 處・1:44 → 1:26")
        expect(text(app, "開頭空白 1.8 秒"), "開頭空白 1.8 秒")
        expect(text(app, "重講・留後面那次"), "重講・留後面那次")
        expect(text(app, "停頓 2.4 秒"), "停頓 2.4 秒")
        expect(button(app, "救回"), "救回")
        expect(button(app, "看成品"), "看成品")
        expect(button(app, "完成"), "完成")
        expect(text(app, "原片不會動，隨時能救回"), "原片不會動，隨時能救回")
        noteSummary(app, "cut-02")
        shot(app, "cut-02-after-onetap")

        // 3. 救回第一條（開頭空白）
        button(app, "救回").tap()
        expect(text(app, "剪掉 5 處・1:44 → 1:28"), "剪掉 5 處・1:44 → 1:28")
        noteSummary(app, "cut-03")
        shot(app, "cut-03-after-restore-one")

        // 4. 全部救回
        button(app, "全部救回").tap()
        expect(text(app, "還沒剪・全長 1:44"), "全部救回後回到還沒剪")
        expect(button(app, "一鍵剪"), "全部救回後一鍵剪回來")
        shot(app, "cut-04-after-restore-all")

        // 5. 剪掉第一句
        button(app, "剪掉這句").tap()
        expect(textStarting(app, "剪掉 1 處"), "剪掉 1 處")
        expect(text(app, "自己剪的"), "自己剪的")
        expect(button(app, "救回"), "救回")
        expect(text(app, "原片不會動，隨時能救回"), "原片不會動，隨時能救回")
        noteSummary(app, "cut-05")
        shot(app, "cut-05-after-cut-line")

        // 6. 復原：回到全部救回之後
        button(app, "復原").tap()
        expect(text(app, "還沒剪・全長 1:44"), "復原後回到還沒剪")
        shot(app, "cut-06-after-undo")

        // 7. 再復原一次：回到救回一條之後（5 處）
        button(app, "復原").tap()
        expect(text(app, "剪掉 5 處・1:44 → 1:28"), "再復原一次回到 5 處")
        noteSummary(app, "cut-07")
        shot(app, "cut-07-after-undo-again")

        // 8. 看成品
        button(app, "看成品").tap()
        expect(text(app, "成品"), "成品頁", timeout: 30)
        expect(button(app, "暫停"), "成品在播", timeout: 30)
        sleep(3)
        shot(app, "cut-08-preview-playing")
        button(app, "關掉").tap()
        expect(text(app, "剪一剪"), "關掉成品回到剪一剪", timeout: 10)
    }

    /// 口頭禪清單。示範專案的字幕一句只有一個詞（整句一個時間）、裡面也沒有口頭禪，
    /// 所以這裡截得到的只有「沒找到」的樣子；有東西的清單要示範專案給得出每個字的時間才截得到。
    func testFillerListScreens() throws {
        let app = launch()
        expect(text(app, "剪一剪"), "剪一剪", timeout: 420)
        let entry = button(app, "找口頭禪")
        expect(entry, "找口頭禪", timeout: 30)
        // 剛開好頁面的第一下偶爾沒點到（見上面一鍵剪），等按得到再點，沒反應再點一次。
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: entry)], timeout: slow(30))
        entry.tap()
        if !text(app, "這支沒找到口頭禪").waitForExistence(timeout: slow(20)), entry.isHittable {
            entry.tap()
        }
        expect(text(app, "口頭禪"), "口頭禪清單的標題", timeout: 30)
        expect(text(app, "這支沒找到口頭禪"), "沒找到的說明")
        shot(app, "cut-12-fillers-empty")

        button(app, "完成").tap()
        expect(button(app, "一鍵剪"), "關掉清單回到剪一剪", timeout: 10)
        XCTAssertFalse(button(app, "復原").isEnabled, "只是打開清單，不該多出可以復原的一步")
    }

    /// 系統字級放大到輔助使用的大字，清單要能捲、不爆版。
    func testLargeTextScreens() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        expect(text(app, "剪一剪"), "剪一剪", timeout: 420)
        expect(button(app, "一鍵剪"), "一鍵剪", timeout: 30)
        shot(app, "cut-09-large-text-fresh")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "cut-09-large-text-tree"
        tree.lifetime = .keepAlways
        add(tree)
        // 剛開好頁面時第一下偶爾沒點到（CI 上遇過一次），等按得到再點，沒反應再點一次。
        let oneTap = button(app, "一鍵剪")
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: oneTap)], timeout: slow(30))
        oneTap.tap()
        if !button(app, "全部救回").waitForExistence(timeout: slow(30)), oneTap.exists {
            oneTap.tap()
        }
        expect(button(app, "全部救回"), "全部救回", timeout: 90)
        shot(app, "cut-10-large-text-after-onetap")
        app.scrollViews.firstMatch.swipeUp()
        shot(app, "cut-11-large-text-scrolled")
    }
}
