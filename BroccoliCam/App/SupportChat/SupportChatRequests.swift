import Foundation

/// 一個欄位：查詢字串、JSON、multipart 都用這個，順序照放進去的
struct SupportChatField: Equatable, Sendable {
    let name: String
    let value: String
}

/// 組請求（不連網，只把網址、標頭、內容排好）。路徑結尾一律帶斜線，少了會 404
enum SupportChatRequests {
    static let messagesPath = "/api/support/messages/"
    static let ticketsPath = "/api/support/conversations/"
    static let unreadPath = "/api/support/unread/"
    static let attachmentPrefix = "/api/support/attachment/"
    /// 一般請求的時限（秒）
    static let jsonTimeout: TimeInterval = 20
    /// 帶圖上傳的時限（秒）：5MB 在慢的網路上要久一點
    static let uploadTimeout: TimeInterval = 60
    /// 讀附圖的時限（秒）
    static let imageTimeout: TimeInterval = 30

    /// 查詢字串的值只留英數和 -._~，其他都編碼；時間裡的 + 沒編碼會被當成空白
    private static let queryAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// POST 送訊息：沒圖送 JSON，有圖送 multipart（圖的欄位名 attachment）。
    /// conversationID 是 nil 時不帶 conversation_id，官網開一張新工單
    static func send(
        _ draft: SupportChatDraft,
        conversationID: String?,
        info: SupportChatDeviceInfo,
        config: SupportChatConfig,
        token: String
    ) throws -> URLRequest {
        var request = try makeRequest(messagesPath, config: config, token: token, timeout: jsonTimeout)
        request.httpMethod = "POST"
        let fields = sendFields(draft, conversationID: conversationID, info: info, appSlug: config.appSlug)
        if let jpeg = draft.jpeg {
            let form = SupportChatMultipart(boundary: SupportChatMultipart.newBoundary(), fields: fields, jpeg: jpeg)
            request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = form.body
            request.timeoutInterval = uploadTimeout
        } else {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try jsonBody(fields)
        }
        return request
    }

    /// GET 撈某一張工單的訊息（conversation_id 必帶）
    static func list(
        config: SupportChatConfig,
        token: String,
        conversationID: String,
        after cursor: String?
    ) throws -> URLRequest {
        var query = [
            SupportChatField(name: "app", value: config.appSlug),
            SupportChatField(name: "conversation_id", value: conversationID),
        ]
        if let cursor {
            query.append(SupportChatField(name: "after", value: cursor))
        }
        return try makeRequest(messagesPath, query: query, config: config, token: token, timeout: jsonTimeout)
    }

    /// GET 工單清單
    static func tickets(config: SupportChatConfig, token: String) throws -> URLRequest {
        let query = [SupportChatField(name: "app", value: config.appSlug)]
        return try makeRequest(ticketsPath, query: query, config: config, token: token, timeout: jsonTimeout)
    }

    /// GET 未讀數（所有工單加起來）
    static func unread(config: SupportChatConfig, token: String) throws -> URLRequest {
        let query = [SupportChatField(name: "app", value: config.appSlug)]
        return try makeRequest(unreadPath, query: query, config: config, token: token, timeout: jsonTimeout)
    }

    /// GET 附圖。只准讀官網上這支 API 的路徑，代碼不會被帶去別的網址
    static func attachment(path: String, config: SupportChatConfig, token: String) throws -> URLRequest {
        guard path.hasPrefix(attachmentPrefix) else {
            throw SupportChatError.badAttachmentPath
        }
        var request = try makeRequest(path, config: config, token: token, timeout: imageTimeout)
        guard request.url?.host() == config.baseURL.host() else {
            throw SupportChatError.badAttachmentPath
        }
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }

    /// 送訊息的文字欄位，名稱照契約。開新工單時不放 conversation_id
    static func sendFields(
        _ draft: SupportChatDraft,
        conversationID: String?,
        info: SupportChatDeviceInfo,
        appSlug: String
    ) -> [SupportChatField] {
        var fields = [SupportChatField(name: "app", value: appSlug)]
        if let conversationID {
            fields.append(SupportChatField(name: "conversation_id", value: conversationID))
        }
        return fields + [
            SupportChatField(name: "body", value: draft.text),
            SupportChatField(name: "client_id", value: draft.clientID),
            SupportChatField(name: "app_version", value: info.appVersion),
            SupportChatField(name: "app_build", value: info.appBuild),
            SupportChatField(name: "os_version", value: info.osVersion),
            SupportChatField(name: "device_model", value: info.deviceModel),
            SupportChatField(name: "locale", value: info.locale),
        ]
    }

    static func jsonBody(_ fields: [SupportChatField]) throws -> Data {
        var object: [String: String] = [:]
        for field in fields {
            object[field.name] = field.value
        }
        return try JSONEncoder().encode(object)
    }

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? text
    }

    /// 網域接路徑、加查詢字串、帶代碼
    private static func makeRequest(
        _ path: String,
        query: [SupportChatField] = [],
        config: SupportChatConfig,
        token: String,
        timeout: TimeInterval
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: config.baseURL)?.absoluteURL,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            throw SupportChatError.badResponse
        }
        if !query.isEmpty {
            parts.percentEncodedQuery = query.map { escape($0.name) + "=" + escape($0.value) }.joined(separator: "&")
        }
        guard let full = parts.url else {
            throw SupportChatError.badResponse
        }
        var request = URLRequest(url: full, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

/// multipart/form-data：文字欄位照順序放，圖放最後（欄位名 attachment、image/jpeg）
struct SupportChatMultipart {
    static let fileName = "screenshot.jpg"
    static let mimeType = "image/jpeg"

    let boundary: String
    let fields: [SupportChatField]
    let jpeg: Data

    var contentType: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    var body: Data {
        var data = Data()
        for field in fields {
            data.append(Data("--\(boundary)\r\n".utf8))
            data.append(Data("Content-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n".utf8))
            data.append(Data("\(field.value)\r\n".utf8))
        }
        data.append(Data("--\(boundary)\r\n".utf8))
        let disposition = "Content-Disposition: form-data; name=\"attachment\"; filename=\"\(Self.fileName)\"\r\n"
        data.append(Data(disposition.utf8))
        data.append(Data("Content-Type: \(Self.mimeType)\r\n\r\n".utf8))
        data.append(jpeg)
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return data
    }

    static func newBoundary() -> String {
        "SupportChat-" + UUID().uuidString
    }
}
