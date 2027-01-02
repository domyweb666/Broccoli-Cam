import SwiftUI

/// 設定頁最上面那張成就卡的上面一列：「成就」和拿到幾張，下面一排拿到的郵票小卡（新到舊，可以橫著捲）。
/// 點一張由外面打開詳情。一張都還沒拿到時，改寫一行怎麼拿第一張。
/// 底下「所有成就」那一列在 SettingsView，兩列同一個 Section，系統畫成一張圓角卡。
struct AchievementSummaryRow: View {
    @ObservedObject var store: AchievementStore
    let onOpen: (Achievement) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            stamps
        }
    }

    /// 「成就」和「10／12 張」。旁白合成一句唸。
    private var header: some View {
        let got: Int = store.unlockedCount
        let total: Int = Achievement.all.count
        return HStack {
            Text(AchievementText.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(AchievementPalette.cream)
            Spacer(minLength: 8)
            Text(AchievementText.score(got, of: total))
                .font(.system(size: 17).monospacedDigit())
                .foregroundStyle(AchievementPalette.creamSecondary)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("成就，拿到 \(got) 張，共 \(total) 張")
    }

    /// 這一列的左右邊距在設定頁拿掉了（listRowInsets），小卡才能捲到卡片邊緣；字和第一張小卡自己留 16。
    @ViewBuilder private var stamps: some View {
        let recent: [Achievement] = store.recent
        if recent.isEmpty {
            Text(AchievementText.firstHint)
                .font(.system(size: 16))
                .foregroundStyle(AchievementPalette.creamSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(recent) { achievement in
                        if let date = store.date(achievement) {
                            card(achievement, date: date)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// 一張小卡：郵票、名稱、哪一天拿到。郵票有直有橫，放進一樣大的框，下面的字才對得齊。還沒點開看過的右上有「新」。
    /// 按鈕一定要用自訂樣式：List 的一列裡用預設樣式，整列會變成同一顆，分不出按的是哪一張。
    private func card(_ achievement: Achievement, date: Date) -> some View {
        let isNew: Bool = store.fresh.contains(achievement.id)
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            onOpen(achievement)
        } label: {
            VStack(spacing: 4) {
                StickerView(achievement: achievement, got: true, box: CGSize(width: 104, height: 84))
                    .frame(height: 84)
                Text(achievement.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AchievementPalette.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(AchievementText.gotOn(date))
                    .font(.system(size: 14).monospacedDigit())
                    .foregroundStyle(AchievementPalette.creamSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 124)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.08), in: shape)
            .overlay(alignment: .topTrailing) {
                if isNew {
                    AchievementNewTag()
                        .padding(8)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(StickerPressStyle())
        .accessibilityLabel(AchievementText.spoken(achievement, date: date, progress: nil))
    }
}
