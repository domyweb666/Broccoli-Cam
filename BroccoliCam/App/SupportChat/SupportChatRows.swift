import SwiftUI
import UIKit

/// 文字泡泡：自己的靠右、主色底；多米的靠左、卡片底加細框。靠說話那一側的下角收小
struct SupportChatBubble: View {
    let text: String
    let mine: Bool
    let style: SupportChatStyle

    var body: some View {
        Text(text)
            .font(style.bodyFont)
            .foregroundStyle(mine ? style.onAccent : style.textPrimary)
            .padding(.horizontal, SupportChatMetric.gapM)
            .padding(.vertical, SupportChatMetric.gapS)
            .background(mine ? style.accent : style.surface, in: shape)
            .overlay {
                if !mine {
                    shape.stroke(style.separator, lineWidth: 1)
                }
            }
            .accessibilityLabel(SupportChatText.spoken(text, mine: mine))
    }

    private var shape: UnevenRoundedRectangle {
        let big = SupportChatMetric.radius
        let small = SupportChatMetric.tailRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: big,
            bottomLeadingRadius: mine ? big : small,
            bottomTrailingRadius: mine ? small : big,
            topTrailingRadius: big,
            style: .continuous
        )
    }
}

/// 官網上的一則：多米的上面有小字「多米」；只有圖沒有字時不畫空泡泡；下面一行時間
struct SupportChatMessageRow: View {
    let message: SupportChatMessage
    let client: SupportChatClient
    let style: SupportChatStyle
    let onOpenImage: (UIImage) -> Void

    var body: some View {
        VStack(alignment: message.isMine ? .trailing : .leading, spacing: SupportChatMetric.gapXS) {
            if !message.isMine {
                Text(SupportChatText.replier)
                    .font(style.footnoteFont)
                    .foregroundStyle(style.textSecondary)
                    .padding(.horizontal, SupportChatMetric.gapXS)
                    // 泡泡唸的時候已經說是多米
                    .accessibilityHidden(true)
            }
            if message.hasText {
                SupportChatBubble(text: message.body, mine: message.isMine, style: style)
            }
            if let path = message.attachmentURL {
                SupportChatRemoteImage(path: path, client: client, style: style, onOpen: onOpenImage)
            }
            if let status {
                Text(status)
                    .font(style.footnoteFont)
                    .foregroundStyle(style.textSecondary)
                    .padding(.horizontal, SupportChatMetric.gapXS)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isMine ? .trailing : .leading)
        .padding(message.isMine ? .leading : .trailing, SupportChatMetric.bubbleInset)
    }

    /// 「下午 2:18・已送出」（自己的）、「下午 5:40」（多米的）
    private var status: String? {
        guard let date = message.date else {
            return nil
        }
        let time = SupportChatDates.timeLabel(date, calendar: SupportChatDates.calendar)
        return message.isMine ? L("\(time)・\(SupportChatText.sent)") : time
    }
}

/// 自己剛送出、還沒拿到官網回覆的一則：「傳送中」；失敗時「沒送出去，點一下重試」
struct SupportChatOutgoingRow: View {
    let item: SupportChatOutgoing
    let style: SupportChatStyle
    let onRetry: () -> Void
    let onOpenImage: (UIImage) -> Void

    private var failed: Bool {
        item.status == .failed
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: SupportChatMetric.gapXS) {
            if !item.text.isEmpty {
                if failed {
                    Button(action: onRetry) {
                        SupportChatBubble(text: item.text, mine: true, style: style)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(SupportChatText.failed)
                } else {
                    SupportChatBubble(text: item.text, mine: true, style: style)
                }
            }
            if let preview = item.preview {
                Button {
                    onOpenImage(preview)
                } label: {
                    SupportChatThumbnail(image: preview, style: style)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SupportChatText.image)
                .accessibilityHint(SupportChatText.openImageHint)
            }
            statusLine
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, SupportChatMetric.bubbleInset)
    }

    @ViewBuilder private var statusLine: some View {
        if failed {
            Button(action: onRetry) {
                Label(SupportChatText.failed, systemImage: "exclamationmark.circle")
                    .font(style.footnoteFont)
                    .foregroundStyle(style.destructive)
                    .frame(minHeight: SupportChatMetric.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text(SupportChatText.sending)
                .font(style.footnoteFont)
                .foregroundStyle(style.textSecondary)
                .padding(.horizontal, SupportChatMetric.gapXS)
        }
    }
}
