import SwiftUI

/// 成就頁，一張進度表：最上面是下一個和還差多少，中間三條進度線，下面是做過一次就拿到的清單。
/// 點一個打開那張郵票的詳情。
struct AchievementsView: View {
    @ObservedObject private var store = AchievementStore.shared
    @State private var detail: Achievement?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                title
                AchievementNextView(store: store)
                    .padding(.bottom, 12)
                ForEach(AchievementTrack.all) { track in
                    AchievementTrackCard(track: track, store: store, onOpen: { detail = $0 })
                }
                onceList
                    .padding(.top, 12)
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

    /// 「成就 6／12 個」
    private var title: some View {
        let got: Int = store.unlockedCount
        let total: Int = Achievement.all.count
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(AchievementText.title)
                .font(.largeTitle.weight(.black))
                .foregroundStyle(AchievementPalette.cream)
            Text(L("\(got)／\(total) 個"))
                .font(.body.monospacedDigit())
                .foregroundStyle(AchievementPalette.creamSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("成就，拿到 \(got) 個，共 \(total) 個")
        .accessibilityAddTraits(.isHeader)
    }

    private var onceList: some View {
        let items: [Achievement] = AchievementTrack.once
        return VStack(alignment: .leading, spacing: 4) {
            onceHeader(items)
            VStack(spacing: 0) {
                ForEach(items) { achievement in
                    AchievementRow(achievement: achievement, store: store, onOpen: { detail = $0 })
                    if achievement.id != items.last?.id {
                        AchievementPalette.separator
                            .frame(height: 1)
                    }
                }
            }
        }
    }

    private func onceHeader(_ items: [Achievement]) -> some View {
        let got: Int = items.filter { store.isUnlocked($0) }.count
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(AchievementText.onceTitle)
                .font(.callout.weight(.medium))
            Spacer(minLength: 8)
            Text(AchievementText.count(got, of: items.count))
                .font(.callout.weight(.medium).monospacedDigit())
        }
        .foregroundStyle(AchievementPalette.trackLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(AchievementText.onceTitle)，拿到 \(got) 個，共 \(items.count) 個")
        .accessibilityAddTraits(.isHeader)
    }
}
