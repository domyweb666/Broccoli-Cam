import SwiftUI

/// 第一次送出前的說明頁：文字會交給誰、做什麼用，同意了才送。
/// 兩顆按鈕固定在最下面，字放大時只有上面的說明會捲
struct SupportChatConsentView: View {
    let style: SupportChatStyle
    let onAgree: () -> Void
    let onDecline: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// 一般字級開半頁多一點就放得下；字放大後直接開滿
    private var detents: Set<PresentationDetent> {
        typeSize > .xLarge ? [.large] : [.fraction(SupportChatMetric.consentFraction), .large]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SupportChatMetric.gapL) {
                Text(SupportChatText.consentTitle)
                    .font(style.titleFont)
                    .accessibilityAddTraits(.isHeader)
                Text(SupportChatText.consentSorting)
                    .font(style.bodyFont)
                Text(SupportChatText.consentDebugging)
                    .font(style.bodyFont)
            }
            .foregroundStyle(style.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SupportChatMetric.gapXL)
            .padding(.top, SupportChatMetric.gapXXL)
            .padding(.bottom, SupportChatMetric.gapL)
        }
        .scrollBounceBehavior(.basedOnSize)
        // 字大到要捲時，一打開先閃一下捲軸，看得出下面還有
        .scrollIndicatorsFlash(onAppear: true)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            buttons
        }
        .background(style.canvas)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    private var buttons: some View {
        VStack(spacing: SupportChatMetric.gapS) {
            Button(action: onAgree) {
                Text(SupportChatText.consentAgree)
                    .font(style.bodyFont.weight(.semibold))
                    .foregroundStyle(style.onAccent)
                    .padding(.horizontal, SupportChatMetric.gapL)
                    .padding(.vertical, SupportChatMetric.gapS)
                    .frame(maxWidth: .infinity, minHeight: SupportChatMetric.primaryHeight)
                    .background(style.accent, in: buttonShape)
                    .contentShape(buttonShape)
            }
            Button(action: onDecline) {
                Text(SupportChatText.consentDecline)
                    .font(style.bodyFont)
                    .foregroundStyle(style.textPrimary)
                    .padding(.horizontal, SupportChatMetric.gapL)
                    .frame(maxWidth: .infinity, minHeight: SupportChatMetric.touch)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.center)
        .padding(.horizontal, SupportChatMetric.gapXL)
        .padding(.vertical, SupportChatMetric.gapM)
        .background(style.canvas)
    }

    private var buttonShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SupportChatMetric.cardRadius, style: .continuous)
    }
}
