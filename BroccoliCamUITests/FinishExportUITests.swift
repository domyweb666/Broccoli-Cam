import XCTest

/// 完成頁（F1 B 版）和匯出頁（F4）的畫面截圖。用模擬器版才有的示範專案（-debugDemoProject finish）打開完成頁，
/// 存照片用假的結果（-debugPhotoResult ok／denied），不碰照片圖庫、不跳權限視窗。
/// 示範影片 1:44，一鍵整理剛好剪 6 處共 0:18（見 DemoProject）。截圖檔名 finish-、export- 開頭。
/// 匯出好了之後順便走一次做封面（export-06、07）。
final class FinishExportUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(photo: String = "ok", _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "finish", "-debugPhotoResult", photo] + extra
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

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    private func expect(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    private let tidyLabel = "一鍵整理：剪掉停頓和重講、優化聲音"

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

    private func tidy(_ app: XCUIApplication) {
        tapWhenReady(button(app, tidyLabel), until: text(app, "已整理"), timeout: 120)
        expect(text(app, "已整理"), "已整理", timeout: 5)
    }

    func testFinishAndExportScreens() throws {
        let app = launch()

        // 1. 剛錄完
        expect(button(app, "匯出到照片"), "匯出到照片", timeout: 180)
        expect(button(app, tidyLabel), "一鍵整理", timeout: 30)
        expect(textStarting(app, "1:44・稿子 "), "1:44・稿子 N 字")
        expect(button(app, "剪輯：還沒剪"), "剪輯：還沒剪")
        expect(button(app, "聲音：原音"), "聲音：原音")
        expect(button(app, "字幕：還沒做"), "字幕：還沒做")
        expect(text(app, "原片照樣存一支"), "原片照樣存一支")
        expect(button(app, "只存原片"), "只存原片")
        expect(button(app, "存到「檔案」"), "存到「檔案」")
        expect(button(app, "重新錄影"), "重新錄影")
        shot(app, "finish-01-fresh")

        // 2. 一鍵整理之後
        tidy(app)
        expect(button(app, "復原"), "復原")
        expect(button(app, "剪輯：剪掉 6 處・少 0:18"), "剪輯：剪掉 6 處・少 0:18", timeout: 10)
        // 聲音要算一下，算好才寫已優化。
        expect(button(app, "聲音：已優化"), "聲音：已優化", timeout: 120)
        expect(button(app, "原片存到「檔案」"), "加工過，存檔案那顆寫明是原片")
        expect(text(app, "1:26・原本 1:44"), "1:26・原本 1:44")
        expect(text(app, "剪輯、聲音、字幕一次做進去；原片留在 App 裡"), "主鈕下面那行")
        sleep(2)
        shot(app, "finish-02-tidied")

        // 3. 復原
        button(app, "復原").tap()
        expect(button(app, tidyLabel), "復原後回到一鍵整理", timeout: 20)
        expect(button(app, "剪輯：還沒剪"), "復原後剪輯回到還沒剪", timeout: 10)
        expect(button(app, "聲音：原音"), "復原後聲音回到原音")
        expect(text(app, "原片照樣存一支"), "復原後回到原片照樣存一支")
        shot(app, "finish-03-undone")

        // 4. 再整理一次，匯出
        tidy(app)
        button(app, "匯出到照片").tap()
        expect(text(app, "正在匯出"), "正在匯出", timeout: 30)
        expect(text(app, "剪輯、聲音、字幕一次做進去"), "匯出中的說明")
        expect(text(app, "在手機上處理，請先留在這一頁"), "在手機上處理，請先留在這一頁")
        expect(button(app, "取消"), "取消")
        shot(app, "export-01-working")

        // 5. 匯出好了
        expect(text(app, "匯出好了"), "匯出好了", timeout: 240)
        expect(text(app, "1:26・已存到照片"), "1:26・已存到照片")
        expect(text(app, "成品"), "成品")
        expect(text(app, "原片"), "原片")
        expect(button(app, "存原片到照片"), "存原片")
        expect(button(app, "分享"), "分享")
        expect(button(app, "再錄一支"), "再錄一支")
        expect(button(app, "存到「檔案」"), "存到「檔案」")
        expect(button(app, "回去再改"), "回去再改")
        sleep(1)
        shot(app, "export-02-done")

        // 5b. 做封面：從成品挑三格（示範影片有人臉），標題預設是稿子第一句。存到照片用假的結果。
        let cover = button(app, "做封面")
        expect(cover, "做封面")
        if cover.exists {
            cover.tap()
            expect(button(app, "存到照片"), "封面的存到照片", timeout: 180)
            expect(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 3 張")).firstMatch,
                   "三張候選")
            sleep(1)
            shot(app, "export-06-cover")
            button(app, "存到照片").tap()
            expect(button(app, "存好了"), "封面存好了", timeout: 60)
            shot(app, "export-07-cover-saved")
            button(app, "完成").tap()
            expect(button(app, "回去再改"), "關掉封面回到匯出好了", timeout: 10)
        }

        // 6. 回去再改：回到完成頁，已經存過了，重錄那顆變「再錄一支」
        button(app, "回去再改").tap()
        expect(button(app, "匯出到照片"), "回到完成頁", timeout: 10)
        expect(button(app, "再錄一支"), "存過之後是再錄一支")
        shot(app, "finish-06-after-export")
    }

    func testPhotoDeniedScreen() throws {
        let app = launch(photo: "denied")
        expect(button(app, "匯出到照片"), "匯出到照片", timeout: 180)
        expect(button(app, tidyLabel), "一鍵整理", timeout: 30)
        tidy(app)
        button(app, "匯出到照片").tap()
        expect(text(app, "存不進照片，成品還在"), "存不進照片，成品還在", timeout: 240)
        expect(text(app, "沒有照片權限"), "沒有照片權限")
        expect(button(app, "前往設定"), "前往設定")
        expect(button(app, "存到「檔案」"), "存到「檔案」")
        expect(button(app, "分享"), "分享")
        sleep(1)
        shot(app, "export-03-photo-denied")
    }

    /// 系統字級放大到輔助使用的大字：要能捲、不爆版。
    func testLargeTextScreens() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        expect(button(app, "匯出到照片"), "匯出到照片", timeout: 180)
        expect(button(app, tidyLabel), "一鍵整理", timeout: 30)
        sleep(1)
        shot(app, "finish-04-large-text")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "finish-04-large-text-tree"
        tree.lifetime = .keepAlways
        add(tree)
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        shot(app, "finish-05-large-text-scrolled")
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        shot(app, "finish-05b-large-text-bottom")

        // 匯出頁的大字：沒有加工，直接存原片，很快就是「匯出好了」。
        let export = button(app, "匯出到照片")
        if !export.isHittable { app.scrollViews.firstMatch.swipeDown() }
        export.tap()
        expect(text(app, "匯出好了"), "大字的匯出好了", timeout: 60)
        sleep(1)
        shot(app, "export-04-large-text-done")
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        shot(app, "export-05-large-text-bottom")
        expect(button(app, "回去再改"), "大字捲到底有回去再改")
    }
}
