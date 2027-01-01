import SwiftUI

/// 奶油白的提示泡泡，尖角指著要按的那顆，右邊的叉叉關掉。
struct TipBubble: View {
    let text: String
    /// 尖角在中間（指下面整排的按鍵）或右邊（指右上角的匯出）。
    let arrow: HorizontalAlignment
    /// 要按的在上面，尖角朝上。
    var pointsUp = false
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: arrow, spacing: 0) {
            if pointsUp { tip }
            HStack(spacing: 4) {
                Text(text)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("關掉提示")
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .padding(.vertical, 8)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if !pointsUp { tip }
        }
        // 奶油白上面的字一律用深色。
        .foregroundStyle(.black)
    }

    private var tip: some View {
        TipArrow()
            .fill(Theme.accent)
            .frame(width: 18, height: 9)
            .rotationEffect(.degrees(pointsUp ? 180 : 0))
            .padding(.trailing, arrow == .trailing ? 44 : 0)
            .accessibilityHidden(true)
    }
}

private struct TipArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
