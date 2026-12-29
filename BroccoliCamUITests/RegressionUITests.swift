import XCTest

/// 第十四輪的回歸：這輪之前就有的「加字幕 → 校對 → 全部確認 → 燒錄 → 存照片」那條路，在新完成頁上還走得完，
/// 燒好之後回到完成頁，「匯出到照片」把字幕做進去、存進照片。
/// 模擬器沒有相機、沒有中文辨識，用示範專案（-debugDemoProject finish，專案自帶句子、有一句重講沒確認）
/// 和假的存照片結果（-debugPhotoResult ok）。截圖檔名 regress- 開頭。
final class RegressionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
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

    func testCaptionBurnAndExportStillWork() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "finish", "-debugPhotoResult", "ok"]
        app.launch()

        // 1. 完成頁：字幕還沒做。
        expect(button(app, "匯出到照片"), "匯出到照片", timeout: 180)
        let captionRow = button(app, "字幕：還沒做")
        expect(captionRow, "字幕：還沒做", timeout: 30)
        shot(app, "regress-01-finish")

        // 2. 點字幕列進校對頁。示範專案已經有句子，不用再辨識；重講那句還沒確認。
        let more = button(app, "更多")
        tapWhenReady(captionRow, until: more, timeout: 60)
        expect(more, "校對頁的「更多」", timeout: 5)
        expect(text(app, "還有 1 句要確認"), "還有 1 句要確認", timeout: 20)
        // UIUX 改版：燒錄鈕的旁白是「還差 1 句，跳到下一句要確認的」。
        expect(buttonStarting(app, "還差 1 句"), "燒錄鈕還差 1 句")
        sleep(1)
        shot(app, "regress-02-editor")

        // 3. 更多 → 全部確認。
        more.tap()
        let confirmAll = button(app, "全部確認")
        expect(confirmAll, "選單裡的全部確認", timeout: 10)
        confirmAll.tap()
        expect(text(app, "都確認了"), "都確認了", timeout: 10)
        // 12 月改版：從完成頁進來的校對頁不燒錄、不匯出，改成「校對好了，回去匯出」，回完成頁再決定。
        XCTAssertFalse(button(app, "燒錄").exists, "從完成頁進來不該有燒錄鈕")
        let back = button(app, "校對好了，回去匯出")
        expect(back, "校對好了，回去匯出", timeout: 10)
        XCTAssertTrue(back.isEnabled, "全部確認之後按得下去")
        sleep(1)
        shot(app, "regress-03-confirmed")

        // 3b. 重點字放大：點「這本書改變了我看時間的方式」，影片跳到這句播，「時間」整份字幕講了好幾次，放大變綠。
        // 展開的那句下面有「放大的字」可以換。
        // 清單在影片下面只露出一兩句（展開的那句就佔掉大半），整下滑會一次滑過頭。
        // 改成每次往上拖一小段、停住不讓它慣性滑走，拖到那句按得到為止。
        let timeLine = text(app, "這本書改變了我看時間的方式")
        let list = app.collectionViews.firstMatch
        var drags = 0
        while drags < 12, !(timeLine.exists && timeLine.isHittable) {
            if list.exists {
                let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
            } else {
                app.swipeUp()
            }
            drags += 1
        }
        expect(timeLine, "這本書改變了我看時間的方式", timeout: 10)
        if timeLine.exists {
            timeLine.tap()
            expect(button(app, "放大「時間」"), "放大的字：時間", timeout: 10)
            expect(button(app, "這句不放大"), "放大的字：不放大")
            // 點了句子會從那句前 0.5 秒開始播，這句 8.0～12.0 秒。等兩秒再截會播過頭、畫面上沒字幕，
            // 先按暫停停在這句裡，截到的影片上才有放大變綠的「時間」。
            let pause = button(app, "暫停")
            if pause.waitForExistence(timeout: slow(3)) { pause.tap() }
            sleep(1)
            shot(app, "regress-04-emphasis")
        }

        // 3c. 不用進樣式頁，手指直接在影片上往下拖就能換字幕位置。
        let place = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
        place.press(forDuration: 0.1, thenDragTo: place.withOffset(CGVector(dx: 0, dy: 40)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(2)
        shot(app, "regress-05-dragged")
        expect(button(app, "播放"), "拖字幕被當成點一下，影片播起來了", timeout: 5)
        // 樣式頁的字幕位置唸得出高度，代表真的搬過；沒搬過的唸的是「下方」這類預設位置。
        button(app, "樣式").tap()
        let spot = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "字幕位置")).firstMatch
        expect(spot, "樣式頁的字幕位置", timeout: 10)
        let value: String = (spot.value as? String) ?? ""
        XCTAssertTrue(value.hasPrefix("距離上緣"), "字幕沒有跟著手指動：\(value)")
        shot(app, "regress-05b-dragged-style")
        button(app, "完成").tap()
        expect(back, "收起樣式頁", timeout: 10)

        // 4. 回完成頁。字幕列變成已校對。
        back.tap()
        let captioned = buttonStarting(app, "字幕：已校對 ")
        expect(captioned, "字幕：已校對 N 句", timeout: 30)
        expect(button(app, "匯出到照片"), "回到完成頁")
        expect(text(app, "剪輯、聲音、字幕一次做進去；原片留在 App 裡"), "有加工時主鈕下面那行")
        sleep(1)
        shot(app, "regress-06-finish-captioned")

        // 6. 匯出到照片：要了字幕、都確認了，不會跳「還有 N 句字幕沒確認」，直接匯出。沒剪，長度照舊 1:44。
        button(app, "匯出到照片").tap()
        XCTAssertFalse(text(app, "不加字幕匯出").waitForExistence(timeout: 3), "都確認了，不該問")
        expect(text(app, "匯出好了"), "匯出好了", timeout: 300)
        expect(text(app, "1:44・已存到照片"), "1:44・已存到照片")
        sleep(1)
        shot(app, "regress-07-exported")

        // 7. 回去再改：存過了，重錄那顆是「再錄一支」。
        button(app, "回去再改").tap()
        expect(button(app, "匯出到照片"), "回到完成頁", timeout: 10)
        expect(button(app, "再錄一支"), "存過之後是再錄一支")
        shot(app, "regress-08-after-export")
    }
}
