import SwiftUI

// 支援對話：使用者在 app 裡寫意見、附截圖給多米，多米在官網後台回覆，回覆出現在同一頁。
// 這個資料夾自成一包，不用 app 自己的型別：app 代號、官網網址、顏色、字型都由外面傳進來。
// 搬到別款 app 的做法見同一層的 README.md；API 契約在官網 repo 的 docs/支援對話-API.md

/// 每款 app 一份：官網白名單裡的 app 代號、官網網址、app 顯示名
struct SupportChatConfig: Sendable {
    /// 官網白名單裡的 app 代號，例如 doujian
    let appSlug: String
    /// 官網網址，例如 https://domyweb.org（結尾不帶斜線）
    let baseURL: URL
    /// app 顯示名，例如 豆鍵
    let appName: String
}

/// 畫面用的顏色和字型，由 app 從自己的設計代號傳進來；這包不寫死色碼和字級
struct SupportChatStyle {
    let canvas: Color
    let surface: Color
    let surfaceMuted: Color
    let separator: Color
    let fieldBorder: Color
    let accent: Color
    let onAccent: Color
    let textPrimary: Color
    let textSecondary: Color
    let textDisabled: Color
    let destructive: Color
    /// 第一次打開那頁的標題、清單頁沒有回報時的標題
    let titleFont: Font
    /// 訊息、輸入框
    let bodyFont: Font
    /// 時間、日期、「多米」、狀態小字
    let footnoteFont: Font
}

/// 這包自己的間距與尺寸。數值都落在全家的刻度（4／8／12／16／24／32／48）上，觸控目標 44
enum SupportChatMetric {
    static let touch: CGFloat = 44
    static let gapXS: CGFloat = 4
    static let gapS: CGFloat = 8
    static let gapM: CGFloat = 12
    static let gapL: CGFloat = 16
    static let gapXL: CGFloat = 24
    static let gapXXL: CGFloat = 32
    /// 泡泡離另一邊至少留這麼寬，一眼看得出是誰說的
    static let bubbleInset: CGFloat = 48
    /// 清單頁的卡片、「回報新問題」按鈕的圓角
    static let cardRadius: CGFloat = 14
    /// 「回報新問題」按鈕的高度
    static let primaryHeight: CGFloat = 52
    /// 「1 則新回覆」小標籤的高度
    static let pillHeight: CGFloat = 24
    /// 泡泡、縮圖的圓角；靠說話那一側的下角收小
    static let radius: CGFloat = 16
    static let tailRadius: CGFloat = 4
    /// 輸入框的圓角
    static let fieldRadius: CGFloat = 20
    /// 圖示跟著字級放大到這一級為止：外框大小固定，再大會超出圓框
    static let iconTypeCap = DynamicTypeSize.accessibility1
    /// 送出前的說明頁，一般字級時佔螢幕高度的幾成
    static let consentFraction: CGFloat = 0.6
    /// 第一次打開那頁的圓形圖示
    static let emptyIcon: CGFloat = 64
    /// 輸入列上要送出的圖的預覽
    static let previewSide: CGFloat = 64
    /// 訊息裡的縮圖最大寬高
    static let thumbWidth: CGFloat = 200
    static let thumbHeight: CGFloat = 240
    /// 輸入框最多長到幾行，再多就在框裡捲
    static let fieldLines = 5
    /// 清單頁開著時多久重撈一次
    static let listPollInterval = Duration.seconds(10)
    /// 對話頁開著時隔多久撈下一次：剛有動靜 3 秒，安靜超過 5 分鐘 10 秒，上一次沒撈到 15 秒
    static func pollInterval(lastActivity: Date, failed: Bool) -> Duration {
        if failed {
            return .seconds(15)
        }
        return .seconds(Date().timeIntervalSince(lastActivity) < 300 ? 3 : 10)
    }

    /// 輸入框拿到焦點後等鍵盤升完再捲到底
    static let keyboardDelay = Duration.milliseconds(300)
    /// 捲到底、提示出現的動畫（寫明秒數，不用預設的 0.5 秒）
    static let motion = Animation.smooth(duration: 0.25)
}

/// 這包畫面上的字。L() 在 App/Localized.swift，這包搬到別款 app 時要一起帶過去
enum SupportChatText {
    static let title = L("支援對話")
    static let emptyTitle = L("有話直接跟多米說")
    static let emptyBody = L("哪裡壞了、哪裡看不懂、想要什麼功能，寫在這裡就好。多米會親自看，回覆也會出現在這一頁。")
    static let emptyNote = L("送出時會附上 app 版本、iOS 版本和機型，方便找問題。訊息會用 AI 分類。不用留名字，也不用留信箱。")
    static let placeholder = L("寫下你的想法")
    static let replier = L("多米")
    static let sending = L("傳送中")
    static let sent = L("已送出")
    static let failed = L("沒送出去，點一下重試")
    static let attach = L("附上截圖")
    static let removeAttachment = L("拿掉這張圖")
    static let attachmentPreview = L("要附上的截圖")
    static let send = L("傳送")
    static let close = L("關閉")
    static let retryLoad = L("再試一次")
    static let image = L("截圖")
    static let openImageHint = L("放大來看")
    static let imageFailed = L("圖片讀不出來，點一下再試")
    static let pickFailed = L("這張圖讀不進來，換一張試試。")
    static let tooLong = L("超過 4000 字了，分成兩則傳。")
    static let dismissNotice = L("點一下收起")
    static let settingsFooter = L("多米回覆之後，下次打開 app 這一列會亮起來。")

    // 第一次送出前的說明頁。意思有改（多交給一家、多交一種資料）時，SupportChatConsent.currentVersion 要加 1
    static let consentTitle = L("送出前先跟你說")
    static let consentSorting = L("你寫的字會送到我的網站，再交給 Anthropic 的 Claude（AI）自動分類，看是問題回報還是功能建議。附的圖不會拿去分類。")
    static let consentDebugging = L("找問題原因的時候，我可能會把這則對話和圖交給寫程式用的 AI 工具看。")
    static let consentAgree = L("同意並送出")
    static let consentDecline = L("先不要")

    // 「我的回報」清單頁
    static let newTicket = L("回報新問題")
    static let sectionOpen = L("處理中")
    static let sectionResolved = L("已處理")
    static let waitingReply = L("等多米回覆")
    static let answered = L("多米回覆了")
    static let resolvedHint = L("點進去還能接著寫")
    static let listFooter = L("不同的問題分開寫，多米比較好追。同一件事想補充，點進原本那一則接著寫就好。")
    static let listEmptyBody = L("哪裡壞了、哪裡看不懂、想要什麼功能，按上面的「回報新問題」寫給多米。多米會親自看，回覆會出現在這裡。")
    /// 文字最多幾個字（官網的上限）
    static let maxLength = 4000

    static func unreadBadge(_ count: Int) -> String {
        L("\(count) 則新回覆")
    }

    /// 清單每列、對話頁標題前面的編號
    static func ticketNumber(_ number: Int) -> String {
        "#\(number)"
    }

    /// 對話頁標題：已經有編號的是「回報 #2」，還沒送出第一則的是「回報新問題」
    static func ticketTitle(_ number: Int?) -> String {
        guard let number else {
            return newTicket
        }
        return L("回報 \(ticketNumber(number))")
    }

    /// 給語音朗讀的泡泡內容
    static func spoken(_ text: String, mine: Bool) -> String {
        mine ? L("你說：\(text)") : L("\(replier)說：\(text)")
    }
}
