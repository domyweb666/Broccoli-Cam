import XCTest
@testable import BroccoliCam

/// 更新提示：版本比較、讀 App Store 的回應、一天查一次、同一版提示一次、什麼時候顯示新功能、等著顯示的順序。都不連網。
final class UpdateNoticeTests: XCTestCase {
    private let suite = "UpdateNoticeTests"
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

    /// 假的 App Store：記被問了幾次，回固定的內容；data 是 nil 就當沒網路。
    private final class FakeStore: @unchecked Sendable {
        var calls = 0
        var data: Data?

        init(_ json: String?) {
            data = json.map { Data($0.utf8) }
        }

        func answer() throws -> Data {
            calls += 1
            guard let data else { throw URLError(.notConnectedToInternet) }
            return data
        }
    }

    private var records: UpdateNoticeRecords {
        UpdateNoticeRecords(defaults: defaults, prefix: "test")
    }

    private var taipei: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        return calendar
    }

    /// 12 月的某一天某個鐘頭（台灣時間）。
    private func december(_ day: Int, hour: Int) -> Date {
        taipei.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? Date()
    }

    private func logic(version: String = "1.0", notes: [String: [String]] = [:], usedBefore: Bool = false,
                       store: FakeStore = FakeStore(nil), now: Date = Date()) -> UpdateNoticeLogic {
        let config = UpdateNoticeConfig(bundleID: "org.example.app", country: "tw", appName: "測試", keyPrefix: "test",
                                        currentVersion: version, whatsNew: notes, isExistingUser: { usedBefore })
        return UpdateNoticeLogic(config: config, records: records, calendar: taipei, now: { now },
                                 load: { _ in try store.answer() })
    }

    private func json(_ version: String) -> String {
        """
        {"resultCount":1,"results":[{"version":"\(version)","trackId":123,
        "trackViewUrl":"https://apps.apple.com/tw/app/x/id123?uo=4"}]}
        """
    }

    private func release(_ text: String) throws -> UpdateNoticeRelease? {
        try UpdateNoticeLookup.release(from: Data(text.utf8), country: "tw")
    }

    // MARK: - 版本比較

    func testVersionsCompareByNumber() {
        XCTAssertTrue(UpdateNoticeVersion.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(UpdateNoticeVersion.isNewer("1.2.1", than: "1.2"))
        XCTAssertTrue(UpdateNoticeVersion.isNewer("2.0", than: "1.99"))
        XCTAssertFalse(UpdateNoticeVersion.isNewer("1.9", than: "1.10"))
        XCTAssertFalse(UpdateNoticeVersion.isNewer("1.0", than: "1.0"))
        XCTAssertEqual(UpdateNoticeVersion.compare("1.2", "1.2.0"), .orderedSame)
        XCTAssertEqual(UpdateNoticeVersion.compare("1.2", "1.2.1"), .orderedAscending)
    }

    func testNonNumericVersionsCannotCompare() {
        for bad in ["1.2b", "1.x", "", "1.", "1..2", "v1.2", "1.+2", "1.-2", "1.2 "] {
            XCTAssertNil(UpdateNoticeVersion.compare(bad, "1.0"), bad)
            XCTAssertNil(UpdateNoticeVersion.compare("1.0", bad), bad)
            XCTAssertFalse(UpdateNoticeVersion.isNewer(bad, than: "1.0"), bad)
        }
    }

    func testNextVersionIsNewer() {
        XCTAssertEqual(UpdateNoticeVersion.next(after: "1.0"), "1.1")
        XCTAssertEqual(UpdateNoticeVersion.next(after: "1.0.9"), "1.0.10")
    }

    // MARK: - App Store 的回應

    func testRequestAddress() {
        let request = UpdateNoticeLookup.request(bundleID: "org.domyweb.broccolicam", country: "tw")
        XCTAssertEqual(request?.url?.absoluteString,
                       "https://itunes.apple.com/lookup?bundleId=org.domyweb.broccolicam&country=tw")
        XCTAssertEqual(request?.timeoutInterval, 10)
    }

    func testReadsVersionAndPage() throws {
        let found = try release(json("1.3.0"))
        XCTAssertEqual(found?.version, "1.3.0")
        XCTAssertEqual(found?.url.absoluteString, "https://apps.apple.com/tw/app/x/id123?uo=4")
    }

    func testPageFallsBackToTrackID() throws {
        let found = try release(#"{"resultCount":1,"results":[{"version":"1.1","trackId":6700000001}]}"#)
        XCTAssertEqual(found?.url.absoluteString, "https://apps.apple.com/tw/app/id6700000001")
        XCTAssertNil(try release(#"{"resultCount":1,"results":[{"version":"1.1"}]}"#), "沒有頁面可以開就不提示")
    }

    func testNotOnStoreYet() throws {
        XCTAssertNil(try release(#"{"resultCount":0,"results":[]}"#))
    }

    func testBrokenAnswersThrow() {
        for bad in ["", "<html></html>", "{}", #"{"resultCount":1,"results":[{"trackId":1}]}"#] {
            XCTAssertThrowsError(try release(bad), bad)
        }
    }

    // MARK: - 什麼時候查

    @MainActor
    func testChecksOncePerDay() async {
        let store = FakeStore(json("1.1"))
        await logic(store: store, now: december(20, hour: 1)).check()
        await logic(store: store, now: december(20, hour: 23)).check()
        XCTAssertEqual(store.calls, 1)
        // 只隔兩個鐘頭，但已經是隔天
        await logic(store: store, now: december(21, hour: 1)).check()
        XCTAssertEqual(store.calls, 2)
    }

    @MainActor
    func testFailureCountsAsChecked() async {
        for broken in [FakeStore(nil), FakeStore("壞掉的回應")] {
            records.clear()
            await logic(store: broken, now: december(20, hour: 9)).check()
            let later = logic(store: broken, now: december(20, hour: 10))
            await later.check()
            XCTAssertEqual(broken.calls, 1)
            XCTAssertNil(later.releaseToPrompt())
        }
    }

    @MainActor
    func testDoesNotCheckWhenSwitchedOff() async {
        let store = FakeStore(json("1.1"))
        let one = logic(store: store)
        XCTAssertTrue(one.records.isEnabled, "預設是開的")
        one.records.isEnabled = false
        await one.check()
        XCTAssertEqual(store.calls, 0)
        XCTAssertNil(one.records.lastCheck)
    }

    // MARK: - 新版本提示

    @MainActor
    func testPromptsOncePerVersion() async throws {
        let first = logic(store: FakeStore(json("1.1")), now: december(20, hour: 9))
        await first.check()
        let found = try XCTUnwrap(first.releaseToPrompt())
        XCTAssertEqual(found.version, "1.1")
        // 還沒看過，同一天重開不用再查也還在
        XCTAssertEqual(logic().releaseToPrompt(), found)
        first.didPrompt(found)
        XCTAssertNil(first.releaseToPrompt())

        let same = logic(store: FakeStore(json("1.1")), now: december(21, hour: 9))
        await same.check()
        XCTAssertNil(same.releaseToPrompt(), "同一版又提示了")

        let newer = logic(store: FakeStore(json("1.2")), now: december(22, hour: 9))
        await newer.check()
        XCTAssertEqual(newer.releaseToPrompt()?.version, "1.2")
        XCTAssertNil(logic(version: "1.2").releaseToPrompt(), "已經更新了還在提示")
    }

    @MainActor
    func testNoPromptWhenNotNewer() async {
        for version in ["1.0", "1.0.0", "0.9", "1.1-beta"] {
            records.clear()
            let one = logic(store: FakeStore(json(version)))
            await one.check()
            XCTAssertNil(one.releaseToPrompt(), version)
        }
    }

    // MARK: - 新功能

    func testFreshInstallShowsNothing() {
        let notes = ["1.1": ["一條"]]
        XCTAssertNil(logic(version: "1.1", notes: notes).whatsNewAtLaunch())
        XCTAssertEqual(records.lastOpenedVersion, "1.1")
        XCTAssertNil(logic(version: "1.1", notes: notes, usedBefore: true).whatsNewAtLaunch(), "第二次打開又顯示了")
    }

    func testUpdateShowsUntilSeen() {
        records.lastOpenedVersion = "1.9"
        let one = logic(version: "1.10", notes: ["1.10": [" 一條 ", " "]])
        XCTAssertEqual(one.whatsNewAtLaunch(), UpdateNoticeNotes(version: "1.10", lines: ["一條"]))
        XCTAssertNotNil(one.whatsNewAtLaunch(), "還沒看完，下次打開應該還在")
        one.didSeeWhatsNew()
        XCTAssertNil(one.whatsNewAtLaunch())
        XCTAssertEqual(records.lastOpenedVersion, "1.10")
    }

    func testVersionWithoutNotesShowsNothing() {
        let cases: [[String: [String]]] = [[:], ["1.1": []], ["1.1": ["", " "]], ["1.0": ["舊的"]]]
        for notes in cases {
            records.lastOpenedVersion = "1.0"
            XCTAssertNil(logic(version: "1.1", notes: notes).whatsNewAtLaunch())
            XCTAssertEqual(records.lastOpenedVersion, "1.1")
        }
    }

    func testExistingUserWithoutRecordSeesNotes() {
        let one = logic(version: "1.1", notes: ["1.1.0": ["一條"]], usedBefore: true)
        XCTAssertEqual(one.whatsNewAtLaunch()?.lines, ["一條"])
    }

    // MARK: - 等著顯示的

    @MainActor
    func testWhatsNewComesBeforeUpdate() async throws {
        records.lastOpenedVersion = "1.0"
        let center = UpdateNoticeCenter(logic: logic(version: "1.1", notes: ["1.1": ["一條"]],
                                                     store: FakeStore(json("1.2"))))
        center.readRecords()
        await center.checkStore()
        let first = try XCTUnwrap(center.waiting)
        XCTAssertEqual(first, .whatsNew(UpdateNoticeNotes(version: "1.1", lines: ["一條"])))
        center.finish(first)
        let second = try XCTUnwrap(center.waiting)
        guard case .update(let release) = second else {
            return XCTFail("看完新功能沒有換成新版本")
        }
        XCTAssertEqual(release.version, "1.2")
        center.finish(second)
        XCTAssertNil(center.waiting)
        XCTAssertEqual(records.promptedVersion, "1.2")
    }

    @MainActor
    func testSwitchHidesUpdateButNotWhatsNew() async throws {
        records.lastOpenedVersion = "1.0"
        let center = UpdateNoticeCenter(logic: logic(version: "1.1", notes: ["1.1": ["一條"]],
                                                     store: FakeStore(json("1.2"))))
        center.readRecords()
        await center.checkStore()
        center.isEnabled = false
        XCTAssertFalse(records.isEnabled)
        let first = try XCTUnwrap(center.waiting, "新功能頁不受開關影響")
        center.finish(first)
        XCTAssertNil(center.waiting, "關掉之後還在跳新版本")
    }

    @MainActor
    func testSimulationLeavesNoRecords() {
        let center = UpdateNoticeCenter(logic: logic(version: "1.0"))
        center.simulateUpdate()
        guard case .update(let release)? = center.simulated else {
            return XCTFail("沒有模擬出新版本")
        }
        XCTAssertEqual(release.version, "1.1")
        center.simulateWhatsNew()
        XCTAssertEqual(center.simulated, .whatsNew(UpdateNoticeNotes(version: "1.0", lines: UpdateNoticeText.sampleLines)))
        center.endSimulation()
        XCTAssertNil(center.simulated)
        XCTAssertNil(center.waiting, "模擬的跑到首頁去了")
        XCTAssertNil(records.promptedVersion)
        XCTAssertNil(records.lastOpenedVersion)
    }

    func testClearKeepsTheSwitch() {
        records.isEnabled = false
        records.lastCheck = Date()
        records.promptedVersion = "1.1"
        records.lastOpenedVersion = "1.0"
        records.clear()
        XCTAssertNil(records.lastCheck)
        XCTAssertNil(records.promptedVersion)
        XCTAssertNil(records.lastOpenedVersion)
        XCTAssertFalse(records.isEnabled)
    }

    // MARK: - 這款 App 的設定

    /// WhatsNew.swift 的版本號要比得了，也不能重複，不然那一版的新功能不會出現。
    func testWhatsNewFileIsUsable() {
        let versions = WhatsNew.notes.map(\.key)
        XCTAssertEqual(Set(versions).count, versions.count, "同一個版本號寫了兩次")
        for version in versions {
            XCTAssertNotNil(UpdateNoticeVersion.compare(version, "1.0"), "版本號只能寫數字和點：\(version)")
        }
    }

    func testBundleIDMatchesApp() {
        XCTAssertEqual(UpdateNoticeSetup.config.bundleID, Bundle.main.bundleIdentifier)
        XCTAssertFalse(UpdateNoticeSetup.config.currentVersion.isEmpty)
    }
}
