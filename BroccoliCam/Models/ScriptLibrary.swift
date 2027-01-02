import SwiftUI
import UIKit

/// 一篇腳本。標題可以空著，列表就拿內文第一行當標題。
struct ScriptItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String = ""
    var body: String = ""
    var createdAt: Date = Date()
    /// 標題或內文真的變了才更新，換順序、設為使用中都不算。
    var updatedAt: Date = Date()

    var displayTitle: String {
        ScriptItem.displayTitle(title: title, body: body)
    }

    /// 列表上的兩行預覽。第一行已經拿去當標題時，從下一行開始。
    var preview: String {
        var lines = ScriptItem.contentLines(body)
        if let first = lines.first, first == displayTitle {
            lines.removeFirst()
        }
        return lines.prefix(2).joined(separator: "\n")
    }

    /// 分享出去的內容：內文；內文空著就給標題。
    var shareText: String {
        ScriptItem.shareText(title: title, body: body)
    }

    /// 標題和內文都沒有字（只有空白、換行也算沒有）。
    var isBlank: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func displayTitle(title: String, body: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return firstContentLine(body) ?? L("未命名")
    }

    static func shareText(title: String, body: String) -> String {
        body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? title : body
    }

    /// 第一個有字的行，去掉前後空白。和 contentLines(text).first 一樣，
    /// 但找到就停：編輯頁每打一個字都要算一次標題（分享的主旨），長稿不用整篇切成一行一行。
    private static func firstContentLine(_ text: String) -> String? {
        var rest = Substring(text)
        while !rest.isEmpty {
            let end = rest.firstIndex(where: { $0.isNewline }) ?? rest.endIndex
            let line = rest[..<end].trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return line }
            guard end < rest.endIndex else { return nil }
            rest = rest[rest.index(after: end)...]
        }
        return nil
    }

    /// 有字的那幾行，去掉前後空白。
    private static func contentLines(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// 腳本列表，存在 Application Support/scripts.json。
/// 使用中那篇的內文同步到 settings.script，錄影流程只認 settings.script。
/// 只在主執行緒使用。
final class ScriptLibrary: ObservableObject {
    @Published private(set) var items: [ScriptItem] = []
    /// 有腳本的時候一定指到其中一篇；空列表是 nil。
    @Published private(set) var activeID: UUID?
    /// 讀檔或寫檔失敗時的訊息。內容還在記憶體裡。
    @Published var errorMessage: String?

    private struct StoredFile: Codable {
        var version: Int = 1
        var activeID: UUID?
        var items: [ScriptItem]
    }

    private struct Draft {
        var title: String
        var body: String
    }

    private let settings: SettingsStore
    private let fileURL: URL

    /// 編輯頁正在打的字。先放這裡，不發布，停手一下才併進 items：
    /// 每個字都重新發布整個陣列，長稿會卡，注音組字也可能被打斷。
    private var drafts: [UUID: Draft] = [:]
    private var draftWork: DispatchWorkItem?
    private let draftDelay: TimeInterval = 0.3

    private var saveWork: DispatchWorkItem?
    private let saveDelay: TimeInterval = 0.8
    /// 編碼和寫檔在這條佇列上照順序做，不卡主執行緒（長稿打字時每停一下就存一次）。
    private let ioQueue = DispatchQueue(label: "org.domyweb.broccolicam.scripts", qos: .utility)
    /// 第幾次存檔。寫完回來時是最新那次才算存好了。
    private var saveGeneration = 0
    private var dirty = false
    private var saveFailed = false
    /// 壞檔留不了底的時候不准寫，免得把原檔蓋掉。
    private var writingBlocked = false
    /// 等著重讀檔案的通知。空的代表沒在等。
    private var retryObservers: [NSObjectProtocol] = []

    init(settings: SettingsStore) {
        self.settings = settings
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.fileURL = support.appendingPathComponent("scripts.json")
        load()
        #if targetEnvironment(simulator)
        useDemoScript()
        #endif
    }

    // MARK: - 查詢

    func item(_ id: UUID) -> ScriptItem? {
        items.first { $0.id == id }
    }

    func isActive(_ id: UUID) -> Bool {
        activeID == id
    }

    /// 這篇還有沒併進 items 的字。
    func hasDraft(_ id: UUID) -> Bool {
        drafts[id] != nil
    }

    // MARK: - 編輯

    /// 編輯頁打字時呼叫：先記著，停手 0.3 秒才併進列表。
    func stage(id: UUID, title: String, body: String) {
        drafts[id] = Draft(title: title, body: body)
        draftWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.commitDrafts()
        }
        draftWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + draftDelay, execute: work)
    }

    /// 把打到一半的字併進列表（還不一定寫檔）。
    func commitDrafts() {
        draftWork?.cancel()
        draftWork = nil
        guard !drafts.isEmpty else { return }
        let pending = drafts
        drafts = [:]
        var changed = false
        for (id, draft) in pending {
            if apply(draft, to: id) { changed = true }
        }
        if changed { scheduleSave() }
    }

    /// 立刻併進列表並寫檔。離開頁面、進背景時呼叫。
    /// 寫檔在背景佇列，但這裡等它寫完才回來（和以前一樣），進背景之後才不會沒寫到。
    func flush() {
        commitDrafts()
        if dirty { save() }
        ioQueue.sync {}
    }

    // MARK: - 列表操作

    /// 新的一篇放最上面。列表原本是空的就直接設為使用中。
    @discardableResult
    func add(title: String = "", body: String = "") -> UUID {
        commitDrafts()
        let item = ScriptItem(title: title, body: body)
        items.insert(item, at: 0)
        finishStructuralChange()
        return item.id
    }

    @discardableResult
    func duplicate(_ id: UUID) -> UUID? {
        commitDrafts()
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let source = items[index]
        let copy = ScriptItem(title: L("\(String(source.displayTitle.prefix(30))) 複本"), body: source.body)
        items.insert(copy, at: index + 1)
        finishStructuralChange()
        return copy.id
    }

    /// 刪掉使用中那篇，就換成列表第一篇。
    func delete(_ id: UUID) {
        drafts[id] = nil
        commitDrafts()
        items.removeAll { $0.id == id }
        finishStructuralChange()
    }

    /// 這篇標題和內文都沒有字就刪掉，回傳有沒有刪。按了新增、沒打字就返回時用，不留一篇空白的「未命名」。
    /// 還在等的草稿先併進來再看，剛打的字才不會被當成空白。
    @discardableResult
    func discardIfBlank(_ id: UUID) -> Bool {
        commitDrafts()
        guard let found = item(id), found.isBlank else { return false }
        delete(id)
        return true
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        commitDrafts()
        items.move(fromOffsets: source, toOffset: destination)
        finishStructuralChange()
    }

    func setActive(_ id: UUID) {
        commitDrafts()
        guard activeID != id, items.contains(where: { $0.id == id }) else { return }
        activeID = id
        finishStructuralChange()
    }

    /// 匯入文字檔，檔名當標題。iCloud 的檔案可能要先下載，所以在背景讀。
    /// 完成後在主執行緒回傳讀不出來的檔名。
    func importFiles(_ urls: [URL], completion: @escaping (_ failed: [String]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var loaded: [ScriptItem] = []
            var failed: [String] = []
            for url in urls {
                if let text = ScriptTextFile.read(url) {
                    let title = url.deletingPathExtension().lastPathComponent
                    loaded.append(ScriptItem(title: title, body: text))
                } else {
                    failed.append(url.lastPathComponent)
                }
            }
            let newItems = loaded
            let failedNames = failed
            DispatchQueue.main.async {
                if !newItems.isEmpty {
                    self.commitDrafts()
                    self.items.insert(contentsOf: newItems, at: 0)
                    self.finishStructuralChange()
                }
                completion(failedNames)
            }
        }
    }

    /// 匯入備份檔裡的稿子，放最上面、照備份裡的順序。使用中的那篇不變。回傳加了幾篇。
    func merge(_ incoming: [ScriptItem]) -> Int {
        commitDrafts()
        let added: [ScriptItem] = ScriptBackup.newScripts(incoming, existing: items)
        guard !added.isEmpty else { return 0 }
        items.insert(contentsOf: added, at: 0)
        finishStructuralChange()
        return added.count
    }

    // MARK: - 內部

    private func apply(_ draft: Draft, to id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        var item = items[index]
        guard item.title != draft.title || item.body != draft.body else { return false }
        item.title = draft.title
        item.body = draft.body
        item.updatedAt = Date()
        items[index] = item
        if id == activeID { syncScript() }
        return true
    }

    /// 增刪、排序、換使用中之後：補好 activeID、同步內文、馬上寫檔。
    private func finishStructuralChange() {
        repairActive()
        syncScript()
        save()
    }

    private func repairActive() {
        if let id = activeID, items.contains(where: { $0.id == id }) { return }
        let next = items.first?.id
        if activeID != next { activeID = next }
    }

    /// 使用中那篇的內文寫回 settings.script。內容沒變就不寫，免得主畫面白白重畫。
    private func syncScript() {
        let body = activeID.flatMap { item($0)?.body } ?? ""
        if settings.script != body {
            settings.script = body
        }
    }

    // MARK: - 讀寫檔

    private func load() {
        // 還在背景寫的先寫完，才不會讀到一半、或改名時被寫回來。
        ioQueue.sync {}
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            migrate()
            return
        }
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
            // 讀不到的期間新增的留在最上面。
            let added = items
            items = added + stored.items
            activeID = stored.activeID
            repairActive()
            // 兩邊不一樣時以檔案為準。
            syncScript()
            if !added.isEmpty { save() }
            seedGuide()
        } catch {
            quarantineBrokenFile()
            if items.isEmpty { migrate() } else { finishStructuralChange() }
        }
    }

    /// 檔案讀不到：擋住寫入，等手機解鎖或回前景再讀一次。
    private func waitForFile() {
        writingBlocked = true
        errorMessage = L("腳本檔現在讀不到，等一下會再讀一次。")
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

    private func retryLoad() {
        guard !retryObservers.isEmpty, (try? Data(contentsOf: fileURL)) != nil else { return }
        for observer in retryObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        retryObservers = []
        commitDrafts()
        writingBlocked = false
        errorMessage = nil
        load()
    }

    /// 還沒有列表檔：舊版唯一那篇稿子變成第一篇。寫了檔之後就不會再走到這裡。
    /// 沒有稿子就先不寫檔：系統可能在設定還讀不到的時候就先把 App 叫起來，
    /// 那時寫了空列表，下次就不會再搬，舊稿子會被空列表蓋掉。
    private func migrate() {
        if settings.hasScript {
            items = [ScriptItem(body: settings.script)]
            finishStructuralChange()
        }
        seedGuide()
    }

    /// 放一篇「怎麼用」的示範稿（GuideScript）。每一版只放一次，使用者刪掉就不會再回來。
    /// 列表是空的：它就是第一篇，直接是使用中，主畫面的提詞框一打開就有字可以照著唸。
    /// 已經有腳本的人更新上來：放在最下面，不換掉他正在用的那篇。
    private func seedGuide() {
        let key: String = "guideScriptSeeded.v\(GuideScript.version)"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: key), !writingBlocked else { return }
        // 手機重開機後還沒解鎖過，設定讀出來是空的、檔案也寫不進去。這時候放了，之後會把舊版留在設定裡的稿子蓋掉，
        // 所以先確定寫得進去才放；寫不進去就等下次打開。
        guard Self.canWrite(in: fileURL.deletingLastPathComponent()) else { return }
        items.append(ScriptItem(title: GuideScript.title, body: GuideScript.body))
        defaults.set(true, forKey: key)
        finishStructuralChange()
    }

    /// 設定頁的「再看一次教學」：練習稿還在就設成使用中，刪掉了就放一篇新的在最上面。別的稿子不動。
    func showGuide() {
        commitDrafts()
        if let found = items.first(where: { GuideScript.isPractice($0.body) }) {
            setActive(found.id)
        } else {
            setActive(add(title: GuideScript.title, body: GuideScript.body))
        }
    }

    /// 這個資料夾現在寫不寫得進去：寫一個小檔再刪掉。
    private static func canWrite(in folder: URL) -> Bool {
        let probe: URL = folder.appendingPathComponent("probe-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: probe)
            try FileManager.default.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    /// 壞檔改名留底，不直接蓋掉。
    private func quarantineBrokenFile() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "scripts-bad-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(4)).json"
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: fileURL, to: backup)
            errorMessage = L("腳本檔打不開，原檔已留底。")
        } catch {
            writingBlocked = true
            errorMessage = L("腳本檔打不開，這次的修改不會存檔。")
        }
    }

    private func scheduleSave() {
        dirty = true
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.save()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    /// 寫失敗時 dirty 留著，下次改動或進背景會再試一次。
    /// 內容在主執行緒拍下來，編碼和寫檔丟到 ioQueue，寫完回主執行緒更新狀態。
    private func save() {
        saveWork?.cancel()
        saveWork = nil
        dirty = true
        guard !writingBlocked else { return }
        saveGeneration += 1
        let generation = saveGeneration
        let stored = StoredFile(activeID: activeID, items: items)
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
            errorMessage = L("腳本沒存成功：\(failure)")
            return
        }
        // 寫完之前又改了、又排了一次存檔，那一次寫完才算存好。
        if generation == saveGeneration { dirty = false }
        if saveFailed {
            saveFailed = false
            errorMessage = nil
        }
    }
}

/// 讀匯入的文字檔：先試 UTF-8，再試 Big5、UTF-16。
enum ScriptTextFile {
    /// 讀不到、解不開、沒有字都回 nil。
    static func read(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        var contents: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            contents = try? Data(contentsOf: readable)
        }
        guard let data = contents, let decoded = decode(data) else { return nil }
        let text = decoded
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func decode(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(2))
        if head == [0xFF, 0xFE] || head == [0xFE, 0xFF] {
            return String(data: data, encoding: .utf16)
        }
        // 純文字不會有 NUL，有的話是沒帶 BOM 的 UTF-16，拿去當 UTF-8 會解出一堆空字元。
        if data.contains(0) {
            return String(data: data, encoding: .utf16LittleEndian)
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        for encoding in big5Encodings {
            if let text = String(data: data, encoding: encoding) {
                return text
            }
        }
        return String(data: data, encoding: .utf16LittleEndian)
    }

    /// Windows 存的 Big5 多半是 CP950，先試它。
    private static var big5Encodings: [String.Encoding] {
        let candidates: [CFStringEncodings] = [.dosChineseTrad, .big5, .big5_HKSCS_1999]
        return candidates.map { candidate in
            let cfEncoding = CFStringEncoding(candidate.rawValue)
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
        }
    }
}

#if targetEnvironment(simulator)
// MARK: - 示範稿（測試用）

extension ScriptLibrary {
    /// 測試用（只在模擬器版）：啟動參數 -debugDemoScript time（講時間的那篇）或 outline（同一篇的提綱，行首「・」），
    /// 就把那篇放到最上面、設成使用中；同標題的已經有了就換成它。給商店截圖擺稿子用。
    /// 再加 -debugDemoSegments YES：段落之間的空行換成分段線、打開分段錄影，給分段列的截圖用。
    /// 這兩樣只改記憶體裡的，不存檔，下一個測試打開時還是原本的稿子和設定。
    fileprivate func useDemoScript() {
        guard let demo = DemoProject.script(named: UserDefaults.standard.string(forKey: "debugDemoScript")) else { return }
        if UserDefaults.standard.bool(forKey: "debugDemoSegments") {
            let mark: String = "\n" + ScriptSegments.dividerText + "\n"
            let item = ScriptItem(title: demo.title, body: demo.body.replacingOccurrences(of: "\n\n", with: mark))
            items.insert(item, at: 0)
            activeID = item.id
            syncScript()
            settings.segmentedRecording = true
            // 上面那行會存起來，拿掉，只留這一次。
            UserDefaults.standard.removeObject(forKey: "segmentedRecording")
            return
        }
        if let index = items.firstIndex(where: { $0.title == demo.title }) {
            items[index].body = demo.body
            activeID = items[index].id
        } else {
            let item = ScriptItem(title: demo.title, body: demo.body)
            items.insert(item, at: 0)
            activeID = item.id
        }
        finishStructuralChange()
    }
}
#endif
