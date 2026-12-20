import Foundation

/// 送出前要先問的那件事，同意之後照原本的流程做完
enum SupportChatSendAction: Identifiable, Equatable {
    /// 輸入框裡的那則
    case draft
    /// 沒送出去、點了重試的那則
    case retry(clientID: String)

    var id: String {
        switch self {
        case .draft: "draft"
        case let .retry(clientID): "retry-" + clientID
        }
    }
}

/// 使用者看過「文字會交給 AI」的說明、按過同意沒有。每款 app 一筆，存在 UserDefaults，記的是同意了哪一版說明。
/// 以前送過訊息、沒看過說明的人沒有這筆，下次送出也會先問
struct SupportChatConsent {
    /// 說明頁的版本，從 1 開始。說明的意思改了（多交給一家、多交一種資料）就加 1，所有人會重問一次
    static let currentVersion = 1

    let appSlug: String
    var version = SupportChatConsent.currentVersion
    var defaults = UserDefaults.standard

    static func storageKey(appSlug: String) -> String {
        "supportChat.aiConsent.\(appSlug)"
    }

    /// 只認同一版的同意；沒存過時讀出來是 0
    var isGiven: Bool {
        defaults.integer(forKey: Self.storageKey(appSlug: appSlug)) == version
    }

    func give() {
        defaults.set(version, forKey: Self.storageKey(appSlug: appSlug))
    }
}

/// 送出前的關卡：同意過就放行，還沒同意就記下要做什麼、等說明頁的答案。不碰網路、不碰畫面
struct SupportChatSendGate {
    let consent: SupportChatConsent
    /// 在等答案的那件事，有值時說明頁開著。往下滑關掉時畫面會把它設回 nil，跟按「先不要」一樣
    var asking: SupportChatSendAction?

    /// 可以送回 true；還沒同意回 false，並打開說明頁
    mutating func pass(_ action: SupportChatSendAction) -> Bool {
        guard !consent.isGiven else {
            return true
        }
        asking = action
        return false
    }

    /// 按了「同意並送出」：記住同意，回傳剛才要做的事。連按兩下時第二下是 nil，不會送兩次
    mutating func agree() -> SupportChatSendAction? {
        guard let action = asking else {
            return nil
        }
        consent.give()
        asking = nil
        return action
    }

    /// 按了「先不要」：什麼都不記，下次送出再問
    mutating func decline() {
        asking = nil
    }
}
