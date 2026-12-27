import SwiftUI

/// Expertake 接上支援對話（App/SupportChat/）的地方：app 代號、官網網址、顏色和字型。
/// 支援對話那一包不碰這款 app 的型別，值都從這裡傳進去。
/// Expertake 只有 Theme 三個點綴色，其餘照設定頁的 Form 用系統語意色（App 固定深色）。
enum SupportChatSetup {
    /// 官網白名單裡的 app 代號
    static let appSlug = "broccolicam"

    /// 網址寫錯時是 nil，設定頁就不出現那一區
    static let config = URL(string: "https://domyweb.org").map {
        SupportChatConfig(appSlug: appSlug, baseURL: $0, appName: "Expertake")
    }

    static let style = SupportChatStyle(
        canvas: Color(.systemGroupedBackground),
        surface: Color(.secondarySystemGroupedBackground),
        surfaceMuted: Color(.tertiarySystemGroupedBackground),
        separator: Color(.separator),
        fieldBorder: Color(.opaqueSeparator),
        accent: Theme.accent,
        // 奶油白底上的字：跟權限頁「繼續」那顆一樣用黑字
        onAccent: .black,
        textPrimary: .primary,
        textSecondary: .secondary,
        textDisabled: Color(.tertiaryLabel),
        destructive: Theme.record,
        titleFont: .title2.weight(.semibold),
        bodyFont: .body,
        footnoteFont: .footnote
    )

    /// 設定頁那一列讀的未讀數
    static let unreadKey = SupportChatUnread.storageKey(appSlug: appSlug)

    /// App 打開、回到前景時問一次有沒有新回覆；還沒送過訊息就不連網，失敗就算了
    @MainActor
    static func refreshUnread() async {
        guard let config else {
            return
        }
        await SupportChatUnread.refresh(config: config)
    }
}
