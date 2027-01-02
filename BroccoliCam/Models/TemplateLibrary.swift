import SwiftUI
import UIKit

/// 自己的一份範本。
struct MyTemplate: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var body: String
}

/// 內建範本被改過的內容。原本的字一直在 ScriptTemplates 裡，拿掉這一筆就是還原。
struct TemplateEdit: Codable, Equatable {
    var name: String
    var body: String
}

/// 指到哪一份範本。
enum TemplateRef: Hashable {
    case builtin(String)
    case mine(UUID)

    /// 給測試和畫面上的識別用。
    var key: String {
        switch self {
        case .builtin(let id): return id
        case .mine(let id): return id.uuidString
        }
    }
}

/// 畫面上的一份範本：內建的已經換成使用者改過的字。
struct TemplateEntry: Identifiable, Equatable {
    let ref: TemplateRef
    let name: String
    let body: String
    /// 名字下面那行小字。
    let subtitle: String
    /// 內建的，而且跟原本的不一樣。
    let isChanged: Bool

    var id: TemplateRef { ref }

    var isMine: Bool {
        if case .mine = ref { return true }
        return false
    }
}

/// 打開修改／新增頁時帶進去的內容。ref 是 nil 就是新增。
struct TemplateDraft: Identifiable {
    let id = UUID()
    let ref: TemplateRef?
    let name: String
    let body: String

    init(ref: TemplateRef? = nil, name: String = "", body: String = "") {
        self.ref = ref
        self.name = name
        self.body = body
    }

    init(_ entry: TemplateEntry) {
        self.init(ref: entry.ref, name: entry.name, body: entry.body)
    }
}

/// 自己的範本，和內建範本被改過的內容，存在 Application Support/templates.json。
/// 跟腳本（ScriptLibrary）一樣只存在這支手機，跟著手機備份走，不放 iCloud 雲碟。
/// 存檔和保護的做法也照 ScriptLibrary：背景照順序寫、寫的時候整份換掉；讀不到就不准寫，壞檔改名留底。
/// 只在主執行緒使用。
final class TemplateLibrary: ObservableObject {
    @Published private(set) var mine: [MyTemplate] = []
    /// 鑰匙是內建範本的 id。
    @Published private(set) var edits: [String: TemplateEdit] = [:]
    /// 讀檔或寫檔失敗時的訊息。內容還在記憶體裡。
    @Published var errorMessage: String?

    private struct StoredFile: Codable {
        var version: Int = 1
        var mine: [MyTemplate]
        var edits: [String: TemplateEdit]
    }

    private let fileURL: URL
    private let ioQueue = DispatchQueue(label: "org.domyweb.broccolicam.templates", qos: .utility)
    /// 第幾次存檔。寫完回來時是最新那次才算存好了。
    private var saveGeneration = 0
    private var dirty = false
    private var saveFailed = false
    /// 檔案讀不到、或壞檔留不了底的時候不准寫，免得把原檔蓋掉。
    private var writingBlocked = false
    /// 等著重讀檔案的通知。空的代表沒在等。
    private var retryObservers: [NSObjectProtocol] = []

    /// 測試時給別的檔案，不碰 App 自己的。
    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? TemplateLibrary.defaultURL()
        load()
    }

    private static func defaultURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if targetEnvironment(simulator)
        // 測試用（只在模擬器版）：-debugTemplates fresh 從沒有自己的範本開始，keep 接著用上一次 fresh 存的那份。
        // 兩個都用另外一個檔，別的畫面測試不會看到這裡留下的範本。
        if let mode = UserDefaults.standard.string(forKey: "debugTemplates") {
            let own = support.appendingPathComponent("templates-demo.json")
            if mode == "fresh" { try? FileManager.default.removeItem(at: own) }
            return own
        }
        #endif
        return support.appendingPathComponent("templates.json")
    }

    // MARK: - 查詢

    var myEntries: [TemplateEntry] {
        mine.map { Self.entry($0) }
    }

    var builtinEntries: [TemplateEntry] {
        ScriptTemplates.all.map { entry($0) }
    }

    func builtinEntries(in category: TemplateCategory) -> [TemplateEntry] {
        ScriptTemplates.all.filter { $0.category == category }.map { entry($0) }
    }

    func entry(_ ref: TemplateRef) -> TemplateEntry? {
        switch ref {
        case .builtin(let id):
            return ScriptTemplates.all.first { $0.id == id }.map { entry($0) }
        case .mine(let id):
            return mine.first { $0.id == id }.map { Self.entry($0) }
        }
    }

    private func entry(_ template: ScriptTemplate) -> TemplateEntry {
        let edit: TemplateEdit? = edits[template.id]
        let name: String = edit?.name ?? template.name
        let body: String = edit?.body ?? template.body
        return TemplateEntry(ref: .builtin(template.id), name: name, body: body, subtitle: template.subtitle,
                             isChanged: name != template.name || body != template.body)
    }

    private static func entry(_ template: MyTemplate) -> TemplateEntry {
        TemplateEntry(ref: .mine(template.id), name: template.name, body: template.body,
                      subtitle: TemplateLine.firstSpoken(in: template.body), isChanged: false)
    }

    // MARK: - 改動

    /// 新的一份放最上面。
    @discardableResult
    func add(name: String, body: String) -> UUID {
        let template = MyTemplate(name: name, body: body)
        mine.insert(template, at: 0)
        save()
        return template.id
    }

    /// 改名字或內文。內建的改回跟原本一樣，就不算改過。
    func update(_ ref: TemplateRef, name: String, body: String) {
        switch ref {
        case .builtin(let id):
            guard let original = ScriptTemplates.all.first(where: { $0.id == id }) else { return }
            let same: Bool = original.name == name && original.body == body
            let next: TemplateEdit? = same ? nil : TemplateEdit(name: name, body: body)
            guard edits[id] != next else { return }
            edits[id] = next
        case .mine(let id):
            guard let index = mine.firstIndex(where: { $0.id == id }) else { return }
            guard mine[index].name != name || mine[index].body != body else { return }
            mine[index].name = name
            mine[index].body = body
        }
        save()
    }

    /// 複製一份到自己的範本。自己的排在原本那份下面，內建的排在最上面。
    @discardableResult
    func duplicate(_ ref: TemplateRef) -> UUID? {
        guard let source = entry(ref) else { return nil }
        let copy = MyTemplate(name: L("\(String(source.name.prefix(30))) 複本"), body: source.body)
        var index = 0
        if case .mine(let id) = ref, let found = mine.firstIndex(where: { $0.id == id }) {
            index = found + 1
        }
        mine.insert(copy, at: index)
        save()
        return copy.id
    }

    /// 只能刪自己的，內建的沒有刪除。
    func delete(_ id: UUID) {
        guard mine.contains(where: { $0.id == id }) else { return }
        mine.removeAll { $0.id == id }
        save()
    }

    /// 內建的還原成原本的字。回傳拿掉的那份內容，要復原就交給 update。
    @discardableResult
    func revert(_ id: String) -> TemplateEdit? {
        guard let old = edits.removeValue(forKey: id) else { return nil }
        save()
        return old
    }

    /// 匯入備份檔裡的範本。回傳加了幾份。
    /// 內建範本改過的字：這支手機沒改過那份就套上去；兩邊都改過、或這一版沒有那份，就放進自己的範本，不蓋掉。
    func merge(_ incoming: [MyTemplate], edits incomingEdits: [String: TemplateEdit]) -> Int {
        var candidates: [MyTemplate] = incoming
        var changed = 0
        for (id, edit) in incomingEdits.sorted(by: { $0.key < $1.key }) where edits[id] != edit {
            if let original = ScriptTemplates.all.first(where: { $0.id == id }) {
                if original.name == edit.name, original.body == edit.body { continue }
                if edits[id] == nil {
                    edits[id] = edit
                    changed += 1
                    continue
                }
            }
            candidates.append(MyTemplate(name: edit.name, body: edit.body))
        }
        let added: [MyTemplate] = ScriptBackup.newTemplates(candidates, existing: mine)
        guard changed > 0 || !added.isEmpty else { return 0 }
        mine.insert(contentsOf: added, at: 0)
        save()
        return changed + added.count
    }

    /// 進背景、離開範本頁時呼叫：上次沒寫成功的再寫一次，等寫完才回來。
    func flush() {
        if dirty { save() }
        ioQueue.sync {}
    }

    // MARK: - 讀寫檔

    private func load() {
        // 還在背景寫的先寫完，才不會讀到一半。
        ioQueue.sync {}
        // 還沒存過範本。
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            // 讀不到不代表檔案壞了（例如還沒解鎖），不能動它，也不能寫。
            waitForFile()
            return
        }
        do {
            let stored = try JSONDecoder().decode(StoredFile.self, from: data)
            // 讀不到的期間新增、改過的留著。
            let added: [MyTemplate] = mine
            let changed: [String: TemplateEdit] = edits
            mine = added + stored.mine
            edits = stored.edits.merging(changed) { _, new in new }
            if !added.isEmpty || !changed.isEmpty { save() }
        } catch {
            quarantineBrokenFile()
            if !mine.isEmpty || !edits.isEmpty { save() }
        }
    }

    /// 檔案讀不到：擋住寫入，等手機解鎖或回前景再讀一次。
    private func waitForFile() {
        writingBlocked = true
        errorMessage = L("範本檔現在讀不到，等一下會再讀一次。")
        guard retryObservers.isEmpty else { return }
        let names: [Notification.Name] = [
            UIApplication.protectedDataDidBecomeAvailableNotification,
            UIApplication.willEnterForegroundNotification
        ]
        for name in names {
            let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.retryLoad()
            }
            retryObservers.append(observer)
        }
    }

    /// 之前讀不到的檔再讀一次；還是讀不到就繼續等。
    func retryLoad() {
        guard !retryObservers.isEmpty, (try? Data(contentsOf: fileURL)) != nil else { return }
        for observer in retryObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        retryObservers = []
        writingBlocked = false
        errorMessage = nil
        load()
    }

    /// 壞檔改名留底，不直接蓋掉。
    private func quarantineBrokenFile() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "templates-bad-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(4)).json"
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: fileURL, to: backup)
            errorMessage = L("範本檔打不開，原檔已留底。")
        } catch {
            writingBlocked = true
            errorMessage = L("範本檔打不開，這次的修改不會存檔。")
        }
    }

    /// 範本不是邊打邊存，按了才改，所以每次都直接寫。
    /// 寫失敗時 dirty 留著，下次改動或進背景會再試一次。
    private func save() {
        dirty = true
        guard !writingBlocked else { return }
        saveGeneration += 1
        let generation = saveGeneration
        let stored = StoredFile(mine: mine, edits: edits)
        let url = fileURL
        ioQueue.async { [weak self] in
            var failure: String?
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(stored)
                try data.write(to: url, options: .atomic)
            } catch {
                failure = error.localizedDescription
            }
            let result = failure
            DispatchQueue.main.async {
                self?.saveFinished(generation: generation, failure: result)
            }
        }
    }

    private func saveFinished(generation: Int, failure: String?) {
        if let failure {
            saveFailed = true
            errorMessage = L("範本沒存成功：\(failure)")
            return
        }
        // 寫完之前又改了，那一次寫完才算存好。
        if generation == saveGeneration { dirty = false }
        if saveFailed {
            saveFailed = false
            errorMessage = nil
        }
    }
}

/// 全文頁上的一行：提示用淡色，要填的底線標出來。
enum TemplateLine: Equatable {
    struct Piece: Equatable {
        let text: String
        /// 要填的底線。
        let isBlank: Bool
    }

    case gap
    /// 分段線。
    case divider
    /// 整行都在全形括號裡。
    case hint(String)
    case say([Piece])

    static func lines(of body: String) -> [TemplateLine] {
        body.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).map { line(String($0)) }
    }

    private static func line(_ raw: String) -> TemplateLine {
        let text: String = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .gap }
        if ScriptSegments.isDivider(text) { return .divider }
        if isHint(text) { return .hint(text) }
        return .say(pieces(of: text))
    }

    private static func isHint(_ text: String) -> Bool {
        text.hasPrefix("（") && text.hasSuffix("）")
    }

    private static func pieces(of text: String) -> [Piece] {
        var result: [Piece] = []
        var current: String = ""
        var blank = false
        for character in text {
            let isBlank: Bool = character == "＿"
            if isBlank != blank, !current.isEmpty {
                result.append(Piece(text: current, isBlank: blank))
                current = ""
            }
            blank = isBlank
            current.append(character)
        }
        if !current.isEmpty { result.append(Piece(text: current, isBlank: blank)) }
        return result
    }

    /// 自己的範本拿第一句要講的話當小字；整篇都是提示就拿第一行提示。
    static func firstSpoken(in body: String) -> String {
        var firstHint: String?
        for raw in body.split(whereSeparator: { $0.isNewline }) {
            let text: String = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || ScriptSegments.isDivider(text) { continue }
            if !isHint(text) { return text }
            if firstHint == nil { firstHint = text }
        }
        return firstHint ?? ""
    }
}
