import XCTest

/// 用英文、日文或韓文打開每個畫面：截圖看版面有沒有擠壞，再把還沒翻的字列進附件 screen-i18n-missing。
/// 平常不跑，只有 ios-check.yml 選 only=i18n 才跑（環境變數 I18N_SHOTS）。一次一種語言，看 I18N_LANG，沒給是英文。
/// 示範稿子和 App 名字本來就是中文，會混在清單裡。
final class LocalizationUITests: XCTestCase {
    private var missing: [String] = []
    private let language: String = ProcessInfo.processInfo.environment["I18N_LANG"] ?? "en"

    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(ProcessInfo.processInfo.environment["I18N_SHOTS"] != nil, "只在檢查多語時跑")
        XCTAssertNotNil(Self.regions[language], "沒有準備 \(language) 的截圖")
    }

    override func tearDownWithError() throws {
        guard !missing.isEmpty else { return }
        let list = XCTAttachment(string: missing.joined(separator: "\n"))
        list.name = "screen-i18n-missing"
        list.lifetime = .keepAlways
        add(list)
    }

    /// 每種語言配哪個地區，日期和數字才會照當地的樣子。
    private static let regions: [String: String] = ["en": "en_US", "ja": "ja_JP", "ko": "ko_KR"]

    // 一個畫面一條測試：哪一個開不起來，不拖累別的。按鍵寫中文，打開前換成那種語言的名字。
    private let camera = ["-debugFakePreview", "YES"]
    func testHomeMore() { visit("home", camera, taps: ["更多"]) }
    func testHomeScripts() { visit("home", camera, taps: ["腳本"]) }
    func testHomeMode() { visit("home", camera, taps: ["拍攝模式"]) }
    func testFinishCaptions() { visit("finish", taps: ["字幕"]) }
    func testFinishSound() { visit("finish", taps: ["聲音"]) }
    func testFinishLook() { visit("finish", taps: ["畫面"]) }
    func testFinishExport() { visit("finish", taps: ["匯出"]) }
    func testSettings() { visit("settings", scrolls: 4) }
    func testCut() { visit("cut") }
    func testLook() { visit("look") }
    func testMaterials() { visit("materials") }
    func testAchievements() { visit("achievements") }
    func testAchievementsEmpty() { visit("achievementsEmpty") }
    func testPatch() { visit("patch") }
    func testPatches() { visit("patches") }
    func testMisses() { visit("misses") }
    func testResume() { visit("resume") }
    func testUpdateNotice() { visit("updateNotice") }
    func testSupport() { visit("support") }
    func testPaywall() { visit("paywall") }
    func testPass() { visit("pass") }

    private func visit(_ mode: String, _ extra: [String] = [], taps: [String] = [], scrolls: Int = 0) {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", mode, "-AppleLanguages", "(\(language))",
                               "-AppleLocale", Self.regions[language] ?? "en_US"] + extra
        app.launch()
        dismissPermissionAlerts()
        // 示範影片沒做好之前只有轉圈。
        let loading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "正在做示範影片")).firstMatch
        _ = loading.waitForNonExistence(timeout: slow(60))
        _ = app.buttons.firstMatch.waitForExistence(timeout: slow(30))
        sleep(3)
        record(app, mode)
        for chinese in taps {
            guard let label = table.translated[chinese] else {
                missing.append("\(mode)：翻譯表裡沒有「\(chinese)」的 \(language)")
                continue
            }
            let key = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            guard key.waitForExistence(timeout: slow(10)), key.isHittable else {
                missing.append("\(mode)：找不到按鍵 \(label)")
                continue
            }
            key.tap()
            sleep(3)
            record(app, "\(mode)-\(label)")
        }
        for step in 0..<scrolls {
            app.swipeUp()
            sleep(1)
            record(app, "\(mode)-\(step + 1)")
        }
    }

    private func record(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "screen-i18n-\(name)"
        picture.lifetime = .keepAlways
        add(picture)
        guard let root = try? app.snapshot() else { return }
        var seen = Set<String>()
        collect(root, into: &seen)
        missing += seen.sorted().map { "\(name)：\($0)" }
    }

    private func collect(_ element: XCUIElementSnapshot, into seen: inout Set<String>) {
        let texts: [String] = [element.label, element.value as? String ?? "", element.placeholderValue ?? ""]
        for text in texts where isChinese(text) { seen.insert(text) }
        for child in element.children { collect(child, into: &seen) }
    }

    /// 這串字還沒翻嗎。英文、韓文的畫面不該有漢字和全形標點。
    /// 日文本來就有漢字，改看三樣：中文逗號、中文才這樣寫的字（麼、這）、跟中文鑰匙一模一樣但翻了不一樣的。
    private func isChinese(_ text: String) -> Bool {
        let bare = text.replacingOccurrences(of: "河馬相機", with: "")
        guard language == "ja" else {
            return bare.range(of: "[\\p{Han}，。、：「」？！（）]", options: .regularExpression) != nil
        }
        if bare.contains("，") || bare.contains(where: { Self.chineseOnly.contains($0) }) { return true }
        guard let wanted = table.translated[text] else { return false }
        return wanted != text && !table.values.contains(text)
    }

    /// 中文這樣寫、日文不這樣寫的字。跟 JapaneseKoreanContentTests 同一份。
    private static let chineseOnly = Set(
        "來們傳價兩區單嗎國圍圓壞學實寫專對幫應擔擴攝數會條樣橫檔權氣沒淺滿為燈燒獨產畫當疊發禪經綠繼聲腦與舊處"
        + "號螢裝覽觀說譯讀變讓輯轉這還邊錄錢錯關隱雙靜顆顯體麥麼黃點你您她呢吧啦喔哪誰歡樂藝濟廣鐵龍齊齒醫藥圖歲")

    // MARK: - 翻譯表

    /// 直接讀專案裡的 Localizable.xcstrings（模擬器讀得到 Mac 上的檔案），譯文改了這裡不用跟著改。
    private struct Table {
        /// 中文原句 → 這種語言的譯文。有單複數的用 other。
        var translated: [String: String] = [:]
        var values: Set<String> = []
    }

    private lazy var table: Table = loadTable()

    private func loadTable() -> Table {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BroccoliCam/Resources/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: [String: Any]] else {
            XCTFail("讀不到翻譯表：\(path.path)")
            return Table()
        }
        var made = Table()
        for (key, entry) in strings {
            guard let all = entry["localizations"] as? [String: [String: Any]],
                  let text = value(all[language]) else { continue }
            made.translated[key] = text
            made.values.insert(text)
        }
        return made
    }

    private func value(_ localization: [String: Any]?) -> String? {
        if let unit = localization?["stringUnit"] as? [String: Any] { return unit["value"] as? String }
        let plural = (localization?["variations"] as? [String: Any])?["plural"] as? [String: Any]
        return ((plural?["other"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
    }

    private func dismissPermissionAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 3) else { return }
            let allow = ["Allow", "OK", "Allow While Using App", "允許", "好", "許可", "許可する", "アプリの使用中は許可", "허용", "확인",
                         "앱을 사용하는 동안 허용"].map { alert.buttons[$0] }.first { $0.exists }
            guard let allow else { return }
            allow.tap()
        }
    }
}
