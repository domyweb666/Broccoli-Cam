import Foundation

/// 官網回的一則訊息。created_at 原字串留著：當 after 帶回去時要原樣帶，重新格式化會截掉微秒
struct SupportChatMessage: Identifiable, Equatable, Sendable {
    let id: String
    /// user（app 這一端）或 admin（多米）
    let sender: String
    /// 只有圖沒有字時是空字串
    let body: String
    /// 附圖的相對路徑，例如 /api/support/attachment/<對話>/<檔名>/；沒附圖是 nil
    let attachmentURL: String?
    /// 送出時帶的 client_id，官網原樣回傳；多米的回覆是 nil
    let clientID: String?
    let createdAt: String
    /// 從 createdAt 解析出來的時間，排序、分日期、顯示時間用；解析不了是 nil
    let date: Date?

    init(
        id: String,
        sender: String,
        body: String,
        attachmentURL: String?,
        clientID: String? = nil,
        createdAt: String
    ) {
        self.id = id
        self.sender = sender
        self.body = body
        self.attachmentURL = attachmentURL
        self.clientID = clientID
        self.createdAt = createdAt
        date = SupportChatDates.parse(createdAt)
    }

    var isMine: Bool {
        sender == "user"
    }

    var hasText: Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

extension SupportChatMessage: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case sender
        case body
        case attachmentURL = "attachment_url"
        case clientID = "client_id"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(String.self, forKey: .id),
            sender: values.decode(String.self, forKey: .sender),
            body: values.decodeIfPresent(String.self, forKey: .body) ?? "",
            attachmentURL: values.decodeIfPresent(String.self, forKey: .attachmentURL),
            clientID: values.decodeIfPresent(String.self, forKey: .clientID),
            createdAt: values.decode(String.self, forKey: .createdAt)
        )
    }
}

/// 工單的狀態。官網的值是 open（等多米回）、answered（多米回了）、resolved（多米標成已處理）。
/// 清單頁把 open、answered 放「處理中」，resolved 放「已處理」；認不得的值當成處理中
enum SupportChatStatus {
    static let open = "open"
    static let answered = "answered"
    static let resolved = "resolved"
}

/// 送訊息、撈訊息回應裡的那張工單：{ id, ticket_no, status }
struct SupportChatTicketRef: Decodable, Equatable, Sendable {
    let id: String
    /// 這個代碼開的第幾張，從 1 起算，畫面上顯示「#2」
    let ticketNo: Int
    let status: String

    private enum CodingKeys: String, CodingKey {
        case id
        case ticketNo = "ticket_no"
        case status
    }
}

/// 「我的回報」清單的一列（GET /api/support/conversations/）
struct SupportChatTicket: Identifiable, Equatable, Sendable {
    let id: String
    let ticketNo: Int
    /// 開單那一則的文字，官網截過；只有圖時是「［圖片］」
    let summary: String
    let status: String
    let createdAt: String
    /// 最後一則的時間；官網只列有訊息的工單，照理一定有，沒有就用 createdAt
    let lastMessageAt: String?
    /// 多米回了幾則還沒讀
    let unread: Int

    var isResolved: Bool {
        status == SupportChatStatus.resolved
    }

    /// 清單上顯示的時間
    var date: Date? {
        SupportChatDates.parse(lastMessageAt ?? createdAt) ?? SupportChatDates.parse(createdAt)
    }
}

extension SupportChatTicket: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case ticketNo = "ticket_no"
        case summary
        case status
        case createdAt = "created_at"
        case lastMessageAt = "last_message_at"
        case unread
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(String.self, forKey: .id),
            ticketNo: values.decode(Int.self, forKey: .ticketNo),
            summary: values.decodeIfPresent(String.self, forKey: .summary) ?? "",
            status: values.decodeIfPresent(String.self, forKey: .status) ?? SupportChatStatus.open,
            createdAt: values.decode(String.self, forKey: .createdAt),
            lastMessageAt: values.decodeIfPresent(String.self, forKey: .lastMessageAt),
            unread: values.decodeIfPresent(Int.self, forKey: .unread) ?? 0
        )
    }
}

/// POST /api/support/messages/ 成功時的回應：存下來的那則，和它所在的工單（沒帶 conversation_id 時是剛開的那張）
struct SupportChatSendResponse: Decodable, Sendable {
    let message: SupportChatMessage
    let conversation: SupportChatTicketRef
}

/// GET /api/support/messages/ 成功時的回應：那一張工單和它的訊息
struct SupportChatListResponse: Decodable, Sendable {
    /// 官網一定會給；讀不到也不影響訊息，所以當成可有可無
    let conversation: SupportChatTicketRef?
    let messages: [SupportChatMessage]
}

/// GET /api/support/conversations/ 成功時的回應，新到舊
struct SupportChatTicketsResponse: Decodable {
    let conversations: [SupportChatTicket]
}

/// GET /api/support/unread/ 成功時的回應。unread 是所有工單加起來的；各張的數字清單頁另外撈，這裡不讀
struct SupportChatUnreadResponse: Decodable {
    let unread: Int
}

/// 官網的錯誤格式：{ "ok": false, "code": "rate_limited", "message": "…" }
struct SupportChatErrorResponse: Decodable {
    let code: String?
    let message: String?
}

/// 支援對話會碰到的錯誤。userMessage 是給人看的中文
enum SupportChatError: Error, Equatable {
    /// 官網回的錯誤：code 給程式看，message 是寫給人看的中文，直接顯示
    case server(status: Int, code: String, message: String)
    /// 沒網路
    case offline
    /// 太久沒回應
    case timedOut
    /// 其他連不上的情況
    case network
    /// 被擋下來的 429，內容不是 JSON（Cloudflare 的頁面）
    case rateLimited
    /// 其他 HTTP 狀態碼，內容不是官網的錯誤格式
    case unexpected(status: Int)
    /// 成功的回應卻讀不懂
    case badResponse
    /// 附圖路徑不是官網那支 API 的（不帶代碼去讀）
    case badAttachmentPath
    /// 離開畫面時取消的請求，不用顯示
    case cancelled
    /// 還沒同意「文字會交給 AI」就要送。畫面會先問，正常走不到這裡
    case needsConsent
    /// Keychain 存取失敗（OSStatus）
    case keychain(Int32)

    var userMessage: String {
        switch self {
        case let .server(_, _, message): message
        case .offline: L("沒有連上網路。連上之後再試一次。")
        case .timedOut: L("連線太久沒有回應，等一下再試一次。")
        case .network: L("連不上官網，等一下再試一次。")
        case .rateLimited: L("傳得太快了，等一分鐘再試一次。")
        case let .unexpected(status) where status >= 500: L("官網暫時有狀況，等一下再試一次。")
        case .unexpected, .badResponse: L("出了點問題，等一下再試一次。")
        case .badAttachmentPath: L("圖片讀不出來。")
        case .cancelled: ""
        case .needsConsent: L("要先看過說明、按同意才能送出。點一下沒送出去的那則再試一次。")
        case .keychain: L("讀不到這支手機存的對話代碼，重開 app 再試一次。")
        }
    }

    /// 任何錯誤都換成這一種：網路錯誤分成沒網路、逾時、其他
    static func wrap(_ error: Error) -> SupportChatError {
        if let known = error as? SupportChatError {
            return known
        }
        if error is CancellationError {
            return .cancelled
        }
        if error is DecodingError {
            return .badResponse
        }
        guard let urlError = error as? URLError else {
            return .network
        }
        switch urlError.code {
        case .cancelled: return .cancelled
        case .timedOut: return .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return .offline
        default: return .network
        }
    }
}

/// 時間：解析官網的 ISO 8601、顯示「下午 2:18」「今天」「昨天」「12 月 14 日」（其他語言照語言排），日期用西曆
enum SupportChatDates {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// 官網的時間可能是 …27.425Z，也可能帶到微秒 …27.425123+00:00。
    /// 小數秒的位數不固定，先拆出來，其餘交給 ISO8601DateFormatter，再把小數加回去
    static func parse(_ text: String) -> Date? {
        let parts = splitFraction(text)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let whole = formatter.date(from: parts.whole) else {
            return nil
        }
        return whole.addingTimeInterval(parts.fraction)
    }

    /// 「…27.425123+00:00」拆成「…27+00:00」和 0.425123
    static func splitFraction(_ text: String) -> (whole: String, fraction: TimeInterval) {
        guard let time = text.firstIndex(of: "T"),
              let dot = text[time...].firstIndex(of: ".")
        else {
            return (text, 0)
        }
        let start = text.index(after: dot)
        let end = text[start...].firstIndex { !"0123456789".contains($0) } ?? text.endIndex
        let fraction = Double("0." + text[start ..< end]) ?? 0
        return (String(text[..<dot]) + text[end...], fraction)
    }

    /// 「上午 9:02」「下午 2:18」
    static func timeLabel(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let shown = hour % 12 == 0 ? 12 : hour % 12
        let paddedMinute = minute < 10 ? "0\(minute)" : "\(minute)"
        return hour < 12 ? L("上午 \(shown):\(paddedMinute)") : L("下午 \(shown):\(paddedMinute)")
    }

    /// 清單上的短日期：「今天」「昨天」「12/9」；不是今年的「2025/12/9」
    static func shortDayLabel(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return L("今天")
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
        if let yesterday, calendar.isDate(date, inSameDayAs: yesterday) {
            return L("昨天")
        }
        guard AppLanguage.isChinese else { return foreignDay(date, now: now, calendar: calendar) }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let monthDay = "\(parts.month ?? 0)/\(parts.day ?? 0)"
        guard let year = parts.year, year != calendar.component(.year, from: now) else {
            return monthDay
        }
        return "\(year)/" + monthDay
    }

    /// 「今天」「昨天」「12 月 14 日」；不是今年的前面加年份
    static func dayLabel(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return L("今天")
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
        if let yesterday, calendar.isDate(date, inSameDayAs: yesterday) {
            return L("昨天")
        }
        guard AppLanguage.isChinese else { return foreignDay(date, now: now, calendar: calendar) }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let month = parts.month ?? 0
        let day = parts.day ?? 0
        guard let year = parts.year, year != calendar.component(.year, from: now) else {
            return L("\(month) 月 \(day) 日")
        }
        return L("\(year) 年 \(month) 月 \(day) 日")
    }

    /// 中文以外：「Dec 14」，不是今年的「Dec 14, 2025」
    private static func foreignDay(_ date: Date, now: Date, calendar: Calendar) -> String {
        ForeignDay.text(date, year: !calendar.isDate(date, equalTo: now, toGranularity: .year), calendar: calendar)
    }
}
