import SwiftUI

/// 一張貼紙的詳情：日期膠囊、名稱、條件、大貼紙、「關閉」。
/// 大貼紙可以用手指拖著轉（上限 ±34 度，放開彈回），一條斜的反光跟著角度走、只落在貼紙上。
/// 新拿到的第一次打開時貼紙「啪」貼上來。減少動態開著：不轉、不貼。
struct AchievementDetailView: View {
    let achievement: Achievement
    /// 從拿到那一條打開時（UIKit 直接蓋上來）由外面收；nil 用環境的 dismiss。
    var onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var store = AchievementStore.shared
    /// 已經貼好了。新拿到的（還沒看過）一開始是 false，打開時貼上來
    @State private var stuck: Bool
    @State private var tilt = StickerTilt.rest
    /// 這次拖動開始時的角度；沒在拖是 nil
    @State private var dragStart: StickerTilt?

    init(achievement: Achievement, onClose: (() -> Void)? = nil) {
        self.achievement = achievement
        self.onClose = onClose
        _stuck = State(initialValue: !AchievementStore.shared.fresh.contains(achievement.id))
    }

    private var date: Date? {
        store.date(achievement)
    }

    var body: some View {
        VStack(spacing: 0) {
            dateCapsule
            Text(AchievementText.shownName(achievement, got: date != nil))
                .font(.title.bold())
                .foregroundStyle(AchievementPalette.cream)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
                .accessibilityAddTraits(.isHeader)
            Text(AchievementText.shownCondition(achievement, got: date != nil))
                .font(.body)
                .foregroundStyle(AchievementPalette.creamSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            stage
            if !reduceMotion {
                Text(date != nil ? AchievementText.hintGot : AchievementText.hintLocked)
                    .font(.footnote)
                    .foregroundStyle(AchievementPalette.creamTertiary)
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
            }
            Button(AchievementText.close) {
                close()
            }
            .buttonStyle(AchievementButtonStyle())
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                AchievementPalette.background
                RadialGradient(
                    colors: [AchievementPalette.accent.opacity(date != nil ? 0.18 : 0.05), .clear],
                    center: UnitPoint(x: 0.5, y: 0.58),
                    startRadius: 0,
                    endRadius: 260
                )
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: appear)
    }

    /// 「2026/12/13 拿到」「6／20」「還沒拿到」
    private var dateCapsule: some View {
        let text: String
        if let date {
            text = AchievementText.day(date) + " 拿到"
        } else if achievement.isCumulative, !achievement.secret {
            text = AchievementText.count(store.value(achievement), of: achievement.goal)
        } else {
            text = AchievementText.notYet
        }
        let color: Color = date != nil ? AchievementPalette.accent : AchievementPalette.creamSecondary
        return AchievementPill(text: text, color: color)
    }

    /// 放大貼紙的地方。整塊都能拖（手指不用剛好按在貼紙上）
    private var stage: some View {
        GeometryReader { geo in
            let side: CGFloat = min(min(geo.size.width, geo.size.height) * 0.9, 290)
            sticker(side)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(minHeight: 160)
        .contentShape(Rectangle())
        .gesture(turn, including: reduceMotion ? .none : .all)
    }

    private func sticker(_ side: CGFloat) -> some View {
        let percent: Int? = store.ringPercent(achievement)
        return StickerView(achievement: achievement, got: date != nil, size: side, percent: percent)
            .overlay {
                glare(side)
            }
            .rotationEffect(.degrees(-4))
            .rotation3DEffect(.degrees(tilt.y), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(tilt.x), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .scaleEffect(stuck ? 1 : 1.4)
            .rotationEffect(.degrees(stuck ? 0 : -16))
            .offset(y: stuck ? 0 : -36)
            .opacity(stuck ? 1 : 0)
    }

    /// 反光：一條斜的亮帶，左右轉時從一邊掃到另一邊；用貼紙的形狀當遮罩，只亮在貼紙上
    private func glare(_ side: CGFloat) -> some View {
        let center: Double = 1.4925 - 2 * (0.5 - tilt.y / StickerTilt.limit * 0.45)
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(0), location: 0.4),
                .init(color: .white.opacity(0.5), location: 0.485),
                .init(color: .white.opacity(0.12), location: 0.51),
                .init(color: .white.opacity(0), location: 0.58)
            ],
            startPoint: UnitPoint(x: center - 1.36, y: -0.13),
            endPoint: UnitPoint(x: center + 1.36, y: 1.13)
        )
        .frame(width: side, height: side)
        .mask {
            StickerShape(achievement: achievement, color: .white)
                .frame(width: side, height: side)
        }
        .opacity(date != nil ? 1 : 0.35)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 拖著轉：只有一個 DragGesture(minimumDistance: 0)，不疊點擊手勢。
    /// 上下拖轉 X 軸、左右拖轉 Y 軸，各自最多 ±34 度；放開彈回原本的角度
    private var turn: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start: StickerTilt = dragStart ?? tilt
                if dragStart == nil {
                    dragStart = tilt
                }
                tilt = StickerTilt(
                    x: StickerTilt.clamp(start.x - Double(value.translation.height) * 0.3),
                    y: StickerTilt.clamp(start.y + Double(value.translation.width) * 0.3)
                )
            }
            .onEnded { _ in
                dragStart = nil
                withAnimation(AchievementMotion.settle) {
                    tilt = .rest
                }
            }
    }

    private func appear() {
        store.markSeen(achievement.id)
        guard !stuck else { return }
        if reduceMotion {
            stuck = true
        } else {
            withAnimation(AchievementMotion.stick) {
                stuck = true
            }
        }
    }

    private func close() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }
}

/// 大貼紙的角度（度）。沒人碰時微微斜著放。
private struct StickerTilt: Equatable {
    static let rest = StickerTilt(x: 6, y: -12)
    /// 最多轉幾度
    static let limit: Double = 34

    var x: Double
    var y: Double

    static func clamp(_ degrees: Double) -> Double {
        min(limit, max(-limit, degrees))
    }
}
