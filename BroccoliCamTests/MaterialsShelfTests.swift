import XCTest
@testable import BroccoliCam

/// 素材頁：規格字、時長字、日期分區、排序、篩選、同步狀態、儲存空間那一條。
final class MaterialsShelfTests: XCTestCase {
    private var calendar: Calendar = {
        var made = Calendar(identifier: .gregorian)
        made.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        return made
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? Date()
    }

    private func project(_ at: Date, bytes: Int64 = 100, duration: Double? = nil) -> MaterialsTile {
        MaterialsTile(kind: .project(UUID()), date: at, bytes: bytes, duration: duration)
    }

    private func file(_ name: String, _ at: Date, bytes: Int64 = 100, duration: Double? = nil,
                      uploaded: Bool = true) -> MaterialsTile {
        let item = MaterialsFolder.Item(url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, date: at,
                                        size: bytes, isRemote: false, isUploaded: uploaded)
        return MaterialsTile(kind: .file(item), date: at, bytes: bytes, duration: duration)
    }

    // MARK: - 字

    func testSpecText() {
        XCTAssertEqual(MaterialsShelf.specText(width: 1080, height: 1920), "1080p · 9:16")
        XCTAssertEqual(MaterialsShelf.specText(width: 2160, height: 3840, fps: 59.94), "4K 60P · 9:16")
        XCTAssertEqual(MaterialsShelf.specText(width: 1920, height: 1080, fps: 30), "1080p 30P · 16:9")
        XCTAssertEqual(MaterialsShelf.specText(width: 720, height: 720, fps: 0), "720p · 1:1")
        XCTAssertEqual(MaterialsShelf.ratioLabel(width: 1000, height: 700), "10:7")
        XCTAssertEqual(MaterialsShelf.ratioLabel(width: 1080, height: 1350), "4:5")
        XCTAssertEqual(MaterialsShelf.ratioLabel(width: 0, height: 700), "—")
    }

    func testDurationText() {
        XCTAssertEqual(MaterialsShelf.durationText(72), "01:12")
        XCTAssertEqual(MaterialsShelf.durationText(8.4), "00:08")
        XCTAssertEqual(MaterialsShelf.durationText(3725), "1:02:05")
        XCTAssertEqual(MaterialsShelf.durationText(0), "00:00")
        XCTAssertEqual(MaterialsShelf.durationText(.nan), "00:00")
    }

    func testDayTitle() {
        let now = date(2026, 12, 13, 9)
        XCTAssertEqual(MaterialsShelf.dayTitle(date(2026, 12, 13, 1), now: now, calendar: calendar), "今天")
        XCTAssertEqual(MaterialsShelf.dayTitle(date(2026, 12, 12, 23), now: now, calendar: calendar), "昨天")
        XCTAssertEqual(MaterialsShelf.dayTitle(date(2026, 12, 10), now: now, calendar: calendar), "12 月 10 日")
        XCTAssertEqual(MaterialsShelf.dayTitle(date(2025, 12, 10), now: now, calendar: calendar), "2025 年 12 月 10 日")
    }

    // MARK: - 分區、排序

    func testSectionsGroupByDayNewestFirst() {
        let now = date(2026, 12, 13, 20)
        let tiles = [
            file("a.mov", date(2026, 12, 10)),
            project(date(2026, 12, 13, 8)),
            file("b.mov", date(2026, 12, 13, 18)),
            project(date(2026, 12, 12))
        ]
        let sections = MaterialsShelf.sections(tiles, sort: .recent, now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.title), ["今天", "昨天", "12 月 10 日"])
        XCTAssertEqual(sections.map(\.tiles.count), [2, 1, 1])
        XCTAssertEqual(sections[0].tiles.first?.file?.name, "b.mov")
        XCTAssertEqual(Set(sections.map(\.id)).count, 3)
    }

    func testSectionsWithoutDatesWhenSortedBySize() {
        let tiles = [file("a.mov", date(2026, 12, 10), bytes: 5), file("b.mov", date(2026, 12, 13), bytes: 9)]
        let sections = MaterialsShelf.sections(tiles, sort: .size, now: date(2026, 12, 13), calendar: calendar)
        XCTAssertEqual(sections.count, 1)
        XCTAssertNil(sections[0].title)
        XCTAssertEqual(sections[0].tiles.map { $0.file?.name }, ["b.mov", "a.mov"])
        XCTAssertTrue(MaterialsShelf.sections([], sort: .recent).isEmpty)
    }

    func testSortByLengthPutsUnknownLast() {
        let tiles = [
            file("short.mov", date(2026, 12, 13), duration: 10),
            file("unknown.mov", date(2026, 12, 13)),
            file("long.mov", date(2026, 12, 12), duration: 90)
        ]
        let names = MaterialsShelf.sorted(tiles, by: .length).map { $0.file?.name }
        XCTAssertEqual(names, ["long.mov", "short.mov", "unknown.mov"])
    }

    func testSortBySizeTiesNewestFirst() {
        let tiles = [file("old.mov", date(2026, 12, 1), bytes: 7), file("new.mov", date(2026, 12, 2), bytes: 7)]
        XCTAssertEqual(MaterialsShelf.sorted(tiles, by: .size).map { $0.file?.name }, ["new.mov", "old.mov"])
    }

    // MARK: - 篩選、收藏

    func testFilterAndFavorites() {
        let editing = project(date(2026, 12, 13))
        let finished = file("a.mov", date(2026, 12, 13))
        let tiles = [editing, finished]
        XCTAssertEqual(MaterialsShelf.visible(tiles, filter: .all, favoritesOnly: false, favorites: []).count, 2)
        XCTAssertEqual(MaterialsShelf.visible(tiles, filter: .editing, favoritesOnly: false, favorites: []), [editing])
        XCTAssertEqual(MaterialsShelf.visible(tiles, filter: .finished, favoritesOnly: false, favorites: []), [finished])
        let liked: Set<String> = [finished.favoriteKey]
        XCTAssertEqual(MaterialsShelf.visible(tiles, filter: .all, favoritesOnly: true, favorites: liked), [finished])
        XCTAssertTrue(MaterialsShelf.visible(tiles, filter: .editing, favoritesOnly: true, favorites: liked).isEmpty)
        XCTAssertEqual(finished.favoriteKey, "file:a.mov")
        XCTAssertTrue(editing.favoriteKey.hasPrefix("project:"))
        XCTAssertTrue(editing.isEditing)
        XCTAssertFalse(finished.isEditing)
    }

    func testFavoritesRoundTrip() {
        let suite = "MaterialsShelfTests"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("沒有 UserDefaults") }
        defaults.removePersistentDomain(forName: suite)
        MaterialsFavorites.save(["file:b.mov", "project:1"], to: defaults)
        XCTAssertEqual(MaterialsFavorites.load(defaults), ["file:b.mov", "project:1"])
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: - 同步狀態、空間

    func testSyncState() {
        let cloud = MaterialsFolder.Place(url: URL(fileURLWithPath: "/tmp/cloud"), isCloud: true)
        let local = MaterialsFolder.Place(url: URL(fileURLWithPath: "/tmp/local"), isCloud: false)
        let done = file("a.mov", date(2026, 12, 13)).file!
        let pending = file("b.mov", date(2026, 12, 13), uploaded: false).file!
        XCTAssertEqual(MaterialsShelf.syncState(isOn: false, place: cloud, files: [pending]), .off)
        XCTAssertEqual(MaterialsShelf.syncState(isOn: true, place: nil, files: []), .checking)
        XCTAssertEqual(MaterialsShelf.syncState(isOn: true, place: local, files: [pending]), .localOnly)
        XCTAssertEqual(MaterialsShelf.syncState(isOn: true, place: cloud, files: [done, pending]), .uploading)
        XCTAssertEqual(MaterialsShelf.syncState(isOn: true, place: cloud, files: [done]), .synced)
        XCTAssertEqual(MaterialsShelf.syncState(isOn: true, place: cloud, files: []), .synced)
        XCTAssertEqual(MaterialsSyncState.synced.title, "已同步")
        XCTAssertEqual(MaterialsSyncState.uploading.title, "上傳中")
        XCTAssertEqual(MaterialsSyncState.localOnly.title, "只在這支手機")
        XCTAssertEqual(MaterialsSyncState.off.title, "沒有另存")
    }

    /// 「成品另存一份」沒動過是關的；自己開過、關過就照選的。
    func testKeepingACopyIsOffUntilTurnedOn() throws {
        let suite = "materials-keep-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(MaterialsFolder.isOn(in: defaults))
        defaults.set(true, forKey: "iCloudMaterials")
        XCTAssertTrue(MaterialsFolder.isOn(in: defaults))
        defaults.set(false, forKey: "iCloudMaterials")
        XCTAssertFalse(MaterialsFolder.isOn(in: defaults))
    }

    /// 開 iCloud 之後，以前存在手機裡的成品還要看得到；兩邊同名只留 iCloud 那支。
    func testCloudAndLocalFilesAreListedTogether() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("materials-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let cloud = MaterialsFolder.Place(url: root.appendingPathComponent("cloud", isDirectory: true), isCloud: true)
        let local = MaterialsFolder.Place(url: root.appendingPathComponent("local", isDirectory: true), isCloud: false)
        for place in [cloud, local] {
            try files.createDirectory(at: place.url, withIntermediateDirectories: true)
        }
        for name in ["new.mov", "both.mov", "note.txt"] {
            try Data("c".utf8).write(to: cloud.url.appendingPathComponent(name))
        }
        for name in ["old.mov", "both.mov"] {
            try Data("local".utf8).write(to: local.url.appendingPathComponent(name))
        }

        let all = MaterialsFolder.merged(cloud: MaterialsFolder.scan(cloud), local: MaterialsFolder.scan(local))
        XCTAssertEqual(all.map(\.name).sorted(), ["both.mov", "new.mov", "old.mov"])
        XCTAssertEqual(all.first { $0.name == "both.mov" }?.isCloud, true)
        XCTAssertEqual(all.first { $0.name == "new.mov" }?.isCloud, true)
        XCTAssertEqual(all.first { $0.name == "old.mov" }?.isCloud, false)
        XCTAssertEqual(all.first { $0.name == "old.mov" }?.size, 5)
        XCTAssertTrue(all.allSatisfy { !$0.isRemote && $0.isUploaded })
    }

    /// 還沒下載的 iCloud 檔案叫「.原檔名.icloud」：顯示原檔名，標成還沒下載。
    func testUndownloadedCloudFileKeepsItsName() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("materials-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent(".a.mov.icloud"))
        let found = MaterialsFolder.scan(MaterialsFolder.Place(url: root, isCloud: true))
        XCTAssertEqual(found.map(\.name), ["a.mov"])
        XCTAssertEqual(found.first?.url.lastPathComponent, "a.mov")
        XCTAssertEqual(found.first?.isRemote, true)
        XCTAssertTrue(MaterialsFolder.scan(MaterialsFolder.Place(url: root.appendingPathComponent("沒有"), isCloud: false)).isEmpty)
    }

    func testUsedFraction() {
        XCTAssertEqual(MaterialsShelf.usedFraction(used: 0, available: 100), 0)
        XCTAssertEqual(MaterialsShelf.usedFraction(used: 100, available: nil), 0)
        XCTAssertEqual(MaterialsShelf.usedFraction(used: 25, available: 75), 0.25, accuracy: 1e-9)
        XCTAssertEqual(MaterialsShelf.usedFraction(used: 10, available: -5), 1, accuracy: 1e-9)
    }
}
