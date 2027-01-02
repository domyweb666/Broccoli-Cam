import SwiftUI
import UniformTypeIdentifiers

/// 設定頁「資料」：稿子和範本匯出成一個檔、從檔案匯入。
/// 匯入只會加（規則在 ScriptBackup），不會動到原本的，所以選好檔就直接做，做完說加了幾篇。
struct ScriptBackupSection: View {
    private struct Notice {
        let title: String
        let message: String
    }

    @EnvironmentObject private var library: ScriptLibrary
    @EnvironmentObject private var templates: TemplateLibrary
    @State private var isPicking = false
    @State private var isReading = false
    @State private var notice: Notice?

    var body: some View {
        Section {
            ShareLink(item: file, preview: SharePreview(ScriptBackupFile.name)) {
                SettingsRowLabel(title: L("匯出稿子和範本"), icon: "square.and.arrow.up.on.square")
            }
            importRow
        } header: {
            Text("資料")
        } footer: {
            Text("匯出的檔案裡有你的稿子和範本，沒有影片。匯入時，手機裡原本的都會留著。")
        }
    }

    private var file: ScriptBackupFile {
        ScriptBackupFile(backup: ScriptBackup(exportedAt: Date(), scripts: library.items,
                                              templates: templates.mine, templateEdits: templates.edits))
    }

    private var importRow: some View {
        Button {
            isPicking = true
        } label: {
            SettingsRowLabel(title: isReading ? L("匯入中…") : L("匯入稿子和範本"), icon: "square.and.arrow.down")
        }
        .disabled(isReading)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                Task { await load(url) }
            case .failure:
                notice = Self.failure(.notBackup)
            }
        }
        .alert(notice?.title ?? "", isPresented: noticeShown, presenting: notice) { _ in
            Button("好") {}
        } message: { notice in
            Text(notice.message)
        }
    }

    private var noticeShown: Binding<Bool> {
        Binding<Bool>(
            get: { notice != nil },
            set: { shown in
                if !shown { notice = nil }
            }
        )
    }

    private func load(_ url: URL) async {
        isReading = true
        defer { isReading = false }
        let reading = Task.detached(priority: .userInitiated) { try ScriptBackup.read(url) }
        do {
            let backup = try await reading.value
            let scripts: Int = library.merge(backup.scripts)
            let added: Int = templates.merge(backup.templates, edits: backup.templateEdits)
            notice = Self.success(scripts: scripts, templates: added)
        } catch {
            notice = Self.failure(error as? ScriptBackup.ReadError ?? .notBackup)
        }
    }

    private static func success(scripts: Int, templates: Int) -> Notice {
        guard scripts > 0 || templates > 0 else {
            return Notice(title: L("沒有新的要加"), message: L("檔案裡的稿子和範本，這支手機都有了。"))
        }
        let message: String
        if templates <= 0 {
            message = L("加了 \(scripts) 篇稿子。")
        } else if scripts <= 0 {
            message = L("加了 \(templates) 份範本。")
        } else {
            message = L("加了 \(scripts) 篇稿子、\(templates) 份範本。")
        }
        return Notice(title: L("匯入好了"), message: message)
    }

    private static func failure(_ error: ScriptBackup.ReadError) -> Notice {
        switch error {
        case .notBackup:
            return Notice(title: L("匯入失敗"), message: L("這個檔案打不開，或不是河馬相機匯出的檔案。"))
        case .tooNew:
            return Notice(title: L("匯入失敗"), message: L("這個檔案是新版河馬相機匯出的。先更新 App，再匯入一次。"))
        }
    }
}
