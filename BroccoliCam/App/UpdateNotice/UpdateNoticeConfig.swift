import SwiftUI

// 更新提示：App Store 上有新版本時跳一張可以關掉的卡片；更新完第一次打開，顯示「新功能」頁。
// 這個資料夾自成一包，不用 app 自己的型別：bundle id、國家、新功能文字、顏色、字型都由外面傳進來。
// 搬到別款 app 的做法見同一層的 README.md

/// 每款 app 一份
struct UpdateNoticeConfig {
    /// 例如 org.domyweb.broccolicam
    let bundleID: String
    /// App Store 的國家代碼，例如 tw
    let country: String
    /// app 顯示名，卡片和新功能頁會寫
    let appName: String
    /// 存在 UserDefaults 的鍵，前面都加這一段，例如 updateNotice
    let keyPrefix: String
    /// 執行中的 app 版本
    let currentVersion: String
    /// 新功能文字：版本號對應幾條短句
    let whatsNew: [String: [String]]
    /// 沒有「上次打開的版本」紀錄時問一次：這個人以前用過這款 app 嗎？判斷不了就回 false，當成全新安裝
    let isExistingUser: @Sendable () -> Bool

    /// Info.plist 的 CFBundleShortVersionString
    static var bundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// 這個版本的新功能。沒寫、或寫了空的就是 nil。1.2 和 1.2.0 當成同一版
    func notes(for version: String) -> UpdateNoticeNotes? {
        let match = whatsNew.first { UpdateNoticeVersion.compare($0.key, version) == .orderedSame }
        let lines: [String] = (match?.value ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            return nil
        }
        return UpdateNoticeNotes(version: version, lines: lines)
    }
}

/// 新功能頁的內容
struct UpdateNoticeNotes: Equatable, Sendable {
    let version: String
    let lines: [String]
}

/// App Store 上的那一版
struct UpdateNoticeRelease: Equatable, Sendable {
    let version: String
    /// App Store 頁面
    let url: URL
}

/// 畫面上一次只放一種
enum UpdateNoticeItem: Equatable, Sendable {
    case whatsNew(UpdateNoticeNotes)
    case update(UpdateNoticeRelease)
}

/// 畫面用的顏色和字型，由 app 從自己的設計代號傳進來；這包不寫死色碼和字級
struct UpdateNoticeStyle {
    /// 新功能頁的底
    let canvas: Color
    /// 卡片的底，要不透明（底下可能是相機畫面）
    let surface: Color
    let border: Color
    let accent: Color
    let onAccent: Color
    /// 次要按鈕的底
    let quietFill: Color
    let textPrimary: Color
    let textSecondary: Color
    /// 新功能頁的標題
    let titleFont: Font
    /// 卡片的標題
    let headlineFont: Font
    let bodyFont: Font
    let buttonFont: Font
}

/// 這包自己的間距與尺寸，觸控目標至少 44
enum UpdateNoticeMetric {
    static let touch: CGFloat = 44
    static let buttonHeight: CGFloat = 48
    static let gapS: CGFloat = 8
    static let gapM: CGFloat = 12
    static let gapL: CGFloat = 16
    static let gapXL: CGFloat = 24
    static let cardRadius: CGFloat = 20
    static let buttonRadius: CGFloat = 12
    static let cardMaxWidth: CGFloat = 480
    static let motion = Animation.smooth(duration: 0.25)
}

/// 這包畫面上的字。L() 在 App/Localized.swift，這包搬到別款 app 時要一起帶過去
enum UpdateNoticeText {
    static let toggle = L("產品更新")
    static let updateTitle = L("有新版本")
    static let openStore = L("前往 App Store")
    static let later = L("之後再說")
    static let close = L("關閉")
    static let whatsNewTitle = L("新功能")
    static let gotIt = L("知道了")

    // 測試開關那一區
    static let testTitle = L("更新提示測試")
    static let testUpdate = L("模擬有新版本")
    static let testWhatsNew = L("模擬剛更新完")
    static let testClear = L("清除更新提示紀錄")
    static let testCleared = L("已清除")
    static let testFooter = L("只有測試版看得到這一區。")
    static let sampleLines = [
        L("這一版還沒寫新功能，先放兩行示範文字。"),
        L("寫好之後，這裡會換成真的內容。")
    ]

    static func updateBody(appName: String, version: String) -> String {
        L("\(appName) \(version) 可以更新了")
    }
}
