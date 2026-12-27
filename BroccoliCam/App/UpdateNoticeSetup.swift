import SwiftUI

/// Expertake 接上更新提示（App/UpdateNotice/）的地方：bundle id、國家、顏色和字型。
/// 更新提示那一包不碰這款 app 的型別，值都從這裡傳進去。新功能的文字在旁邊的 WhatsNew.swift。
enum UpdateNoticeSetup {
    /// 這次打開之前就用過 Expertake：看「專注直式」那次改版的記號，或腳本列表檔在不在，兩個都是第一次打開就會寫。
    /// 要在 SettingsStore、ScriptLibrary 建立之前讀（BroccoliCamApp.init 的第一行），不然這次寫的會被當成以前的。
    static let usedBefore: Bool = {
        if UserDefaults.standard.object(forKey: "portraitFocus1212") != nil {
            return true
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileManager.default.fileExists(atPath: support.appendingPathComponent("scripts.json").path)
    }()

    static let config = UpdateNoticeConfig(
        bundleID: "org.domyweb.broccolicam",
        country: "tw",
        appName: "Expertake",
        keyPrefix: "updateNotice",
        currentVersion: UpdateNoticeConfig.bundleVersion,
        whatsNew: notes,
        isExistingUser: { UpdateNoticeSetup.usedBefore }
    )

    /// 同一個版本號不小心寫了兩次，用上面那一段
    private static var notes: [String: [String]] {
        var result: [String: [String]] = [:]
        for (version, lines) in WhatsNew.notes where result[version] == nil {
            result[version] = lines
        }
        return result
    }

    /// 卡片照錄前檢查的小卡和復原條，新功能頁的底照設定頁
    static let style = UpdateNoticeStyle(
        canvas: Color(.systemGroupedBackground),
        surface: UndoToast.background,
        border: Color.white.opacity(0.12),
        accent: Theme.accent,
        // 奶油白底上的字：跟權限頁「繼續」那顆一樣用黑字
        onAccent: .black,
        quietFill: Color.white.opacity(0.14),
        textPrimary: .white,
        textSecondary: Color.white.opacity(0.75),
        titleFont: .title.weight(.semibold),
        headlineFont: .headline,
        bodyFont: .body,
        buttonFont: .body.weight(.semibold)
    )

    @MainActor
    static let center = UpdateNoticeCenter(logic: UpdateNoticeLogic(
        config: config,
        records: UpdateNoticeRecords(defaults: .standard, prefix: config.keyPrefix)
    ))

    /// App 打開時呼叫。單元測試和示範模式（UI 測試、截圖）不查 App Store，也不跳任何東西
    @MainActor
    static func launch() {
        guard !isAutomated else {
            return
        }
        center.launch()
    }

    private static var isAutomated: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        #if targetEnvironment(simulator)
        return DemoProject.mode != nil
        #else
        return false
        #endif
    }
}

extension View {
    /// 掛在主畫面（RecordingView）的最外層。canShow 只在首頁安靜時給 true：
    /// 沒在錄影、倒數、暖身，也沒有完成頁或任何彈出頁打開。
    /// 變成 true 時有等著的就顯示；變成 false 馬上收掉，沒看完的下次變 true 再顯示。
    /// onCover：新功能頁蓋滿畫面時給 true，收掉給 false。不要拿它去算 canShow，頁面會自己把自己收掉
    @MainActor
    func updateNotice(canShow: Bool, onCover: @escaping (Bool) -> Void) -> some View {
        modifier(UpdateNoticeHost(center: UpdateNoticeSetup.center, style: UpdateNoticeSetup.style,
                                  canShow: canShow, onCover: onCover))
    }

    /// 掛在設定頁的最外層，測試開關叫出來的提示直接蓋在設定頁上
    @MainActor
    func updateNoticeTests() -> some View {
        modifier(UpdateNoticeTestHost(center: UpdateNoticeSetup.center, style: UpdateNoticeSetup.style))
    }
}
