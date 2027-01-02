import SwiftUI
import UIKit

/// 編輯某一篇腳本。從 ScriptListView 推進來，返回鈕就是系統的。
struct ScriptEditorView: View {
    let id: UUID
    var focusOnAppear = false

    @EnvironmentObject private var library: ScriptLibrary

    var body: some View {
        // 找不到這篇（被刪了）就留白，ScriptListView 會把這頁從 path 拿掉。
        if let item = library.item(id) {
            ScriptEditorContent(item: item, focusOnAppear: focusOnAppear)
                .id(id)
        } else {
            Color.clear
        }
    }
}

/// 編輯頁最後一次交給 library 的內容。放在參考型別裡，更新它不會讓畫面重算。
private final class ScriptEditorSync {
    var title: String
    var body: String

    init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

private struct ScriptEditorContent: View {
    private enum Field: Hashable {
        case title
        case body
    }

    let item: ScriptItem
    let focusOnAppear: Bool

    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var library: ScriptLibrary
    @EnvironmentObject private var templates: TemplateLibrary
    @FocusState private var focus: Field?

    // 打字只動這兩個，再交給 library 延遲併進列表；
    // 直接綁列表，每個字都要重新發布整個陣列，注音組字會被打斷。
    @State private var title: String
    @State private var text: String
    @State private var sync: ScriptEditorSync
    @State private var statsCache = ScriptStatsCache()
    @State private var confirmClear = false
    /// 「已取代內文・復原」（研究 21 改善 4）。
    @State private var undo: UndoNote?
    /// 閱讀狀態：分段線畫成橫線加「第 N 段」。打字時 TextEditor 沒辦法把那一行換成別的樣子，只露出 `---`。
    @State private var reading = false
    /// 「全部範本」打開的範本頁。
    @State private var showTemplates = false
    /// 「存成範本」：先帶著這篇的標題和內文讓他改，按了儲存才存。
    @State private var templateDraft: TemplateDraft?

    @ScaledMetric(relativeTo: .title2) private var baseSize: CGFloat = 22

    /// TextEditor 自己左右各縮 5pt，標題和預設文字要對齊它的字。
    private let editorPadding: CGFloat = 12
    private let textInset: CGFloat = 17

    init(item: ScriptItem, focusOnAppear: Bool) {
        self.item = item
        self.focusOnAppear = focusOnAppear
        _title = State(initialValue: item.title)
        _text = State(initialValue: item.body)
        _sync = State(initialValue: ScriptEditorSync(title: item.title, body: item.body))
    }

    private var fontSize: CGFloat {
        baseSize * CGFloat(settings.scriptTextScale)
    }

    /// 字數、時長、各段時長。上面的小標籤和底部列共用一份，字沒變就不重算。
    private var stats: ScriptStats {
        statsCache.stats(text: text, speechRate: settings.speechRate, choice: settings.spokenChoice,
                         segmented: settings.segmentedRecording, amount: settings.promptAmount)
    }

    // body 拆成幾層（版面、工具列、範本頁、監聽），串太長編譯器會算不完。
    var body: some View {
        observed
            .task {
                guard focusOnAppear else { return }
                // 等推頁動畫跑完再叫鍵盤，太早設會被吃掉。
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !Task.isCancelled { focus = .body }
            }
            .onDisappear {
                library.flush()
            }
    }

    private var observed: some View {
        withTemplates
            .onChange(of: title) { _, new in
                // 標題欄按換行等於跳到內文。
                if new.contains(where: { $0.isNewline }) {
                    title = new.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
                    focus = .body
                } else {
                    stage()
                }
            }
            .onChange(of: text) { _, _ in
                stage()
            }
            .onChange(of: focus) { _, new in
                if new == nil { library.commitDrafts() }
            }
            .onChange(of: item.title) { _, new in
                guard new != sync.title, !library.hasDraft(item.id) else { return }
                sync.title = new
                title = new
            }
            .onChange(of: item.body) { _, new in
                // 只有別的地方改了這篇才同步進來；自己剛交出去的內容不能倒灌，不然會蓋掉新打的字。
                guard new != sync.body, !library.hasDraft(item.id) else { return }
                sync.body = new
                text = new
            }
    }

    private var withTemplates: some View {
        withToolbar
            .sheet(isPresented: $showTemplates) {
                TemplateListView { template in
                    showTemplates = false
                    apply(template)
                }
            }
            .sheet(item: $templateDraft) { draft in
                TemplateEditorView(draft: draft) { name, body in
                    let id: UUID = templates.add(name: name, body: body)
                    undo = UndoNote(L("已存成範本")) {
                        templates.delete(id)
                    }
                }
            }
    }

    private var withToolbar: some View {
        layout
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    toolbarButtons
                }
            }
            .alert("清空內文？", isPresented: $confirmClear) {
                Button("清空", role: .destructive) {
                    text = ""
                }
                Button("取消", role: .cancel) {}
            }
    }

    // 底部列直接排在內文下面，不用 safeAreaInset 疊：TextEditor 的框到它上緣為止，
    // 游標不可能被蓋住；鍵盤出來時整排一起被推到鍵盤上方。
    private var layout: some View {
        VStack(spacing: 0) {
            if let message = library.errorMessage {
                ScriptErrorBanner(message: message) {
                    library.errorMessage = nil
                }
            }
            if let message = templates.errorMessage {
                ScriptErrorBanner(message: message) {
                    templates.errorMessage = nil
                }
            }
            titleField
            Divider()
                .padding(.horizontal, textInset)
            ScriptSegmentChips(durations: stats.durations, inset: textInset)
            // 內文空著才出現，有字就收起來，不佔打字的地方。
            if text.isEmpty {
                ScriptTemplateStrip(templates: templates.myEntries + templates.builtinEntries, inset: textInset,
                                    onAll: {
                                        focus = nil
                                        showTemplates = true
                                    },
                                    onPick: { template in
                                        apply(template)
                                    })
            }
            Group {
                if reading {
                    ScriptReadingView(text: text, fontSize: fontSize, inset: textInset) {
                        // 點一下回到打字。
                        reading = false
                        focus = .body
                    }
                } else {
                    bodyEditor
                }
            }
            .undoToast($undo)
            if !settings.segmentedRecording, stats.hasDivider {
                HStack(spacing: 8) {
                    Text("現在會一次錄到底，分段線只當分隔。")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("改成一段一段錄") { settings.segmentedRecording = true }
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .frame(minHeight: 44)
                        .buttonStyle(.plain)
                }
                .font(.footnote)
                .padding(.horizontal, textInset)
            }
            if focus == .body {
                insertDividerRow
            }
            bottomBar
        }
    }

    private var titleField: some View {
        TextField("標題", text: $title, axis: .vertical)
            .font(.title3.weight(.bold))
            .lineLimit(1...3)
            .focused($focus, equals: .title)
            .padding(.horizontal, textInset)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
    }

    private var bodyEditor: some View {
        TextEditor(text: $text)
            .font(.system(size: fontSize))
            .lineSpacing(fontSize * 0.35)
            .focused($focus, equals: .body)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .padding(.horizontal, editorPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    placeholder
                }
            }
    }

    private var placeholder: some View {
        Text("把整篇稿子貼在這裡。\n想分段，在要切開的地方按鍵盤上方的「插入分段」。空行只是排版，不會切段。")
            .font(.system(size: fontSize))
            .lineSpacing(fontSize * 0.35)
            .foregroundStyle(.secondary)
            .padding(.horizontal, textInset)
            .padding(.top, 8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: - 工具列

    @ViewBuilder
    private var toolbarButtons: some View {
        Button {
            focus = nil
            reading.toggle()
        } label: {
            Image(systemName: reading ? "pencil" : "eye")
        }
        .accessibilityLabel(reading ? "回到編輯" : "預覽分段")
        if focus != nil {
            Button {
                focus = nil
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
            }
            .accessibilityLabel("收起鍵盤")
        }
        ShareLink(item: shareText, subject: Text(ScriptItem.displayTitle(title: title, body: text))) {
            Label("分享", systemImage: "square.and.arrow.up")
        }
        .disabled(shareText.isEmpty)
        Menu {
            menuButtons
        } label: {
            Label("更多", systemImage: "ellipsis.circle")
        }
    }

    @ViewBuilder
    private var menuButtons: some View {
        Button {
            // 不先問，直接取代，底部出「已取代內文・復原」。
            // 系統問要不要允許貼上時按了不允許，拿到的是 nil，什麼都不動、也不出提示。
            if let pasted = UIPasteboard.general.string {
                let old: String = text
                text = pasted
                if old != pasted {
                    undo = UndoNote(L("已取代內文")) {
                        text = old
                    }
                }
            }
        } label: {
            Label("貼上並取代", systemImage: "doc.on.clipboard")
        }
        Button {
            focus = nil
            templateDraft = TemplateDraft(name: title.trimmingCharacters(in: .whitespacesAndNewlines), body: text)
        } label: {
            Label("存成範本", systemImage: "rectangle.grid.1x2")
        }
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button {
            changeScale(by: 0.1)
        } label: {
            Label("字放大", systemImage: "textformat.size.larger")
        }
        .disabled(!canGrow)
        Button {
            changeScale(by: -0.1)
        } label: {
            Label("字縮小", systemImage: "textformat.size.smaller")
        }
        .disabled(!canShrink)
        Divider()
        Button(role: .destructive) {
            confirmClear = true
        } label: {
            Label("清空", systemImage: "trash")
        }
        .disabled(text.isEmpty)
    }

    private var shareText: String {
        ScriptItem.shareText(title: title, body: text)
    }

    // MARK: - 底部列

    /// 打內文時才出現，排在底部列上面。
    /// 不放 `.keyboard` 工具列：iOS 26 會把它縮成一顆浮著的圓鈕，壓在「使用這篇」上。
    private var insertDividerRow: some View {
        HStack {
            Spacer()
            Button {
                insertDivider()
            } label: {
                Label("插入分段", systemImage: "rectangle.split.1x2")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            ScriptStatsText(countText: stats.countText, detail: stats.detail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                sizeButton("A−", label: L("字縮小"), enabled: canShrink, delta: -0.1)
                sizeButton("A＋", label: L("字放大"), enabled: canGrow, delta: 0.1)
            }
            useButton
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
        // 再大就擠不下三樣東西了；內文本身照樣跟著系統字級放大。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func sizeButton(_ symbol: String, label: String, enabled: Bool, delta: Double) -> some View {
        Button {
            changeScale(by: delta)
        } label: {
            Text(symbol)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.3))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var useButton: some View {
        if library.isActive(item.id) {
            Text("使用中")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.good)
                .modifier(UsePill(background: Theme.good.opacity(0.18)))
        } else {
            Button {
                library.setActive(item.id)
                settings.showScriptAgain()
            } label: {
                Text("使用這篇")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .modifier(UsePill(background: Theme.accent))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 動作

    private var canGrow: Bool { settings.scriptTextScale < 1.8 - 0.01 }
    private var canShrink: Bool { settings.scriptTextScale > 0.8 + 0.01 }

    /// 先乘 10 取整再除回來，0.1 累加不會變成 1.2000000000000002。
    private func changeScale(by delta: Double) {
        let next: Double = ((settings.scriptTextScale + delta) * 10).rounded() / 10
        settings.scriptTextScale = min(max(next, 0.8), 1.8)
    }

    /// 在游標處插一條分段線。前面不是行首就先換行，後面一定換行，分段線自己佔一整行。
    /// TextEditor 在 iOS 17 拿不到游標位置，找到背後的 UITextView 直接插；找不到就加在最後面。
    private func insertDivider() {
        guard let view = FirstResponder.current() as? UITextView else {
            let lead: String = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
            text += lead + ScriptSegments.dividerText + "\n"
            return
        }
        let source = view.text as NSString
        let location: Int = min(view.selectedRange.location, source.length)
        let before: String = location > 0 ? source.substring(with: NSRange(location: location - 1, length: 1)) : "\n"
        let lead: String = before == "\n" ? "" : "\n"
        // 走 insertText 才會經過輸入系統，TextEditor 綁的字、復原都會跟上。
        // 有反白的字先取消反白，不然那段字會被分段線蓋掉。
        view.selectedRange = NSRange(location: location, length: 0)
        view.insertText(lead + ScriptSegments.dividerText + "\n")
    }

    /// 把範本填進內文。標題空著就順便用範本的名字；按錯了底部可以復原。
    private func apply(_ template: TemplateEntry) {
        let oldTitle: String = title
        let oldText: String = text
        text = template.body
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            title = template.name
        }
        undo = UndoNote(L("已套用範本")) {
            title = oldTitle
            text = oldText
        }
    }

    private func stage() {
        guard sync.title != title || sync.body != text else { return }
        sync.title = title
        sync.body = text
        library.stage(id: item.id, title: title, body: text)
        // 鍵盤已經收了（清空、貼上、收鍵盤時才定下來的注音）就不等了。
        if focus == nil { library.commitDrafts() }
    }
}

private struct UsePill: ViewModifier {
    let background: Color

    func body(content: Content) -> some View {
        content
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .hug(most: 120)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(background, in: Capsule())
            .contentShape(Capsule())
    }
}

/// 編輯頁顯示的字數、預估時長、段數、各段時長。
/// 以前底部列和上面的小標籤各算各的，長稿每打一個字要把全文掃好幾遍；現在一起算一次。
/// 算法和以前一樣，顯示的字一模一樣。
private struct ScriptStats {
    let countText: String
    let detail: String
    /// 每一段各自要講多久，兩段以上才有。
    let durations: [String]
    /// 稿子裡有插分段線。
    let hasDivider: Bool

    init(text: String, speechRate: Double, choice: SpokenChoice, segmented: Bool, amount: PromptAmount) {
        let language: SpokenLanguage = .pick(script: text, choice: choice, screen: AppLanguage.code)
        let count: Int = ScriptSegments.spokenCount(text, language: language)
        countText = language.countText(count)
        hasDivider = text.components(separatedBy: "\n").contains { ScriptSegments.isDivider($0) }
        // 提綱是用自己的話講，照字數估的時長不準。
        if amount == .outline {
            durations = []
            if count > 0 {
                let points: Int = ScriptSegments.outline(of: text, segmented: segmented).count
                detail = points > 1 ? L("\(points) 段") : ""
            } else {
                detail = ""
            }
            return
        }
        let segments = ScriptSegments.segments(of: text, segmented: segmented)
        if segments.count > 1 {
            durations = segments.map { segment in
                ScriptSegments.formatDuration(
                    ScriptSegments.estimatedSeconds(segment, charsPerMinute: speechRate, language: language))
            }
        } else {
            durations = []
        }
        guard count > 0 else {
            detail = ""
            return
        }
        // 和 ScriptSegments.estimatedSeconds(text, ...) 同一個算法，字數上面已經數過了。
        let rate: Double = language.readingRate(setting: speechRate)
        let seconds: TimeInterval = rate > 0 ? Double(count) / rate * 60 : 0
        let duration: String = ScriptSegments.formatDuration(seconds)
        detail = segments.count > 1 ? L("約 \(duration) · \(segments.count) 段") : L("約 \(duration)")
    }
}

/// 記著上一次算的，字和設定都沒變就直接拿。放在參考型別裡，更新它不會讓畫面重算。
private final class ScriptStatsCache {
    private var key: (text: String, speechRate: Double, choice: SpokenChoice, segmented: Bool, amount: PromptAmount)?
    private var value: ScriptStats?

    func stats(text: String, speechRate: Double, choice: SpokenChoice, segmented: Bool,
               amount: PromptAmount) -> ScriptStats {
        if let key, let value, key.speechRate == speechRate, key.choice == choice, key.segmented == segmented,
           key.amount == amount, key.text == text {
            return value
        }
        let computed = ScriptStats(text: text, speechRate: speechRate, choice: choice, segmented: segmented, amount: amount)
        key = (text, speechRate, choice, segmented, amount)
        value = computed
        return computed
    }
}

/// 字數、預估時長、段數。
private struct ScriptStatsText: View {
    let countText: String
    let detail: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(detail.isEmpty ? countText : countText + " · " + detail)
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(countText)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

/// 每一段各自要講多久，兩段以上才顯示。
private struct ScriptSegmentChips: View {
    let durations: [String]
    let inset: CGFloat

    var body: some View {
        let chips: [String] = durations
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { index, duration in
                        Text("第 \(index + 1) 段 \(duration)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                }
                .padding(.horizontal, inset)
            }
            .padding(.vertical, 6)
        }
    }
}

/// 內文空著時，標題下面那一排範本：最前面「全部範本」打開範本頁，後面先排自己的、再排內建的。
/// 按一顆就把那份架構填進內文。
private struct ScriptTemplateStrip: View {
    let templates: [TemplateEntry]
    let inset: CGFloat
    let onAll: () -> Void
    let onPick: (TemplateEntry) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button(action: onAll) {
                    Label("全部範本", systemImage: "rectangle.grid.1x2")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Theme.accent.opacity(0.2), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("script-template-all")
                ForEach(templates) { template in
                    Button {
                        onPick(template)
                    } label: {
                        Text(template.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            // 自己取的名字可能很長，留得下別顆。
                            .frame(maxWidth: 220)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Color.white.opacity(0.10), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("套用範本：\(template.name)"))
                    .accessibilityIdentifier("script-template-" + template.ref.key)
                }
            }
            .padding(.horizontal, inset)
        }
        .padding(.vertical, 6)
    }
}

/// 閱讀狀態的稿子：各段照原樣（空行、換行都留著），分段線畫成一條橫線，中間一個小膠囊寫「第 N 段」。
private struct ScriptReadingView: View {
    let text: String
    let fontSize: CGFloat
    let inset: CGFloat
    let onTap: () -> Void

    var body: some View {
        let parts: [String] = ScriptSegments.split(text)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if parts.count > 1 {
                        ScriptDividerRow(number: index + 1)
                    }
                    Text(part)
                        .font(.system(size: fontSize))
                        .lineSpacing(fontSize * 0.35)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, inset)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 一條細橫線，中間一個小膠囊寫「第 N 段」。
private struct ScriptDividerRow: View {
    let number: Int

    var body: some View {
        HStack(spacing: 8) {
            line
            Text("第 \(number) 段")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.15), in: Capsule())
                .fixedSize()
            line
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.4))
            .frame(height: 1)
    }
}

/// 找出現在正在打字的那個輸入框。對整個 App 送一個沒有目標的動作，第一個接到的就是它。
/// 範本的修改頁（TemplateEditorView）也用。
enum FirstResponder {
    fileprivate static weak var found: UIResponder?

    static func current() -> UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.broccoliCaptureFirstResponder(_:)),
                                        to: nil, from: nil, for: nil)
        return found
    }
}

private extension UIResponder {
    @objc func broccoliCaptureFirstResponder(_ sender: Any?) {
        FirstResponder.found = self
    }
}
