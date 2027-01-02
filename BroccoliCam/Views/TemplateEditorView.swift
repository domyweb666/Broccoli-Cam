import SwiftUI
import UIKit

/// 修改或新增一份範本：名字、內文，下面「插入提示」「插入空格」。當 sheet 的內容。
/// 按了「儲存」才交出去；改到一半按「取消」會先問，往下拉不會關掉。
struct TemplateEditorView: View {
    private enum Field: Hashable {
        case name
        case body
    }

    let draft: TemplateDraft
    /// 名字已經去掉前後空白。
    let onSave: (_ name: String, _ body: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @State private var name: String
    @State private var text: String
    @State private var askLeave = false

    /// TextEditor 自己左右各縮 5pt，名字和預設文字要對齊它的字。
    private let editorPadding: CGFloat = 12
    private let textInset: CGFloat = 17

    init(draft: TemplateDraft, onSave: @escaping (_ name: String, _ body: String) -> Void) {
        self.draft = draft
        self.onSave = onSave
        _name = State(initialValue: draft.name)
        _text = State(initialValue: draft.body)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 名字和內文都有字才能存。
    private var canSave: Bool {
        !trimmedName.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isDirty: Bool {
        name != draft.name || text != draft.body
    }

    var body: some View {
        layout
            .background(Color.black.ignoresSafeArea())
            .interactiveDismissDisabled(isDirty)
            .alert("剛剛寫的不存嗎？", isPresented: $askLeave) {
                Button("不存", role: .destructive) { dismiss() }
                Button("繼續寫", role: .cancel) {}
            }
            .task {
                // 沒有名字的先取名字；修改原有的不叫鍵盤，先看得到全文。
                guard draft.name.isEmpty else { return }
                // 等 sheet 動畫跑完再叫鍵盤，太早設會被吃掉。
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !Task.isCancelled, focus == nil { focus = .name }
            }
    }

    private var layout: some View {
        VStack(spacing: 0) {
            header
            nameField
            Divider()
                .padding(.horizontal, textInset)
            bodyEditor
            insertRow
        }
    }

    // MARK: - 上面那排

    private var header: some View {
        HStack {
            Button {
                if isDirty {
                    askLeave = true
                } else {
                    dismiss()
                }
            } label: {
                Text("取消")
                    .modifier(HeaderPill(ink: Theme.accent, background: UndoToast.background))
            }
            Spacer()
            Button {
                onSave(trimmedName, text)
                dismiss()
            } label: {
                Text("儲存")
                    .modifier(HeaderPill(ink: .black, background: Theme.accent))
                    .opacity(canSave ? 1 : 0.4)
            }
            .disabled(!canSave)
            .accessibilityHint(canSave ? "" : "名字和內文都要有字")
        }
        .buttonStyle(.plain)
        .overlay {
            Text(draft.ref == nil ? "新增範本" : "修改範本")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // 外文的取消、儲存比較寬，標題讓開。
                .padding(.horizontal, AppLanguage.isChinese ? 0 : 100)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 4)
        // 再大三樣東西就擠在一起了；名字和內文照樣跟著系統字級放大。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - 名字和內文

    private var nameField: some View {
        TextField("範本名字", text: $name)
            .font(.title3.weight(.bold))
            .focused($focus, equals: .name)
            .submitLabel(.next)
            .onSubmit { focus = .body }
            .padding(.horizontal, textInset)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .accessibilityIdentifier("template-name")
    }

    private var bodyEditor: some View {
        TextEditor(text: $text)
            .font(.title3)
            .lineSpacing(6)
            .focused($focus, equals: .body)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .padding(.horizontal, editorPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("範本內文")
            .accessibilityIdentifier("template-body")
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    placeholder
                }
            }
    }

    private var placeholder: some View {
        Text("把常用的寫法打在這裡。\n每次都要換的字，按「插入空格」。\n要提醒自己的話，按「插入提示」。")
            .font(.title3)
            .lineSpacing(6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, textInset)
            .padding(.top, 8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: - 插入

    /// 排在內文下面，鍵盤出來時一起被推到鍵盤上方。
    /// 不放 `.keyboard` 工具列：iOS 26 會把它縮成一顆浮著的圓鈕。
    private var insertRow: some View {
        HStack(spacing: 20) {
            Spacer(minLength: 0)
            insertButton(L("插入提示"), systemImage: "parentheses") {
                insert("（）", caret: 1)
            }
            insertButton(L("插入空格"), systemImage: "underline") {
                insert("＿＿", caret: 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .overlay(alignment: .top) {
            Divider()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func insertButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 在游標處插入，游標停在第 caret 個字後面（提示要停在括號裡面）。
    /// 還沒點內文就按：先把游標放到內文最後面再插。
    private func insert(_ snippet: String, caret: Int) {
        if focus == .body {
            insertAtCaret(snippet, caret: caret, atEnd: false)
            return
        }
        focus = .body
        Task { @MainActor in
            // 等內文真的拿到游標。
            try? await Task.sleep(nanoseconds: 300_000_000)
            insertAtCaret(snippet, caret: caret, atEnd: true)
        }
    }

    /// TextEditor 在 iOS 17 拿不到游標位置，找到背後的 UITextView 直接插；找不到就加在最後面。
    private func insertAtCaret(_ snippet: String, caret: Int, atEnd: Bool) {
        guard focus == .body, let view = FirstResponder.current() as? UITextView else {
            text += snippet
            return
        }
        // 注音組到一半的字先定下來，不然會被插進去的字蓋掉。
        view.unmarkText()
        let length: Int = (view.text as NSString).length
        let location: Int = atEnd ? length : min(view.selectedRange.location, length)
        // 走 insertText 才會經過輸入系統，TextEditor 綁的字、復原都會跟上。
        // 有反白的字先取消反白，不然那段字會被蓋掉。
        view.selectedRange = NSRange(location: location, length: 0)
        view.insertText(snippet)
        view.selectedRange = NSRange(location: location + caret, length: 0)
    }
}

private struct HeaderPill: ViewModifier {
    let ink: Color
    let background: Color

    func body(content: Content) -> some View {
        content
            .font(.body.weight(.semibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(background, in: Capsule())
            .contentShape(Capsule())
    }
}
