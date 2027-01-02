import SwiftUI

/// 錄前檢查的小卡：白話寫哪裡不好、怎麼改，兩顆鈕「照樣錄」「我改一下」。
/// 底下墊一層半透明黑，點外面等於「我改一下」；整張卡跟著介面轉（橫放時轉 90 度）。
struct PrecheckCardLayer: View {
    let card: PrecheckCard
    /// 介面轉的角度（0 直放、±90 橫放）。
    let angle: Double
    let onGo: () -> Void
    let onFix: () -> Void

    var body: some View {
        ZStack {
            // contentShape 要在 ignoresSafeArea 前面，不然安全區外面看得到暗、點了沒反應。
            Color.black.opacity(0.4)
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture(perform: onFix)
                .accessibilityHidden(true)

            PrecheckCardView(card: card, onGo: onGo, onFix: onFix)
                .padding(.horizontal, 20)
                .rotationEffect(.degrees(angle))
        }
    }
}

struct PrecheckCardView: View {
    let card: PrecheckCard
    let onGo: () -> Void
    let onFix: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("開錄前看一下")
                .font(.headline)
                .foregroundStyle(.white)

            ForEach(card.issues) { issue in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: issue.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(RecordPrecheck.title(issue))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(RecordPrecheck.tip(issue, externalMic: card.externalMic))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }

            HStack(spacing: 10) {
                Button(action: onGo) {
                    Text("照樣錄")
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color.white.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onFix) {
                    Text("我改一下")
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(maxWidth: 360, alignment: .leading)
        .background(UndoToast.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .accessibilityElement(children: .contain)
    }
}
