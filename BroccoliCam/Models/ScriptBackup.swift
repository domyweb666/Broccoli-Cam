import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// 稿子和範本的備份檔（JSON）。只有文字，沒有影片和設定。
/// 匯入只會加，不會刪也不會蓋掉手機裡原本的：一模一樣的跳過，同一篇但字不一樣就兩篇都留。
struct ScriptBackup: Codable, Equatable {
    static let appID = "broccolicam"
    /// 格式改了、舊版讀不懂時才加一。
    static let currentVersion = 1

    var app: String = ScriptBackup.appID
    var version: Int = ScriptBackup.currentVersion
    var exportedAt: Date
    var scripts: [ScriptItem]
    var templates: [MyTemplate]
    /// 內建範本被改過的內容，鑰匙是內建範本的 id。
    var templateEdits: [String: TemplateEdit]

    enum ReadError: Error, Equatable {
        /// 打不開，或不是河馬相機的備份。
        case notBackup
        /// 比這一版 App 還新的備份。
        case tooNew
    }

    private struct Header: Decodable {
        let app: String
        let version: Int
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// 先看是誰的、第幾版，再讀內容。新版的內容這一版可能讀不懂，要能分得出來。
    static func decoded(_ data: Data) throws -> ScriptBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data), header.app == appID else {
            throw ReadError.notBackup
        }
        guard header.version <= currentVersion else { throw ReadError.tooNew }
        guard let backup = try? decoder.decode(ScriptBackup.self, from: data) else { throw ReadError.notBackup }
        return backup
    }

    /// 讀使用者選的檔。iCloud 的檔可能要先下載，不要在主執行緒叫。
    static func read(_ url: URL) throws -> ScriptBackup {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        var contents: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            contents = try? Data(contentsOf: readable)
        }
        guard let contents else { throw ReadError.notBackup }
        return try decoded(contents)
    }

    /// 備份裡這支手機還沒有的稿子。空白的不收；編號撞到但字不一樣的換一個新編號，兩篇都留。
    static func newScripts(_ incoming: [ScriptItem], existing: [ScriptItem]) -> [ScriptItem] {
        var texts = Set(existing.map { [$0.title, $0.body] })
        var ids = Set(existing.map(\.id))
        var result: [ScriptItem] = []
        for var item in incoming where !item.isBlank {
            guard texts.insert([item.title, item.body]).inserted else { continue }
            if !ids.insert(item.id).inserted {
                item.id = UUID()
                ids.insert(item.id)
            }
            result.append(item)
        }
        return result
    }

    /// 同上，自己的範本。
    static func newTemplates(_ incoming: [MyTemplate], existing: [MyTemplate]) -> [MyTemplate] {
        var texts = Set(existing.map { [$0.name, $0.body] })
        var ids = Set(existing.map(\.id))
        var result: [MyTemplate] = []
        for var template in incoming {
            guard texts.insert([template.name, template.body]).inserted else { continue }
            if !ids.insert(template.id).inserted {
                template.id = UUID()
                ids.insert(template.id)
            }
            result.append(template)
        }
        return result
    }
}

/// 分享出去的備份檔。按了分享、選好去哪裡才寫檔。
struct ScriptBackupFile: Transferable {
    let backup: ScriptBackup

    static let name = "河馬相機-稿子備份"  // i18n: 檔名規則

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { file in
            SentTransferredFile(try file.write())
        }
    }

    func write() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ScriptBackup", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let url = folder.appendingPathComponent("\(Self.name)-\(formatter.string(from: backup.exportedAt)).json")
        try backup.encoded().write(to: url, options: .atomic)
        return url
    }
}
