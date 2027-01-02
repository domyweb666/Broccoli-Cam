import SwiftUI

/// 成就頁最上面：下一個是誰、還差多少，下面一排格子。
/// 挑法在 AchievementRules.next。全部拿到了就改寫累計數字，不留空白。
struct AchievementNextView: View {
    @ObservedObject var store: AchievementStore
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 46

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            words
                .accessibilityElement(children: .combine)
            if case .counting(let achievement, let value) = store.next {
                AchievementCells(achievement: achievement, value: value, days: store.days)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var words: some View {
        let text: (small: String, big: String, more: String) = texts
        return VStack(alignment: .leading, spacing: 2) {
            Text(text.small)
                .font(.subheadline)
                .foregroundStyle(AchievementPalette.warm)
            Text(text.big)
                .font(.system(size: headlineSize, weight: .black).monospacedDigit())
                .foregroundStyle(AchievementPalette.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(text.more)
                .font(.body)
                .foregroundStyle(AchievementPalette.cream)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var texts: (small: String, big: String, more: String) {
        switch store.next {
        case .counting(let achievement, let value):
            let rest: Int = AchievementRules.remaining(value: value, goal: achievement.goal)
            return (AchievementText.next, AchievementText.left(rest, achievement.unit), AchievementText.reward(achievement))
        case .once(let achievement):
            return (AchievementText.next, AchievementText.shownName(achievement, got: false),
                    AchievementText.shownCondition(achievement, got: false))
        case .allDone:
            return (AchievementText.allDone(Achievement.all.count),
                    AchievementText.recordedTotal(store.count(.recording)),
                    AchievementText.otherTotals(days: store.dayCount, exports: store.count(.export)))
        }
    }
}

/// 一格一格的進度。算天數又只要 7 天的寫上日期；其他的格子小、不寫字，十格一排。
private struct AchievementCells: View {
    let achievement: Achievement
    let value: Int
    /// 有錄影的日子（yyyy-MM-dd），舊到新
    let days: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    private var showsDates: Bool {
        if case .days(let goal) = achievement.rule { return goal <= 7 }
        return false
    }

    private var isLarge: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        if showsDates {
            grid(columns: isLarge ? 3 : 7, height: isLarge ? 64 : 46, radius: 9)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("有錄影的日子：\(AchievementText.spokenDays(days))"))
                .accessibilityHidden(days.isEmpty)
        } else {
            grid(columns: 10, height: 16, radius: 5)
                .accessibilityHidden(true)
        }
    }

    private func grid(columns: Int, height: CGFloat, radius: CGFloat) -> some View {
        let column = GridItem(.flexible(), spacing: 6)
        return LazyVGrid(columns: Array(repeating: column, count: columns), spacing: 6) {
            ForEach(0..<achievement.goal, id: \.self) { index in
                cell(index, radius: radius)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
            }
        }
    }

    private func cell(_ index: Int, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            if index < value {
                shape.fill(AchievementPalette.accent)
                if showsDates, index < days.count {
                    Text(AchievementText.shortDay(key: days[index]))
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundStyle(AchievementPalette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 3)
                }
            } else {
                shape.strokeBorder(AchievementPalette.nodeOff, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
    }
}
