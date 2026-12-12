import Foundation

/// 成品另存的地方：iCloud Drive 的「花椰菜相機」資料夾。這支手機沒登入 iCloud、或 App 拿不到 iCloud 時，
/// 改存在 App 自己的文件夾（「檔案」App 的「我的 iPhone › 花椰菜相機 › 成品」看得到）。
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

        var id: URL { url }
    }

    /// 設定裡「成品另存一份到 iCloud」，預設開。
    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: "iCloudMaterials") as? Bool) ?? true
    }

    /// 第一次會跟 iCloud 要資料夾，可能卡一下，不要在主執行緒叫。
    static func place() -> Place {
        let files = FileManager.default
        if let cloud = files.url(forUbiquityContainerIdentifier: containerID) {
            let folder = cloud.appendingPathComponent("Documents", isDirectory: true)
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                return Place(url: folder, isCloud: true)
            } catch {
                // 建不起來就用手機裡的。
            }
        }
        let local = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("成品", isDirectory: true)
        try? files.createDirectory(at: local, withIntermediateDirectories: true)
        return Place(url: local, isCloud: false)
    }

    /// 另存一份。設定關掉就不存。結果在主執行緒回呼：存到哪（沒存是 nil）。
    static func keep(_ source: URL, then: @escaping (Place?) -> Void = { _ in }) {
        guard isOn else {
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

    /// 存過的成品，新的在前面。結果在主執行緒回呼。
    static func list(then: @escaping ([Item], Place) -> Void) {
        queue.async {
            let spot = Self.place()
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
                if remote {
                    try? files.startDownloadingUbiquitousItem(at: spot.url.appendingPathComponent(shown))
                }
                items.append(Item(url: remote ? spot.url.appendingPathComponent(shown) : url,
                                  name: shown, date: date, size: size, isRemote: remote))
            }
            items.sort { $0.date > $1.date }
            DispatchQueue.main.async { then(items, spot) }
        }
    }

    static func fileStem(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "花椰菜相機 %04d-%02d-%02d %02d.%02d.%02d",
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }
}
