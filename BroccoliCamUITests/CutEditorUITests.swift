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

    /// 影片那一塊的旁白：這一頁叫「剪一剪」，值是剪了多少。畫面上只剩右邊的長度。
    private func summary(_ app: XCUIApplication, _ value: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ AND value == %@", "剪一剪", value)).firstMatch
    }

    private func expectSummary(_ app: XCUIApplication, _ value: String, timeout: TimeInterval = 10,
                               file: StaticString = #filePath, line: UInt = #line) {
        let found = summary(app, value).waitForExistence(timeout: slow(timeout))
        XCTAssertTrue(found, "應該是「\(value)」，現在是「\(text(app, "剪一剪").value as? String ?? "沒有")」",
                      file: file, line: line)
    }

    /// 剛開好頁面的第一下，CI 上偶爾整個沒進到 App（2026-12-16 兩次）：等按得到再點，沒反應就再點一次。
    private func tapUntil(_ target: XCUIElement, _ result: XCUIElement) {
        let ready = NSPredicate(format: "exists == true AND isHittable == true AND isEnabled == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: target)], timeout: slow(30))
        target.tap()
        if !result.waitForExistence(timeout: slow(20)), target.exists, target.isHittable {
            target.tap()
        }
    }

    private func oneTap(_ app: XCUIApplication) {
        tapUntil(button(app, "一鍵剪"), textStarting(app, "救回"))
        expectSummary(app, "剪掉 6 處・1:44 → 1:26", timeout: 90)
    }

    /// 這一句右邊的剪刀。
    private func scissors(_ app: XCUIApplication, beside sentence: String) -> XCUIElement? {
        let middle = text(app, sentence).frame.midY
        return app.buttons.matching(NSPredicate(format: "label == %@", "剪掉這句")).allElementsBoundByIndex
            .min { abs($0.frame.midY - middle) < abs($1.frame.midY - middle) }
    }

    private func position(_ app: XCUIApplication) -> String {
        text(app, "播放位置").value as? String ?? ""
    }

    func testCutFlowScreens() throws {
        let app = launch()

        // 1. 還沒剪
        expect(text(app, "剪一剪"), "剪一剪", timeout: 420)
        expect(button(app, "一鍵剪"), "一鍵剪", timeout: 30)
        expectSummary(app, "還沒剪・全長 1:44")
        expect(text(app, "1:44"), "播放列右邊的長度")
        expect(text(app, "大家好，今天想跟你聊一本書"), "第一句")
        expect(button(app, "剪掉這句"), "剪刀鈕")
        XCTAssertFalse(text(app, "復原").isEnabled, "還沒剪時復原應該是停用的")
        XCTAssertFalse(button(app, "看成品").exists, "看成品應該拿掉了")
        XCTAssertFalse(button(app, "完成").exists, "完成應該拿掉了")
        XCTAssertFalse(button(app, "改字").exists, "還沒點句子就有改字")
        shot(app, "cut-01-fresh")

        // 2. 按一鍵剪
        oneTap(app)
        expect(text(app, "1:26"), "播放列右邊換成剪好的長度")
        expect(button(app, "救回開頭空白 1.8 秒"), "開頭空白 1.8 秒")
        expect(button(app, "救回：這本書改變了我看時"), "重講的那句")
        XCTAssertEqual(button(app, "救回：這本書改變了我看時").value as? String, "重講・留後面那次", "沒有說為什麼剪")
        expect(button(app, "救回停頓 2.4 秒"), "停頓 2.4 秒")
        XCTAssertFalse(button(app, "一鍵剪").exists, "一鍵剪用過了還在")
        shot(app, "cut-02-after-onetap")

        // 3. 點一下就救回（開頭空白）
        button(app, "救回開頭空白 1.8 秒").tap()
        expectSummary(app, "剪掉 5 處・1:44 → 1:28")
        shot(app, "cut-03-after-restore-one")

        // 4. 按住復原，全部救回
        text(app, "復原").press(forDuration: 1.2)
        expect(button(app, "全部救回"), "按住復原的選單裡有全部救回", timeout: 10)
        shot(app, "cut-04a-undo-menu")
        button(app, "全部救回").tap()
        expectSummary(app, "還沒剪・全長 1:44")
        expect(button(app, "一鍵剪"), "全部救回後一鍵剪回來")
        shot(app, "cut-04-after-restore-all")

        // 5. 剪掉第一句
        button(app, "剪掉這句").tap()
        expect(summaryStarting(app, "剪掉 1 處"), "剪掉 1 處")
        let gone = button(app, "救回：大家好，今天想跟你聊一本書")
        expect(gone, "剪掉的第一句")
        XCTAssertEqual(gone.value as? String, "自己剪的")
        shot(app, "cut-05-after-cut-line")

        // 6. 復原：回到全部救回之後
        text(app, "復原").tap()
        expectSummary(app, "還沒剪・全長 1:44")
        shot(app, "cut-06-after-undo")

        // 7. 再復原一次：回到救回一條之後（5 處）
        text(app, "復原").tap()
        expectSummary(app, "剪掉 5 處・1:44 → 1:28")
        shot(app, "cut-07-after-undo-again")
    }

    private func summaryStarting(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ AND value BEGINSWITH %@", "剪一剪", prefix)).firstMatch
    }

    /// 播放就是剪好的樣子：重講那段（第 4.8 到 7.8 秒）直接跳過；播的時候再剪、再救回，都要接著播。
    func testPlaybackSkipsCuts() throws {
        let app = launch()
        expect(button(app, "一鍵剪"), "一鍵剪", timeout: 420)
        oneTap(app)
        text(app, "大家好，今天想跟你聊一本書").tap()
        expect(button(app, "改字"), "點選的句子旁邊有改字")
        expect(button(app, "暫停"), "點句子就從那裡播", timeout: 30)

        var seen: [String] = []
        let limit = Date().addingTimeInterval(slow(60))
        while Date() < limit {
            let now = position(app)
            if seen.last != now { seen.append(now) }
            if now >= "0:09" { break }
        }
        XCTAssertTrue((seen.last ?? "") >= "0:09", "播不過剪掉的地方：\(seen)")
        XCTAssertFalse(seen.contains("0:05") || seen.contains("0:06"), "播到剪掉的重講：\(seen)")
        shot(app, "cut-08-playing-edited")

        // 播的時候剪：還在播、時間還在走。
        // 慢的機器光是找剪刀，影片就播完了。先找好，再從第一句重播，馬上剪。
        let first = text(app, "大家好，今天想跟你聊一本書")
        guard let cut = scissors(app, beside: "我以前總覺得時間不夠用") else { return XCTFail("沒有剪刀") }
        first.tap()
        cut.tap()
        expect(button(app, "救回：我以前總覺得時間不夠用"), "剪掉的句子")
        expectMoving(app, "播的時候剪一句")
        // 播的時候救回。一樣先重播，免得等到播完。
        first.tap()
        button(app, "救回：我以前總覺得時間不夠用").tap()
        expect(text(app, "我以前總覺得時間不夠用"), "救回的句子")
        expectMoving(app, "播的時候救回一句")
        button(app, "暫停").tap()
        expect(button(app, "播放"), "按了暫停會停", timeout: 10)
    }

    private func expectMoving(_ app: XCUIApplication, _ what: String) {
        expect(button(app, "暫停"), "\(what)，還在播", timeout: 20)
        let before = position(app)
        let moved = NSPredicate(format: "value != %@", before)
        let result = XCTWaiter.wait(for: [expectation(for: moved, evaluatedWith: text(app, "播放位置"))], timeout: slow(20))
        XCTAssertEqual(result, .completed, "\(what)，卡在 \(before)")
    }

    /// 設計圖的兩張：點選一句、漏講插在原位；再剪一句，變灰、點一下就回來。
    func testReadingScreens() throws {
        let app = launch(["-debugCutExtras", "YES"])
        expect(button(app, "一鍵剪"), "一鍵剪", timeout: 420)
        oneTap(app)
        expect(button(app, "找口頭禪，有 7 個"), "嗯、那個 7")

        let chosen = text(app, "這本書改變了我看時間的方式")
        chosen.tap()
        expect(button(app, "暫停"), "點句子就播", timeout: 30)
        button(app, "暫停").tap()
        expect(button(app, "播放"), "停下來", timeout: 10)
        expect(button(app, "改字"), "改字的鉛筆")

        // 漏講的在「後來發現…」和「我們先從…」中間。
        let missing = text(app, "漏講：重要的事先排進去")
        expect(missing, "漏講的那句")
        let before = text(app, "後來發現是我把時間切得太碎")
        XCTAssertGreaterThan(missing.frame.minY, before.frame.maxY, "漏講的沒有放在前一句後面")
        let after = text(app, "我們先從一天的開頭講起")
        if after.exists {
            XCTAssertLessThan(missing.frame.maxY, after.frame.minY, "漏講的沒有放在後一句前面")
        }
        expect(button(app, "補錄"), "漏講旁邊的補錄")
        shot(app, "cut-13-reading")

        guard let cut = scissors(app, beside: "後來發現是我把時間切得太碎") else { return XCTFail("沒有剪刀") }
        cut.tap()
        expect(button(app, "救回：後來發現是我把時間切得太碎"), "剪掉的句子變灰")
        expect(summaryStarting(app, "剪掉 7 處"), "剪掉 7 處")
        XCTAssertTrue(missing.exists, "剪掉前一句，漏講的跟著不見")
        shot(app, "cut-14-reading-after-cut")
        button(app, "救回：後來發現是我把時間切得太碎").tap()
        expectSummary(app, "剪掉 6 處・1:44 → 1:26")

        // 改字
        button(app, "改字").tap()
        expect(app.alerts["改字"], "改字的視窗")
        app.alerts["改字"].buttons["取消"].tap()

        // 補錄打開的是現有的補錄畫面
        button(app, "補錄").tap()
        expect(button(app, "取消補錄"), "補錄畫面", timeout: 60)
        shot(app, "cut-15-patch-from-cut")
    }

    /// 口頭禪：一開始都不選；選字一次選起來，按「剪掉 4 個」才剪，復原一次全部回來。
    func testFillerScreens() throws {
        let app = launch(["-debugCutExtras", "YES"])
        let entry = button(app, "找口頭禪，有 7 個")
        expect(entry, "嗯、那個 7", timeout: 420)
        tapUntil(entry, button(app, "先選要剪的"))
        expect(text(app, "口頭禪"), "半頁的標題")
        XCTAssertFalse(button(app, "先選要剪的").isEnabled, "一開始不應該先選好")
        button(app, "全選「嗯」，4 處").tap()
        expect(button(app, "剪掉 4 個"), "剪掉 4 個")
        shot(app, "cut-16-fillers")

        // 一處一處選、試聽
        button(app, "剪掉「那個」").tap()
        expect(button(app, "剪掉 5 個"), "多選一處")
        expect(textStarting(app, "「那個」常常是正常講話"), "選到那個要提醒")
        button(app, "剪掉「那個」").tap()
        expect(button(app, "剪掉 4 個"), "再按一次就不選")
        button(app, "試聽").tap()

        button(app, "剪掉 4 個").tap()
        expect(summaryStarting(app, "剪掉 4 處"), "剪掉 4 處", timeout: 10)
        expect(button(app, "找口頭禪，有 3 個"), "剩 3 個")
        text(app, "復原").tap()
        expectSummary(app, "還沒剪・全長 1:44")
        expect(button(app, "找口頭禪，有 7 個"), "復原一次全部回來")
    }

    /// 沒找到口頭禪的樣子。
    func testFillerListScreens() throws {
        let app = launch()
        expect(text(app, "剪一剪"), "剪一剪", timeout: 420)
        let entry = button(app, "找口頭禪")
        expect(entry, "找口頭禪", timeout: 30)
        tapUntil(entry, text(app, "這支沒找到口頭禪"))
        expect(text(app, "口頭禪"), "口頭禪清單的標題", timeout: 30)
        expect(text(app, "這支沒找到口頭禪"), "沒找到的說明")
        shot(app, "cut-12-fillers-empty")

        button(app, "關閉").tap()
        expect(button(app, "一鍵剪"), "關掉清單回到剪一剪", timeout: 10)
        XCTAssertFalse(text(app, "復原").isEnabled, "只是打開清單，不該多出可以復原的一步")
    }

    /// 系統字級放大到輔助使用的大字，清單要能捲、不爆版。
    func testLargeTextScreens() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
                          "-debugCutExtras", "YES"])
        expect(text(app, "剪一剪"), "剪一剪", timeout: 420)
        expect(button(app, "一鍵剪"), "一鍵剪", timeout: 30)
        shot(app, "cut-09-large-text-fresh")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "cut-09-large-text-tree"
        tree.lifetime = .keepAlways
        add(tree)
        oneTap(app)
        for name in ["回上一頁，剪法會自己存好", "找口頭禪，有 7 個", "復原", "播放"] {
            let frame = text(app, name).frame
            XCTAssertFalse(frame.isEmpty, "沒有：\(name)")
            XCTAssertTrue(app.frame.contains(frame), "\(name) 跑出螢幕：\(frame)")
        }
        shot(app, "cut-10-large-text-after-onetap")
        app.scrollViews.firstMatch.swipeUp()
        shot(app, "cut-11-large-text-scrolled")
        button(app, "找口頭禪，有 7 個").tap()
        expect(button(app, "先選要剪的"), "大字的口頭禪半頁", timeout: 20)
        shot(app, "cut-17-large-text-fillers")
    }
}
