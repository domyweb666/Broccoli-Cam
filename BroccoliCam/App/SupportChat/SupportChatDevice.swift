import Foundation
import Security

/// 裝置代碼：第一次送訊息時產生 32 bytes 亂數轉 base64url（43 字），存進 Keychain，之後都讀同一個。
/// 官網只認這串代碼，掉了就找不回那條對話，所以不放 UserDefaults。
/// 只給主 app：不設存取群組、不放進 App Group，鍵盤擴充讀不到
enum SupportChatToken {
    private static let service = "org.domyweb.support-chat"
    private static let lock = NSLock()

    /// 已經有的代碼；還沒送過訊息（沒產生過）是 nil。撈訊息、查未讀用：沒有代碼就不連網
    static func existing(appSlug: String) throws -> String? {
        try lock.withLock {
            try read(account: appSlug)
        }
    }

    /// 送訊息用：有就拿，沒有就產生一串存起來
    static func obtain(appSlug: String) throws -> String {
        try lock.withLock {
            if let saved = try read(account: appSlug) {
                return saved
            }
            let token = try generate()
            var query = baseQuery(account: appSlug)
            query[kSecValueData as String] = Data(token.utf8)
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecDuplicateItem, let saved = try read(account: appSlug) {
                return saved
            }
            guard status == errSecSuccess else {
                throw SupportChatError.keychain(status)
            }
            return token
        }
    }

    /// 32 bytes 亂數轉 base64url、去掉 =，符合官網的 ^[A-Za-z0-9_-]{32,128}$
    static func generate() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw SupportChatError.keychain(status)
        }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func read(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw SupportChatError.keychain(status)
        }
        return String(data: data, encoding: .utf8)
    }
}

/// 送訊息時附上的裝置資訊。只有這五項，不帶任何使用者資料
struct SupportChatDeviceInfo: Equatable, Sendable {
    /// 例如 1.3.2
    let appVersion: String
    /// 例如 115
    let appBuild: String
    /// 例如 18.2
    let osVersion: String
    /// 機型代號，例如 iPhone17,1
    let deviceModel: String
    /// 例如 zh-Hant-TW
    let locale: String

    static func current() -> SupportChatDeviceInfo {
        let info = Bundle.main.infoDictionary
        return SupportChatDeviceInfo(
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "",
            appBuild: info?["CFBundleVersion"] as? String ?? "",
            osVersion: versionString(ProcessInfo.processInfo.operatingSystemVersion),
            deviceModel: machine(),
            locale: Locale.preferredLanguages.first ?? ""
        )
    }

    /// 跟 UIDevice 的 systemVersion 一樣：第三碼是 0 就不寫
    static func versionString(_ version: OperatingSystemVersion) -> String {
        let base = "\(version.majorVersion).\(version.minorVersion)"
        return version.patchVersion > 0 ? base + ".\(version.patchVersion)" : base
    }

    /// 機型代號（不另外對照成 iPhone 16 Pro 這種名字，新機一出就要改表）
    private static func machine() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
}
