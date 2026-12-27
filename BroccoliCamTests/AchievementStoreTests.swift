import UIKit
import XCTest
@testable import BroccoliCam

/// 成就：清單、進度環、拿到的時機、累計天數、舊資料、舊版的開關不再有用、最近拿到的順序、一鏡到底、拿到那一條的字、短日期。
final class AchievementStoreTests: XCTestCase {
    private let suite = "AchievementStoreTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> Date {
        let parts = DateComponents(year: year, month: month, day: dayOfMonth, hour: 12)
        return Calendar.current.date(from: parts) ?? Date()
    }

    private func achievement(_ id: String) -> Achievement {
        guard let found = Achievement.named(id) else {
            XCTFail("沒有 \(id)")
            return Achievement.all[0]
        }
        return found
    }

    // MARK: - 清單

    func testListHasTwelveUniqueIDsAndKeepsOldOnes() {
        let ids = Achievement.all.map(\.id)
        XCTAssertEqual(ids.count, 12)
        XCTAssertEqual(Set(ids).count, 12)
        for old in ["firstRecording", "tenRecordings", "fiftyRecordings", "firstCaption", "firstCut",
                    "firstPatch", "firstExport", "tenExports"] {
            XCTAssertTrue(ids.contains(old), old)
        }
        XCTAssertFalse(ids.contains("streak3"))
        XCTAssertFalse(ids.contains("streak7"))
        XCTAssertEqual(Achievement.all.filter(\.secret).map(\.id), ["longTake"])
        XCTAssertEqual(achievement("firstRecording").imageName, "sticker-firstRecording")
    }

    func testEveryStickerHasBothImages() {
        for item in Achievement.all {
            XCTAssertNotNil(UIImage(named: item.imageName), item.imageName)
            XCTAssertNotNil(UIImage(named: item.lockedImageName), item.lockedImageName)
        }
    }

    func testCategoriesInOrder() {
        XCTAssertEqual(Achievement.all.filter { $0.category == .recording }.count, 5)
        XCTAssertEqual(Achievement.all.filter { $0.category == .editing }.count, 4)
        XCTAssertEqual(Achievement.all.filter { $0.category == .export }.count, 3)
    }

    // MARK: - 進度環

    func testPercentStaysBetweenOneAndNinetyNine() {
        XCTAssertEqual(AchievementRules.percent(value: 0, goal: 10), 0)
        XCTAssertEqual(AchievementRules.percent(value: 1, goal: 1000), 1)
        XCTAssertEqual(AchievementRules.percent(value: 12, goal: 50), 24)
        XCTAssertEqual(AchievementRules.percent(value: 4, goal: 7), 57)
        XCTAssertEqual(AchievementRules.percent(value: 999, goal: 1000), 99)
    }

    func testRingOnlyForCumulativeLockedVisible() {
        let store = AchievementStore(defaults: defaults)
        XCTAssertEqual(store.ringPercent(achievement("tenRecordings")), 0)
        XCTAssertNil(store.ringPercent(achievement("firstCut")), "一次就拿到的不畫環")
        XCTAssertNil(store.ringPercent(achievement("longTake")), "秘密的不畫環")
        for _ in 0..<3 { store.record(.recording) }
        XCTAssertEqual(store.ringPercent(achievement("tenRecordings")), 30)
        XCTAssertNil(store.ringPercent(achievement("firstRecording")), "拿到了不畫環")
    }

    // MARK: - 拿到

    func testFirstRecordingUnlocksMarksFreshAndShowsBanner() {
        let store = AchievementStore(defaults: defaults)
        let date = day(2026, 12, 13)
        store.record(.recording, on: date)
        XCTAssertTrue(store.isUnlocked(achievement("firstRecording")))
        XCTAssertEqual(store.date(achievement("firstRecording")), Date(timeIntervalSince1970: date.timeIntervalSince1970))
        XCTAssertEqual(store.banner.map(\.id), ["firstRecording"])
        XCTAssertTrue(store.fresh.contains("firstRecording"))

        store.markSeen("firstRecording")
        XCTAssertFalse(store.fresh.contains("firstRecording"))
        store.clearBanner()
        XCTAssertTrue(store.banner.isEmpty)

        let reopened = AchievementStore(defaults: defaults)
        XCTAssertTrue(reopened.isUnlocked(achievement("firstRecording")))
        XCTAssertFalse(reopened.fresh.contains("firstRecording"))
        XCTAssertEqual(reopened.count(.recording), 1)
        XCTAssertTrue(reopened.banner.isEmpty, "已經拿過的不再跳")
    }

    func testBannerMergesAndText() {
        let store = AchievementStore(defaults: defaults)
        store.record(.recording)
        store.record(.cut)
        XCTAssertEqual(store.banner.map(\.id), ["firstRecording", "firstCut"])
        XCTAssertEqual(AchievementText.bannerTitle(store.banner), "拿到 2 張新貼紙")
        XCTAssertEqual(AchievementText.bannerTitle([achievement("firstCut")]), "拿到新貼紙：第一刀")
    }

    func testTidyUnlocksFirstTidy() {
        let store = AchievementStore(defaults: defaults)
        store.record(.tidy)
        XCTAssertTrue(store.isUnlocked(achievement("firstTidy")))
    }

    // MARK: - 累計天數

    func testDaysCountWithGaps() {
        let store = AchievementStore(defaults: defaults)
        for index in 0..<7 {
            store.record(.recording, on: day(2026, 1, 1 + index * 3))
        }
        XCTAssertEqual(store.dayCount, 7)
        XCTAssertTrue(store.isUnlocked(achievement("days7")), "中間隔幾天都算")
        XCTAssertFalse(store.isUnlocked(achievement("days30")))
        XCTAssertEqual(store.ringPercent(achievement("days30")), 23)
    }

    func testSameDayCountsOnce() {
        let store = AchievementStore(defaults: defaults)
        store.record(.recording, on: day(2026, 3, 1))
        store.record(.recording, on: day(2026, 3, 1))
        XCTAssertEqual(store.dayCount, 1)
        XCTAssertEqual(store.count(.recording), 2)
    }

    func testDaysAreNotTrimmedAnymore() {
        let store = AchievementStore(defaults: defaults)
        let start = day(2026, 1, 1)
        for index in 0..<70 {
            let date = Calendar.current.date(byAdding: .day, value: index, to: start) ?? start
            store.record(.recording, on: date)
        }
        XCTAssertEqual(store.dayCount, 70)
        XCTAssertTrue(store.isUnlocked(achievement("days30")))
    }

    func testOldDaysCountOnFirstOpen() {
        let old = (1...8).map { String(format: "2026-11-%02d", $0) }
        defaults.set(old, forKey: "achievementDays")
        defaults.set(["firstRecording": 1.0, "streak3": 2.0, "streak7": 3.0], forKey: "achievementUnlocked")
        let store = AchievementStore(defaults: defaults)
        XCTAssertEqual(store.dayCount, 8)
        XCTAssertTrue(store.isUnlocked(achievement("days7")), "舊版留下來的日子直接算")
        XCTAssertEqual(store.unlockedCount, 2, "舊的 streak3、streak7 不算")
        XCTAssertEqual(store.banner.map(\.id), ["days7"])
    }

    // MARK: - 舊版的開關

    func testOldOffSwitchIsIgnored() {
        // 舊版在設定頁關過成就的人：更新後照樣數、照樣拿，存的那個值清掉。
        defaults.set(false, forKey: "achievementsEnabled")
        let store = AchievementStore(defaults: defaults)
        store.record(.recording)
        XCTAssertEqual(store.count(.recording), 1)
        XCTAssertTrue(store.isUnlocked(achievement("firstRecording")))
        XCTAssertNil(defaults.object(forKey: "achievementsEnabled"))
    }

    // MARK: - 最近拿到的

    func testRecentIsNewestFirstAndTiesFollowList() {
        let store = AchievementStore(defaults: defaults)
        XCTAssertTrue(store.recent.isEmpty)
        store.record(.cut, on: day(2026, 12, 10))
        store.record(.recording, on: day(2026, 12, 12))
        store.record(.caption, on: day(2026, 12, 11))
        XCTAssertEqual(store.recent.map(\.id), ["firstRecording", "firstCaption", "firstCut"])

        // 同一個時間拿到的照清單順序（補錄排在一鍵整理前面），跟先記哪一個無關。
        store.record(.tidy, on: day(2026, 12, 13))
        store.record(.patch, on: day(2026, 12, 13))
        XCTAssertEqual(store.recent.map(\.id),
                       ["firstPatch", "firstTidy", "firstRecording", "firstCaption", "firstCut"])
    }

    // MARK: - 一鏡到底

    func testLongTakeNeedsMoreThanSixtySeconds() {
        let store = AchievementStore(defaults: defaults)
        store.recordTake(seconds: 60)
        XCTAssertEqual(store.count(.recording), 1)
        XCTAssertFalse(store.isUnlocked(achievement("longTake")))
        store.recordTake(seconds: 61)
        XCTAssertEqual(store.count(.recording), 2)
        XCTAssertTrue(store.isUnlocked(achievement("longTake")))
        store.recordTake(seconds: 120, countRecording: false)
        XCTAssertEqual(store.count(.recording), 2, "只補記一鏡到底時不多算一段")
    }

    // MARK: - 字

    func testSecretTextAndDates() {
        let secret = achievement("longTake")
        XCTAssertEqual(AchievementText.shownName(secret, got: false), "？？？")
        XCTAssertEqual(AchievementText.shownCondition(secret, got: false), "先不說。碰到了就知道。")
        XCTAssertEqual(AchievementText.shownName(secret, got: true), "一鏡到底")
        XCTAssertEqual(AchievementText.count(6, of: 20), "6／20")
        XCTAssertEqual(AchievementText.count(30, of: 20), "20／20")
        XCTAssertEqual(AchievementText.day(day(2026, 12, 13), calendar: Calendar.current), "2026/12/13")
    }

    func testShortDayHasNoLeadingZeros() {
        XCTAssertEqual(AchievementText.shortDay(day(2026, 12, 13), calendar: Calendar.current), "12/13")
        XCTAssertEqual(AchievementText.shortDay(day(2026, 2, 5), calendar: Calendar.current), "2/5")
    }

    func testDayKeyAndAdding() {
        XCTAssertEqual(AchievementRules.dayKey(day(2026, 2, 5)), "2026-02-05")
        XCTAssertEqual(AchievementRules.adding("2026-01-02", to: ["2026-01-03"]), ["2026-01-02", "2026-01-03"])
        XCTAssertEqual(AchievementRules.adding("2026-01-03", to: ["2026-01-03"]), ["2026-01-03"])
    }

    func testPairsForGrid() {
        let items = Array(Achievement.all.prefix(5))
        let pairs = AchievementsView.pairs(items)
        XCTAssertEqual(pairs.map(\.count), [2, 2, 1])
    }
}
