import SwiftUI

/// 收工結算卡：一鍵整理做完，點「1:44 → 1:26」打開的半頁，把這次做到的事攤開。標題「這支收工了」在半頁上面。
/// 內容怎麼算在 Models/WrapUp.swift。
struct WrapUpCard: View {
    let takes: Int
    let project: CaptionProject?
    @ObservedObject var sound: SoundPolishModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var facts: WrapUp {
        WrapUp(takes: takes, project: project,
               sound: WrapUp.soundText(sound.state, settings: project?.sound ?? SoundSettings()))
    }

    var body: some View {
        let facts: WrapUp = self.facts
        VStack(alignment: .leading, spacing: 16) {
            list(facts)
            Text(facts.closing)
                .font(.headline)
                // 還有字幕沒確認是提醒，跟頁面上其他提醒一樣用黃字。
                .foregroundStyle(facts.pending > 0 ? Color.yellow : Theme.good)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(_ facts: WrapUp) -> some View {
        VStack(spacing: 8) {
            ForEach(facts.items, id: \.self) { item in
                row(facts.label(item), facts.value(item))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(facts.label(item) + " " + facts.value(item))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
    }

    /// 一般字級左右擺；輔助使用的大字時上下擺。
    @ViewBuilder
    private func row(_ label: String, _ value: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                labelText(label)
                valueText(value)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                labelText(label)
                Spacer(minLength: 0)
                valueText(value)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func labelText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(CutLook.text85)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func valueText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 剪掉的地方變成小紙片，從播放列的進度條飛走。不吃點擊、不給旁白念。
struct CutSlipsView: View {
    let show: TidyShow
    /// 播放列多大。
    let size: CGSize

    /// 進度條左邊讓開播放鍵、右邊讓開時間（照 PlayerBar）。
    private static let barInset: CGFloat = 64

    var body: some View {
        TimelineView(.animation) { context in
            let time: Double = context.date.timeIntervalSince(show.began)
            ZStack {
                ForEach(show.slips) { slip in
                    paper(slip, slip.pose(at: time))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        // 大字時紙片不跟著一直放大，跟播放列的時間同一個上限。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func paper(_ slip: CutSlip, _ pose: CutSlip.Pose) -> some View {
        let bar: CGFloat = max(0, size.width - Self.barInset * 2)
        let x: CGFloat = Self.barInset + bar * CGFloat(slip.place) + CGFloat(pose.x)
        let y: CGFloat = size.height / 2 + CGFloat(pose.y)
        return Text(slip.text)
            .font(.caption.weight(.semibold))
            .strikethrough(true, color: .black.opacity(0.6))
            .foregroundStyle(Color.black.opacity(0.8))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(white: 0.92), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .rotationEffect(.degrees(pose.angle))
            .opacity(pose.opacity)
            .position(x: x, y: y)
    }
}
