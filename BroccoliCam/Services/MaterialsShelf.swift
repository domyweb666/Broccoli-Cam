import Foundation

/// 素材頁的一格：一個字幕專案（編輯中），或一支另存的成品。
struct MaterialsTile: Identifiable, Equatable {
    enum Kind: Equatable {
        case project(UUID)
        case file(MaterialsFolder.Item)
    }

    let kind: Kind
    let date: Date
    let bytes: Int64
    /// 秒；還不知道是 nil。
    var duration: Double?

    var id: String { favoriteKey }

    /// 收藏存的鍵：專案用編號，成品用檔名（存在 iCloud 或手機都一樣）。
    var favoriteKey: String {
        switch kind {
        case .project(let id): return "project:" + id.uuidString
        case .file(let item): return "file:" + item.name
        }
    }

    var isEditing: Bool {
        if case .project = kind { return true }
        return false
    }

    var file: MaterialsFolder.Item? {
        if case .file(let item) = kind { return item }
        return nil
    }

    var projectID: UUID? {
        if case .project(let id) = kind { return id }
        return nil
    }
}

enum MaterialsFilter: String, CaseIterable {
    case all
    case editing
    case finished

    var title: String {
        switch self {
        case .all: return L("全部")
        case .editing: return L("編輯中")
        case .finished: return L("成品")
        }
    }
}

enum MaterialsSort: String, CaseIterable {
    case recent
    case size
    case length

    var title: String {
        switch self {
        case .recent: return L("最近")
        case .size: return L("大小")
        case .length: return L("時長")
        }
    }
}

/// 頂端那顆同步狀態鈕。
enum MaterialsSyncState: Equatable {
    /// 「成品另存一份」關著
    case off
    /// 還在看存在哪
    case checking
    /// 這支手機用不到 iCloud，存在「檔案」App 的手機資料夾
    case localOnly
    /// 有成品還沒傳上 iCloud
    case uploading
    case synced

    var title: String {
        switch self {
        case .off: return L("沒有另存")
        case .checking: return L("確認中")
        case .localOnly: return L("只在這支手機")
        case .uploading: return L("上傳中")
        case .synced: return L("已同步")
        }
    }

    var icon: String {
        switch self {
        case .off: return "icloud.slash"
        case .checking: return "icloud"
        case .localOnly: return "iphone"
        case .uploading: return "icloud.and.arrow.up"
        case .synced: return "checkmark.icloud"
        }
    }
}

/// 一個日期分區。
struct MaterialsSection: Identifiable, Equatable {
    let id: String
    /// 「今天」「昨天」「12 月 10 日」；不照日期排時沒有標題。
    let title: String?
    let tiles: [MaterialsTile]
}

/// 素材頁的篩選、排序、分區、字。都是純函式。
enum MaterialsShelf {
    static func visible(_ tiles: [MaterialsTile], filter: MaterialsFilter,
                        favoritesOnly: Bool, favorites: Set<String>) -> [MaterialsTile] {
        tiles.filter { tile in
            switch filter {
            case .all: break
            case .editing: if !tile.isEditing { return false }
            case .finished: if tile.isEditing { return false }
            }
            return !favoritesOnly || favorites.contains(tile.favoriteKey)
        }
    }

    /// 排序。一樣大、一樣長的，新的在前面。
    static func sorted(_ tiles: [MaterialsTile], by sort: MaterialsSort) -> [MaterialsTile] {
        tiles.sorted { first, second in
            switch sort {
            case .recent:
                return first.date > second.date
            case .size:
                if first.bytes != second.bytes { return first.bytes > second.bytes }
                return first.date > second.date
            case .length:
                let one: Double = first.duration ?? -1
                let two: Double = second.duration ?? -1
                if one != two { return one > two }
                return first.date > second.date
            }
        }
    }

    /// 照「最近」排時依日期分區；照大小、時長排時整片一區、不寫日期。
    static func sections(_ tiles: [MaterialsTile], sort: MaterialsSort,
                         now: Date = Date(), calendar: Calendar = .current) -> [MaterialsSection] {
        let ordered: [MaterialsTile] = sorted(tiles, by: sort)
        guard !ordered.isEmpty else { return [] }
        guard sort == .recent else {
            return [MaterialsSection(id: "all-" + sort.rawValue, title: nil, tiles: ordered)]
        }
        var result: [MaterialsSection] = []
        var currentDay: Date?
        var bucket: [MaterialsTile] = []
        func flush() {
            guard let day = currentDay, !bucket.isEmpty else { return }
            result.append(MaterialsSection(id: AchievementRules.dayKey(day, calendar: calendar),
                                           title: dayTitle(day, now: now, calendar: calendar),
                                           tiles: bucket))
        }
        for tile in ordered {
            let day: Date = calendar.startOfDay(for: tile.date)
            if day != currentDay {
                flush()
                currentDay = day
                bucket = []
            }
            bucket.append(tile)
        }
        flush()
        return result
    }

    /// 「今天」「昨天」「12 月 10 日」，不是今年的加年份。
    static func dayTitle(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day: Date = calendar.startOfDay(for: date)
        let today: Date = calendar.startOfDay(for: now)
        let gap: Int = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if gap == 0 { return L("今天") }
        if gap == 1 { return L("昨天") }
        guard AppLanguage.isChinese else {
            let sameYear: Bool = calendar.isDate(date, equalTo: now, toGranularity: .year)
            return ForeignDay.text(date, year: !sameYear, calendar: calendar)
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let thisYear: Int? = calendar.dateComponents([.year], from: now).year
        let month: Int = parts.month ?? 0
        let dayOfMonth: Int = parts.day ?? 0
        if parts.year == thisYear {
            return L("\(month) 月 \(dayOfMonth) 日")
        }
        return L("\(parts.year ?? 0) 年 \(month) 月 \(dayOfMonth) 日")
    }

    /// 縮圖左上的規格：「1080p · 9:16」，有幀率是「4K 60P · 9:16」。寬高是轉正之後的。
    static func specText(width: Int, height: Int, fps: Double? = nil) -> String {
        var head: String = resolutionLabel(width: width, height: height)
        if let fps, fps.isFinite, fps >= 1 {
            head += " \(Int(fps.rounded()))P"
        }
        return head + " · " + ratioLabel(width: width, height: height)
    }

    /// 看短邊：2160 以上寫 4K，其他寫「1080p」這種。
    static func resolutionLabel(width: Int, height: Int) -> String {
        let short: Int = min(abs(width), abs(height))
        if short >= 2160 { return "4K" }
        return "\(short)p"
    }

    /// 常見的比例直接寫（9:16、16:9、3:4、4:3、1:1、4:5），其他的約分。
    static func ratioLabel(width: Int, height: Int) -> String {
        let w: Int = abs(width)
        let h: Int = abs(height)
        guard w > 0, h > 0 else { return "—" }
        let ratio: Double = Double(w) / Double(h)
        let known: [(Int, Int)] = [(9, 16), (16, 9), (3, 4), (4, 3), (1, 1), (4, 5), (5, 4), (2, 3), (3, 2)]
        for (a, b) in known where abs(ratio - Double(a) / Double(b)) < 0.02 {
            return "\(a):\(b)"
        }
        let divisor: Int = gcd(w, h)
        return "\(w / divisor):\(h / divisor)"
    }

    /// 「01:12」，一小時以上「1:02:05」。
    static func durationText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds.rounded())
        let hours: Int = total / 3600
        let minutes: Int = (total % 3600) / 60
        let rest: Int = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, rest)
        }
        return String(format: "%02d:%02d", minutes, rest)
    }

    static func syncState(isOn: Bool, place: MaterialsFolder.Place?, files: [MaterialsFolder.Item]) -> MaterialsSyncState {
        guard isOn else { return .off }
        guard let place else { return .checking }
        guard place.isCloud else { return .localOnly }
        return files.contains { !$0.isUploaded } ? .uploading : .synced
    }

    /// 儲存空間那一條：這些影片占「這些影片＋可用空間」的多少。
    static func usedFraction(used: Int64, available: Int64?) -> Double {
        guard let available, used > 0 else { return 0 }
        let whole = Double(used) + Double(max(0, available))
        guard whole > 0 else { return 0 }
        return min(1, Double(used) / whole)
    }

    static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = a
        var y = b
        while y != 0 {
            (x, y) = (y, x % y)
        }
        return max(1, x)
    }
}

/// 收藏：存在 UserDefaults，用 MaterialsTile.favoriteKey。
struct MaterialsFavorites {
    static let key = "materialsFavorites"

    static func load(_ defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func save(_ favorites: Set<String>, to defaults: UserDefaults = .standard) {
        defaults.set(Array(favorites).sorted(), forKey: key)
    }
}
