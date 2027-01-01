import XCTest

/// App Store 商店截圖要的主畫面原圖：1 錄影中、2 有人聽、4 一鍵優化、5 頭像框、9 提綱。
/// 附件叫 screen-store-<格號>，檢查流程的 store-shots 會存成 <格號>.png，放進 .aso/hippo/截圖/raw/ 就能用。
/// 每張都用 -debugFakePreview 的人像當鏡頭畫面、-debugFakeLevel 讓收音那條有綠色。
/// 會記住的選擇全部用啟動參數指定，不受前一個測試影響，也不會留給下一個。
final class StoreShotsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(script: String = "time", amount: String = "full", guide: String = "off",
                        listener: Bool = false, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", "home", "-debugDemoScript", script,
                               "-debugFakePreview", "YES", "-debugFakeLevel", "24x600",
                               "-promptAmount", amount, "-guideStyle", guide,
                               "-hasListener", listener ? "<true/>" : "<false/>",
                               "-companionLayout", "fullCall", "-companionPerson", "a",
                               "-hideSelf", "<false/>", "-previewFills", "<true/>",
                               "-voiceFollow", "<true/>", "-segmentedRecording", "<false/>"] + extra
        app.launch()
        dismissPermissionAlerts()
        XCTAssertTrue(app.buttons["開始錄影"].firstMatch.waitForExistence(timeout: slow(30)), "沒有錄影鍵")
        return app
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

    private func shot(_ app: XCUIApplication, _ slot: Int) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "第 \(slot) 格被系統的權限框蓋住")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "screen-store-\(slot)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func contains(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    /// 第 1 格：錄影中，唸過的字變綠。唸到第 21 個字（「書。這本書改變了我」），
    /// 那一行會捲到最上面，前半綠、後半白。停在整行的開頭就看不到綠字。
    func testSlot1Rolling() throws {
        let app = launch(["-debugFakeRolling", "YES", "-debugFakeFollow", "21",
                          "-countdown", "<integer>0</integer>", "-recordPrecheck", "<false/>"])
        let record = app.buttons["開始錄影"].firstMatch
        let stop = app.buttons["停止"].firstMatch
        // 清單剛開時還在讀，錄影鍵會先不理人。
        for _ in 0..<5 where !stop.exists {
            if record.exists, record.isHittable { record.tap() }
            _ = stop.waitForExistence(timeout: slow(3))
        }
        XCTAssertTrue(stop.exists, "沒有開始錄")
        XCTAssertTrue(contains(app, "錄了 0:").waitForExistence(timeout: slow(5)), "沒有時間")
        // 假的跟讀三秒走到位，再等捲動停下來。
        sleep(6)
        shot(app, 1)
    }

    /// 第 2 格：待機，有人聽、視訊通話。聆聽者大畫面，自己在小窗。
    func testSlot2Listener() throws {
        let app = launch(listener: true)
        XCTAssertTrue(app.buttons["拍攝模式，全稿，有人聽"].firstMatch.waitForExistence(timeout: slow(10)), "沒有選到有人聽")
        sleep(4)
        shot(app, 2)
    }

    /// 第 4 格：按魔術棒拉起畫面優化。模擬器沒有鏡頭，真的按「一鍵優化」只會寫「現在沒有畫面」，
    /// 所以數值先用啟動參數擺好。數值是拿這張人像套 LookAnalyzer 的公式（有臉）算的：色溫 -30、對比 8、
    /// 自然飽和度 10、銳利 14，其他 0；曝光 +0.6 是房間比這張圖暗 0.65 EV 左右時會給的。
    /// 畫面也用同一組數值處理過（FakePreview）。換了人像要重算。
    func testSlot4Look() throws {
        let look = """
        {"exposure":0.6,"temperature":-30,"tint":0,"highlights":0,"shadows":0,"contrast":8,"vibrance":10,\
        "denoise":0,"sharpen":14,"smooth":0}
        """
        let app = launch(["-lookEnabled", "<true/>", "-look", "<data>\(Data(look.utf8).base64EncodedString())</data>"])
        app.buttons["一鍵優化"].firstMatch.tap()
        let warmth = app.sliders["色溫"].firstMatch
        XCTAssertTrue(warmth.waitForExistence(timeout: slow(10)), "畫面優化的面板沒打開")
        sleep(2)
        shot(app, 4)
        XCTAssertTrue(app.buttons["優化 開"].firstMatch.exists, "優化沒有開著")
        XCTAssertEqual(warmth.value as? String, "-30", "擺的數值沒有進去")
    }

    /// 第 5 格：待機，頭像框套在頭上、對準變綠。
    func testSlot5HeadGuide() throws {
        let app = launch(guide: "head", ["-debugFakeFace", "in", "-guideScale", "<real>1</real>"])
        sleep(3)
        shot(app, 5)
    }

    /// 第 9 格：待機，提綱的幾個重點。
    func testSlot9Outline() throws {
        let app = launch(script: "outline", amount: "outline")
        XCTAssertTrue(app.buttons["拍攝模式，提綱"].firstMatch.waitForExistence(timeout: slow(10)), "沒有選到提綱")
        XCTAssertTrue(contains(app, "早上先想今天最重要的一件事").exists, "提綱沒有出現")
        sleep(3)
        shot(app, 9)
    }
}
