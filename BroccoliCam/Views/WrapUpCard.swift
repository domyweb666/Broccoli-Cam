import SwiftUI

/// 收工結算卡：一鍵整理做完，完成頁預覽下面出這一張，把這次做到的事攤開，最後是「匯出到照片」。
/// 深色卡片照加工清單的樣子；標題和最後一行用綠色，其他白字。內容怎麼算在 Models/WrapUp.swift。
struct WrapUpCard<Actions: View>: View {
    let takes: Int
    let project: CaptionProject?
    @ObservedObject var sound: SoundPolishModel
    /// 剛整理完那一下：處數和秒數從 0 跳上去。nil 直接是最後的值。
    let show: TidyShow?
    /// 「匯出到照片」和底下那行說明，從頁面下面移進來的。
    @ViewBuilder let actions: () -> Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var facts: WrapUp {
        WrapUp(takes: takes, project: project,
               sound: WrapUp.soundText(sound.state, settings: project?.sound ?? SoundSettings()))
    }

    var body: some View {
        let facts: WrapUp = self.facts
        VStack(alignment: .leading, spacing: 10) {
            Text("這支收工了")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.good)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            rows(facts)
            Text(facts.closing)
                .font(.headline)
                // 還有字幕沒確認是提醒，跟頁面上其他提醒一樣用黃字。
                .foregroundStyle(facts.pending > 0 ? Color.yellow : Theme.good)
                .fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func rows(_ facts: WrapUp) -> some View {
        if let show {
            TimelineView(.animation) { context in
                list(facts, progress: show.progress(at: context.date))
            }
        } else {
            list(facts, progress: 1)
        }
    }

    private func list(_ facts: WrapUp, progress: Double) -> some View {
        VStack(spacing: 8) {
            ForEach(facts.items, id: \.self) { item in
                row(facts.label(item), facts.value(item, progress: progress))
                    // 旁白和 UI 測試讀到的一開始就是最後的值。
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

/// 剪掉的地方變成小紙片飛走，疊在預覽上。不吃點擊、不給旁白念。
struct CutSlipsView: View {
    let show: TidyShow
    /// 預覽多大。
    let size: CGSize

    /// 進度條兩頭讓開時間的字，離底多高（照 FinishPreview 的時間列）。
    private static let barInset: CGFloat = 42
    private static let barBottom: CGFloat = 19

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
        // 預覽大小固定，大字時紙片不跟著一直放大，跟時間列同一個上限。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func paper(_ slip: CutSlip, _ pose: CutSlip.Pose) -> some View {
        let bar: CGFloat = max(0, size.width - Self.barInset * 2)
        let x: CGFloat = Self.barInset + bar * CGFloat(slip.place) + CGFloat(pose.x)
        let y: CGFloat = size.height - Self.barBottom + CGFloat(pose.y)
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
