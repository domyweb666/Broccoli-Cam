import SwiftUI

/// 成就頁：上面三個數字，下面每個成就一列，解鎖的亮、沒解鎖的寫還差多少。
struct AchievementsView: View {
    @ObservedObject private var store = AchievementStore.shared

    var body: some View {
        List {
            Section {
                HStack(spacing: 0) {
                    stat("\(store.count(.recording))", "段錄影")
                    stat("\(store.streak)", "天連續")
                    stat("\(store.count(.export))", "支成品")
                }
                .padding(.vertical, 6)
            }
            Section {
                ForEach(Achievement.all) { achievement in
                    row(achievement)
                }
            } footer: {
                Text("錄影、做字幕、剪一剪、補錄、存成品都會記。")
            }
        }
        .navigationTitle("成就")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title.weight(.semibold).monospacedDigit())
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ achievement: Achievement) -> some View {
        let done: Bool = store.isUnlocked(achievement)
        let progress: Int = store.progress(achievement)
        return HStack(spacing: 14) {
            Image(systemName: achievement.icon)
                .font(.title3)
                .foregroundStyle(done ? Theme.accent : Color.secondary)
                .frame(width: 36, height: 36)
                .background((done ? Theme.accent : Color.secondary).opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(achievement.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(done ? Color.primary : Color.secondary)
                Text(achievement.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if done {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(Theme.good)
                    .accessibilityLabel("已解鎖")
            } else if achievement.goal > 1 {
                Text("\(progress)/\(achievement.goal)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// 解鎖時在畫面上方跳一下。
struct AchievementToast: View {
    @ObservedObject private var store = AchievementStore.shared

    var body: some View {
        ZStack {
            if let achievement = store.justUnlocked {
                HStack(spacing: 10) {
                    Image(systemName: achievement.icon)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("解鎖成就")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                        Text(achievement.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.black.opacity(0.85), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.6)))
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: achievement.id) {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation { store.justUnlocked = nil }
                }
                .onTapGesture { withAnimation { store.justUnlocked = nil } }
            }
        }
        .animation(.spring(duration: 0.35), value: store.justUnlocked)
    }
}
