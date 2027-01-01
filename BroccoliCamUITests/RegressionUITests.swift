import XCTest

/// 第十四輪的回歸：這輪之前就有的「加字幕 → 校對 → 燒錄 → 存照片」那條路，在新完成頁上還走得完，
/// 燒好之後回到完成頁，「存到照片」把字幕做進去、存進照片。
/// 模擬器沒有相機、沒有中文辨識，用示範專案（-debugDemoProject finish，專案自帶句子、有一句重講沒確認）
/// 和假的存照片結果（-debugPhotoResult ok）。-debugCaptionDoubts YES 多兩句要確認，一句數字跟稿子不一樣。
///截圖檔名 regress- 開頭。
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
        app.launchArguments = ["-debugDemoProject", "finish", "-debugPhotoResult", "ok", "-debugCaptionDoubts", "YES"]
        app.launch()

        // 1. 完成頁：字幕還沒做。
        expect(button(app, "匯出"), "匯出", timeout: 180)
        let captionRow = button(app, "字幕：還沒做")
        expect(captionRow, "字幕：還沒做", timeout: 30)
        shot(app, "regress-01-finish")

        // 2. 點字幕進校對頁。示範專案已經有句子，不用再辨識；有三句要確認，一次看一句，自己播。
        let right = button(app, "對")
        tapWhenReady(captionRow, until: right, timeout: 60)
        expect(right, "校對頁的「對」", timeout: 5)
        expect(text(app, "第 1 句，共 3 句"), "第 1 句，共 3 句", timeout: 20)
        expect(text(app, "這本書改變了我看時"), "重講的那句")
        XCTAssertFalse(button(app, "燒錄").exists, "從完成頁進來不該有燒錄鈕")

        // 2b. 按「對」到下一句；復原回到剛剛那句。
        right.tap()
        expect(text(app, "第 2 句，共 3 句"), "按「對」到第 2 句")
        button(app, "復原").tap()
        expect(text(app, "第 1 句，共 3 句"), "復原回到第 1 句")
        right.tap()
        expect(text(app, "後來發現是我把時間切得太碎"), "第 2 句的字")
        sleep(1)
        shot(app, "regress-02-editor")

        // 2c. 改字：輸入框在鍵盤上面，復原只退掉這次打的字。
        let rowTop: CGFloat = button(app, "復原").frame.minY
        button(app, "改字").tap()
        let box = app.textViews["這句字幕"].firstMatch
        expect(box, "改字的輸入框", timeout: 10)
        let undoTyping = button(app, "復原")
        XCTAssertFalse(undoTyping.isEnabled, "還沒打字，復原應該按不下去")
        sleep(1)
        shot(app, "regress-02b-edit")
        XCTAssertEqual(undoTyping.frame.minY, rowTop, accuracy: 1, "鍵盤出來，整頁被推上去了")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            XCTAssertLessThanOrEqual(box.frame.maxY, keyboard.frame.minY, "輸入框被鍵盤蓋住")
            XCTAssertLessThanOrEqual(button(app, "改好了").frame.maxY, keyboard.frame.minY, "勾被鍵盤蓋住")
        }
        box.typeText("了")
        XCTAssertEqual(box.value as? String, "後來發現是我把時間切得太碎了", "字沒有打在最後面")
        let canUndo = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: undoTyping)
        _ = XCTWaiter.wait(for: [canUndo], timeout: slow(10))
        undoTyping.tap()
        let isBack = expectation(for: NSPredicate(format: "value == %@", "後來發現是我把時間切得太碎"), evaluatedWith: box)
        XCTAssertEqual(XCTWaiter.wait(for: [isBack], timeout: slow(10)), .completed, "復原沒有退掉打的字")
        button(app, "回上一步，改的字會留著").tap()
        expect(text(app, "第 2 句，共 3 句"), "不按勾回來，這句還沒算對", timeout: 10)

        // 3. 全部句子：點一句才有工具。
        button(app, "看全部句子").tap()
        expect(button(app, "更多"), "全部句子頁的「更多」", timeout: 10)
        let plain = text(app, "我以前總覺得時間不夠用")
        expect(plain, "上一句", timeout: 10)
        plain.tap()
        for name in ["拆開", "併下句", "隱藏", "時間", "放大字", "改字"] {
            expect(button(app, name), name)
        }
        let playing = button(app, "暫停")
        if playing.waitForExistence(timeout: slow(3)) { playing.tap() }
        sleep(1)
        shot(app, "regress-03-list")

        // 3b. 重點字放大：點「這本書改變了我看時間的方式」，影片跳到這句播，「時間」整份字幕講了好幾次，放大變綠。
        // 展開的那句按「放大字」可以換。
        // 這句在上面，展開的那句佔掉大半；每次往下拖一小段、停住不讓它慣性滑走，拖到那句按得到為止。
        let timeLine = text(app, "這本書改變了我看時間的方式")
        let list = app.collectionViews.firstMatch
        var drags = 0
        while drags < 12, !(timeLine.exists && timeLine.isHittable) {
            if list.exists {
                let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
            } else {
                app.swipeDown()
            }
            drags += 1
        }
        expect(timeLine, "這本書改變了我看時間的方式", timeout: 10)
        if timeLine.exists {
            timeLine.tap()
            // 點了句子會從那句前 0.5 秒開始播，這句 8.0～12.0 秒。先按暫停停在這句裡，截到的影片上才有放大變綠的「時間」；
            // 慢的機器邊播邊找鍵，一次要二三十秒，會逾時。
            let pause = button(app, "暫停")
            if pause.waitForExistence(timeout: slow(3)) { pause.tap() }
            expect(button(app, "放大字"), "放大字", timeout: 10)
            button(app, "放大字").tap()
            expect(button(app, "放大「時間」"), "放大的字：時間", timeout: 10)
            expect(button(app, "這句不放大"), "放大的字：不放大")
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
        expect(button(app, "更多"), "收起樣式頁", timeout: 10)

        // 4. 返回是回到一次看一句，還是剛剛那句。最後一句數字不一樣，稿子和聽到的選一個。
        button(app, "回上一步").tap()
        expect(text(app, "第 2 句，共 3 句"), "回到第 2 句", timeout: 10)
        right.tap()
        expect(text(app, "第 3 句，共 3 句"), "第 3 句，共 3 句")
        expect(button(app, "用稿子的 兩個小時"), "稿子那邊")
        let heard = button(app, "用聽到的 三個小時")
        expect(heard, "聽到那邊")
        XCTAssertFalse(right.exists, "二選一時不該還有「對」")
        sleep(1)
        shot(app, "regress-03b-pick")

        // 4b. 選了就是最後一句，自己存好回完成頁。字幕列變成已校對。
        heard.tap()
        let captioned = buttonStarting(app, "字幕：已校對 ")
        expect(captioned, "字幕：已校對 N 句", timeout: 30)
        expect(button(app, "匯出"), "回到完成頁")
        sleep(1)
        shot(app, "regress-06-finish-captioned")

        // 6. 匯出 → 存到照片：要了字幕、都確認了，不會跳「還有 N 句字幕沒確認」，直接匯出。沒剪，長度照舊 1:44。
        button(app, "匯出").tap()
        let save = button(app, "存到照片")
        expect(save, "存到照片")
        // 半頁還在往上滑就按，會按到停下來之後在那個位置的「檔案」。
        sleep(1)
        save.tap()
        XCTAssertFalse(text(app, "不加字幕匯出").waitForExistence(timeout: 3), "都確認了，不該問")
        expect(text(app, "1:44・已存到照片"), "1:44・已存到照片", timeout: 300)
        sleep(1)
        shot(app, "regress-07-exported")

        // 7. 回去再改：存過了，重錄那顆是「再錄一支」。
        button(app, "回去再改").tap()
        expect(button(app, "匯出"), "回到完成頁", timeout: 10)
        expect(button(app, "再錄一支"), "存過之後是再錄一支")
        shot(app, "regress-08-after-export")
    }
    /// 全部句子頁的「全部確認」；沒有要確認的時候再打開，直接是全部句子，不會自己關掉。
    func testConfirmAllThenReopen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "finish", "-debugCaptionDoubts", "YES"]
        app.launch()

        let caption = buttonStarting(app, "字幕")
        expect(caption, "完成頁的字幕", timeout: 180)
        let showAll = button(app, "看全部句子")
        tapWhenReady(caption, until: showAll, timeout: 60)
        showAll.tap()
        let more = button(app, "更多")
        expect(more, "更多", timeout: 10)
        more.tap()
        for name in ["全部取代", "整支平移", "移動字幕、改大小", "看 SRT", "原片儲存到照片", "重新對字幕"] {
            expect(button(app, name), "選單裡的\(name)", timeout: 10)
        }
        shot(app, "regress-09-more")
        button(app, "全部確認").tap()
        let leave = button(app, "回上一頁，字幕會自己存好")
        expect(leave, "都確認了，返回就是離開", timeout: 10)
        leave.tap()

        expect(caption, "回到完成頁", timeout: 30)
        tapWhenReady(caption, until: more, timeout: 60)
        expect(more, "再打開直接是全部句子", timeout: 10)
        XCTAssertFalse(button(app, "對").exists, "沒有要確認的句子了")
        sleep(3)
        XCTAssertTrue(more.exists, "沒有要確認的也不可以自己關掉")
        shot(app, "regress-10-reopened")
    }
}
