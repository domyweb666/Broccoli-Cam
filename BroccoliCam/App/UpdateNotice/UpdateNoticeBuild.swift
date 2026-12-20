import StoreKit

/// 是不是測試版：Debug 一律是；Release 問 StoreKit 的 AppTransaction，TestFlight 是 sandbox。
/// 問不到就當正式版，不顯示測試開關
enum UpdateNoticeBuild {
    static func isTest() async -> Bool {
        #if DEBUG
        return true
        #else
        guard let result = try? await AppTransaction.shared,
              case .verified(let transaction) = result else {
            return false
        }
        return transaction.environment == .sandbox
        #endif
    }
}
