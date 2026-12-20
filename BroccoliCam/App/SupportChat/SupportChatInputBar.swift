import PhotosUI
import SwiftUI

/// 對話頁最下面那一排：附圖鈕、多行輸入框、傳送鈕；選了圖上面多一排預覽，可以拿掉
struct SupportChatInputBar: View {
    @Binding var text: String
    @Binding var attachment: SupportChatAttachment?
    @Binding var pickedItem: PhotosPickerItem?
    var focus: FocusState<Bool>.Binding
    /// 選好的圖還在壓縮
    let preparing: Bool
    /// 先不能送：新的一張，第一則還在送或沒送出去（等它拿到工單 id）
    var locked = false
    let style: SupportChatStyle
    let onSend: () -> Void

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var tooLong: Bool {
        trimmed.count > SupportChatText.maxLength
    }

    /// 沒字也沒圖、字太多、圖還在壓、第一則還沒送成功的時候不能送
    private var canSend: Bool {
        (!trimmed.isEmpty || attachment != nil) && !tooLong && !preparing && !locked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SupportChatMetric.gapS) {
            if preparing {
                ProgressView()
                    .frame(width: SupportChatMetric.previewSide, height: SupportChatMetric.previewSide)
                    .padding(.leading, SupportChatMetric.touch + SupportChatMetric.gapS)
            } else if let item = attachment {
                preview(item)
            }
            if tooLong {
                Text(SupportChatText.tooLong)
                    .font(style.footnoteFont)
                    .foregroundStyle(style.destructive)
                    .padding(.leading, SupportChatMetric.touch + SupportChatMetric.gapS)
            }
            HStack(alignment: .bottom, spacing: SupportChatMetric.gapS) {
                attachButton
                field
                sendButton
            }
        }
        .padding(.horizontal, SupportChatMetric.gapM)
        .padding(.vertical, SupportChatMetric.gapS)
        .background(style.canvas)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(style.separator)
                .frame(height: 1)
        }
    }

    private var attachButton: some View {
        PhotosPicker(selection: $pickedItem, matching: .images) {
            Image(systemName: "paperclip")
                .font(.title3)
                .dynamicTypeSize(...SupportChatMetric.iconTypeCap)
                .foregroundStyle(style.textSecondary)
                .frame(width: SupportChatMetric.touch, height: SupportChatMetric.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(preparing)
        .accessibilityLabel(SupportChatText.attach)
    }

    private var field: some View {
        TextField(
            SupportChatText.placeholder,
            text: $text,
            prompt: Text(SupportChatText.placeholder).foregroundStyle(style.textSecondary),
            axis: .vertical
        )
        .lineLimit(1 ... SupportChatMetric.fieldLines)
        .font(style.bodyFont)
        .foregroundStyle(style.textPrimary)
        .focused(focus)
        .padding(.horizontal, SupportChatMetric.gapL)
        .padding(.vertical, SupportChatMetric.gapS)
        .frame(minHeight: SupportChatMetric.touch)
        .background(style.surface, in: fieldShape)
        .overlay {
            fieldShape.stroke(style.fieldBorder, lineWidth: 1)
        }
    }

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SupportChatMetric.fieldRadius, style: .continuous)
    }

    private var sendButton: some View {
        Button(action: onSend) {
            Image(systemName: "arrow.up")
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...SupportChatMetric.iconTypeCap)
                .foregroundStyle(canSend ? style.onAccent : style.textDisabled)
                .frame(width: SupportChatMetric.touch, height: SupportChatMetric.touch)
                .background(canSend ? style.accent : style.surfaceMuted, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .accessibilityLabel(SupportChatText.send)
    }

    private func preview(_ item: SupportChatAttachment) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Image(uiImage: item.preview)
                .resizable()
                .scaledToFill()
                .frame(width: SupportChatMetric.previewSide, height: SupportChatMetric.previewSide)
                .clipShape(RoundedRectangle(cornerRadius: SupportChatMetric.radius, style: .continuous))
                .accessibilityLabel(SupportChatText.attachmentPreview)
            Button {
                attachment = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .dynamicTypeSize(...SupportChatMetric.iconTypeCap)
                    .foregroundStyle(style.textSecondary)
                    .frame(width: SupportChatMetric.touch, height: SupportChatMetric.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SupportChatText.removeAttachment)
        }
        .padding(.leading, SupportChatMetric.touch + SupportChatMetric.gapS)
    }
}
