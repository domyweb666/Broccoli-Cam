import UIKit
import XCTest
@testable import BroccoliCam

/// 成就：清單、「下一個」的挑法、還差多少、進度線的位置、郵票的小孔、拿到的時機、累計天數、舊資料、
/// 舊版的開關不再有用、最近拿到的順序、一鏡到底、畫面上的字。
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
            for name in [item.imageName, item.lockedImageName] {
                guard let image = UIImage(named: name) else {
                    XCTFail("沒有 \(name)")
                    continue
                }
                // 直的橫的要跟 App 記的一樣，不然畫面上會被拉扁。
                let shape: CGFloat = item.stampSize.width / item.stampSize.height
                XCTAssertEqual(image.size.width / image.size.height, shape, accuracy: 0.01, name)
            }
        }
    }

    func testTitlesAndConditionsStay() {
        let lines: [String] = Achievement.all.map { "\($0.id)｜\($0.title)｜\($0.detail)｜\($0.goal)" }
        XCTAssertEqual(lines, [
            "firstRecording｜開錄了｜錄完第一段｜1",
            "tenRecordings｜越講越順｜錄完 10 段｜10",
            "fiftyRecordings｜口播老手｜錄完 50 段｜50",
            "days7｜熟面孔｜有錄影的日子，加起來 7 天｜7",
            "days30｜老主顧｜有錄影的日子，加起來 30 天，中間隔幾天都算｜30",
            "firstCut｜第一刀｜第一次用剪一剪｜1",
            "firstPatch｜漏講救回來｜第一次補錄｜1",
            "firstCaption｜字幕上身｜第一次做字幕｜1",
            "firstTidy｜一鍵收工｜第一次用一鍵整理｜1",
            "firstExport｜出片｜第一次把成品存進照片｜1",
            "tenExports｜十支成品｜存了 10 支成品｜10",
            "longTake｜一鏡到底｜一口氣錄完一段超過 1 分鐘｜1"
        ])
    }

    func testTracksAndOnceListCoverEverything() {
        XCTAssertEqual(AchievementTrack.all.map { $0.achievements.map(\.id) }, [
            ["firstRecording", "tenRecordings", "fiftyRecordings"], ["days7", "days30"], ["firstExport", "tenExports"]
        ])
        XCTAssertEqual(AchievementTrack.once.map(\.id), ["firstCut", "firstPatch", "firstCaption", "firstTidy", "longTake"])
        XCTAssertEqual(AchievementTrack.all.map { $0.unit.word(2) }, ["段", "天", "次"])
        for track in AchievementTrack.all {
            XCTAssertEqual(Set(track.achievements.map(\.unit)), [track.unit], track.title)
        }
    }

    // MARK: - 下一個

    private func next(recording: Int = 0, export: Int = 0, days: Int = 0, unlocked: [String] = []) -> AchievementNext {
        let counts: [String: Int] = ["recording": recording, "export": export]
        return AchievementRules.next(counts: counts, dayCount: days, unlocked: Set(unlocked))
    }

    func testNextForNewUserIsTheSmallestGoal() {
        XCTAssertEqual(next(), .counting(achievement("days7"), value: 0), "都是 0 時挑還差最少的")
    }

    func testNextPicksHighestShare() {
        // 10 段到了 9 成，7 天只到 7 成；23／50 再多段也沒有 5／7 近。
        XCTAssertEqual(next(recording: 9, days: 5), .counting(achievement("tenRecordings"), value: 9))
        XCTAssertEqual(next(recording: 23, export: 4, days: 5, unlocked: ["firstRecording", "tenRecordings", "firstExport"]),
                       .counting(achievement("days7"), value: 5))
    }

    func testNextTieTakesTheFewestLeft() {
        // 25／50、15／30 都是一半：天數還差 15，段數還差 25。
        XCTAssertEqual(next(recording: 25, days: 15, unlocked: ["tenRecordings", "days7", "tenExports"]),
                       .counting(achievement("days30"), value: 15))
        // 5／10 對 5／10，差的也一樣：照清單順序。
        XCTAssertEqual(next(recording: 5, export: 5), .counting(achievement("tenRecordings"), value: 5))
    }

    func testNextFallsBackToOnceThenAllDone() {
        let counting: [String] = Achievement.all.filter(\.isCumulative).map(\.id)
        XCTAssertEqual(next(unlocked: counting + ["firstRecording", "firstCut"]), .once(achievement("firstPatch")))
        let butSecret: [String] = Achievement.all.filter { !$0.secret }.map(\.id)
        XCTAssertEqual(next(unlocked: butSecret), .once(achievement("longTake")), "秘密的只有剩它一個時才輪到")
        XCTAssertEqual(next(unlocked: Achievement.all.map(\.id)), .allDone)
    }

    func testNextFollowsTheStore() {
        let store = AchievementStore(defaults: defaults)
        XCTAssertEqual(store.next, .counting(achievement("days7"), value: 0))
        for _ in 0..<3 { store.record(.recording, on: day(2026, 12, 13)) }
        XCTAssertEqual(store.next, .counting(achievement("tenRecordings"), value: 3))
        for _ in 0..<7 { store.record(.recording, on: day(2026, 12, 13)) }
        XCTAssertEqual(store.next, .counting(achievement("fiftyRecordings"), value: 10), "拿到了就換下一個")
    }

    func testRemainingNeverGoesBelowZero() {
        XCTAssertEqual(AchievementRules.remaining(value: 5, goal: 7), 2)
        XCTAssertEqual(AchievementRules.remaining(value: 7, goal: 7), 0)
        XCTAssertEqual(AchievementRules.remaining(value: 9, goal: 7), 0)
    }

    func testProgressOnlyForCumulativeLockedVisible() {
        let store = AchievementStore(defaults: defaults)
        XCTAssertEqual(store.progress(achievement("tenRecordings")), 0)
        XCTAssertNil(store.progress(achievement("firstCut")), "一次就拿到的沒有進度")
        XCTAssertNil(store.progress(achievement("longTake")), "秘密的不說進度")
        for _ in 0..<3 { store.record(.recording) }
        XCTAssertEqual(store.progress(achievement("tenRecordings")), 3)
        XCTAssertNil(store.progress(achievement("firstRecording")), "拿到了就沒有進度")
    }

    // MARK: - 進度線

    /// 375 寬的手機，卡片裡剩 311。
    private func plan(_ goals: [Int], _ value: Int, width: CGFloat = 311) -> AchievementTrackPlan {
        AchievementTrackPlan(width: width, goals: goals, value: value)
    }

    func testPlayheadMovesForwardAndNeverTouchesANode() {
        for width: CGFloat in [256, 311, 338, 366] {
            for goals in [[1, 10, 50], [7, 30], [1, 10]] {
                var before: CGFloat = -1
                for value in 0...60 {
                    let made = plan(goals, value, width: width)
                    XCTAssertGreaterThanOrEqual(made.playhead, before, "\(goals) \(value) 往回走了")
                    XCTAssertLessThanOrEqual(made.playhead, width)
                    for node in made.nodes {
                        XCTAssertGreaterThanOrEqual(abs(made.playhead - node), AchievementTrackPlan.clearance - 0.01,
                                                    "\(goals) \(value) 壓到圓圈")
                    }
                    before = made.playhead
                }
            }
        }
    }

    func testPlayheadSitsBetweenTheRightNodes() {
        let empty = plan([1, 10, 50], 0)
        XCTAssertLessThan(empty.playhead, empty.nodes[0], "一段都沒錄，在第一個圓圈前面")
        let some = plan([1, 10, 50], 23)
        XCTAssertGreaterThan(some.playhead, some.nodes[1])
        XCTAssertLessThan(some.playhead, some.nodes[2])
        let done = plan([1, 10, 50], 132)
        XCTAssertGreaterThan(done.playhead, done.nodes[2], "全拿到了，在最後一個後面")
        XCTAssertEqual(plan([7, 30], 0).playhead, 0, "第一個目標不是 1，從最左邊開始走")
        XCTAssertLessThan(plan([7, 30], 6).playhead, plan([7, 30], 6).nodes[0])
    }

    func testNodesFitWithoutOverlapping() {
        for goals in [[1, 10, 50], [7, 30], [1, 10]] {
            for width: CGFloat in [256, 311, 366] {
                let made = plan(goals, 0, width: width)
                XCTAssertGreaterThanOrEqual(made.nodeWidth, 44)
                XCTAssertGreaterThanOrEqual(made.nodes[0] - made.nodeWidth / 2, -0.01)
                XCTAssertLessThanOrEqual(made.nodes[goals.count - 1] + made.nodeWidth / 2, width + 0.01)
                for index in 1..<goals.count {
                    XCTAssertGreaterThanOrEqual(made.nodes[index] - made.nodes[index - 1], made.nodeWidth - 0.01)
                }
            }
        }
    }

    // MARK: - 郵票的小孔

    func testHolesGoClockwiseFromTopLeft() {
        let wide: [CGPoint] = StampEdge.holes(CGSize(width: 180, height: 124))
        XCTAssertEqual(wide.count, 70)
        XCTAssertEqual(wide[0].x, 3.2, accuracy: 0.01)
        XCTAssertEqual(wide[0].y, 3.2, accuracy: 0.01)
        XCTAssertEqual(wide[1].y, 3.2, accuracy: 0.01, "先往右")
        XCTAssertGreaterThan(wide[1].x, wide[0].x)
        XCTAssertEqual(StampEdge.holes(CGSize(width: 120, height: 148)).count, 62)
    }

    func testLitHolesFollowProgress() {
        XCTAssertEqual(StampEdge.lit(total: 70, value: 0, goal: 7), 0)
        XCTAssertEqual(StampEdge.lit(total: 70, value: 5, goal: 7), 50)
        XCTAssertEqual(StampEdge.lit(total: 62, value: 1, goal: 1000), 1, "開始了至少亮一顆")
        XCTAssertEqual(StampEdge.lit(total: 62, value: 999, goal: 1000), 61, "還沒拿到就不會全亮")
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
        XCTAssertEqual(AchievementText.bannerTitle(store.banner), "拿到 2 張新郵票")
        XCTAssertEqual(AchievementText.bannerTitle([achievement("firstCut")]), "拿到新郵票：第一刀")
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
        XCTAssertEqual(store.progress(achievement("days30")), 7)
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

    func testProgressWords() {
        XCTAssertEqual(AchievementText.progress(5, of: achievement("days7")), "5／7 天，還差 2 天")
        XCTAssertEqual(AchievementText.progress(4, of: achievement("tenExports")), "4／10 次，還差 6 次", "存進照片算次數，不寫支")
        XCTAssertEqual(AchievementText.progress(4, of: achievement("tenRecordings")), "4／10 段，還差 6 段")
        XCTAssertEqual(AchievementText.spokenProgress(4, of: achievement("tenRecordings")), "已經 4 段，還差 6 段")
        XCTAssertEqual(AchievementText.spokenProgress(9, of: achievement("tenExports")), "已經 9 次，還差 1 次")
        XCTAssertEqual(AchievementText.reward(achievement("days7")), "就拿到「熟面孔」：有錄影的日子，加起來 7 天")
        XCTAssertEqual(AchievementText.spoken(achievement("days7"), date: nil, progress: 5),
                       "熟面孔，還沒拿到，有錄影的日子，加起來 7 天，已經 5 天，還差 2 天")
        XCTAssertEqual(AchievementText.spoken(achievement("longTake"), date: nil, progress: nil), "秘密郵票，還沒拿到")
        XCTAssertEqual(AchievementText.otherTotals(days: 41, exports: 25), "有錄影的日子 41 天，存進照片 25 次")
    }

    func testDayKeysOnCells() {
        XCTAssertEqual(AchievementText.shortDay(key: "2026-12-05"), "12/5")
        XCTAssertEqual(AchievementText.shortDay(key: "壞掉的"), "壞掉的")
        XCTAssertEqual(AchievementText.spokenDays(["2026-12-13", "2027-01-02"]), "12 月 13 日、1 月 2 日")
        XCTAssertEqual(AchievementText.year(day(2026, 12, 13)), "2026")
    }
}
