import SwiftUI
import UIKit

/// 「有新版本」卡片，從上面滑下來。卡片以外的地方照樣按得到
struct UpdateNoticeCard: View {
    let release: UpdateNoticeRelease
    let appName: String
    let style: UpdateNoticeStyle
    let onOpen: () -> Void
    let onClose: () -> Void

    private var message: String {
        UpdateNoticeText.updateBody(appName: appName, version: release.version)
    }

    var body: some View {
        // 字放到最大、螢幕又小時放不下，改成可以捲
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
            }
        }
        .background(style.surface)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(style.border, lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .frame(maxWidth: UpdateNoticeMetric.cardMaxWidth)
        .padding(.horizontal, UpdateNoticeMetric.gapM)
        .padding(.vertical, UpdateNoticeMetric.gapS)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onClose)
        .onAppear {
            UIAccessibility.post(notification: .announcement,
                                 argument: L("\(UpdateNoticeText.updateTitle)，\(message)"))
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: UpdateNoticeMetric.cardRadius, style: .continuous)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapM) {
            HStack(alignment: .top, spacing: UpdateNoticeMetric.gapS) {
                words
                UpdateNoticeCloseButton(style: style, action: onClose)
            }
            buttons
        }
        .padding(.leading, UpdateNoticeMetric.gapL)
        .padding(.trailing, UpdateNoticeMetric.gapS)
        .padding(.top, UpdateNoticeMetric.gapS)
        .padding(.bottom, UpdateNoticeMetric.gapL)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapS) {
            Text(UpdateNoticeText.updateTitle)
                .font(style.headlineFont)
                .foregroundStyle(style.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(style.bodyFont)
                .foregroundStyle(style.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, UpdateNoticeMetric.gapM)
    }

    /// 一行放得下就並排，字放大後改成上下疊
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: UpdateNoticeMetric.gapS) {
                // 只佔自己的寬度，剩下的給主按鈕，主按鈕的字才不會被擠成兩行
                laterButton
                    .fixedSize()
                openButton
            }
            VStack(spacing: UpdateNoticeMetric.gapS) {
                openButton
                laterButton
            }
        }
        .padding(.trailing, UpdateNoticeMetric.gapS)
    }

    private var openButton: some View {
        Button(UpdateNoticeText.openStore, action: onOpen)
            .buttonStyle(UpdateNoticeButtonStyle(fill: style.accent, text: style.onAccent, font: style.buttonFont))
    }

    private var laterButton: some View {
        Button(UpdateNoticeText.later, action: onClose)
            .buttonStyle(UpdateNoticeButtonStyle(fill: style.quietFill, text: style.textPrimary,
                                                 font: style.buttonFont))
    }
}

/// 「新功能」頁，蓋滿整個畫面
struct UpdateNoticePage: View {
    let notes: UpdateNoticeNotes
    let appName: String
    let style: UpdateNoticeStyle
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                UpdateNoticeCloseButton(style: style, action: onClose)
            }
            .padding(.horizontal, UpdateNoticeMetric.gapS)
            .padding(.top, UpdateNoticeMetric.gapS)
            ScrollView {
                content
            }
            Button(UpdateNoticeText.gotIt, action: onClose)
                .buttonStyle(UpdateNoticeButtonStyle(fill: style.accent, text: style.onAccent,
                                                     font: style.buttonFont))
                .padding(.horizontal, UpdateNoticeMetric.gapXL)
                .padding(.vertical, UpdateNoticeMetric.gapL)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            style.canvas.ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onClose)
        .onAppear {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapL) {
            VStack(alignment: .leading, spacing: UpdateNoticeMetric.gapS) {
                Text(UpdateNoticeText.whatsNewTitle)
                    .font(style.titleFont)
                    .foregroundStyle(style.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("\(appName) \(notes.version)")
                    .font(style.bodyFont)
                    .foregroundStyle(style.textSecondary)
            }
            .padding(.bottom, UpdateNoticeMetric.gapS)
            ForEach(Array(notes.lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, UpdateNoticeMetric.gapXL)
        .padding(.vertical, UpdateNoticeMetric.gapS)
    }

    private func row(_ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: UpdateNoticeMetric.gapM) {
            Text("•")
                .foregroundStyle(style.accent)
                .accessibilityHidden(true)
            Text(line)
                .foregroundStyle(style.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(style.bodyFont)
    }
}

private struct UpdateNoticeCloseButton: View {
    let style: UpdateNoticeStyle
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // 外框固定 44，圖示不跟著字級放大
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(style.textSecondary)
                .frame(width: UpdateNoticeMetric.touch, height: UpdateNoticeMetric.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(UpdateNoticeText.close)
    }
}

private struct UpdateNoticeButtonStyle: ButtonStyle {
    let fill: Color
    let text: Color
    let font: Font

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: UpdateNoticeMetric.buttonRadius, style: .continuous)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(text)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, UpdateNoticeMetric.gapM)
            .padding(.vertical, UpdateNoticeMetric.gapS)
            .frame(maxWidth: .infinity, minHeight: UpdateNoticeMetric.buttonHeight)
            .background(fill, in: shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
