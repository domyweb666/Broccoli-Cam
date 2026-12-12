import SwiftUI

/// 成就頁：拿到幾張、三個分區、兩欄貼紙卡（字很大時一欄）。點一張打開詳情。
/// 照豆鍵的成就頁做，深灰黑底、藕荷點綴。
struct AchievementsView: View {
    @ObservedObject private var store = AchievementStore.shared
    @State private var detail: Achievement?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var stickerSize: CGFloat = 116

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                score
                ForEach(Achievement.Category.allCases, id: \.self) { category in
                    section(category)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(AchievementPalette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(AchievementPalette.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .fullScreenCover(item: $detail) { achievement in
            AchievementDetailView(achievement: achievement)
        }
    }

    private var score: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AchievementText.title)
                .font(.largeTitle.bold())
                .foregroundStyle(AchievementPalette.cream)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(store.unlockedCount)")
                    .font(.system(size: scoreSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(AchievementPalette.cream)
                Text(verbatim: "／\(Achievement.all.count) 張")
                    .font(.title2)
                    .foregroundStyle(AchievementPalette.creamSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("拿到 \(store.unlockedCount) 張，共 \(Achievement.all.count) 張")
            if !store.isEnabled {
                Text(AchievementText.offNote)
                    .font(.subheadline)
                    .foregroundStyle(AchievementPalette.creamSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 4)
    }

    /// 一個分區：標題、副標、拿到幾張，下面兩欄格子（字放很大時改一欄）。
    @ViewBuilder private func section(_ category: Achievement.Category) -> some View {
        let items: [Achievement] = Achievement.all.filter { $0.category == category }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(category, items: items)
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 12) {
                        ForEach(items) { achievement in
                            card(achievement)
                        }
                    }
                } else {
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        ForEach(Self.pairs(items), id: \.self) { pair in
                            GridRow {
                                ForEach(pair) { achievement in
                                    card(achievement)
                                }
                                if pair.count == 1 {
                                    Color.clear
                                        .gridCellUnsizedAxes([.horizontal, .vertical])
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ category: Achievement.Category, items: [Achievement]) -> some View {
        let got: Int = items.filter { store.isUnlocked($0) }.count
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(category.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AchievementPalette.cream)
                .accessibilityAddTraits(.isHeader)
            Text(category.subtitle)
                .font(.subheadline)
                .foregroundStyle(AchievementPalette.creamSecondary)
            Spacer(minLength: 8)
            Text(verbatim: "\(got)／\(items.count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AchievementPalette.creamSecondary)
                .accessibilityLabel("拿到 \(got) 張，共 \(items.count) 張")
        }
        .padding(.horizontal, 4)
    }

    /// 一格：貼紙、名稱、條件。條件不截斷，同一排兩格一樣高。
    private func card(_ achievement: Achievement) -> some View {
        let date: Date? = store.date(achievement)
        let percent: Int? = store.ringPercent(achievement)
        let isNew: Bool = store.fresh.contains(achievement.id)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button {
            detail = achievement
        } label: {
            VStack(spacing: 4) {
                StickerView(achievement: achievement, got: date != nil, size: stickerSize, percent: percent)
                    .padding(.bottom, 4)
                Text(AchievementText.shownName(achievement, got: date != nil))
                    .font(.headline)
                    .foregroundStyle(date != nil ? AchievementPalette.cream : AchievementPalette.creamSecondary)
                Text(AchievementText.shownCondition(achievement, got: date != nil))
                    .font(.subheadline)
                    .foregroundStyle(AchievementPalette.creamSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(AchievementPalette.card, in: shape)
            .overlay(alignment: .topTrailing) {
                if isNew {
                    AchievementNewTag()
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(StickerPressStyle())
        .accessibilityLabel(AchievementText.spoken(achievement, date: date, percent: percent))
        .accessibilityValue(isNew ? AchievementText.newTag : "")
    }

    /// 兩張一組（一排兩格）。
    nonisolated static func pairs(_ items: [Achievement]) -> [[Achievement]] {
        stride(from: 0, to: items.count, by: 2).map { Array(items[$0 ..< min($0 + 2, items.count)]) }
    }
}
