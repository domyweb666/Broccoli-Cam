import Foundation

/// iTunes Lookup API：組網址、讀回應、連網。網址只帶 bundle id 和國家，不帶使用者資料
enum UpdateNoticeLookup {
    static let timeout: TimeInterval = 10

    private struct Response: Decodable {
        let resultCount: Int
        let results: [Entry]
    }

    private struct Entry: Decodable {
        let version: String
        let trackViewUrl: String?
        let trackId: Int?
    }

    static func request(bundleID: String, country: String) -> URLRequest? {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")
        parts?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: country)
        ]
        guard let url = parts?.url else {
            return nil
        }
        return URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    }

    /// resultCount 是 0（還沒上架、這個國家沒有）回 nil；格式不對會丟錯誤
    static func release(from data: Data, country: String) throws -> UpdateNoticeRelease? {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.resultCount > 0, let entry = response.results.first,
              let url = storeURL(entry, country: country) else {
            return nil
        }
        return UpdateNoticeRelease(version: entry.version, url: url)
    }

    private static func storeURL(_ entry: Entry, country: String) -> URL? {
        if let text = entry.trackViewUrl, let url = URL(string: text), url.scheme == "https" {
            return url
        }
        guard let id = entry.trackId else {
            return nil
        }
        return URL(string: "https://apps.apple.com/\(country)/app/id\(id)")
    }

    /// 真的連網。不留快取和 cookie，整趟最多 10 秒，沒網路就馬上失敗
    static func load(_ request: URLRequest) async throws -> Data {
        let setup = URLSessionConfiguration.ephemeral
        setup.timeoutIntervalForRequest = timeout
        setup.timeoutIntervalForResource = timeout
        setup.waitsForConnectivity = false
        let session = URLSession(configuration: setup)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
