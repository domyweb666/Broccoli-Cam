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
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "畫面上沒有：\(what)", file: file, line: line)
    }

    /// 等按得到再點；第一下沒反應（CI 上剛開頁偶爾會）再點一次。
    private func tapWhenReady(_ element: XCUIElement, until next: XCUIElement, timeout: TimeInterval) {
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: element)], timeout: 30)
        element.tap()
        if !next.waitForExistence(timeout: 20), element.exists, element.isHittable {
            element.tap()
        }
        _ = next.waitForExistence(timeout: timeout)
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
        let burn = button(app, "燒錄")
        expect(burn, "燒錄", timeout: 10)
        XCTAssertTrue(burn.isEnabled, "全部確認之後燒錄按得下去")
        sleep(1)
        shot(app, "regress-03-confirmed")

        // 4. 燒錄 → 燒好了 → 自動存到照片（假的結果）。
        burn.tap()
        if text(app, "正在燒字幕").waitForExistence(timeout: 15) {
            shot(app, "regress-04-burning")
        }
        expect(text(app, "燒好了"), "燒好了", timeout: 300)
        expect(text(app, "字幕版已存到照片"), "字幕版已存到照片", timeout: 20)
        expect(button(app, "分享"), "燒好之後的分享")
        // UIUX 改版的詞彙表：「存原片」改「原片儲存到照片」。
        expect(button(app, "原片儲存到照片"), "燒好之後的原片儲存到照片")
        sleep(1)
        shot(app, "regress-05-burned")

        // 5. 完成：從完成頁打開的校對頁，燒好按「完成」直接回完成頁（UIUX 改版）。字幕列變成已校對。
        button(app, "完成").tap()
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
