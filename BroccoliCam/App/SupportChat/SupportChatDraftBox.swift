import Foundation

/// 打到一半的字：離開對話頁、關掉 app 再回來還在。只存在這支手機的 UserDefaults，送出成功就清掉。
/// 每張工單各存一份，「回報新問題」另外一份。只存字，附的圖不存。
struct SupportChatDraftBox {
    let appSlug: String
    var defaults: UserDefaults = .standard

    /// conversationID 是 nil＝回報新問題
    static func storageKey(appSlug: String, conversationID: String?) -> String {
        "supportChat.draft.\(appSlug).\(conversationID ?? "new")"
    }

    func text(for conversationID: String?) -> String {
        defaults.string(forKey: Self.storageKey(appSlug: appSlug, conversationID: conversationID)) ?? ""
    }

    /// 空的（或只有空白）就把那一份拿掉
    func save(_ text: String, for conversationID: String?) {
        let key = Self.storageKey(appSlug: appSlug, conversationID: conversationID)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(text, forKey: key)
        }
    }

    /// 要留下來的字：還沒送成功的那幾則，加上輸入框裡的。
    /// 沒送出去的泡泡只在畫面上，離開就沒了，所以它的字也要留
    static func pending(outgoing: [String], draft: String) -> String {
        (outgoing + [draft])
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }
}
