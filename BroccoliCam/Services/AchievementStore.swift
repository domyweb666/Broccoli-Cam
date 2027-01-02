import AVFoundation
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
    /// 一鍵整理做完
    case tidy
    /// 一口氣錄完一段超過 60 秒
    case longTake
}

/// 數成就的單位。存進照片算的是次數，同一支存兩次算兩次，所以不寫「支」。
/// 整句的（「還差 2 天」）在 AchievementText，每種單位各一句，外文才分得出單複數。
enum AchievementUnit {
    case recording
    case day
    case save

    /// 只有單位，放在數字後面。中文不分單複數，外文 1 個和好幾個寫法不一樣，所以各一把鑰匙。
    func word(_ count: Int) -> String {
        switch self {
        case .recording:
            return count == 1 ? L("achievement.unit.recording.one", "段") : L("achievement.unit.recording.other", "段")
        case .day:
            return count == 1 ? L("achievement.unit.day.one", "天") : L("achievement.unit.day.other", "天")
        case .save:
            return count == 1 ? L("achievement.unit.save.one", "次") : L("achievement.unit.save.other", "次")
        }
    }
}

/// 一個成就（一張郵票）。
struct Achievement: Identifiable, Hashable {
    /// 怎樣算拿到。
    enum Rule: Hashable {
        /// 這件事做了幾次
        case count(AchievementEvent, Int)
        /// 有錄影的日子加起來幾天（不用連續）
        case days(Int)
    }

    let id: String
    let title: String
    /// 條件，畫面上寫在名稱下面。
    let detail: String
    let rule: Rule
    /// 秘密的：沒拿到前不說名稱和條件。
    var secret = false

    var goal: Int {
        switch rule {
        case .count(_, let goal): return goal
        case .days(let goal): return goal
        }
    }

    /// 累積型：沒拿到時，郵票邊上的小孔照進度亮。
    var isCumulative: Bool { goal > 1 }

    var unit: AchievementUnit {
        switch rule {
        case .count(.recording, _): return .recording
        case .count: return .save
        case .days: return .day
        }
    }

    /// Assets.xcassets 裡的郵票圖名稱。
    var imageName: String { Achievement.stampImage(id, locked: false) }
    /// 沒拿到時用的深灰那張。兩張都由 tools/achievement_stamps.py 畫。
    var lockedImageName: String { Achievement.stampImage(id, locked: true) }

    /// 郵票左上角的「10 段」畫在圖裡，所以照畫面語言換整張圖。中文用原本的，沒有自己一套的語言用英文那套。
    static func stampImage(_ id: String, locked: Bool, language: String = AppLanguage.code) -> String {
        "sticker-" + id + (locked ? "-locked" : "") + stampSuffix(language)
    }

    private static func stampSuffix(_ language: String) -> String {
        if language.hasPrefix("zh") { return "" }
        if language.hasPrefix("ja") { return "-ja" }
        if language.hasPrefix("ko") { return "-ko" }
        return "-en"
    }

    static func named(_ id: String) -> Achievement? {
        all.first { $0.id == id }
    }

    /// 舊版的 streak3、streak7 拿掉了；其他 id 沿用，已經拿到的不會不見。
    static let all: [Achievement] = [
        Achievement(id: "firstRecording", title: L("開錄了"), detail: L("錄完第一段"), rule: .count(.recording, 1)),
        Achievement(id: "tenRecordings", title: L("越講越順"), detail: L("錄完 10 段"), rule: .count(.recording, 10)),
        Achievement(id: "fiftyRecordings", title: L("口播老手"), detail: L("錄完 50 段"), rule: .count(.recording, 50)),
        Achievement(id: "days7", title: L("熟面孔"), detail: L("有錄影的日子，加起來 7 天"), rule: .days(7)),
        Achievement(id: "days30", title: L("老主顧"), detail: L("有錄影的日子，加起來 30 天，中間隔幾天都算"), rule: .days(30)),
        Achievement(id: "firstCut", title: L("第一刀"), detail: L("第一次用剪一剪"), rule: .count(.cut, 1)),
        Achievement(id: "firstPatch", title: L("漏講救回來"), detail: L("第一次補錄"), rule: .count(.patch, 1)),
        Achievement(id: "firstCaption", title: L("字幕上身"), detail: L("第一次做字幕"), rule: .count(.caption, 1)),
        Achievement(id: "firstTidy", title: L("一鍵收工"), detail: L("第一次用一鍵整理"), rule: .count(.tidy, 1)),
        Achievement(id: "firstExport", title: L("出片"), detail: L("第一次把成品存進照片"), rule: .count(.export, 1)),
        Achievement(id: "tenExports", title: L("十支成品"), detail: L("存了 10 支成品"), rule: .count(.export, 10)),
        Achievement(id: "longTake", title: L("一鏡到底"), detail: L("一口氣錄完一段超過 1 分鐘"), rule: .count(.longTake, 1), secret: true)
    ]
}

/// 成就頁最上面「下一個」放什麼。
enum AchievementNext: Equatable {
    /// 可以累積的：現在數到多少
    case counting(Achievement, value: Int)
    /// 可以累積的都拿到了，剩下做一次就拿到的
    case once(Achievement)
    /// 全部拿到了
    case allDone
}

/// 算進度、算有沒有拿到。都是純函式，不碰存檔和畫面。
enum AchievementRules {
    /// 一段超過幾秒算「一鏡到底」。
    static let longTakeSeconds: Double = 60

    /// 現在數到多少（還沒封頂）。
    static func value(_ achievement: Achievement, counts: [String: Int], dayCount: Int) -> Int {
        switch achievement.rule {
        case .count(let event, _): return counts[event.rawValue] ?? 0
        case .days: return dayCount
        }
    }

    /// 還差多少，最少 0。
    static func remaining(value: Int, goal: Int) -> Int {
        max(0, goal - value)
    }

    /// 「下一個」：還沒拿到、可以累積的裡面，完成比例最高的；一樣高就挑還差最少的；再一樣照清單順序。
    /// 可以累積的都拿到了，才輪到清單裡第一個還沒做的。
    static func next(counts: [String: Int], dayCount: Int, unlocked: Set<String>) -> AchievementNext {
        let left: [Achievement] = Achievement.all.filter { !unlocked.contains($0.id) }
        var best: Achievement?
        var bestValue = 0
        for achievement in left where achievement.isCumulative && !achievement.secret {
            let now: Int = min(achievement.goal, value(achievement, counts: counts, dayCount: dayCount))
            if let current = best,
               !isCloser(value: now, goal: achievement.goal, than: bestValue, of: current.goal) {
                continue
            }
            best = achievement
            bestValue = now
        }
        if let best { return .counting(best, value: bestValue) }
        if let first = left.first { return .once(first) }
        return .allDone
    }

    /// 前面那個是不是比後面那個更快拿到。比例用整數交叉相乘比，不會有小數誤差。
    static func isCloser(value: Int, goal: Int, than otherValue: Int, of otherGoal: Int) -> Bool {
        let mine: Int = value * otherGoal
        let other: Int = otherValue * goal
        if mine != other { return mine > other }
        return remaining(value: value, goal: goal) < remaining(value: otherValue, goal: otherGoal)
    }

    /// 這次新拿到的：還沒拿過、數字到了。
    static func newlyReached(counts: [String: Int], dayCount: Int, unlocked: Set<String>) -> [Achievement] {
        Achievement.all.filter { achievement in
            !unlocked.contains(achievement.id)
                && value(achievement, counts: counts, dayCount: dayCount) >= achievement.goal
        }
    }

    /// 「2026-12-13」。
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 加一天，排好、不重複。累計天數只會增加，舊的日子不丟。
    static func adding(_ day: String, to days: [String]) -> [String] {
        guard !days.contains(day) else { return days }
        return (days + [day]).sorted()
    }
}

/// 成就：次數、有錄影的日子、拿到的時間、還沒看過的，都存在 UserDefaults。只在主執行緒用。
/// 永遠開著，沒有開關：數成就、拿郵票不該讓人選要不要。
final class AchievementStore: ObservableObject {
    static let shared = AchievementStore()

    @Published private(set) var counts: [String: Int]
    /// 有錄影的日子（yyyy-MM-dd）。舊版只留最近 60 天，從這版起全部留著，累計天數從留下來的算起。
    @Published private(set) var days: [String]
    /// 拿到的成就和時間（秒，1970 起算）。舊版的 streak3、streak7 可能還在裡面，畫面不算它們。
    @Published private(set) var unlocked: [String: Double]
    /// 拿到了、還沒點開看過（卡片右上的「新」）。
    @Published private(set) var fresh: Set<String>
    /// 上面要滑下來的那一條；空的就是沒有。
    @Published private(set) var banner: [Achievement] = []

    private let defaults: UserDefaults
    private static let countsKey = "achievementCounts"
    private static let daysKey = "achievementDays"
    private static let unlockedKey = "achievementUnlocked"
    private static let freshKey = "achievementFresh"

    init(defaults: UserDefaults = .standard, now: Date = Date()) {
        self.defaults = defaults
        counts = (defaults.dictionary(forKey: Self.countsKey) as? [String: Int]) ?? [:]
        days = defaults.stringArray(forKey: Self.daysKey) ?? []
        unlocked = (defaults.dictionary(forKey: Self.unlockedKey) as? [String: Double]) ?? [:]
        fresh = Set(defaults.stringArray(forKey: Self.freshKey) ?? [])
        // 舊版設定頁有「數成就、拿貼紙」的開關。存過的值清掉，以前關過的人更新後自動恢復。
        defaults.removeObject(forKey: "achievementsEnabled")
        // 新加的成就（例如累計 7 天）用舊資料就夠了的，打開就給。
        check(on: now)
    }

    // MARK: - 讀

    func count(_ event: AchievementEvent) -> Int { counts[event.rawValue] ?? 0 }

    /// 有錄影的日子，加起來幾天。
    var dayCount: Int { days.count }

    func isUnlocked(_ achievement: Achievement) -> Bool { unlocked[achievement.id] != nil }

    func date(_ achievement: Achievement) -> Date? {
        unlocked[achievement.id].map { Date(timeIntervalSince1970: $0) }
    }

    /// 數到多少，封頂在 goal。
    func value(_ achievement: Achievement) -> Int {
        min(achievement.goal, AchievementRules.value(achievement, counts: counts, dayCount: dayCount))
    }

    /// 沒拿到的累積型數到多少；拿到了、做一次就拿到的、秘密的是 nil。
    func progress(_ achievement: Achievement) -> Int? {
        guard achievement.isCumulative, !achievement.secret, !isUnlocked(achievement) else { return nil }
        return value(achievement)
    }

    /// 成就頁最上面「下一個」放什麼。
    var next: AchievementNext {
        AchievementRules.next(counts: counts, dayCount: dayCount, unlocked: Set(unlocked.keys))
    }

    /// 拿到幾張（只算現在清單上的）。
    var unlockedCount: Int { Achievement.all.filter { isUnlocked($0) }.count }

    /// 拿到的郵票，新到舊（只算現在清單上的）。同一個時間拿到的照清單順序。設定頁最上面那一排用。
    var recent: [Achievement] {
        var got: [(order: Int, time: Double, achievement: Achievement)] = []
        for (order, achievement) in Achievement.all.enumerated() {
            if let time = unlocked[achievement.id] {
                got.append((order: order, time: time, achievement: achievement))
            }
        }
        got.sort { first, second in
            if first.time != second.time { return first.time > second.time }
            return first.order < second.order
        }
        return got.map { $0.achievement }
    }

    // MARK: - 記

    func record(_ event: AchievementEvent, on date: Date = Date()) {
        counts[event.rawValue, default: 0] += 1
        defaults.set(counts, forKey: Self.countsKey)
        if event == .recording {
            let updated = AchievementRules.adding(AchievementRules.dayKey(date), to: days)
            if updated != days {
                days = updated
                defaults.set(days, forKey: Self.daysKey)
            }
        }
        check(on: date)
    }

    /// 錄完一段：記一次錄影；這段超過 60 秒再記一次「一鏡到底」（長度要讀檔，晚一點才記）。
    func recordTake(_ url: URL) {
        record(.recording)
        Task { @MainActor [weak self] in
            let asset = AVURLAsset(url: url)
            guard let length = try? await asset.load(.duration) else { return }
            self?.recordTake(seconds: length.seconds, countRecording: false)
        }
    }

    /// 已經知道長度時用。countRecording 是 false 時只看要不要記「一鏡到底」。
    func recordTake(seconds: Double, countRecording: Bool = true) {
        if countRecording { record(.recording) }
        if seconds.isFinite, seconds > AchievementRules.longTakeSeconds {
            record(.longTake)
        }
    }

    /// 詳情頁打開了：這張不再算「新」。
    func markSeen(_ id: String) {
        guard fresh.remove(id) != nil else { return }
        defaults.set(Array(fresh).sorted(), forKey: Self.freshKey)
    }

    /// 那一條收起來（時間到、被點了）。
    func clearBanner() {
        if !banner.isEmpty { banner = [] }
    }

    private func check(on date: Date) {
        let newly = AchievementRules.newlyReached(counts: counts, dayCount: dayCount, unlocked: Set(unlocked.keys))
        guard !newly.isEmpty else { return }
        for achievement in newly {
            unlocked[achievement.id] = date.timeIntervalSince1970
            fresh.insert(achievement.id)
        }
        defaults.set(unlocked, forKey: Self.unlockedKey)
        defaults.set(Array(fresh).sorted(), forKey: Self.freshKey)
        banner += newly.filter { !banner.contains($0) }
    }
}
