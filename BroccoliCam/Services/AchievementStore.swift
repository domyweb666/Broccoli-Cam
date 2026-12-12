import Foundation

/// 會記次數的事。
enum AchievementEvent: String, CaseIterable {
    /// 錄完一段
    case recording
    /// 進校對頁做字幕
    case caption
    /// 剪一剪剪了一刀（一鍵剪、剪一句都算）
    case cut
    /// 成品存進照片
    case export
    /// 補錄一句
    case patch
}

/// 一個成就。
struct Achievement: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    /// 要記的事和要幾次。連續天數用 nil 事件、days 記。
    let event: AchievementEvent?
    let goal: Int

    static let all: [Achievement] = [
        Achievement(id: "firstRecording", title: "開錄了", detail: "錄完第一段", icon: "video.fill", event: .recording, goal: 1),
        Achievement(id: "tenRecordings", title: "越講越順", detail: "錄完 10 段", icon: "video.badge.checkmark", event: .recording, goal: 10),
        Achievement(id: "fiftyRecordings", title: "口播老手", detail: "錄完 50 段", icon: "star.fill", event: .recording, goal: 50),
        Achievement(id: "streak3", title: "三天不間斷", detail: "連續 3 天都有錄", icon: "flame", event: nil, goal: 3),
        Achievement(id: "streak7", title: "一整週", detail: "連續 7 天都有錄", icon: "flame.fill", event: nil, goal: 7),
        Achievement(id: "firstCaption", title: "字幕上身", detail: "第一次做字幕", icon: "captions.bubble.fill", event: .caption, goal: 1),
        Achievement(id: "firstCut", title: "第一刀", detail: "第一次用剪一剪", icon: "scissors", event: .cut, goal: 1),
        Achievement(id: "firstPatch", title: "漏講救回來", detail: "第一次補錄", icon: "record.circle", event: .patch, goal: 1),
        Achievement(id: "firstExport", title: "出片", detail: "第一次把成品存進照片", icon: "square.and.arrow.down.fill", event: .export, goal: 1),
        Achievement(id: "tenExports", title: "十支成品", detail: "存了 10 支成品", icon: "trophy.fill", event: .export, goal: 10)
    ]
}

/// 成就：次數、有錄影的日子、解鎖時間，都存在 UserDefaults。只在主執行緒用。
final class AchievementStore: ObservableObject {
    static let shared = AchievementStore()

    @Published private(set) var counts: [String: Int]
    /// 有錄影的日子（yyyy-MM-dd），只留最近 60 天。
    @Published private(set) var days: [String]
    /// 解鎖的成就和時間（秒，1970 起算）。
    @Published private(set) var unlocked: [String: Double]
    /// 剛解鎖、畫面要跳一下的那個。
    @Published var justUnlocked: Achievement?

    private let defaults: UserDefaults
    private static let countsKey = "achievementCounts"
    private static let daysKey = "achievementDays"
    private static let unlockedKey = "achievementUnlocked"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        counts = (defaults.dictionary(forKey: Self.countsKey) as? [String: Int]) ?? [:]
        days = defaults.stringArray(forKey: Self.daysKey) ?? []
        unlocked = (defaults.dictionary(forKey: Self.unlockedKey) as? [String: Double]) ?? [:]
    }

    func count(_ event: AchievementEvent) -> Int { counts[event.rawValue] ?? 0 }

    /// 到今天為止連續幾天有錄（今天還沒錄的話從昨天往回算）。
    var streak: Int { Self.streak(days: days, today: Date()) }

    func isUnlocked(_ achievement: Achievement) -> Bool { unlocked[achievement.id] != nil }

    /// 進度，0 到 goal。
    func progress(_ achievement: Achievement) -> Int {
        let value: Int = achievement.event.map { count($0) } ?? streak
        return min(achievement.goal, value)
    }

    func record(_ event: AchievementEvent, on date: Date = Date()) {
        counts[event.rawValue, default: 0] += 1
        defaults.set(counts, forKey: Self.countsKey)
        if event == .recording {
            let today: String = Self.dayKey(date)
            if !days.contains(today) {
                days = Array((days + [today]).sorted().suffix(60))
                defaults.set(days, forKey: Self.daysKey)
            }
        }
        check(on: date)
    }

    private func check(on date: Date) {
        var newest: Achievement?
        for achievement in Achievement.all where !isUnlocked(achievement) && progress(achievement) >= achievement.goal {
            unlocked[achievement.id] = date.timeIntervalSince1970
            newest = achievement
        }
        guard let newest else { return }
        defaults.set(unlocked, forKey: Self.unlockedKey)
        justUnlocked = newest
    }

    static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func streak(days: [String], today: Date) -> Int {
        let recorded = Set(days)
        let calendar = Calendar.current
        var day: Date = today
        if !recorded.contains(dayKey(day)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var total = 0
        while recorded.contains(dayKey(day)) {
            total += 1
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return total
    }
}
