import Foundation

/// 版本號用 . 切開，逐段比數字：1.10 大於 1.9，1.2 等於 1.2.0
enum UpdateNoticeVersion {
    /// 有任何一段不是數字就比不了，回 nil
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult? {
        guard let left = numbers(lhs), let right = numbers(rhs) else {
            return nil
        }
        for index in 0..<max(left.count, right.count) {
            let one: Int = index < left.count ? left[index] : 0
            let other: Int = index < right.count ? right[index] : 0
            if one != other {
                return one < other ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    /// 比不了就當作沒有比較新
    static func isNewer(_ version: String, than other: String) -> Bool {
        compare(version, other) == .orderedDescending
    }

    /// 高一版：最後一段加一（1.0 變 1.1，1.0.3 變 1.0.4）。只給測試開關用
    static func next(after version: String) -> String {
        guard var parts = numbers(version), let last = parts.popLast() else {
            return "1.1"
        }
        parts.append(last + 1)
        return parts.map { String($0) }.joined(separator: ".")
    }

    private static func numbers(_ version: String) -> [Int]? {
        var result: [Int] = []
        for part in version.split(separator: ".", omittingEmptySubsequences: false) {
            // Int("+1") 也讀得出來，所以先確定每個字都是 0 到 9
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(part) else {
                return nil
            }
            result.append(number)
        }
        return result
    }
}
