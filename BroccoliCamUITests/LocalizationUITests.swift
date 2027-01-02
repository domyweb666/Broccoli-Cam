import XCTest

/// 找換語言時漏掉的字。平常不跑，只有 ios-check.yml 選 only=i18n 才跑（環境變數 I18N_SHOTS）。
/// 那時 App 裡多一份假英文，每句都用 ⟦ ⟧ 包住；用英文打開每個畫面，截圖，
/// 再把畫面上有中文、卻沒被包住的字列進附件 screen-i18n-missing（示範稿子本來就是中文，會混在裡面）。
final class LocalizationUITests: XCTestCase {
    private var missing: [String] = []

    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(ProcessInfo.processInfo.environment["I18N_SHOTS"] != nil, "只在檢查多語時跑")
    }

    func testEveryScreen() throws {
        let camera = ["-debugFakePreview", "YES"]
        visit("home", camera, taps: ["更多"])
        visit("home", camera, taps: ["腳本"])
        visit("home", camera, taps: ["一鍵優化"])
        visit("finish", taps: ["字幕"])
        visit("finish", taps: ["聲音"])
        visit("finish", taps: ["畫面"])
        visit("finish", taps: ["匯出"])
        visit("settings", scrolls: 4)
        for mode in ["cut", "look", "materials", "achievements", "achievementsEmpty", "patch", "patches", "misses",
                     "resume", "updateNotice", "support", "paywall", "pass", "marks"] {
            visit(mode)
        }

        let list = XCTAttachment(string: missing.joined(separator: "\n"))
        list.name = "screen-i18n-missing"
        list.lifetime = .keepAlways
        add(list)
    }

    private func visit(_ mode: String, _ extra: [String] = [], taps: [String] = [], scrolls: Int = 0) {
        let app = XCUIApplication()
        app.launchArguments = ["-debugDemoProject", mode, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        dismissPermissionAlerts()
        _ = app.buttons.firstMatch.waitForExistence(timeout: slow(30))
        sleep(3)
        record(app, mode)
        for label in taps {
            let key = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "⟦\(label)")).firstMatch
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
        app.terminate()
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
        for text in texts {
            let bare = text.replacingOccurrences(of: "⟦[^⟦⟧]*⟧", with: "", options: .regularExpression)
            let hasNested = text.contains("⟦") && bare.contains("⟧")
            if !hasNested, bare.range(of: "\\p{Han}", options: .regularExpression) != nil { seen.insert(text) }
        }
        for child in element.children { collect(child, into: &seen) }
    }

    private func dismissPermissionAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 3) else { return }
            let allow = ["Allow", "OK", "Allow While Using App", "允許", "好"].map { alert.buttons[$0] }.first { $0.exists }
            guard let allow else { return }
            allow.tap()
        }
    }
}
