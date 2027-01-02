import SwiftUI

/// 範本頁：最上面是自己的，下面照四類排內建的。點一份看全文，長按可以修改、複製。
/// 從腳本編輯頁的「全部範本」打開，當 sheet 的內容，自帶 NavigationStack。
struct TemplateListView: View {
    /// 按了「用這個範本」。收起這一頁、把字填進腳本由編輯頁做。
    let onUse: (TemplateEntry) -> Void

    @EnvironmentObject private var templates: TemplateLibrary
    @Environment(\.dismiss) private var dismiss

    @State private var path: [TemplateRef] = []
    @State private var draft: TemplateDraft?
    @State private var pendingDelete: TemplateEntry?
    @State private var undo: UndoNote?

    // body 拆成幾層（列表、工具列、彈出視窗），串太長編譯器會算不完。
    var body: some View {
        NavigationStack(path: $path) {
            presented
                .navigationDestination(for: TemplateRef.self) { ref in
                    TemplateDetailView(ref: ref, onUse: onUse)
                }
        }
        .onDisappear {
            templates.flush()
        }
    }

    private var presented: some View {
        listWithToolbar
            .sheet(item: $draft) { draft in
                TemplateEditorView(draft: draft) { name, body in
                    save(draft, name: name, body: body)
                }
            }
            // 不用 confirmationDialog：新系統不畫「取消」，刪了就沒了，取消要看得到。
            .alert(deleteTitle, isPresented: deleteShown, presenting: pendingDelete) { entry in
                Button("刪除", role: .destructive) { delete(entry) }
                Button("取消", role: .cancel) {}
            }
    }

    private var listWithToolbar: some View {
        list
            .undoToast($undo)
            .navigationTitle("範本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: addNew) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增範本")
                    .accessibilityIdentifier("template-add")
                }
            }
    }

    private var list: some View {
        List {
            Section {
                if templates.mine.isEmpty {
                    emptyCard
                } else {
                    ForEach(templates.myEntries) { entry in
                        row(entry)
                    }
                }
            } header: {
                header(L("我的範本"))
            }
            ForEach(TemplateCategory.allCases) { category in
                Section {
                    ForEach(templates.builtinEntries(in: category)) { entry in
                        row(entry)
                    }
                } header: {
                    header(category.title)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let message = templates.errorMessage {
                ScriptErrorBanner(message: message) {
                    templates.errorMessage = nil
                }
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            // 用 Color：列表的標題本來就是淡色，寫 .secondary 會再淡一次，看不清楚。
            .foregroundStyle(Color.secondary)
            .textCase(nil)
    }

    private var emptyCard: some View {
        VStack(spacing: 4) {
            Text("還沒有自己的範本")
                .font(.headline)
            Text("把你常用的寫法存在這裡，\n下次拍片直接拿來填。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: addNew) {
                Text("新增範本")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .background(Theme.accent, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .listRowBackground(UndoToast.background)
    }

    private func row(_ entry: TemplateEntry) -> some View {
        NavigationLink(value: entry.ref) {
            TemplateRow(entry: entry)
        }
        .listRowBackground(UndoToast.background)
        .contextMenu {
            menuButtons(entry)
        }
        .accessibilityIdentifier("template-" + entry.ref.key)
    }

    @ViewBuilder
    private func menuButtons(_ entry: TemplateEntry) -> some View {
        Button {
            draft = TemplateDraft(entry)
        } label: {
            Label("修改", systemImage: "pencil")
        }
        Button {
            duplicate(entry)
        } label: {
            Label("複製一份", systemImage: "doc.on.doc")
        }
        if entry.isChanged {
            Button {
                revert(entry)
            } label: {
                Label("還原成原本的", systemImage: "arrow.uturn.backward")
            }
        }
        if entry.isMine {
            Divider()
            Button(role: .destructive) {
                pendingDelete = entry
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    // MARK: - 動作

    private func addNew() {
        draft = TemplateDraft()
    }

    private func save(_ draft: TemplateDraft, name: String, body: String) {
        if let ref = draft.ref {
            templates.update(ref, name: name, body: body)
        } else {
            templates.add(name: name, body: body)
        }
    }

    private func duplicate(_ entry: TemplateEntry) {
        let copied: UUID? = withAnimation { templates.duplicate(entry.ref) }
        guard let id = copied else { return }
        undo = UndoNote(L("已複製到我的範本")) {
            withAnimation { templates.delete(id) }
        }
    }

    private func revert(_ entry: TemplateEntry) {
        guard case .builtin(let id) = entry.ref, let old = templates.revert(id) else { return }
        undo = UndoNote(L("已還原成原本的")) {
            templates.update(entry.ref, name: old.name, body: old.body)
        }
    }

    private func delete(_ entry: TemplateEntry) {
        guard case .mine(let id) = entry.ref else { return }
        // 剛複製的那份被刪了，它的「復原」也跟著收掉。
        undo = nil
        withAnimation { templates.delete(id) }
    }

    // MARK: - 刪除確認

    private var deleteTitle: String {
        guard let entry = pendingDelete else { return L("刪除這個範本？") }
        return L("刪除「\(String(entry.name.prefix(20)))」？")
    }

    private var deleteShown: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { shown in
                if !shown { pendingDelete = nil }
            }
        )
    }
}

/// 範本頁的一列：名字、一行小字；改過的內建範本多一個「改過」。
private struct TemplateRow: View {
    let entry: TemplateEntry

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            if !entry.subtitle.isEmpty {
                Text(entry.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 字級調到輔助使用大小時，標籤改放名字下面，不跟名字搶寬度。
    private var header: some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(entry.name)
                .font(.headline)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            if entry.isChanged {
                Text("改過")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Theme.accent.opacity(0.18), in: Capsule())
                    .fixedSize()
            }
        }
    }
}

/// 一份範本的全文：提示用淡色，要填的底線標出來。下面「修改」和「用這個範本」。
private struct TemplateDetailView: View {
    let ref: TemplateRef
    let onUse: (TemplateEntry) -> Void

    @EnvironmentObject private var templates: TemplateLibrary
    @State private var draft: TemplateDraft?

    var body: some View {
        if let entry = templates.entry(ref) {
            page(entry)
        } else {
            Color.black
        }
    }

    private func page(_ entry: TemplateEntry) -> some View {
        ScrollView {
            TemplateText(text: entry.body)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            buttons(entry)
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $draft) { draft in
            TemplateEditorView(draft: draft) { name, body in
                templates.update(ref, name: name, body: body)
            }
        }
    }

    private func buttons(_ entry: TemplateEntry) -> some View {
        HStack(spacing: 10) {
            Button {
                draft = TemplateDraft(entry)
            } label: {
                Text("修改")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 34)
                    .frame(minHeight: 52)
                    .background(UndoToast.background, in: Capsule())
                    .contentShape(Capsule())
            }
            Button {
                onUse(entry)
            } label: {
                Text("用這個範本")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.accent, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.black)
        .overlay(alignment: .top) {
            Divider()
        }
        // 再大就擠不下兩顆；上面的全文照樣跟著系統字級放大。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// 範本全文的排版。
private struct TemplateText: View {
    let text: String

    var body: some View {
        let lines: [TemplateLine] = TemplateLine.lines(of: text)
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
    }

    @ViewBuilder
    private func row(_ line: TemplateLine) -> some View {
        switch line {
        case .gap:
            Color.clear
                .frame(height: 14)
                .accessibilityHidden(true)
        case .divider:
            Divider()
                .padding(.vertical, 8)
        case .hint(let text):
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .say(let pieces):
            Text(Self.styled(pieces))
                .font(.title3)
                .lineSpacing(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(Self.spoken(pieces))
        }
    }

    private static func styled(_ pieces: [TemplateLine.Piece]) -> AttributedString {
        var result = AttributedString()
        for piece in pieces {
            var part = AttributedString(piece.text)
            if piece.isBlank {
                part.swiftUI.foregroundColor = Theme.accent
                part.swiftUI.backgroundColor = Theme.accent.opacity(0.2)
            }
            result.append(part)
        }
        return result
    }

    /// 旁白不唸底線符號，唸「空格」。
    private static func spoken(_ pieces: [TemplateLine.Piece]) -> String {
        pieces.map { $0.isBlank ? L("空格") : $0.text }.joined()
    }
}
