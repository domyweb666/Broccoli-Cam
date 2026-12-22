import Foundation

/// 要送出的一則：client_id 建立時就定，重送用同一個，官網才認得出是同一則、不會多存一則
struct SupportChatDraft: Sendable {
    let clientID: String
    /// 已經去掉頭尾空白；只有圖時是空字串
    let text: String
    /// 壓好的 JPEG；沒附圖是 nil
    let jpeg: Data?
}

/// 跟官網的五支 API 講話（契約：官網 repo 的 docs/支援對話-API.md）。一件問題一張工單，同一個代碼可以開好幾張。
/// 每個請求都帶 Authorization: Bearer <裝置代碼>；還沒有代碼時撈清單、撈訊息、查未讀都不連網
struct SupportChatClient: Sendable {
    let config: SupportChatConfig
    var session = URLSession.shared
    /// 這款 app 的使用者同意過把文字交給 AI 沒有
    var hasConsent: @Sendable (String) -> Bool = { SupportChatConsent(appSlug: $0).isGiven }
    /// 送訊息用的裝置代碼，沒有就產生一串
    var obtainToken: @Sendable (String) throws -> String = { try SupportChatToken.obtain(appSlug: $0) }

    /// 「我的回報」清單，最近有動靜的在前，每張附未讀數（不會標成已讀）。還沒送過訊息時直接回空的
    func tickets() async throws -> [SupportChatTicket] {
        guard let token = try SupportChatToken.existing(appSlug: config.appSlug) else {
            return []
        }
        let request = try SupportChatRequests.tickets(config: config, token: token)
        let response: SupportChatTicketsResponse = try await perform(request)
        return response.conversations
    }

    /// 撈某一張工單的訊息；after 帶上一次撈到的最後一則的 created_at（原字串）。
    /// 官網會把這一張標成讀過，所以只在那張的對話頁開著時呼叫
    func messages(conversationID: String, after cursor: String?) async throws -> SupportChatListResponse {
        guard let token = try SupportChatToken.existing(appSlug: config.appSlug) else {
            return SupportChatListResponse(conversation: nil, messages: [])
        }
        let request = try SupportChatRequests.list(
            config: config,
            token: token,
            conversationID: conversationID,
            after: cursor
        )
        return try await perform(request)
    }

    /// 所有工單加起來，多米回了幾則還沒讀（不會標成已讀）。還沒送過訊息時是 0，不連網
    func unreadCount() async throws -> Int {
        guard let token = try SupportChatToken.existing(appSlug: config.appSlug) else {
            return 0
        }
        let request = try SupportChatRequests.unread(config: config, token: token)
        let response: SupportChatUnreadResponse = try await perform(request)
        return response.unread
    }

    /// 送一則。conversationID 是 nil 時官網開一張新工單，回應裡的 conversation 就是那張。
    /// 重送同一個 client_id 時回第一次存的那則（開新工單的那則重送，也不會多開一張）。
    /// 畫面送出前會先問過；這裡再擋一次，沒同意就不產生代碼、不連網
    func send(_ draft: SupportChatDraft, conversationID: String?) async throws -> SupportChatSendResponse {
        guard hasConsent(config.appSlug) else {
            throw SupportChatError.needsConsent
        }
        let token = try obtainToken(config.appSlug)
        let request = try SupportChatRequests.send(
            draft,
            conversationID: conversationID,
            info: .current(),
            config: config,
            token: token
        )
        return try await perform(request)
    }

    /// 讀附圖（自己傳的和多米傳的都是這支），回圖檔本身
    func image(at path: String) async throws -> Data {
        guard let token = try SupportChatToken.existing(appSlug: config.appSlug) else {
            throw SupportChatError.badAttachmentPath
        }
        let request = try SupportChatRequests.attachment(path: path, config: config, token: token)
        let (data, response) = try await load(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw SupportChatError.unexpected(status: status)
        }
        return data
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await load(request)
        return try SupportChatResponse.decode(T.self, data: data, response: response)
    }

    /// 網路層的錯誤統一換成 SupportChatError
    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw SupportChatError.wrap(error)
        }
    }
}

/// 讀回應：2xx 照型別解；其他的照官網的錯誤格式解出 message，不是 JSON 的照狀態碼給一句
enum SupportChatResponse {
    static func decode<T: Decodable>(_ type: T.Type, data: Data, response: URLResponse) throws -> T {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let decoder = JSONDecoder()
        if (200 ..< 300).contains(status) {
            do {
                return try decoder.decode(type, from: data)
            } catch {
                throw SupportChatError.badResponse
            }
        }
        // 不是官網的錯誤格式（Cloudflare 擋下來的頁面）就解不出來，改看狀態碼
        let failure = try? decoder.decode(SupportChatErrorResponse.self, from: data)
        if let message = failure?.message, !message.isEmpty {
            throw SupportChatError.server(status: status, code: failure?.code ?? "", message: message)
        }
        throw status == 429 ? SupportChatError.rateLimited : SupportChatError.unexpected(status: status)
    }
}
