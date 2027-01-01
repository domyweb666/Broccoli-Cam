import XCTest

/// 完成頁、匯出半頁和匯出頁的畫面截圖。用模擬器版才有的示範專案（-debugDemoProject finish）打開完成頁，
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

    private func textContaining(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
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
        let go = button(app, "開始整理")
        tapWhenReady(button(app, tidyLabel), until: go, timeout: 10)
        go.tap()
        expect(textStarting(app, "已整理"), "已整理", timeout: 120)
    }

    /// 打開匯出半頁，按「存到照片」。
    private func saveToPhotos(_ app: XCUIApplication) {
        let save = button(app, "存到照片")
        tapWhenReady(button(app, "匯出"), until: save, timeout: 10)
        save.tap()
    }

    func testFinishAndExportScreens() throws {
        let app = launch()

        // 1. 剛錄完：影片鋪滿，下面一鍵整理和四顆工具
        expect(button(app, "匯出"), "匯出", timeout: 180)
        expect(button(app, tidyLabel), "一鍵整理", timeout: 30)
        for name in ["剪輯：還沒剪", "聲音：原音", "字幕：還沒做", "畫面：還沒加", "重新錄影", "回上一頁，影片會自己存好"] {
            let key = button(app, name)
            expect(key, name)
            XCTAssertTrue(app.frame.contains(key.frame), "\(name) 跑出螢幕：\(key.frame)")
        }
        XCTAssertFalse(textContaining(app, "免費").exists, "完成頁不該提免費幾支")
        if button(app, "暫停").exists { button(app, "暫停").tap() }
        sleep(1)
        shot(app, "finish-01-fresh")

        // 1b. 拖進度條
        let track = text(app, "播放位置")
        expect(track, "播放位置")
        track.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: track.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        sleep(1)
        let place: String = (track.value as? String) ?? ""
        XCTAssertTrue(["0:50", "0:51", "0:52", "0:53", "0:54"].contains(place), "拖到一半不是影片的一半：\(place)")

        // 1c. 匯出半頁：四種存法，原片存好會變
        button(app, "匯出").tap()
        for name in ["存到照片", "只存原片", "存到「檔案」", "產生字幕檔（SRT）"] {
            expect(button(app, name), name)
        }
        button(app, "只存原片").tap()
        expect(button(app, "原片已存到照片"), "原片存好了", timeout: 20)
        button(app, "關閉").tap()
        expect(button(app, "再錄一支"), "存過之後是再錄一支")

        // 2. 一鍵整理：先說明，再開始
        button(app, tidyLabel).tap()
        expect(button(app, "開始整理"), "開始整理")
        expect(text(app, "剪掉停頓和重講"), "說明第一行")
        expect(text(app, "優化聲音"), "說明第二行")
        sleep(1)
        shot(app, "finish-09-tidy-sheet")
        button(app, "關閉").tap()
        expect(button(app, tidyLabel), "關掉說明，什麼都沒做")
        tidy(app)
        expect(button(app, "復原"), "復原")
        expect(text(app, "已整理，1:44 → 1:26"), "1:44 → 1:26")
        expect(button(app, "剪輯：剪掉 6 處・少 0:18"), "剪輯：剪掉 6 處・少 0:18", timeout: 10)
        // 聲音要算一下，算好才寫已優化。
        expect(button(app, "聲音：已優化"), "聲音：已優化", timeout: 120)
        sleep(2)
        shot(app, "finish-02-tidied")
        button(app, "匯出").tap()
        expect(button(app, "原片存到「檔案」"), "加工過，存檔案那顆寫明是原片")
        sleep(1)
        shot(app, "export-00-sheet")
        button(app, "關閉").tap()

        // 3. 復原
        button(app, "復原").tap()
        expect(button(app, tidyLabel), "復原後回到一鍵整理", timeout: 20)
        expect(button(app, "剪輯：還沒剪"), "復原後剪輯回到還沒剪", timeout: 10)
        expect(button(app, "聲音：原音"), "復原後聲音回到原音")
        shot(app, "finish-03-undone")

        // 4. 再整理一次，匯出
        tidy(app)
        saveToPhotos(app)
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
        expect(text(app, "原片已存到照片"), "原片前面存過了")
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
        expect(button(app, "匯出"), "回到完成頁", timeout: 10)
        expect(button(app, "再錄一支"), "存過之後是再錄一支")
        shot(app, "finish-06-after-export")
    }

    func testPhotoDeniedScreen() throws {
        let app = launch(photo: "denied")
        expect(button(app, "匯出"), "匯出", timeout: 180)
        expect(button(app, tidyLabel), "一鍵整理", timeout: 30)
        tidy(app)
        saveToPhotos(app)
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
        expect(button(app, "匯出"), "匯出", timeout: 180)
        expect(button(app, tidyLabel), "一鍵整理", timeout: 30)
        sleep(1)
        shot(app, "finish-04-large-text")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "finish-04-large-text-tree"
        tree.lifetime = .keepAlways
        add(tree)
        for name in ["匯出", tidyLabel, "剪輯：還沒剪", "畫面：還沒加"] {
            XCTAssertTrue(button(app, name).isHittable, "大字按不到：\(name)")
        }

        // 匯出半頁的大字：捲得到最後一顆。
        button(app, "匯出").tap()
        let last = button(app, "產生字幕檔（SRT）")
        expect(last, "字幕檔")
        sleep(1)
        shot(app, "finish-05-large-text-export")
        for _ in 0..<4 where !last.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(last.isHittable, "大字捲不到字幕檔")
        shot(app, "finish-05b-large-text-bottom")

        // 匯出頁的大字：沒有加工，直接存原片，很快就好。
        let save = button(app, "存到照片")
        for _ in 0..<4 where !save.isHittable { app.scrollViews.firstMatch.swipeDown() }
        save.tap()
        expect(text(app, "匯出好了"), "大字的匯出好了", timeout: 60)
        sleep(1)
        shot(app, "export-04-large-text-done")
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        shot(app, "export-05-large-text-bottom")
        expect(button(app, "回去再改"), "大字捲到底有回去再改")
    }
}
