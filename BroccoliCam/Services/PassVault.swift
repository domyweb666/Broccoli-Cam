import Foundation
import Security

/// 額度帳本存在哪裡。測試用記憶體的那種。
protocol PassVault {
    /// 沒存過是 nil。讀不到（例如手機還沒解鎖過）要丟錯，不可以當成沒存過。
    func load() throws -> PassLedger?
    func save(_ ledger: PassLedger) throws
}

struct PassVaultError: Error, Equatable {
    let status: OSStatus
}

/// 存在鑰匙圈：刪掉 App 重裝還在，免費的不會重新送。不同步到 iCloud 鑰匙圈，備份還原到新手機時會跟著走。
struct KeychainPassVault: PassVault {
    let service: String
    private static let account = "ledger"

    init(service: String = "org.domyweb.broccolicam.pass") {
        self.service = service
    }

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: Self.account]
    }

    func load() throws -> PassLedger? {
        var query: [String: Any] = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status: OSStatus = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw PassVaultError(status: status) }
        // 內容壞掉讀不懂的，當成沒存過重新記。
        guard let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(PassLedger.self, from: data)
    }

    func save(_ ledger: PassLedger) throws {
        let data: Data = try JSONEncoder().encode(ledger)
        let change: [String: Any] = [kSecValueData as String: data]
        var status: OSStatus = SecItemUpdate(base as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound {
            var item: [String: Any] = base
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PassVaultError(status: status) }
    }

    func remove() {
        SecItemDelete(base as CFDictionary)
    }
}

/// 只放在記憶體，App 關掉就沒了。單元測試和模擬器的示範模式用。
final class MemoryPassVault: PassVault {
    private var stored: PassLedger?

    init(_ ledger: PassLedger? = nil) {
        stored = ledger
    }

    func load() throws -> PassLedger? { stored }
    func save(_ ledger: PassLedger) throws { stored = ledger }
}

/// 帳本加上存檔。讀不到時不擋人、也不寫回去（寫了會把原本用掉的蓋掉），先記在記憶體，之後讀到了再合起來。
final class PassBook {
    private let vault: PassVault
    private(set) var ledger = PassLedger()
    /// 讀到存著的那份了。
    private(set) var isLoaded = false
    /// 有沒寫進去的。
    private var isDirty = false

    init(vault: PassVault) {
        self.vault = vault
        reload()
    }

    /// 還沒讀到的再讀一次，上次沒寫進去的再寫一次。
    func reload() {
        if !isLoaded, let stored = try? readStored() {
            let together: PassLedger = stored.merged(with: ledger)
            isLoaded = true
            ledger = together
            if together != stored { isDirty = true }
        }
        write()
    }

    func allows(_ project: UUID?, practice: Bool = false) -> Bool {
        reload()
        return !isLoaded || ledger.allows(project, practice: practice)
    }

    func count(_ entry: PassEntry, practice: Bool = false) {
        change { $0.count(entry, practice: practice) }
    }

    func confirm(_ standing: PassStanding) {
        change { $0.standing = standing }
    }

    private func change(_ edit: (inout PassLedger) -> Void) {
        reload()
        var next: PassLedger = ledger
        edit(&next)
        guard next != ledger else { return }
        ledger = next
        isDirty = true
        write()
    }

    private func readStored() throws -> PassLedger {
        try vault.load() ?? PassLedger()
    }

    private func write() {
        guard isLoaded, isDirty else { return }
        do {
            try vault.save(ledger)
            isDirty = false
        } catch {
            // 下次有動作時再寫。
        }
    }
}
