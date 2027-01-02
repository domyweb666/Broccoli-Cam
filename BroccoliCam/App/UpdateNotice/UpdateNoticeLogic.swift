import Foundation
import os

/// 存在 UserDefaults 的紀錄
struct UpdateNoticeRecords {
    let defaults: UserDefaults
    let prefix: String

    /// 設定頁的「產品更新」，預設開
    var isEnabled: Bool {
        get { (defaults.object(forKey: key("enabled")) as? Bool) ?? true }
        nonmutating set { defaults.set(newValue, forKey: key("enabled")) }
    }

    /// 上次查 App Store 的時間，成功或失敗都算
    var lastCheck: Date? {
        get { defaults.object(forKey: key("lastCheck")) as? Date }
        nonmutating set { defaults.set(newValue, forKey: key("lastCheck")) }
    }

    /// 已經提示過的最新版本
    var promptedVersion: String? {
        get { defaults.string(forKey: key("promptedVersion")) }
        nonmutating set { defaults.set(newValue, forKey: key("promptedVersion")) }
    }

    /// 上次打開時的版本
    var lastOpenedVersion: String? {
        get { defaults.string(forKey: key("lastOpenedVersion")) }
        nonmutating set { defaults.set(newValue, forKey: key("lastOpenedVersion")) }
    }

    /// 上次查到的那一版。查到了但使用者一直在錄影、沒看到卡片，同一天重開不用再查也還能提示
    var found: UpdateNoticeRelease? {
        get {
            guard let version = defaults.string(forKey: key("foundVersion")),
                  let text = defaults.string(forKey: key("foundURL")),
                  let url = URL(string: text) else {
                return nil
            }
            return UpdateNoticeRelease(version: version, url: url)
        }
        nonmutating set {
            defaults.set(newValue?.version, forKey: key("foundVersion"))
            defaults.set(newValue?.url.absoluteString, forKey: key("foundURL"))
        }
    }

    /// 清掉紀錄，「產品更新」開關不動
    func clear() {
        lastCheck = nil
        promptedVersion = nil
        lastOpenedVersion = nil
        found = nil
    }

    private func key(_ name: String) -> String {
        "\(prefix).\(name)"
    }
}

/// 什麼時候查、什麼時候提示。不碰畫面；時鐘、UserDefaults、連網都可以換掉，單元測試不連網
struct UpdateNoticeLogic {
    let config: UpdateNoticeConfig
    let records: UpdateNoticeRecords
    var calendar: Calendar = .autoupdatingCurrent
    var now: () -> Date = { Date() }
    var load: @Sendable (URLRequest) async throws -> Data = { try await UpdateNoticeLookup.load($0) }

    private static let log = Logger(subsystem: "UpdateNotice", category: "UpdateNotice")

    // MARK: - 新功能

    /// App 打開時問一次：這次要不要顯示新功能頁。不用顯示就直接記下目前版本
    func whatsNewAtLaunch() -> UpdateNoticeNotes? {
        let isUpdated: Bool
        if let last = records.lastOpenedVersion {
            isUpdated = UpdateNoticeVersion.isNewer(config.currentVersion, than: last)
        } else {
            // 沒有紀錄：全新安裝，或是從還沒有這個模組的版本更新上來
            isUpdated = config.isExistingUser()
        }
        guard isUpdated, let notes = config.notes(for: config.currentVersion) else {
            didSeeWhatsNew()
            return nil
        }
        return notes
    }

    /// 使用者看完關掉了
    func didSeeWhatsNew() {
        records.lastOpenedVersion = config.currentVersion
    }

    // MARK: - 新版本

    /// 查到過、比目前版本新、還沒提示過的那一版
    func releaseToPrompt() -> UpdateNoticeRelease? {
        guard let found = records.found,
              UpdateNoticeVersion.isNewer(found.version, than: config.currentVersion) else {
            return nil
        }
        if let prompted = records.promptedVersion,
           !UpdateNoticeVersion.isNewer(found.version, than: prompted) {
            return nil
        }
        return found
    }

    /// 使用者按了更新、之後再說或關閉
    func didPrompt(_ release: UpdateNoticeRelease) {
        records.promptedVersion = release.version
    }

    /// 開關開著、今天還沒查過才連網。失敗就安靜略過，今天不再試
    @MainActor
    func check() async {
        guard records.isEnabled else {
            Self.log.notice("產品更新關著，不查")
            return
        }
        if let last = records.lastCheck, calendar.isDate(last, inSameDayAs: now()) {
            Self.log.notice("今天查過了，不再查")
            return
        }
        guard let request = UpdateNoticeLookup.request(bundleID: config.bundleID, country: config.country) else {
            return
        }
        // 連網前就記，查到一半 App 被關掉也算查過
        records.lastCheck = now()
        do {
            let data = try await load(request)
            let release = try UpdateNoticeLookup.release(from: data, country: config.country)
            records.found = release
            let version: String = release?.version ?? "沒有"  // i18n: 紀錄
            Self.log.notice("查完了，App Store 版本：\(version, privacy: .public)")
        } catch {
            Self.log.notice("沒查到，今天不再試：\(error.localizedDescription, privacy: .public)")
        }
    }
}
