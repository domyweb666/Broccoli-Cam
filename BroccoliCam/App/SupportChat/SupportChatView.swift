import Accessibility
import PhotosUI
import SwiftUI

/// 對話還是空的時候畫面顯示哪一種；有訊息就一律顯示對話
enum SupportChatPhase: Equatable {
    case loading
    case ready
    case failed(String)
}

/// 一張工單的對話頁：沒有訊息時是說明，有訊息時是對話；最下面一排輸入列，鍵盤叫出來時跟著上來。
/// 從清單點某一張進來時帶那張的 id；按「回報新問題」進來時沒有 id，第一則送出後拿到官網開的那張，就變成那張的對話頁。
/// 開著時每 3 秒撈一次新訊息（安靜 5 分鐘後放慢），離開畫面或 app 不在前景就停
@MainActor
struct SupportChatView: View {
    let config: SupportChatConfig
    let style: SupportChatStyle

    /// 這一頁是哪張工單；nil＝新的一張，第一則還沒送成功
    @State private var conversationID: String?
    /// 畫面標題的「#2」；新的一張是 nil
    @State private var ticketNo: Int?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var thread = SupportChatThread()
    @State private var phase = SupportChatPhase.loading
    /// 上一次撈失敗了：提示只跳一次，撈成功再收起
    @State private var pollFailed = false
    /// 最近一次送出或收到訊息，決定多久撈一次
    @State private var lastActivity = Date()
    /// 上方的提示（沒網路、沒送出去的原因）；點一下收起，連線恢復、送成功也會收起
    @State private var notice: String?
    @State private var draft = ""
    /// 上次打到一半的字放回來了。放回來之前不存，免得用空的蓋掉
    @State private var draftRestored = false
    @State private var attachment: SupportChatAttachment?
    @State private var pickedItem: PhotosPickerItem?
    @State private var preparingImage = false
    @State private var viewing: SupportChatViewedImage?
    /// 送出前的關卡：還沒同意「文字會交給 AI」就先打開說明頁
    @State private var gate: SupportChatSendGate
    /// 算「今天」「昨天」用的現在時間；每次撈到、送出時更新，開著跨過午夜也會對
    @State private var now = Date()
    @FocusState private var typing: Bool

    /// conversationID、ticketNo 都不給＝回報新問題
    init(config: SupportChatConfig, style: SupportChatStyle, conversationID: String? = nil, ticketNo: Int? = nil) {
        self.config = config
        self.style = style
        _conversationID = State(initialValue: conversationID)
        _ticketNo = State(initialValue: ticketNo)
        _gate = State(initialValue: SupportChatSendGate(consent: SupportChatConsent(appSlug: config.appSlug)))
        // 新的一張沒東西好撈，直接顯示說明
        _phase = State(initialValue: conversationID == nil ? .ready : .loading)
    }

    private var draftBox: SupportChatDraftBox {
        SupportChatDraftBox(appSlug: config.appSlug)
    }

    private var client: SupportChatClient {
        SupportChatClient(config: config)
    }

    /// 新的一張在第一則送成功之前不能再送：還沒有工單 id，再送一則官網會再開一張
    private var waitingForTicket: Bool {
        conversationID == nil && thread.hasOutgoing
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(style.canvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SupportChatInputBar(
                    text: $draft,
                    attachment: $attachment,
                    pickedItem: $pickedItem,
                    focus: $typing,
                    preparing: preparingImage,
                    locked: waitingForTicket,
                    style: style,
                    onSend: send
                )
            }
            .overlay(alignment: .top) {
                noticeBanner
            }
            .navigationTitle(SupportChatText.ticketTitle(ticketNo))
            .navigationBarTitleDisplayMode(.inline)
            // 回到前景時 id 變了會重跑（先撈一次）；離開畫面時自動取消
            .task(id: scenePhase) {
                await poll()
            }
            .onChange(of: pickedItem) {
                preparePicked()
            }
            .onAppear {
                SupportChatUnread.chatIsOpen = true
                restoreDraft()
            }
            .onChange(of: draft) {
                keepDraft()
            }
            .onDisappear {
                SupportChatUnread.chatIsOpen = false
            }
            .fullScreenCover(item: $viewing) { viewed in
                SupportChatImageViewer(image: viewed.image)
            }
            // 往下滑關掉跟按「先不要」一樣：什麼都不送，字和圖留在輸入列
            .sheet(item: $gate.asking) { _ in
                SupportChatConsentView(
                    style: style,
                    onAgree: agreeAndContinue,
                    onDecline: { gate.decline() }
                )
            }
    }

    @ViewBuilder private var content: some View {
        if !thread.isEmpty {
            conversation
        } else {
            switch phase {
            case .loading:
                ProgressView()
            case let .failed(message):
                failedView(message)
            case .ready:
                emptyState
            }
        }
    }

    private var conversation: some View {
        let rows = thread.rows(now: now, calendar: SupportChatDates.calendar)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: SupportChatMetric.gapM) {
                    ForEach(rows) { row in
                        rowView(row)
                    }
                }
                .padding(.horizontal, SupportChatMetric.gapL)
                .padding(.vertical, SupportChatMetric.gapM)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            // 新訊息進來（撈到的、自己送的）捲到底
            .onChange(of: rows.last?.id) { _, lastID in
                scrollToEnd(proxy, to: lastID)
            }
            .onChange(of: typing) { _, focused in
                if focused {
                    scrollToEnd(proxy, to: rows.last?.id, delay: SupportChatMetric.keyboardDelay)
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: SupportChatRow) -> some View {
        switch row {
        case let .day(label):
            Text(label)
                .font(style.footnoteFont)
                .foregroundStyle(style.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, SupportChatMetric.gapS)
                .accessibilityAddTraits(.isHeader)
        case let .message(message):
            SupportChatMessageRow(message: message, client: client, style: style, onOpenImage: openImage)
        case let .outgoing(item):
            SupportChatOutgoingRow(
                item: item,
                style: style,
                onRetry: { retry(item.clientID) },
                onOpenImage: openImage
            )
        }
    }

    private var emptyState: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: SupportChatMetric.gapL) {
                    Image(systemName: "text.bubble")
                        .font(.title)
                        .dynamicTypeSize(...SupportChatMetric.iconTypeCap)
                        .foregroundStyle(style.accent)
                        .frame(width: SupportChatMetric.emptyIcon, height: SupportChatMetric.emptyIcon)
                        .background(style.surface, in: Circle())
                        .overlay {
                            Circle()
                                .stroke(style.separator, lineWidth: 1)
                        }
                        .accessibilityHidden(true)
                    Text(SupportChatText.emptyTitle)
                        .font(style.titleFont)
                        .foregroundStyle(style.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(SupportChatText.emptyBody)
                        .font(style.bodyFont)
                        .foregroundStyle(style.textPrimary)
                    Text(SupportChatText.emptyNote)
                        .font(style.footnoteFont)
                        .foregroundStyle(style.textSecondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, SupportChatMetric.gapXXL)
                .padding(.vertical, SupportChatMetric.gapXL)
                // 字不多時置中；字放大到超過一頁就能捲
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: SupportChatMetric.gapL) {
            Text(message)
                .font(style.bodyFont)
                .foregroundStyle(style.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                phase = .loading
                Task {
                    await refresh()
                }
            } label: {
                Text(SupportChatText.retryLoad)
                    .font(style.bodyFont.weight(.semibold))
                    .foregroundStyle(style.accent)
                    .padding(.horizontal, SupportChatMetric.gapL)
                    .frame(minHeight: SupportChatMetric.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(SupportChatMetric.gapXXL)
    }

    @ViewBuilder private var noticeBanner: some View {
        if let message = notice {
            Button {
                notice = nil
            } label: {
                Text(message)
                    .font(style.footnoteFont)
                    .foregroundStyle(style.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, SupportChatMetric.gapL)
                    .padding(.vertical, SupportChatMetric.gapS)
                    .frame(minHeight: SupportChatMetric.touch)
                    .background(style.surface, in: noticeShape)
                    .overlay {
                        noticeShape.stroke(style.separator, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, SupportChatMetric.gapL)
            .padding(.top, SupportChatMetric.gapS)
            .accessibilityHint(SupportChatText.dismissNotice)
            .transition(.opacity)
        }
    }

    private var noticeShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SupportChatMetric.radius, style: .continuous)
    }
}

// MARK: - 撈訊息、送訊息

private extension SupportChatView {
    /// 打開時把上次沒送出的字放回輸入框，只做一次
    func restoreDraft() {
        guard !draftRestored else {
            return
        }
        draftRestored = true
        let saved = draftBox.text(for: conversationID)
        if draft.isEmpty, !saved.isEmpty {
            draft = saved
        }
    }

    /// 存下還沒送成功的字。delivered 是剛送成功的那一則，不算在內
    func keepDraft(except delivered: String? = nil) {
        guard draftRestored else {
            return
        }
        let waiting = thread.outgoing.filter { $0.clientID != delivered }.map(\.text)
        draftBox.save(SupportChatDraftBox.pending(outgoing: waiting, draft: draft), for: conversationID)
    }

    /// 先撈一次，之後隔幾秒一次。task 被取消（離開畫面、app 不在前景）迴圈就停
    func poll() async {
        guard scenePhase == .active else {
            return
        }
        await refresh()
        while !Task.isCancelled {
            try? await Task.sleep(for: SupportChatMetric.pollInterval(lastActivity: lastActivity, failed: pollFailed))
            // 正在送的時候這一輪先不撈，免得同一則在畫面上出現兩次
            if !Task.isCancelled, !thread.isSending {
                await refresh()
            }
        }
    }

    /// 撈這張工單的新訊息。撈過官網就把這張記成讀過；設定頁的總數等回到清單頁重撈時更新。
    /// 新的一張還沒有 id，沒東西好撈
    func refresh() async {
        guard let conversationID else {
            return
        }
        do {
            let page = try await client.messages(conversationID: conversationID, after: thread.cursor)
            thread.merge(fetched: page.messages)
            keepDraft()
            if let ticket = page.conversation {
                ticketNo = ticket.ticketNo
            }
            now = Date()
            if !page.messages.isEmpty {
                lastActivity = now
            }
            phase = .ready
            if pollFailed {
                notice = nil
            }
            pollFailed = false
        } catch {
            let failure = SupportChatError.wrap(error)
            guard failure != .cancelled else {
                return
            }
            if thread.isEmpty, phase != .ready {
                phase = .failed(failure.userMessage)
            } else if !pollFailed {
                show(failure.userMessage)
            }
            pollFailed = true
        }
    }

    /// 按下傳送：還沒同意就先打開說明頁，字和圖不動。同意過的先放上畫面標「傳送中」，清掉輸入框，再送
    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let picked = attachment
        guard !text.isEmpty || picked != nil, text.count <= SupportChatText.maxLength, !waitingForTicket else {
            return
        }
        guard gate.pass(.draft) else {
            typing = false
            return
        }
        let item = thread.enqueue(text: text, jpeg: picked?.jpeg, preview: picked?.preview, at: Date())
        draft = ""
        attachment = nil
        now = Date()
        lastActivity = now
        Task {
            await deliver(item)
        }
    }

    /// 送出去；成功換成官網回的那則，失敗標「沒送出去」（重送用同一個 client_id）。
    /// 新的一張送成功時，記下官網開的那張工單，之後送、撈都帶它的 id
    func deliver(_ item: SupportChatOutgoing) async {
        do {
            let response = try await client.send(item.draft, conversationID: conversationID)
            let message = response.message
            if conversationID == nil {
                // 之後的草稿改存在這張工單底下
                draftBox.save("", for: nil)
                conversationID = response.conversation.id
                ticketNo = response.conversation.ticketNo
            }
            if let path = message.attachmentURL, let preview = item.preview {
                SupportChatImageCache.store(preview, for: path)
            }
            thread.markSent(clientID: item.clientID, as: message)
            keepDraft(except: item.clientID)
            notice = nil
        } catch {
            thread.markFailed(clientID: item.clientID)
            let failure = SupportChatError.wrap(error)
            if failure != .cancelled {
                show(failure.userMessage)
            }
        }
    }

    /// 重送也過一次關卡：說明改版後還沒同意新的，要先問
    func retry(_ clientID: String) {
        guard gate.pass(.retry(clientID: clientID)) else {
            typing = false
            return
        }
        guard let item = thread.retry(clientID: clientID) else {
            return
        }
        Task {
            await deliver(item)
        }
    }

    /// 說明頁按了「同意並送出」：接著做剛才要做的事
    func agreeAndContinue() {
        guard let action = gate.agree() else {
            return
        }
        switch action {
        case .draft: send()
        case let .retry(clientID): retry(clientID)
        }
    }

    /// 相簿選了一張：在背景壓成 JPEG，好了放進輸入列的預覽
    func preparePicked() {
        guard let item = pickedItem else {
            return
        }
        pickedItem = nil
        preparingImage = true
        Task {
            let prepared = await SupportChatImagePrep.attachment(from: item)
            preparingImage = false
            if let prepared {
                attachment = prepared
            } else {
                show(SupportChatText.pickFailed)
            }
        }
    }

    func openImage(_ image: UIImage) {
        viewing = SupportChatViewedImage(image: image)
    }

    /// 上方跳一句提示，語音朗讀也唸出來
    func show(_ message: String) {
        withAnimation(reduceMotion ? nil : SupportChatMetric.motion) {
            notice = message
        }
        AccessibilityNotification.Announcement(message).post()
    }

    /// 捲到最後一則。等版面排好（鍵盤升完）再捲，不然會差一截
    func scrollToEnd(_ proxy: ScrollViewProxy, to id: String?, delay: Duration = .zero) {
        guard let id else {
            return
        }
        Task {
            try? await Task.sleep(for: delay)
            withAnimation(reduceMotion ? nil : SupportChatMetric.motion) {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
    }
}
