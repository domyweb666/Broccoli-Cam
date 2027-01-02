import SwiftUI

/// 「我的回報」清單頁：最上面「回報新問題」，下面分「處理中」「已處理」兩區，每列一張工單。
/// 點一列進那張的對話頁；按「回報新問題」開一個空的對話頁，第一則送出後官網才開那張工單。
/// 每次出現在畫面上撈一次清單（從對話頁返回也會），開著時每 10 秒重撈；也可以往下拉
@MainActor
struct SupportChatListView: View {
    let config: SupportChatConfig
    let style: SupportChatStyle
    /// 對話頁出現時 true、離開時 false。app 用它藏起自己的分頁列（對話頁最下面是輸入列）
    var onChatVisible: (Bool) -> Void = { _ in }

    @State private var tickets: [SupportChatTicket] = []
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase = SupportChatPhase.loading
    /// 算「今天」「昨天」用的現在時間；每次撈到時更新
    @State private var now = Date()

    private var client: SupportChatClient {
        SupportChatClient(config: config)
    }

    private var openTickets: [SupportChatTicket] {
        tickets.filter { !$0.isResolved }
    }

    private var resolvedTickets: [SupportChatTicket] {
        tickets.filter(\.isResolved)
    }

    /// 重撈失敗、但之前撈過的清單還留著時，清單上面那一行小字
    private var failureMessage: String? {
        guard case let .failed(message) = phase else {
            return nil
        }
        return message
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SupportChatMetric.gapXL) {
                newTicketButton
                content
            }
            .padding(.horizontal, SupportChatMetric.gapL)
            .padding(.vertical, SupportChatMetric.gapL)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(style.canvas)
        .refreshable {
            await load()
        }
        .navigationTitle(SupportChatText.title)
        .navigationBarTitleDisplayMode(.inline)
        // 每次回到這頁（包括從對話頁返回）重撈一次，各張的新回覆數和設定頁的總數才會對
        .task(id: scenePhase) {
            while scenePhase == .active, !Task.isCancelled {
                await load()
                try? await Task.sleep(for: SupportChatMetric.listPollInterval)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if tickets.isEmpty {
            switch phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, SupportChatMetric.gapXXL)
            case let .failed(message):
                failedView(message)
            case .ready:
                emptyState
            }
        } else {
            if let message = failureMessage {
                Text(message)
                    .font(style.footnoteFont)
                    .foregroundStyle(style.textSecondary)
                    .padding(.horizontal, SupportChatMetric.gapXS)
            }
            if !openTickets.isEmpty {
                section(SupportChatText.sectionOpen, tickets: openTickets)
            }
            if !resolvedTickets.isEmpty {
                section(SupportChatText.sectionResolved, tickets: resolvedTickets)
            }
            Text(SupportChatText.listFooter)
                .font(style.footnoteFont)
                .foregroundStyle(style.textSecondary)
                .padding(.horizontal, SupportChatMetric.gapXS)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var newTicketButton: some View {
        NavigationLink {
            chatPage(conversationID: nil, ticketNo: nil)
        } label: {
            Label(SupportChatText.newTicket, systemImage: "plus")
                .font(style.bodyFont.weight(.semibold))
                .foregroundStyle(style.onAccent)
                .frame(maxWidth: .infinity, minHeight: SupportChatMetric.primaryHeight)
                .background(style.accent, in: cardShape)
                .contentShape(cardShape)
        }
        .buttonStyle(.plain)
    }

    private func section(_ title: String, tickets: [SupportChatTicket]) -> some View {
        VStack(alignment: .leading, spacing: SupportChatMetric.gapS) {
            Text(title)
                .font(style.footnoteFont)
                .foregroundStyle(style.textSecondary)
                .padding(.horizontal, SupportChatMetric.gapXS)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(tickets.enumerated()), id: \.element.id) { index, ticket in
                    if index > 0 {
                        Rectangle()
                            .fill(style.separator)
                            .frame(height: 1)
                    }
                    NavigationLink {
                        chatPage(conversationID: ticket.id, ticketNo: ticket.ticketNo)
                    } label: {
                        SupportChatTicketRow(ticket: ticket, now: now, style: style)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(style.surface, in: cardShape)
        }
    }

    /// 對話頁；出現、離開時告訴 app（藏分頁列用）
    private func chatPage(conversationID: String?, ticketNo: Int?) -> some View {
        SupportChatView(config: config, style: style, conversationID: conversationID, ticketNo: ticketNo)
            .onAppear {
                onChatVisible(true)
            }
            .onDisappear {
                onChatVisible(false)
            }
    }

    /// 還沒回報過：照第一次打開對話頁的樣子，說明改成指向上面的按鈕
    private var emptyState: some View {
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
            Text(SupportChatText.listEmptyBody)
                .font(style.bodyFont)
                .foregroundStyle(style.textPrimary)
            Text(SupportChatText.emptyNote)
                .font(style.footnoteFont)
                .foregroundStyle(style.textSecondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, SupportChatMetric.gapL)
        .padding(.top, SupportChatMetric.gapXXL)
        .frame(maxWidth: .infinity)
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
                    await load()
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
        .frame(maxWidth: .infinity)
        .padding(.top, SupportChatMetric.gapXXL)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SupportChatMetric.cardRadius, style: .continuous)
    }

    /// 撈清單。撈到就用各張的未讀加起來更新設定頁那一列；失敗時留著上次撈到的
    private func load() async {
        do {
            let fetched = try await client.tickets()
            tickets = fetched
            now = Date()
            phase = .ready
            SupportChatUnread.store(fetched.reduce(0) { $0 + $1.unread }, appSlug: config.appSlug)
        } catch {
            let failure = SupportChatError.wrap(error)
            guard failure != .cancelled else {
                return
            }
            phase = .failed(failure.userMessage)
        }
    }
}

/// 清單的一列：上面摘要和日期；下面「#2」加狀態（等多米回覆、1 則新回覆、點進去還能接著寫）。已處理的整列字變淡
struct SupportChatTicketRow: View {
    let ticket: SupportChatTicket
    let now: Date
    let style: SupportChatStyle

    private var mainColor: Color {
        ticket.isResolved ? style.textSecondary : style.textPrimary
    }

    private var dayLabel: String? {
        ticket.date.map { SupportChatDates.shortDayLabel($0, now: now, calendar: SupportChatDates.calendar) }
    }

    /// 沒有新回覆時第二行的字
    private var statusText: String {
        switch ticket.status {
        case SupportChatStatus.resolved: SupportChatText.resolvedHint
        case SupportChatStatus.answered: SupportChatText.answered
        default: SupportChatText.waitingReply
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SupportChatMetric.gapS) {
            HStack(alignment: .firstTextBaseline, spacing: SupportChatMetric.gapS) {
                Text(ticket.summary)
                    .font(style.bodyFont)
                    .foregroundStyle(mainColor)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let dayLabel {
                    Text(dayLabel)
                        .font(style.footnoteFont)
                        .foregroundStyle(style.textSecondary)
                }
            }
            HStack(spacing: SupportChatMetric.gapS) {
                Text(SupportChatText.ticketNumber(ticket.ticketNo))
                    .font(style.footnoteFont)
                    .foregroundStyle(style.textSecondary)
                if ticket.unread > 0 {
                    Text(SupportChatText.unreadBadge(ticket.unread))
                        .font(style.footnoteFont.weight(.semibold))
                        .foregroundStyle(style.onAccent)
                        .padding(.horizontal, SupportChatMetric.gapS)
                        .frame(minHeight: SupportChatMetric.pillHeight)
                        .background(style.accent, in: Capsule())
                } else {
                    Text(statusText)
                        .font(style.footnoteFont)
                        .foregroundStyle(style.textSecondary)
                }
            }
        }
        .padding(.horizontal, SupportChatMetric.gapL)
        .padding(.vertical, SupportChatMetric.gapM)
        .frame(maxWidth: .infinity, minHeight: SupportChatMetric.touch, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// 給語音朗讀：「#2，可以長按活動直接改時間嗎？，今天，1 則新回覆」
    private var spoken: String {
        let status = ticket.unread > 0 ? SupportChatText.unreadBadge(ticket.unread) : statusText
        let parts: [String?] = [SupportChatText.ticketNumber(ticket.ticketNo), ticket.summary, dayLabel, status]
        return JoinedText.clauses(parts.compactMap { $0 })
    }
}
