import Foundation

/// 成品另存的地方：iCloud Drive 的「河馬相機」資料夾。這支手機沒登入 iCloud、或 App 拿不到 iCloud 時，
/// 改存在 App 自己的文件夾（「檔案」App 的「我的 iPhone › 河馬相機 › 成品」看得到）。
/// iCloud 總開關（CloudSync.isEnabled）關著時一律存手機裡。
/// 存到 iCloud 之後，以前存在手機裡的成品不搬，素材頁兩邊一起列。
enum MaterialsFolder {
    static let containerID = "iCloud.org.domyweb.broccolicam"
    private static let queue = DispatchQueue(label: "org.domyweb.broccolicam.materials", qos: .utility)

    struct Place: Equatable {
        let url: URL
        let isCloud: Bool
    }

    struct Item: Identifiable, Equatable {
        let url: URL
        let name: String
        let date: Date
        let size: Int64
        /// 還在 iCloud 上、這支手機還沒下載。
        let isRemote: Bool
        /// 已經傳上 iCloud（不在 iCloud 的是 true，不用等）。
        var isUploaded = true
        /// 在 iCloud Drive 的資料夾裡（不是手機裡那個）。
        var isCloud = false

        var id: URL { url }
    }

    /// 「成品另存一份」沒動過時的值。預設關：影片很大，另存會吃使用者的 iCloud 空間（免費的只有 5GB），要的人自己開。
    static let isOnByDefault = false

    /// 素材頁選單裡的「成品另存一份」。
    static var isOn: Bool { isOn(in: .standard) }

    static func isOn(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: "iCloudMaterials") as? Bool) ?? isOnByDefault
    }

    /// 第一次會跟 iCloud 要資料夾，可能卡一下，不要在主執行緒叫。
    static func place() -> Place {
        let files = FileManager.default
        if CloudSync.isEnabled, let cloud = files.url(forUbiquityContainerIdentifier: containerID) {
            let folder = cloud.appendingPathComponent("Documents", isDirectory: true)
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                return Place(url: folder, isCloud: true)
            } catch {
                // 建不起來就用手機裡的。
            }
        }
        let local = localPlace
        try? files.createDirectory(at: local.url, withIntermediateDirectories: true)
        return local
    }

    /// 手機裡的那個資料夾（不一定已經建好）。
    private static var localPlace: Place {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return Place(url: documents.appendingPathComponent("成品", isDirectory: true), isCloud: false)  // i18n: 資料夾名，改了會找不到舊的
    }

    /// 另存一份。設定關著就不存（evenIfOff 給示範模式用，關著也存）。結果在主執行緒回呼：存到哪（沒存是 nil）。
    static func keep(_ source: URL, evenIfOff: Bool = false, then: @escaping (Place?) -> Void = { _ in }) {
        guard isOn || evenIfOff else {
            then(nil)
            return
        }
        queue.async {
            let spot = Self.place()
            let files = FileManager.default
            let ext: String = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            var target = spot.url.appendingPathComponent("\(fileStem(Date())).\(ext)")
            var index = 2
            while files.fileExists(atPath: target.path) {
                target = spot.url.appendingPathComponent("\(fileStem(Date())) \(index).\(ext)")
                index += 1
            }
            var result: Place? = spot
            do {
                try files.copyItem(at: source, to: target)
            } catch {
                result = nil
            }
            DispatchQueue.main.async { then(result) }
        }
    }

    /// 存過的成品，新的在前面。存在 iCloud 時，以前存在手機裡的也一起列。結果在主執行緒回呼。
    static func list(then: @escaping ([Item], Place) -> Void) {
        queue.async {
            let spot = Self.place()
            var items: [Item] = Self.scan(spot)
            if spot.isCloud {
                items = Self.merged(cloud: items, local: Self.scan(localPlace))
            }
            items.sort { $0.date > $1.date }
            DispatchQueue.main.async { then(items, spot) }
        }
    }

    /// 兩邊合在一起。同名的只留 iCloud 那支（自己把手機裡的複製上去時會同名），素材頁一個檔名一格。
    static func merged(cloud: [Item], local: [Item]) -> [Item] {
        let taken = Set(cloud.map(\.name))
        return cloud + local.filter { !taken.contains($0.name) }
    }

    /// 一個資料夾裡的影片。資料夾不在就是空的。
    static func scan(_ spot: Place) -> [Item] {
        let files = FileManager.default
        let names: [String] = (try? files.contentsOfDirectory(atPath: spot.url.path)) ?? []
        var items: [Item] = []
        for name in names {
            var shown = name
            var remote = false
            // 還沒下載的 iCloud 檔案叫「.原檔名.icloud」。
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                shown = String(name.dropFirst().dropLast(".icloud".count))
                remote = true
            }
            let lower = shown.lowercased()
            guard lower.hasSuffix(".mov") || lower.hasSuffix(".mp4") || lower.hasSuffix(".m4v") else { continue }
            let url = spot.url.appendingPathComponent(name)
            let attributes = try? files.attributesOfItem(atPath: url.path)
            let date: Date = (attributes?[.modificationDate] as? Date) ?? .distantPast
            let size: Int64 = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            var uploaded = true
            if spot.isCloud, !remote {
                let values = try? url.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey,
                                                               .ubiquitousItemDownloadingStatusKey])
                uploaded = values?.ubiquitousItemIsUploaded ?? true
                // 也有沒下載、檔名卻照原樣的，要看下載狀態。
                remote = values?.ubiquitousItemDownloadingStatus == .notDownloaded
            }
            let target = spot.url.appendingPathComponent(shown)
            if remote {
                try? files.startDownloadingUbiquitousItem(at: target)
            }
            items.append(Item(url: target, name: shown, date: date, size: size, isRemote: remote,
                              isUploaded: uploaded, isCloud: spot.isCloud))
        }
        return items
    }

    /// 同上，給 async 的地方用。
    static func list() async -> ([Item], Place) {
        await withCheckedContinuation { done in
            list { items, place in
                done.resume(returning: (items, place))
            }
        }
    }

    /// 刪掉一支成品（iCloud 上的那份也會刪）。結果在主執行緒回呼：刪成功是 true。
    static func delete(_ item: Item, then: @escaping (Bool) -> Void) {
        queue.async {
            let files = FileManager.default
            var removed = false
            var failure: NSError?
            NSFileCoordinator(filePresenter: nil)
                .coordinate(writingItemAt: item.url, options: .forDeleting, error: &failure) { target in
                    removed = (try? files.removeItem(at: target)) != nil
                }
            if !removed, item.isRemote {
                // 還沒下載的，手機上只有「.原檔名.icloud」那個占位檔。
                let holder = item.url.deletingLastPathComponent().appendingPathComponent(".\(item.name).icloud")
                removed = (try? files.removeItem(at: holder)) != nil
            }
            if !removed {
                removed = !files.fileExists(atPath: item.url.path)
            }
            let result = removed
            DispatchQueue.main.async { then(result) }
        }
    }

    static func delete(_ item: Item) async -> Bool {
        await withCheckedContinuation { done in
            delete(item) { ok in
                done.resume(returning: ok)
            }
        }
    }

    /// 這支手機還有多少空間可以放重要的東西（拍片、存檔）。讀不到是 nil。
    static func availableSpace() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    static func fileStem(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "河馬相機 %04d-%02d-%02d %02d.%02d.%02d",  // i18n: 檔名規則
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }
}
