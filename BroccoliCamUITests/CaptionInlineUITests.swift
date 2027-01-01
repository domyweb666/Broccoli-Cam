import XCTest

/// 全部句子那頁：點開一句只有一排工具，改字和拆開都在原地，不換畫面（2027-01-02 多米定）。
/// 設計稿在 .vibe/原地改字設計稿。截圖檔名 inline- 開頭。
final class CaptionInlineUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        sleep(1)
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

    private func expect(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    private func waitFor(_ format: String, _ value: String, on element: XCUIElement, _ what: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(for: NSPredicate(format: format, value), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: slow(10)), .completed, what, file: file, line: line)
    }

    /// 打開全部句子那頁，點開「我以前總覺得時間不夠用」，停住不播。
    /// picks：false 就用一打開就點開的那句（大字時別句在畫面外，點不到）。
    private func openList(_ extra: [String] = [], picks: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "finish", "-debugPhotoResult", "ok", "-debugCaptionDoubts", "YES"] + extra
        app.launch()
        let captions = button(app, "字幕：還沒做")
        expect(captions, "字幕：還沒做", timeout: 180)
        let all = button(app, "看全部句子")
        for _ in 0..<4 where !all.exists {
            if captions.exists, captions.isHittable { captions.tap() }
            _ = all.waitForExistence(timeout: slow(15))
        }
        expect(all, "看全部句子")
        all.tap()
        if picks {
            let line = button(app, "我以前總覺得時間不夠用")
            expect(line, "要點的那句")
            line.tap()
        }
        expect(button(app, "拆開"), "點開之後的工具")
        let pause = button(app, "暫停")
        if pause.waitForExistence(timeout: slow(3)) { pause.tap() }
        return app
    }

    func testToolsAreOneRow() throws {
        let app = openList()
        XCTAssertFalse(button(app, "早 0.1 秒出現").exists, "還沒按時間就有加減鍵")
        XCTAssertFalse(button(app, "這句不放大").exists, "還沒按放大字就有選字")
        XCTAssertEqual(button(app, "拆開").frame.minY, button(app, "時間").frame.minY, accuracy: 1, "工具沒有排成一排")
        shot(app, "inline-01-tools")

        button(app, "時間").tap()
        expect(button(app, "早 0.1 秒出現"), "早 0.1 秒")
        expect(button(app, "晚 0.1 秒出現"), "晚 0.1 秒")
        shot(app, "inline-02-time")

        button(app, "放大字").tap()
        expect(button(app, "這句不放大"), "這句不放大")
        XCTAssertFalse(button(app, "早 0.1 秒出現").exists, "一次只打開一排")
        shot(app, "inline-03-big")

        button(app, "隱藏").tap()
        let gone = text(app, "我以前總覺得時間不夠用")
        let left = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: gone)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: slow(10)), .completed, "隱藏的那句還在清單上")
        shot(app, "inline-04-hidden")
    }

    func testTypeInPlaceThenNextLine() throws {
        let app = openList()
        // 點開的那句，不管用文字還是按鍵找，拿到的框都是整張卡片（高 140），正中間是「拆開」。
        // 所以上下對齊同一排的鉛筆，左邊從卡片往內 16 點才是字。
        let card = button(app, "我以前總覺得時間不夠用").frame
        let pencil = button(app, "改字").frame
        let textLeft: CGFloat = card.minX + 16
        // 點在第四個字附近，游標要在那裡，不是最後面。
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: textLeft + 20 * 4, dy: pencil.midY)).tap()
        let box = app.textViews["這句字幕"].firstMatch
        expect(box, "原地的輸入框")
        expect(button(app, "改好了"), "改好了的勾")
        expect(button(app, "樣式"), "還在同一頁")
        XCTAssertEqual(box.frame.minX, textLeft, accuracy: 2, "換成輸入框時字左右跳了")
        let keyboard = app.keyboards.firstMatch
        _ = keyboard.waitForExistence(timeout: slow(10))
        sleep(1)
        box.typeText("了")
        waitFor("value CONTAINS %@", "了", on: box, "字沒有打進去")
        let typed: String = (box.value as? String) ?? ""
        XCTAssertFalse(typed.hasSuffix("了"), "游標沒有放在點的地方，跑到最後面：\(typed)")
        XCTAssertEqual(typed.count, "我以前總覺得時間不夠用".count + 1, "打完的字不對：\(typed)")
        if keyboard.exists {
            XCTAssertLessThanOrEqual(box.frame.maxY, keyboard.frame.minY, "正在改的那句被鍵盤蓋住")
            XCTAssertLessThanOrEqual(button(app, "改好了").frame.maxY, keyboard.frame.minY, "勾被鍵盤蓋住")
        }
        XCTAssertFalse(button(app, "拆開").exists, "打字時工具要收起來")
        shot(app, "inline-05-typing")

        // 直接點下一句接著改，鍵盤不收。
        let next = button(app, "後來發現是我把時間切得太碎")
        expect(next, "下一句")
        next.tap()
        waitFor("value == %@", "後來發現是我把時間切得太碎", on: box, "沒有換到下一句")
        sleep(1)
        if keyboard.exists {
            XCTAssertLessThanOrEqual(box.frame.maxY, keyboard.frame.minY, "換句之後被鍵盤蓋住")
        }
        shot(app, "inline-06-next")

        button(app, "改好了").tap()
        expect(button(app, "拆開"), "改完工具要回來")
        XCTAssertFalse(app.textViews["這句字幕"].exists, "改完輸入框還在")
        expect(text(app, typed), "前一句改的字要留著")
        shot(app, "inline-07-done")
    }

    func testTypingWithPencilAndLargeText() throws {
        let app = openList(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"], picks: false)
        shot(app, "inline-08-tools-large")
        button(app, "改字").tap()
        let box = app.textViews["這句字幕"].firstMatch
        expect(box, "原地的輸入框")
        let keyboard = app.keyboards.firstMatch
        _ = keyboard.waitForExistence(timeout: slow(10))
        sleep(1)
        shot(app, "inline-09-typing-large")
        if keyboard.exists {
            XCTAssertLessThan(box.frame.minY, keyboard.frame.minY, "正在改的那句整個在鍵盤後面")
        }
    }

    func testSplitInPlace() throws {
        let app = openList()
        button(app, "拆開").tap()
        let cut = button(app, "從這裡拆開")
        expect(cut, "從這裡拆開")
        expect(text(app, "點一下要拆開的地方"), "拆開的提示")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "拆開不該跳出鍵盤")
        shot(app, "inline-10-split")
        cut.tap()
        expect(button(app, "拆開"), "拆完工具要回來")
        XCTAssertFalse(text(app, "我以前總覺得時間不夠用").exists, "沒有拆開")
        shot(app, "inline-11-split-done")
    }
}
