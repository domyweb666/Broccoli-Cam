import XCTest

/// 設定裡的「我的風格」：預覽、三個開關、人名條的欄位，和裡面的字幕樣式頁（六款各截一張、顏色、字型）。
/// 用示範模式 settings 直接打開設定頁。截圖檔名 screen-90 起。
/// 這裡改的設定會留在模擬器裡、套到別的測試的示範影片上，所以最後都改回預設。
final class MyStyleUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    /// 設定頁的那一列。清單裡的連結在不同 iOS 版本可能不算按鈕，照字找。
    private func entry(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "我的風格")).firstMatch
    }

    /// 往下捲（up 是往上捲），到看得到、按得到為止。從最右邊的空白起手，才不會拉到滑桿，也不會變成滑回上一頁。
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, up: Bool = false) {
        for _ in 0..<20 {
            if element.exists, element.isHittable { return }
            let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.85))
            let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.6))
            if up {
                high.press(forDuration: 0.05, thenDragTo: low)
            } else {
                low.press(forDuration: 0.05, thenDragTo: high)
            }
        }
    }

    /// 把開關切到 on。開關的元件和整列一樣寬，要點最右邊那顆才有反應。
    private func set(_ app: XCUIApplication, _ label: String, on: Bool) {
        let toggle = app.switches[label].firstMatch
        scrollTo(toggle, in: app)
        XCTAssertTrue(toggle.exists, "沒有開關：\(label)")
        let wanted = on ? "1" : "0"
        for _ in 0..<2 where toggle.exists && (toggle.value as? String) != wanted {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            sleep(1)
        }
        XCTAssertEqual(toggle.value as? String, wanted, "\(label) 切不過去")
    }

    private func openMyStyle(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "settings"] + extra
        app.launch()
        XCTAssertTrue(button(app, "完成").waitForExistence(timeout: slow(30)), "設定頁沒打開")
        let row = entry(app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.isHittable, "設定頁沒有「我的風格」")
        return app
    }

    func testMyStyle() throws {
        let app = openMyStyle()
        shot(app, "screen-90-settings-my-style")
        entry(app).tap()
        XCTAssertTrue(app.switches["開場大標題"].firstMatch.waitForExistence(timeout: slow(10)), "我的風格沒打開")
        sleep(1)
        shot(app, "screen-91-my-style")

        // 開場大標題和人名條打開，預覽上要看得到。
        set(app, "開場大標題", on: true)
        set(app, "人名條", on: true)
        let name = app.textFields["名字"].firstMatch
        scrollTo(name, in: app)
        XCTAssertTrue(name.exists, "打開人名條，沒有名字可以填")
        // 只露出上緣也算按得到，但點正中間會點到螢幕外；再捲到整格都在畫面裡。
        for _ in 0..<4 where name.frame.maxY > app.frame.height * 0.85 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.6)))
        }
        let isBlank: Bool = !((name.value as? String) ?? "").contains("陳多米")
        name.tap()
        if isBlank { name.typeText("陳多米") }
        sleep(1)
        shot(app, "screen-92-my-style-typing")
        name.typeText("\n")
        sleep(1)
        shot(app, "screen-93-my-style-filled")
        let preview = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "示意圖")).firstMatch
        let spoken: String = (preview.value as? String) ?? ""
        XCTAssertTrue(spoken.contains("有開場大標題") && spoken.contains("陳多米"), "預覽沒有跟著變：\(spoken)")

        // 離開再進來，剛剛開的還在。
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(button(app, "完成").waitForExistence(timeout: slow(10)), "回不到設定頁")
        sleep(1)
        entry(app).tap()
        let opener = app.switches["開場大標題"].firstMatch
        XCTAssertTrue(opener.waitForExistence(timeout: slow(10)), "第二次沒打開")
        XCTAssertEqual(opener.value as? String, "1", "開場大標題沒有存起來")

        set(app, "開場大標題", on: false)
        set(app, "人名條", on: false)
        sleep(1)
    }

    /// 六款都看得到、選得到；選了顏色，樣本、預覽和說明要跟著變。
    func testCaptionLooks() throws {
        let app = openMyStyle()
        entry(app).tap()
        let captions = button(app, "字幕樣式")
        XCTAssertTrue(captions.waitForExistence(timeout: slow(10)), "我的風格裡沒有字幕樣式")
        captions.tap()
        let looks = ["白字黑邊", "白字黑底", "黃字黑邊", "黑字白底", "白字陰影", "彩色底"]
        XCTAssertTrue(button(app, looks[0]).waitForExistence(timeout: slow(10)), "字幕樣式沒打開")
        for (index, look) in looks.enumerated() {
            let choice = button(app, look)
            scrollTo(choice, in: app)
            XCTAssertTrue(choice.exists, "沒有這一款：\(look)")
            choice.tap()
            sleep(1)
            XCTAssertTrue(choice.isSelected, "選不到：\(look)")
            shot(app, "screen-94-look-\(index + 1)")
        }

        // 現在是彩色底，才有底色可以選。
        let box = button(app, "底色，深藍")
        scrollTo(box, in: app)
        XCTAssertTrue(box.exists, "彩色底沒有底色可以選")
        box.tap()
        let words = button(app, "字的顏色，黃")
        scrollTo(words, in: app, up: true)
        words.tap()
        sleep(1)
        XCTAssertTrue(box.isSelected, "底色沒選到")
        XCTAssertTrue(words.isSelected, "字的顏色沒選到")
        shot(app, "screen-95-colors")

        let mark = button(app, "重點字顏色，橘")
        scrollTo(mark, in: app)
        XCTAssertTrue(mark.exists, "沒有重點字顏色可以選")
        mark.tap()
        sleep(1)
        let note = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "換成你選的顏色")).firstMatch
        XCTAssertTrue(note.exists, "選了重點字顏色，說明還寫綠色")
        shot(app, "screen-96-mark-and-fonts")

        // 顏色字型回到預設：自己選的都清掉，款式留著。
        let reset = button(app, "顏色字型回到預設")
        scrollTo(reset, in: app)
        reset.tap()
        sleep(1)
        XCTAssertFalse(reset.isEnabled, "回到預設之後還按得下去")
        XCTAssertTrue(button(app, "重點字顏色，照款式").isSelected, "重點字顏色沒有回到照款式")

        // 換成別款就沒有底色那一排。
        let first = button(app, looks[0])
        scrollTo(first, in: app, up: true)
        first.tap()
        sleep(1)
        XCTAssertFalse(button(app, "底色，深藍").exists, "不是彩色底還在選底色")
    }

    /// 系統字放大：開關、欄位不能被切掉。
    func testMyStyleLargeText() throws {
        let app = openMyStyle(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"])
        entry(app).tap()
        XCTAssertTrue(app.switches["開場大標題"].firstMatch.waitForExistence(timeout: slow(10)), "我的風格沒打開")
        sleep(1)
        shot(app, "screen-97-my-style-large")
        button(app, "字幕樣式").tap()
        XCTAssertTrue(button(app, "彩色底").waitForExistence(timeout: slow(10)), "字幕樣式沒打開")
        sleep(1)
        shot(app, "screen-98-looks-large")
    }
}
