import XCTest

/// 12 月改版的幾個畫面只截圖、看版面有沒有破（文字被切、元件重疊），不按流程。
/// 用示範模式直接打開：home 相機主畫面（模擬器沒有鏡頭，預覽是黑的）、materials 素材頁、achievements 成就頁、
/// settings 設定頁（最上面是成就卡，往下捲兩次截到底）。素材頁另外截一張字放大（XXL）的。
/// 錄前檢查的小卡用 home 加 -debugPrecheck（假裝量到背光和太吵），按錄影鍵等小卡出來，一般字級和大字各一張。
/// 主畫面、錄影中、拍攝模式用 home 加 -debugFakePreview（假的人）、-debugFakeRolling（假裝在錄），見 launchCamera。
/// 錄前暖身用 home 按「更多」的「暖身」，呼吸那步和最後一頁各截一張。
/// 更新提示用 updateNotice（首頁的樣子）和 settings 最下面的測試開關，一般字級和最大字級各截。
/// 支援對話用 support（網址是假的，連不到官網），只看送出前的說明頁，不按同意；一般字級和最大字級各截。
/// 「少字、全螢幕」改版的共用零件用 marks：工具鍵的記號、按住不算按、半頁、進度條。
/// 截圖檔名 screen- 開頭。
final class ScreensUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ mode: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", mode] + extra
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 相機、麥克風、語音辨識的系統權限框會蓋在畫面上，有就按允許。
    private func dismissPermissionAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 {
            guard springboard.alerts.firstMatch.waitForExistence(timeout: slow(3)) else { return }
            let alert = springboard.alerts.firstMatch
            let allow = ["Allow", "允許", "OK", "好", "Allow While Using App", "使用 App 期間允許"]
                .map { alert.buttons[$0] }
                .first { $0.exists }
            guard let allow else { return }
            allow.tap()
        }
    }

    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// 主畫面：右邊三顆、收音那排、下面五顆都在，沒有互相壓到；「9:16」按了換成看完整，再按換回來。
    func testHome() throws {
        let app = launchCamera()
        let record = app.buttons["開始錄影"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: slow(30)), "沒有錄影鍵")
        sleep(2)
        shot(app, "screen-130-home")
        checkControlsOnScreen(app, ["素材", "腳本", "開始錄影", "設定", "一鍵優化", "更多", "看完整的 9:16 畫面"])
        XCTAssertTrue(app.frame.contains(modeKey(app).frame), "拍攝模式跑出螢幕")
        let more = app.buttons["更多"].firstMatch
        let whole = app.buttons["看完整的 9:16 畫面"].firstMatch
        XCTAssertLessThanOrEqual(more.frame.maxY, whole.frame.minY, "右邊那排壓到 9:16")
        XCTAssertLessThanOrEqual(whole.frame.maxY, record.frame.minY, "9:16 壓到錄影鍵")
        XCTAssertFalse(app.buttons["試捲"].exists, "提詞的鍵一開始就出來了")

        whole.tap()
        let fill = app.buttons["讓畫面鋪滿螢幕"].firstMatch
        XCTAssertTrue(fill.waitForExistence(timeout: slow(5)), "沒有換成看完整")
        sleep(1)
        shot(app, "screen-138-home-whole")
        fill.tap()
        XCTAssertTrue(whole.waitForExistence(timeout: slow(5)), "沒有換回鋪滿")
    }

    /// 按錄影鍵正中間沒反應時再按偏上一點，分出是中間被東西蓋住，還是按到了但 App 沒動作。
    private func recordTrouble(_ app: XCUIApplication, expecting result: XCUIElement) -> String {
        shot(app, "screen-record-trouble")
        let record = app.buttons["開始錄影"].firstMatch
        guard record.exists else { return "錄影鍵不見了" }
        let state = "錄影鍵 \(record.frame)，能按 \(record.isEnabled)，點得到 \(record.isHittable)"
        record.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        let works = result.waitForExistence(timeout: slow(5))
        return state + (works ? "。按偏上有反應，正中間被蓋住了" : "。按偏上也沒反應")
    }

    /// 錄影中只剩時間、停止、收音；點提詞才出現暫停和上下跳，過幾秒自己收；不會因為點了就停。
    func testRolling() throws {
        let app = launchCamera(["-debugFakeRolling", "YES", "-countdown", "<integer>0</integer>",
                                "-recordPrecheck", "<false/>", "-debugFakeFollow", "12"])
        let record = app.buttons["開始錄影"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: slow(30)), "沒有錄影鍵")
        let stop = app.buttons["停止"].firstMatch
        // 清單剛開時還在讀，錄影鍵會先不理人。
        for _ in 0..<5 where !stop.exists {
            if record.exists, record.isHittable { record.tap() }
            _ = stop.waitForExistence(timeout: slow(3))
        }
        if !stop.exists { XCTFail("沒有開始錄。" + recordTrouble(app, expecting: stop)) }
        XCTAssertTrue(contains(app, "錄了 0:").waitForExistence(timeout: slow(5)), "沒有時間")
        for name in ["素材", "腳本", "設定", "更多", "一鍵優化", "看完整的 9:16 畫面", "暫停"] {
            XCTAssertFalse(app.buttons[name].exists, "錄影中還有：\(name)")
        }
        sleep(4)
        shot(app, "screen-131-rolling")

        let pause = app.buttons["暫停"].firstMatch
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3), "點了提詞沒有暫停")
        XCTAssertTrue(app.buttons["往下跳"].firstMatch.exists, "點了提詞沒有往下跳")
        shot(app, "screen-139-rolling-keys")
        XCTAssertTrue(pause.waitForNonExistence(timeout: slow(10)), "提詞的鍵沒有自己收起來")
        XCTAssertTrue(stop.exists, "點提詞把錄影停掉了")
        stop.tap()
        XCTAssertTrue(record.waitForExistence(timeout: slow(10)), "停不下來")
    }

    /// 倒數中點提詞叫出的鍵，要撐過換秒，不能一秒內就收。
    func testCountdownKeysStay() throws {
        let app = launchCamera(["-debugFakeRolling", "YES", "-countdown", "<integer>30</integer>",
                                "-recordPrecheck", "<false/>"])
        let record = app.buttons["開始錄影"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: slow(30)), "沒有錄影鍵")
        let down = app.buttons["往下跳"].firstMatch
        // 倒數中再按一次是取消，所以只在還沒開始時按。
        for _ in 0..<5 where record.exists {
            if record.isHittable { record.tap() }
            _ = record.waitForNonExistence(timeout: slow(3))
        }
        if record.exists {
            XCTFail("沒有開始倒數。" + recordTrouble(app, expecting: app.buttons["停止"].firstMatch))
        }
        var stayed = false
        // 機器慢的時候查一次就可能超過四秒，多試幾次。
        for _ in 0..<3 where !stayed {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
            guard down.waitForExistence(timeout: 3) else { continue }
            Thread.sleep(forTimeInterval: 1.2)
            stayed = down.exists
        }
        XCTAssertTrue(stayed, "倒數中點出來的鍵一秒內就收了")
    }

    /// 整篇漏講的補錄：字再多，錄影鍵、重錄、用這段都要在螢幕裡。
    func testLongPatchKeepsControlsOnScreen() throws {
        let app = launch("patch")
        dismissPermissionAlerts()
        let record = app.buttons["開始補錄"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: slow(30)), "沒有補錄的錄影鍵")
        sleep(1)
        shot(app, "screen-16-patch-long")
        XCTAssertTrue(contains(app, "照著唸這").exists, "沒有說要唸哪一段")
        for name in ["開始補錄", "重錄", "用這段", "取消補錄"] {
            let frame = app.buttons[name].firstMatch.frame
            XCTAssertFalse(frame.isEmpty, "沒有：\(name)")
            XCTAssertTrue(app.frame.contains(frame), "\(name) 跑出螢幕：\(frame)")
        }
    }

    private func patches(_ extra: [String] = []) -> XCUIApplication {
        launch("patches", ["-debugFakePatch", "YES"] + extra)
    }

    /// 按錄影、按停。錄影鍵要等 App 看完能不能自動分段才按得下去。
    private func recordTake(_ app: XCUIApplication) {
        let record = app.buttons["開始補錄"].firstMatch
        let ready = NSPredicate(format: "exists == true AND isEnabled == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: record)], timeout: slow(30))
        record.tap()
        let stop = app.buttons["停"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: slow(5)), "沒有開始錄")
        stop.tap()
    }

    private func contains(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private func checkControlsOnScreen(_ app: XCUIApplication, _ names: [String]) {
        for name in names {
            let frame = app.buttons[name].firstMatch.frame
            XCTAssertFalse(frame.isEmpty, "沒有：\(name)")
            XCTAssertTrue(app.frame.contains(frame), "\(name) 跑出螢幕：\(frame)")
        }
    }

    /// 一次補三處：只錄一支，停了自動分好，一次交出去。分好之後按叉叉會先問，也可以整支重錄。
    func testPatchManyInOneTake() throws {
        let app = patches()
        XCTAssertTrue(text(app, "一次補錄 3 處").waitForExistence(timeout: slow(30)), "標題不對")
        XCTAssertTrue(contains(app, "按一次紅色鍵").exists, "沒有說明怎麼錄")
        XCTAssertFalse(app.buttons["補進去"].firstMatch.isEnabled, "還沒錄就能補進去")
        XCTAssertFalse(app.buttons["留用"].firstMatch.exists, "還在一處一處留用")
        shot(app, "screen-20-patch-one-take")
        recordTake(app)
        let done = app.buttons["補這 3 處"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: slow(10)), "沒有自動分好三處")
        XCTAssertTrue(text(app, "分好了，每一處都會插回自己的位置。").exists, "沒有說分好了")
        shot(app, "screen-21-patch-split")
        app.buttons["取消補錄"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: slow(5)), "錄好了就離開，沒有先問")
        app.alerts.buttons["繼續錄"].firstMatch.tap()
        app.buttons["重錄"].firstMatch.tap()
        XCTAssertTrue(app.buttons["補進去"].firstMatch.waitForExistence(timeout: slow(5)), "重錄沒有整支重來")
        recordTake(app)
        XCTAssertTrue(done.waitForExistence(timeout: slow(10)), "重錄之後沒有再分一次")
        done.tap()
        XCTAssertTrue(text(app, "收到 3 處").waitForExistence(timeout: slow(10)), "三處沒有一起交出去")
        XCTAssertTrue(text(app, "共 1 支影片").exists, "三處應該共用同一支影片")
    }

    /// 有一句沒聽到：標出來，先補另外兩處。
    func testPatchOneTakeWithMissedLine() throws {
        let app = patches(["-debugFakePatchMiss", "2"])
        recordTake(app)
        let done = app.buttons["補這 2 處"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: slow(10)), "沒聽到的也算進去了")
        XCTAssertTrue(contains(app, "第 2 句沒聽到").exists, "沒有說是哪一句沒聽到")
        shot(app, "screen-22-patch-missed")
        done.tap()
        XCTAssertTrue(text(app, "收到 2 處").waitForExistence(timeout: slow(10)), "聽到的兩處沒有交出去")
    }

    /// 辨識失敗、整支都沒聽到：不能補，但可以重錄，也可以改成一處一處錄，不會卡住。
    func testPatchSplitFailureHasWayOut() throws {
        for miss in ["fail", "all"] {
            let app = patches(["-debugFakePatchMiss", miss])
            recordTake(app)
            let steps = app.buttons["改成一處一處錄"].firstMatch
            XCTAssertTrue(steps.waitForExistence(timeout: slow(10)), "\(miss)：沒有別條路可以走")
            XCTAssertFalse(app.buttons["補進去"].firstMatch.isEnabled, "\(miss)：沒有東西還能補進去")
            XCTAssertTrue(app.buttons["重錄"].firstMatch.isEnabled, "\(miss)：不能重錄")
            XCTAssertEqual(app.buttons["再分一次"].firstMatch.exists, miss == "fail")
            checkControlsOnScreen(app, ["開始補錄", "重錄", "補進去", "取消補錄", "改成一處一處錄"])
            shot(app, "screen-23-patch-\(miss)")
            steps.tap()
            XCTAssertTrue(text(app, "第 1／3 處").waitForExistence(timeout: slow(5)), "\(miss)：沒有改成一處一處錄")
            app.terminate()
        }
    }

    /// 錄之前就知道不能辨識：一處一處留用，可以前後換；先離開會問錄好的要不要補進去；三處都留用就一起交出去。
    func testPatchManyStepByStep() throws {
        let app = patches(["-debugFakePatchMiss", "off"])
        func recordOne() {
            recordTake(app)
            let keep = app.buttons["留用"].firstMatch
            XCTAssertTrue(keep.waitForExistence(timeout: slow(5)), "錄完沒有留用")
            keep.tap()
        }
        XCTAssertTrue(text(app, "第 1／3 處").waitForExistence(timeout: slow(30)), "沒有寫第幾處")
        XCTAssertTrue(contains(app, "先一處一處錄").exists, "沒有說為什麼要一處一處錄")
        recordOne()
        XCTAssertTrue(text(app, "第 2／3 處").waitForExistence(timeout: slow(5)), "留用之後沒到下一處")
        XCTAssertTrue(app.buttons["補這 1 處"].firstMatch.exists, "不能先補錄好的")
        app.buttons["下一處"].firstMatch.tap()
        XCTAssertTrue(text(app, "第 3／3 處").waitForExistence(timeout: slow(5)), "不能往下換")
        recordOne()
        XCTAssertTrue(text(app, "第 2／3 處").waitForExistence(timeout: slow(5)), "沒有回到還沒錄的那處")
        app.buttons["取消補錄"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: slow(5)), "錄好兩處就離開，沒有先問")
        app.alerts.buttons["繼續錄"].firstMatch.tap()
        recordOne()
        XCTAssertTrue(text(app, "收到 3 處").waitForExistence(timeout: slow(10)), "三處沒有一起交出去")
        XCTAssertTrue(text(app, "共 3 支影片").exists, "一處一處錄應該各有一支影片")
    }

    /// 八處：句子放不下就在卡片裡捲，錄之前、分好之後，按鈕都要在螢幕裡。
    func testEightPatchesKeepControlsOnScreen() throws {
        let app = patches(["-debugPatchCount", "8", "-debugFakePatchMiss", "3"])
        XCTAssertTrue(text(app, "一次補錄 8 處").waitForExistence(timeout: slow(30)), "標題不對")
        checkControlsOnScreen(app, ["開始補錄", "重錄", "補進去", "取消補錄"])
        recordTake(app)
        XCTAssertTrue(app.buttons["補這 7 處"].firstMatch.waitForExistence(timeout: slow(10)), "沒有分好")
        checkControlsOnScreen(app, ["開始補錄", "重錄", "補這 7 處", "取消補錄"])
        shot(app, "screen-24-patch-eight")
    }

    /// 漏講五處：先列三處，點「還有 2 處」全部展開，每處都有補錄鍵；收起又回到三處。
    func testEveryMissCanBePatched() throws {
        let app = launch("misses")
        let patches = app.buttons.matching(NSPredicate(format: "label == %@", "補錄"))
        let more = app.buttons["還有 2 處"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: slow(30)), "沒有「還有 2 處」")
        XCTAssertEqual(patches.count, 3)
        more.tap()
        let fold = app.buttons["收起"].firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: slow(5)), "沒有展開")
        XCTAssertEqual(patches.count, 5, "展開之後有漏講沒有補錄鍵")
        XCTAssertTrue(app.buttons["一次補錄 5 處"].firstMatch.exists, "沒有「一次補錄 5 處」")
        shot(app, "screen-19-misses-all")
        fold.tap()
        XCTAssertTrue(more.waitForExistence(timeout: slow(5)), "沒有收起來")
        XCTAssertEqual(patches.count, 3)
    }

    /// 編輯到一半 App 被關掉（而且已經存過照片）：素材縮圖有黃色數字，點進去「接著編輯」回到完成頁，剪掉的那段還在。
    func testResumeEditing() throws {
        let app = launch("resume", ["-debugFakePreview", "YES"])
        dismissPermissionAlerts()
        let thumb = app.buttons["素材，上次編輯到一半"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: slow(180)), "素材縮圖沒有提醒")
        // 示範影片做好之後才進主畫面，權限框這時才會出來。
        dismissPermissionAlerts()
        sleep(2)
        shot(app, "screen-17-resume-notice")
        thumb.tap()
        let resume = app.buttons["接著編輯"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: slow(20)), "素材頁沒有「接著編輯」")
        sleep(1)
        shot(app, "screen-17b-resume-materials")
        resume.tap()
        XCTAssertTrue(app.buttons["匯出"].firstMatch.waitForExistence(timeout: slow(30)), "沒有回到完成頁")
        XCTAssertTrue(app.buttons["剪輯：剪掉 1 處・少 0:03"].firstMatch.waitForExistence(timeout: slow(30)),
                      "剪掉的那段不見了")
        XCTAssertTrue(app.buttons["再錄一支"].firstMatch.exists, "存過照片的不該再問要不要丟掉")
        shot(app, "screen-18-resume-finish")
        // 離開完成頁就不算編輯中了，縮圖不該再有數字（也免得留到別的測試的主畫面截圖裡）。
        app.buttons["再錄一支"].firstMatch.tap()
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: slow(15)), "沒有回到主畫面")
        XCTAssertTrue(app.buttons["素材"].firstMatch.waitForExistence(timeout: slow(5)), "離開之後縮圖還有提醒")
    }

    func testMaterials() throws {
        let app = launch("materials")
        XCTAssertTrue(app.buttons["成就"].firstMatch.waitForExistence(timeout: slow(180)), "素材頁沒打開")
        sleep(3)
        shot(app, "screen-03-materials")
    }

    /// 素材頁點「編輯中」：回到完成頁，剪輯、聲音、字幕、匯出都在；沒有重新錄影；返回回素材頁。
    func testMaterialsOpensFinishPage() throws {
        let app = launch("materials")
        XCTAssertTrue(app.buttons["成就"].firstMatch.waitForExistence(timeout: slow(180)), "素材頁沒打開")
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "編輯中的字幕專案")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: slow(30)), "沒有編輯中的專案")
        tile.tap()
        XCTAssertTrue(app.buttons["匯出"].firstMatch.waitForExistence(timeout: slow(30)), "沒回到完成頁")
        XCTAssertTrue(app.buttons["剪輯：還沒剪"].firstMatch.waitForExistence(timeout: slow(20)), "沒有剪輯那顆")
        XCTAssertFalse(app.buttons["重新錄影"].exists, "素材頁打開的不該能重錄")
        XCTAssertFalse(app.buttons["回上一頁，影片會自己存好"].exists, "素材頁打開的不是上次沒存的")
        sleep(3)
        shot(app, "screen-60-materials-finish")
        app.buttons["回素材頁"].firstMatch.tap()
        XCTAssertTrue(app.buttons["成就"].firstMatch.waitForExistence(timeout: slow(20)), "返回沒回到素材頁")
        XCTAssertTrue(tile.waitForExistence(timeout: slow(20)), "返回之後專案不見了")
    }

    /// 「更多」：試捲、字框、字的大小、暖身、橫著拍都在，按得到。提詞框拉得很低時，點出來的那排鍵不壓到錄影鍵。
    func testMoreTools() throws {
        let frame = "<array><real>0.08</real><real>0.42</real><real>0.84</real><real>0.36</real></array>"
        let app = launchCamera(["-promptFrame", frame])
        let more = app.buttons["更多"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: slow(30)), "右邊沒有更多")
        more.tap()
        XCTAssertTrue(app.buttons["字變大"].firstMatch.waitForExistence(timeout: slow(5)), "更多裡沒有字的大小")
        sleep(1)
        shot(app, "screen-61-more")
        for name in ["試捲", "調整提詞框位置和大小", "字變大", "暖身", "橫著拍"] {
            XCTAssertTrue(app.buttons[name].firstMatch.isHittable, "更多裡按不到：\(name)")
        }
        app.buttons["試捲"].firstMatch.tap()
        let pause = app.buttons["暫停"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: slow(5)), "試捲之後沒有暫停")
        XCTAssertLessThanOrEqual(pause.frame.maxY, app.buttons["開始錄影"].firstMatch.frame.minY, "暫停壓到錄影鍵")
        sleep(1)
        shot(app, "screen-62-low-prompt")
        // 捲超過四秒才按暫停，鍵也要再留一下。
        sleep(4)
        pause.tap()
        XCTAssertTrue(app.buttons["試捲"].firstMatch.waitForExistence(timeout: 3), "按了暫停，提詞的鍵馬上不見")

        more.tap()
        let frameKey = app.buttons["調整提詞框位置和大小"].firstMatch
        XCTAssertTrue(frameKey.waitForExistence(timeout: slow(5)), "更多打不開")
        sleep(1)
        frameKey.tap()
        XCTAssertTrue(app.buttons["回到預設位置"].firstMatch.waitForExistence(timeout: slow(5)), "沒有進調整字框")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(more.waitForExistence(timeout: slow(5)), "調整完沒回到主畫面")
    }

    /// 成就頁：拿到 6 個的樣子（錄了 23 段、5 天、存了 4 次）。
    func testAchievements() throws {
        let app = launch("achievements")
        XCTAssertTrue(contains(app, "還差 2 天").waitForExistence(timeout: slow(60)), "最上面沒有寫還差幾天")
        XCTAssertTrue(contains(app, "就拿到「熟面孔」").exists, "沒有寫下一個是誰")
        XCTAssertTrue(contains(app, "成就，拿到 6 個，共 12 個").exists, "拿到幾個不對")
        XCTAssertTrue(contains(app, "存進照片，4 次").exists, "成品那條線沒有寫次數")
        sleep(2)
        shot(app, "screen-04-achievements")
        for name in ["開錄了，", "越講越順，", "口播老手，", "熟面孔，", "老主顧，"] {
            let node = sticker(app, name)
            XCTAssertTrue(node.exists, "進度線上沒有：\(name)")
            XCTAssertGreaterThanOrEqual(min(node.frame.width, node.frame.height), 44, "\(name) 太小，不好點")
            XCTAssertTrue(node.frame.minX >= 0 && node.frame.maxX <= app.frame.maxX, "\(name) 跑出螢幕：\(node.frame)")
        }
        app.swipeUp()
        sleep(1)
        shot(app, "screen-05-achievements-scrolled")
    }

    /// 一個都沒拿到、差一個、全部拿到。
    func testAchievementsOtherStates() throws {
        for (mode, words, name) in [
            ("achievementsEmpty", "還差 7 天", "screen-04b-achievements-empty"),
            ("achievementsLast", "漏講救回來", "screen-04c-achievements-last"),
            ("achievementsFull", "錄了 132 段", "screen-04d-achievements-full")
        ] {
            let app = launch(mode)
            XCTAssertTrue(contains(app, words).waitForExistence(timeout: slow(60)), "\(mode) 最上面沒有「\(words)」")
            sleep(2)
            shot(app, name)
            app.swipeUp()
            sleep(1)
            shot(app, name + "-scrolled")
            app.terminate()
        }
    }

    /// 詳情：拿到的直郵票和橫郵票、累積型還沒拿到的（小孔照進度亮）、做一次就拿到但還沒做的。
    func testAchievementDetail() throws {
        for (title, words, name) in [
            ("開錄了", "2026/12/13 拿到", "screen-05b-achievement-got"),
            ("一鍵收工", "2026/12/27 拿到", "screen-05d-achievement-got-wide"),
            ("熟面孔", "已經 5 天，還差 2 天", "screen-05c-achievement-locked"),
            ("漏講救回來", "還沒拿到", "screen-05e-achievement-once")
        ] {
            let app = launch("achievements")
            let target = sticker(app, title + "，")
            XCTAssertTrue(target.waitForExistence(timeout: slow(60)), "成就頁找不到「\(title)」")
            sleep(1)
            for _ in 0..<4 where !target.isHittable {
                app.swipeUp()
                sleep(1)
            }
            target.tap()
            XCTAssertTrue(app.buttons["關閉"].firstMatch.waitForExistence(timeout: slow(15)), "「\(title)」的詳情沒打開")
            sleep(2)
            shot(app, name)
            XCTAssertTrue(text(app, words).exists, "「\(title)」的詳情沒有寫「\(words)」")
            app.terminate()
        }
    }

    /// 拿到時從上面滑下來那一條。
    func testAchievementBanner() throws {
        let app = launch("achievementsBanner")
        XCTAssertTrue(contains(app, "拿到新郵票：漏講救回來").waitForExistence(timeout: slow(60)), "那一條沒有出現")
        sleep(1)
        shot(app, "screen-05f-achievement-banner")
    }

    /// 最大字級：進度線改成直排清單；詳情可以捲，「關閉」要在螢幕裡。
    func testAchievementsLargeText() throws {
        let app = launch("achievements", ["-UIPreferredContentSizeCategoryName",
                                          "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(contains(app, "還差 2 天").waitForExistence(timeout: slow(60)), "成就頁沒打開")
        sleep(2)
        shot(app, "screen-06-achievements-large")
        let target = sticker(app, "熟面孔，")
        for index in 1...10 where !target.isHittable {
            app.swipeUp(velocity: .slow)
            sleep(1)
            shot(app, "screen-06-achievements-large-\(index)")
        }
        XCTAssertTrue(target.isHittable, "捲不到「熟面孔」")
        target.tap()
        XCTAssertTrue(app.buttons["關閉"].firstMatch.waitForExistence(timeout: slow(15)), "詳情沒打開")
        sleep(2)
        shot(app, "screen-06b-achievement-large")
        checkControlsOnScreen(app, ["關閉"])
    }

    /// 成就頁上的一個成就：旁白唸的字從名稱開始。
    private func sticker(_ app: XCUIApplication, _ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    func testSettings() throws {
        let app = launch("settings")
        XCTAssertTrue(text(app, "所有成就").waitForExistence(timeout: slow(30)), "設定頁沒打開")
        sleep(1)
        shot(app, "screen-07-settings")
        app.swipeUp()
        sleep(1)
        shot(app, "screen-08-settings-scrolled")
        app.swipeUp()
        sleep(1)
        shot(app, "screen-09-settings-bottom")
    }

    /// 設定頁下半部：匯出匯入、常見問題那幾列、關於、頁尾；新功能和其他 App 點得進去；長按版本號會複製。
    /// 會跳出 App 的連結只看在不在，不按。
    func testSettingsMore() throws {
        let app = launch("settings")
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: slow(30)), "設定頁沒打開")
        for title in ["匯出稿子和範本", "匯入稿子和範本", "常見問題"] {
            let row = text(app, title)
            scrollTo(row, in: app)
            XCTAssertTrue(row.isHittable, "設定頁沒有「\(title)」")
        }
        shot(app, "screen-110-settings-data-help")

        let news = text(app, "新功能")
        scrollTo(news, in: app)
        news.tap()
        XCTAssertTrue(contains(app, "改名叫河馬相機").waitForExistence(timeout: slow(5)), "新功能頁沒有內容")
        sleep(1)
        shot(app, "screen-111-settings-news")
        app.navigationBars.buttons.firstMatch.tap()

        for title in ["在 App Store 給我們評分", "分享給朋友", "隱私權政策"] {
            let row = text(app, title)
            scrollTo(row, in: app)
            XCTAssertTrue(row.isHittable, "設定頁沒有「\(title)」")
        }
        let others = text(app, "多米的其他 App")
        XCTAssertTrue(others.isHittable, "設定頁沒有「多米的其他 App」")
        others.tap()
        XCTAssertTrue(contains(app, "蒜日子").waitForExistence(timeout: slow(5)), "其他 App 那頁沒有內容")
        sleep(1)
        shot(app, "screen-112-settings-other-apps")
        app.navigationBars.buttons.firstMatch.tap()

        let version = contains(app, "Made by DOMYWEB")
        scrollTo(version, in: app)
        XCTAssertTrue(version.isHittable, "設定頁最下面沒有版本")
        shot(app, "screen-113-settings-footer")
        version.press(forDuration: 1.2)
        XCTAssertTrue(contains(app, "已複製版本資訊").waitForExistence(timeout: slow(2)), "長按版本號沒有反應")
    }

    /// 設定頁「再看一次教學」：從別篇稿換回練習稿，設定頁收起來。
    func testLessonAgain() throws {
        let app = launch("home", ["-debugDemoScript", "time"])
        dismissPermissionAlerts()
        let open = app.buttons["設定"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: slow(30)), "主畫面沒有設定鈕")
        sleep(2)
        shot(app, "screen-82-before-lesson")
        open.tap()
        let again = app.buttons["再看一次教學"].firstMatch
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: slow(10)), "設定頁沒打開")
        scrollTo(again, in: app)
        XCTAssertTrue(again.isHittable, "設定頁沒有「再看一次教學」")
        shot(app, "screen-83-lesson-row")
        again.tap()
        XCTAssertTrue(isGone(again), "設定頁沒收起來")
        sleep(2)
        shot(app, "screen-84-lesson-home")
    }

    /// 更新提示在首頁：先新功能頁，關掉換新版本卡片；不能跳的時候馬上收掉，沒看完的回來再出現，看過就不再出現。
    func testUpdateNoticeAtHome() throws {
        let app = launch("updateNotice")
        let home = app.buttons["假裝回到首頁"].firstMatch
        let record = app.buttons["假裝開始錄影"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: slow(30)), "示範畫面沒打開")
        sleep(1)
        XCTAssertFalse(app.buttons["知道了"].firstMatch.exists, "還不能跳就跳了")
        home.tap()
        let gotIt = app.buttons["知道了"].firstMatch
        XCTAssertTrue(gotIt.waitForExistence(timeout: slow(5)), "沒有先顯示新功能頁")
        XCTAssertTrue(text(app, "河馬相機 1.2").exists, "新功能頁沒有寫版本")
        sleep(1)
        shot(app, "screen-25-whats-new")
        gotIt.tap()

        let later = app.buttons["之後再說"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: slow(5)), "關掉新功能頁，沒有換成新版本卡片")
        XCTAssertTrue(isGone(gotIt), "新功能頁沒收掉")
        XCTAssertTrue(text(app, "河馬相機 1.3.0 可以更新了").exists, "卡片的版本不對")
        sleep(1)
        shot(app, "screen-26-update-card")
        checkControlsOnScreen(app, ["前往 App Store", "之後再說", "關閉"])

        record.tap()
        XCTAssertTrue(home.waitForExistence(timeout: slow(5)), "卡片擋住了底下的按鈕")
        XCTAssertTrue(isGone(later), "開始錄影了，卡片還在")
        home.tap()
        XCTAssertTrue(later.waitForExistence(timeout: slow(5)), "沒看完的卡片沒有再出現")
        later.tap()
        XCTAssertTrue(isGone(later), "按了之後再說，卡片沒收掉")
        record.tap()
        XCTAssertTrue(home.waitForExistence(timeout: slow(5)))
        home.tap()
        XCTAssertTrue(record.waitForExistence(timeout: slow(5)))
        XCTAssertFalse(later.waitForExistence(timeout: 2), "看過的卡片又出現了")
    }

    /// 等它從畫面上消失（收掉有一點淡出的時間）。
    private func isGone(_ element: XCUIElement) -> Bool {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        return XCTWaiter.wait(for: [gone], timeout: slow(5)) == .completed
    }

    /// 設定頁往下捲，到看得到、按得到為止。
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<30 {
            if element.exists, element.isHittable { return }
            // 從最左邊的空白起手：swipeUp 從畫面中間起手，剛好按在滑桿上就變成在拉滑桿，頁面不會捲。
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.75))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
    }

    /// 設定頁的「產品更新」和最下面的測試開關：按了直接蓋在設定頁上，關得掉。
    private func checkUpdateTests(_ app: XCUIApplication, shots: [String]) {
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: slow(30)), "設定頁沒打開")
        let toggle = app.switches["產品更新"].firstMatch
        scrollTo(toggle, in: app)
        XCTAssertTrue(toggle.exists, "設定頁沒有「產品更新」")
        let update = app.buttons["模擬有新版本"].firstMatch
        scrollTo(update, in: app)
        XCTAssertTrue(update.isHittable, "找不到「模擬有新版本」")
        shot(app, shots[0])
        update.tap()
        XCTAssertTrue(app.buttons["前往 App Store"].firstMatch.waitForExistence(timeout: slow(5)), "按了沒有反應")
        sleep(1)
        shot(app, shots[1])
        checkControlsOnScreen(app, ["前往 App Store", "之後再說", "關閉"])
        let later = app.buttons["之後再說"].firstMatch
        later.tap()
        XCTAssertTrue(isGone(later), "卡片關不掉")

        let updated = app.buttons["模擬剛更新完"].firstMatch
        scrollTo(updated, in: app)
        updated.tap()
        let gotIt = app.buttons["知道了"].firstMatch
        XCTAssertTrue(gotIt.waitForExistence(timeout: slow(5)), "沒有顯示新功能頁")
        sleep(1)
        shot(app, shots[2])
        checkControlsOnScreen(app, ["知道了", "關閉"])
        gotIt.tap()
        XCTAssertTrue(isGone(gotIt), "新功能頁關不掉")
        XCTAssertTrue(updated.waitForExistence(timeout: slow(5)), "關掉之後沒有回到設定頁")
    }

    func testUpdateNoticeInSettings() throws {
        checkUpdateTests(launch("settings"), shots: ["screen-27-settings-update", "screen-28-settings-update-card",
                                                     "screen-29-settings-whats-new"])
    }

    func testUpdateNoticeLargeText() throws {
        let app = launch("settings", ["-UIPreferredContentSizeCategoryName",
                                      "UICTContentSizeCategoryAccessibilityXXXL"])
        checkUpdateTests(app, shots: ["screen-30-settings-update-large", "screen-31-update-card-large",
                                      "screen-32-whats-new-large"])
    }

    /// 支援對話：打字、按傳送，等說明頁出來。回傳輸入框。
    private func openSupportConsent(_ app: XCUIApplication, typing words: String) -> XCUIElement {
        let send = app.buttons["傳送"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: slow(30)), "支援對話沒打開")
        XCTAssertTrue(contains(app, "訊息會用 AI 分類").exists, "對話頁沒有寫訊息會用 AI 分類")
        // 多行的輸入框在不同 iOS 版本可能是 textView 或 textField。
        let tall = app.textViews.firstMatch
        let field = tall.exists ? tall : app.textFields.firstMatch
        field.tap()
        field.typeText(words)
        XCTAssertEqual(field.value as? String, words, "字沒打進輸入框")
        send.tap()
        XCTAssertTrue(text(app, "送出前先跟你說").waitForExistence(timeout: slow(5)), "還沒同意，沒有先跳說明")
        sleep(1)
        return field
    }

    /// 還沒同意過：按傳送先跳說明頁；按「先不要」什麼都不送，字還在輸入框，再按傳送會再問。
    func testSupportConsentDecline() throws {
        let app = launch("support")
        let words = "字幕跑到畫面外面了"
        let field = openSupportConsent(app, typing: words)
        XCTAssertTrue(contains(app, "Anthropic 的 Claude").exists, "沒有寫交給誰")
        XCTAssertTrue(contains(app, "寫程式用的 AI 工具").exists, "沒有寫找問題時會交給 AI 工具")
        shot(app, "screen-50-support-consent")
        checkControlsOnScreen(app, ["同意並送出", "先不要"])

        let decline = app.buttons["先不要"].firstMatch
        decline.tap()
        XCTAssertTrue(isGone(decline), "按了先不要，說明頁沒收掉")
        XCTAssertEqual(field.value as? String, words, "按了先不要，字不見了")
        XCTAssertFalse(text(app, "傳送中").exists, "沒同意就送了")
        XCTAssertFalse(text(app, "沒送出去，點一下重試").exists, "沒同意就送了")

        app.buttons["傳送"].firstMatch.tap()
        XCTAssertTrue(decline.waitForExistence(timeout: slow(5)), "按過先不要，再傳送沒有再問")
        decline.tap()
        XCTAssertTrue(isGone(decline), "第二次的說明頁沒收掉")
    }

    func testSupportConsentLargeText() throws {
        let app = launch("support", ["-UIPreferredContentSizeCategoryName",
                                     "UICTContentSizeCategoryAccessibilityXXXL"])
        _ = openSupportConsent(app, typing: "字幕跑掉了")
        shot(app, "screen-51-support-consent-large")
        checkControlsOnScreen(app, ["同意並送出", "先不要"])
        let last = contains(app, "寫程式用的 AI 工具")
        scrollTo(last, in: app)
        XCTAssertTrue(last.isHittable, "字放到最大，最後一段捲不到")
        let decline = app.buttons["先不要"].firstMatch
        XCTAssertTrue(decline.isHittable, "字放到最大，按不到先不要")
        decline.tap()
        XCTAssertTrue(isGone(decline), "按了先不要，說明頁沒收掉")
    }

    /// 按錄影鍵，等錄前檢查的小卡。清單剛開時還在讀，錄影鍵會先不理人，沒出來就再按一次。
    private func openPrecheckCard(_ app: XCUIApplication) -> Bool {
        let record = app.buttons["開始錄影"].firstMatch
        guard record.waitForExistence(timeout: slow(30)) else { return false }
        for _ in 0..<5 {
            if record.exists, record.isHittable { record.tap() }
            if app.buttons["照樣錄"].firstMatch.waitForExistence(timeout: slow(4)) { return true }
        }
        return false
    }

    func testPrecheckCard() throws {
        let app = launch("home", ["-debugPrecheck", "backlight,noisy"])
        dismissPermissionAlerts()
        sleep(2)
        guard openPrecheckCard(app) else {
            XCTFail("錄前檢查的小卡沒出來。" + recordTrouble(app, expecting: app.buttons["照樣錄"].firstMatch))
            return
        }
        sleep(1)
        shot(app, "screen-11-precheck")
        // 「我改一下」：小卡收掉、回到待機，錄影鍵還是「開始錄影」。
        app.buttons["我改一下"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(app.buttons["照樣錄"].firstMatch.exists, "按了我改一下，小卡沒收掉")
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: slow(5)), "小卡收掉後沒回到待機")
        shot(app, "screen-12-precheck-closed")
    }

    func testPrecheckCardLargeText() throws {
        let app = launch("home", ["-debugPrecheck", "dark,noisy",
                                  "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"])
        dismissPermissionAlerts()
        sleep(2)
        guard openPrecheckCard(app) else {
            XCTFail("錄前檢查的小卡沒出來（大字）。" + recordTrouble(app, expecting: app.buttons["照樣錄"].firstMatch))
            return
        }
        sleep(1)
        shot(app, "screen-13-precheck-large")
    }

    /// 錄前暖身：「更多」裡的「暖身」按下去，呼吸那步截一張；繞口令按「下一步」，等到最後一頁再截一張。
    /// 按「好了」回到待機，錄影鍵還是「開始錄影」。
    func testWarmup() throws {
        let app = launch("home")
        dismissPermissionAlerts()
        sleep(2)
        let more = app.buttons["更多"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: slow(10)), "主畫面沒有更多")
        more.tap()
        let warm = app.buttons["暖身"].firstMatch
        XCTAssertTrue(warm.waitForExistence(timeout: slow(10)), "更多裡沒有暖身")
        let ready = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: warm)], timeout: slow(10))
        warm.tap()
        let breathe = text(app, "先呼吸兩次")
        if !breathe.waitForExistence(timeout: slow(5)), warm.exists, warm.isHittable {
            warm.tap()
        }
        XCTAssertTrue(breathe.waitForExistence(timeout: slow(5)), "暖身沒有開始")
        XCTAssertTrue(app.buttons["跳過"].firstMatch.exists, "暖身右上角沒有跳過")
        sleep(1)
        shot(app, "screen-14-warmup-breathe")

        let next = app.buttons["下一步"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: slow(30)), "沒有走到繞口令")
        next.tap()
        let record = app.buttons["開始錄"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: slow(15)), "沒有走到最後一頁")
        XCTAssertTrue(app.buttons["好了"].firstMatch.exists, "最後一頁沒有「好了」")
        sleep(1)
        shot(app, "screen-15-warmup-done")

        app.buttons["好了"].firstMatch.tap()
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: slow(5)), "按了好了沒回到待機")
        XCTAssertFalse(record.exists, "按了好了，暖身沒收掉")
    }

    /// 設定關掉錄前暖身，「更多」裡就沒有暖身。
    func testWarmupOff() throws {
        let app = launch("home", ["-recordWarmup", "<false/>"])
        dismissPermissionAlerts()
        app.buttons["更多"].firstMatch.tap()
        XCTAssertTrue(app.buttons["橫著拍"].firstMatch.waitForExistence(timeout: slow(5)), "更多沒打開")
        XCTAssertFalse(app.buttons["暖身"].firstMatch.exists, "關掉錄前暖身還看得到暖身鈕")
    }

    /// 共用零件：記號的旁白、按住放開不會觸發、半頁開著時後面的摸不到、黃點和拖曳分得開、三種關法。
    func testLessTextParts() throws {
        let app = launch("marks")
        let look = app.buttons["畫面，未完成"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: slow(30)), "共用零件的示範沒打開")
        for name in ["剪輯，未完成", "字幕，還有 3 句要確認", "聲音，做好了"] {
            XCTAssertTrue(app.buttons[name].firstMatch.exists, "沒有：\(name)")
        }
        sleep(1)
        shot(app, "screen-120-marks")

        let close = app.buttons["關閉"].firstMatch
        look.press(forDuration: 1.5)
        XCTAssertFalse(close.waitForExistence(timeout: 2), "按住放開也觸發了")
        look.tap()
        XCTAssertTrue(close.waitForExistence(timeout: slow(5)), "按一下沒有打開半頁")
        sleep(1)
        XCTAssertFalse(app.buttons["剪輯，未完成"].firstMatch.exists, "半頁開著，旁白還摸得到後面的鍵")
        shot(app, "screen-121-half-sheet")

        let track = text(app, "播放位置")
        XCTAssertTrue(track.exists, "沒有進度條")
        XCTAssertEqual(track.value as? String, "0:12")
        track.coordinate(withNormalizedOffset: CGVector(dx: 0.31, dy: 0.5)).tap()
        XCTAssertTrue(text(app, "點了黃點 1").waitForExistence(timeout: slow(5)), "點黃點沒反應")
        XCTAssertEqual(track.value as? String, "0:12", "點黃點不該跳")
        track.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: track.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(text(app, "放開了").waitForExistence(timeout: slow(5)), "拖完沒有說放開")
        XCTAssertNotEqual(track.value as? String, "0:12", "拖曳沒有動")

        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: slow(5)), "按關閉沒有關")
        look.tap()
        XCTAssertTrue(close.waitForExistence(timeout: slow(5)), "關掉之後打不開")
        sleep(1)
        // 再上面是狀態列，那裡的點擊可能被系統收走。
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: slow(5)), "點後面變暗的地方沒有關")
    }

    /// 最大的字：半頁的關閉鍵要在螢幕裡，最下面那顆捲得到。
    func testLessTextPartsLargest() throws {
        let app = launch("marks", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let look = app.buttons["畫面，未完成"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: slow(30)), "共用零件的示範沒打開")
        for _ in 0..<4 where !look.isHittable { app.swipeUp() }
        look.tap()
        let close = app.buttons["關閉"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: slow(5)), "半頁沒打開")
        sleep(1)
        shot(app, "screen-122-half-sheet-largest")
        XCTAssertTrue(app.frame.contains(close.frame), "關閉鍵跑出螢幕：\(close.frame)")
        let last = app.buttons["這次先存原片"].firstMatch
        for _ in 0..<6 where !last.isHittable { app.swipeUp() }
        XCTAssertTrue(last.isHittable, "最下面那顆捲不到")
    }

    // MARK: - 主畫面、拍攝模式（少字、全螢幕）

    /// 示範稿、假的相機畫面，會記住的選擇都指定成剛裝好的樣子。
    private func launchCamera(_ extra: [String] = []) -> XCUIApplication {
        let app = launch("home", ["-debugDemoScript", "time", "-debugFakePreview", "YES", "-promptAmount", "full",
                                  "-hasListener", "<false/>", "-hideSelf", "<false/>", "-guideStyle", "off",
                                  "-previewFills", "<true/>"] + extra)
        dismissPermissionAlerts()
        return app
    }

    private func modeKey(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "拍攝模式，")).firstMatch
    }

    private func openModes(_ app: XCUIApplication) {
        let key = modeKey(app)
        let ready = NSPredicate(format: "exists == true AND isHittable == true")
        _ = XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: key)], timeout: slow(30))
        key.tap()
        XCTAssertTrue(app.buttons["關閉"].firstMatch.waitForExistence(timeout: slow(5)), "拍攝模式沒打開")
        sleep(1)
    }

    /// 「自己／有人聽」加「自己黑屏」四種結果，和構圖線底下的滑桿。最後全部換回預設，才不會留給別的測試。
    func testModes() throws {
        let app = launchCamera()
        openModes(app)
        let bright = app.buttons["自己黑屏，關著，錄的時候看得到自己"].firstMatch
        let dark = app.buttons["自己黑屏，開著，錄的時候看不到自己"].firstMatch
        XCTAssertTrue(app.buttons["自己，錄的時候只看到自己"].firstMatch.isSelected, "預設不是只看自己")
        XCTAssertTrue(app.buttons["不用"].firstMatch.isSelected, "構圖線預設不是不用")
        XCTAssertFalse(app.sliders["濃淡"].exists, "不用構圖線還有濃淡")
        XCTAssertFalse(app.buttons["擺法"].exists, "沒有人聽還有擺法")
        shot(app, "screen-132-mode")

        bright.tap()
        XCTAssertTrue(app.buttons["自己，錄的時候全黑，提詞照樣看得到"].firstMatch.waitForExistence(timeout: slow(5)),
                      "黑屏打開，自己那顆沒有跟著變")
        sleep(1)
        shot(app, "screen-133-mode-dark")

        app.buttons["有人聽，錄的時候只看到聆聽者"].firstMatch.tap()
        XCTAssertTrue(app.buttons["擺法"].firstMatch.waitForExistence(timeout: slow(5)), "有人聽沒有擺法")
        XCTAssertTrue(dark.exists, "換成有人聽，黑屏被關掉了")
        sleep(1)
        shot(app, "screen-135-mode-listener-dark")

        dark.tap()
        XCTAssertTrue(app.buttons["有人聽，錄的時候看到聆聽者和自己"].firstMatch.waitForExistence(timeout: slow(5)),
                      "黑屏關掉，有人聽那顆沒有跟著變")
        sleep(1)
        shot(app, "screen-134-mode-listener")

        app.buttons["反應"].firstMatch.tap()
        XCTAssertTrue(contains(app, "即時反應，").waitForExistence(timeout: slow(5)), "反應沒有打開")
        app.buttons["擺法"].firstMatch.tap()
        let call = app.buttons["視訊通話"].firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: slow(5)), "擺法沒有打開")
        shot(app, "screen-136-mode-layouts")
        app.buttons["擺法"].firstMatch.tap()
        app.buttons["自己，錄的時候只看到自己"].firstMatch.tap()

        app.buttons["頭像框"].firstMatch.tap()
        XCTAssertTrue(app.sliders["頭像框大小"].waitForExistence(timeout: slow(5)), "頭像框沒有大小")
        app.buttons["九宮格"].firstMatch.tap()
        XCTAssertTrue(app.sliders["濃淡"].waitForExistence(timeout: slow(5)), "九宮格沒有濃淡")
        XCTAssertFalse(app.sliders["頭像框大小"].exists, "九宮格不該有頭像框大小")
        sleep(1)
        shot(app, "screen-137-mode-grid")
        app.buttons["不用"].firstMatch.tap()
        app.buttons["關閉"].firstMatch.tap()
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: slow(5)), "關掉之後沒回到主畫面")

        // 主畫面沒有狀態列，暗處要一路到螢幕最上面都點得到。
        openModes(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        XCTAssertTrue(app.buttons["關閉"].firstMatch.waitForNonExistence(timeout: slow(5)),
                      "點安全區上面變暗的地方沒有關")
    }

    func testMaterialsLargeText() throws {
        let app = launch("materials", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"])
        XCTAssertTrue(app.buttons["成就"].firstMatch.waitForExistence(timeout: slow(180)), "素材頁沒打開")
        sleep(3)
        shot(app, "screen-10-materials-large")
    }
}
