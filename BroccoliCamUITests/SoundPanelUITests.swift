import XCTest

/// 聲音面板（F3）的畫面截圖。用示範專案（-debugDemoProject finish）打開完成頁，點「聲音」那列拉起面板，
/// 真的跑一次聲音處理（模擬器上降噪跑不跑得動照實顯示）。按住聽原音用模擬器專用開關 -debugSoundHold 模擬按著。
/// 截圖檔名 sound- 開頭。
final class SoundPanelUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "finish", "-debugPhotoResult", "ok"] + extra
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tree(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func elementStarting(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func expect(_ item: XCUIElement, _ what: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: slow(timeout)), "畫面上沒有：\(what)", file: file, line: line)
    }

    /// 等按得到再點；第一下沒反應再點一次。
    private func tapWhenReady(_ item: XCUIElement, until next: XCUIElement, timeout: TimeInterval) {
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: item)], timeout: slow(30))
        item.tap()
        if !next.waitForExistence(timeout: slow(15)), item.exists, item.isHittable {
            item.tap()
        }
        _ = next.waitForExistence(timeout: slow(timeout))
    }

    /// 開完成頁、拉起聲音面板。
    private func openPanel(_ app: XCUIApplication) {
        expect(app.buttons["匯出到照片"].firstMatch, "匯出到照片", timeout: 180)
        let row = app.buttons["聲音：原音"].firstMatch
        expect(row, "聲音：原音", timeout: 30)
        tapWhenReady(row, until: app.buttons["一鍵優化聲音"].firstMatch, timeout: 10)
        expect(app.buttons["一鍵優化聲音"].firstMatch, "一鍵優化聲音")
    }

    /// 按一鍵優化聲音，等處理好（出現兩行結果）。
    private func optimize(_ app: XCUIApplication) {
        app.buttons["一鍵優化聲音"].firstMatch.tap()
        expect(app.switches["聲音優化"].firstMatch, "聲音優化開關", timeout: 20)
        expect(elementStarting(app, "音量"), "音量那行結果", timeout: 240)
    }

    func testSoundPanelScreens() throws {
        let app = launch()
        openPanel(app)
        expect(element(app, "降低環境雜音，把音量拉到一般影片的大小。"), "說明第一行")
        expect(element(app, "在手機上處理，原片的聲音不會動。"), "說明第二行")
        expect(element(app, "原音的波形"), "原音的波形")
        sleep(1)
        shot(app, "sound-01-fresh")

        optimize(app)
        expect(element(app, "優化後的波形"), "優化後的波形", timeout: 10)
        expect(element(app, "按住聽原音"), "按住聽原音")
        expect(elementStarting(app, "雜音"), "雜音那行結果")
        expect(app.buttons["細調"].firstMatch, "細調")
        sleep(1)
        shot(app, "sound-02-done")
        tree(app, "sound-02-done-tree")

        app.buttons["細調"].firstMatch.tap()
        expect(app.buttons["歸零"].firstMatch, "歸零")
        expect(element(app, "目前：自動"), "目前：自動")
        expect(app.sliders["音量"].firstMatch, "音量滑桿")
        sleep(1)
        shot(app, "sound-03-tune")
        tree(app, "sound-03-tune-tree")

        app.buttons["完成"].firstMatch.tap()
        expect(app.buttons["聲音：已優化"].firstMatch, "聲音：已優化", timeout: 90)
        sleep(1)
        shot(app, "sound-05-finish-row")
    }

    /// 按住聽原音中（模擬器開關模擬按著）。
    func testHoldingOriginal() throws {
        let app = launch(["-debugSoundHold", "YES"])
        openPanel(app)
        optimize(app)
        expect(element(app, "現在是原音"), "現在是原音", timeout: 10)
        expect(element(app, "放開回到優化後"), "放開回到優化後")
        expect(element(app, "原音的波形"), "按著時波形是原音")
        sleep(1)
        shot(app, "sound-04-holding")
    }

    /// 系統字級放大到輔助使用的大字：要能捲、不爆版。
    func testLargeText() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        openPanel(app)
        sleep(1)
        shot(app, "sound-06-large-fresh")
        optimize(app)
        let tune = app.buttons["細調"].firstMatch
        if !tune.isHittable { app.switches["聲音優化"].firstMatch.swipeUp() }
        tune.tap()
        sleep(1)
        shot(app, "sound-07-large-tune")
        // 大字時打開細調，面板直接拉到最高；還放不下的話，按住慢慢往上拖捲到底（快速 swipeUp 在面板裡捲不動）。
        let note = app.staticTexts["降噪拉太強，聲音會變悶。"].firstMatch
        let header = app.buttons["細調"].firstMatch
        if note.exists, !note.isHittable, header.isHittable {
            let start = header.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -300)))
            sleep(1)
        }
        shot(app, "sound-08-large-bottom")
        tree(app, "sound-08-large-tree")
        expect(app.sliders["音量"].firstMatch, "大字捲到底有音量滑桿")
        XCTAssertTrue(note.isHittable, "大字捲到底看得到「降噪拉太強，聲音會變悶。」")
    }
}
