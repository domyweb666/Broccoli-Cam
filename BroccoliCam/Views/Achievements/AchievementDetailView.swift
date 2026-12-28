import SwiftUI

/// 一張郵票的詳情：名稱、條件、大郵票、哪天拿到或還差多少、「關閉」。
/// 大郵票可以用手指拖著轉（上限 ±34 度，放開彈回），一條斜的反光跟著角度走、只落在郵票上。
/// 拿到的右下角蓋日期章；還沒拿到的，邊上的小孔照進度亮。
/// 新拿到的第一次打開時郵票「啪」貼上來。減少動態開著：不轉、不貼。
struct AchievementDetailView: View {
    let achievement: Achievement
    /// 從拿到那一條打開時（UIKit 直接蓋上來）由外面收；nil 用環境的 dismiss。
    var onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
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
        VStack(spacing: 12) {
            // 輔助使用的大字放不進一頁，改成可以捲，「關閉」留在最下面。
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 0) {
                        words
                        stage
                            .frame(height: 260)
                        status
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    words
                    stage
                    status
                }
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

    private var words: some View {
        VStack(spacing: 8) {
            Text(AchievementText.shownName(achievement, got: date != nil))
                .font(.title.weight(.black))
                .foregroundStyle(AchievementPalette.cream)
                .accessibilityAddTraits(.isHeader)
            Text(AchievementText.shownCondition(achievement, got: date != nil))
                .font(.body)
                .foregroundStyle(AchievementPalette.creamSecondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 「2026/12/13 拿到」「5／7 天，還差 2 天」「還沒拿到」，下面一句小字。
    private var status: some View {
        let progress: Int? = store.progress(achievement)
        let shown: String
        let spoken: String
        if let date {
            shown = AchievementText.day(date) + " " + AchievementText.got
            spoken = shown
        } else if let progress {
            shown = AchievementText.progress(progress, of: achievement)
            spoken = AchievementText.spokenProgress(progress, of: achievement)
        } else {
            shown = AchievementText.notYet
            spoken = shown
        }
        return VStack(spacing: 6) {
            Text(shown)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(AchievementPalette.accent)
                .accessibilityLabel(spoken)
            if let small = hint(progress) {
                Text(small)
                    .font(.footnote)
                    .foregroundStyle(AchievementPalette.creamSecondary)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 4)
    }

    /// 減少動態開著時不能轉，就不寫可以轉。
    private func hint(_ progress: Int?) -> String? {
        if progress != nil { return AchievementText.hintHoles }
        if reduceMotion { return nil }
        return date != nil ? AchievementText.hintGot : AchievementText.hintLocked
    }

    /// 放大郵票的地方。整塊都能拖（手指不用剛好按在郵票上）
    private var stage: some View {
        GeometryReader { geo in
            let widest: CGFloat = achievement.stampSize.width > achievement.stampSize.height ? 330 : 240
            stamp(CGSize(width: min(geo.size.width * 0.9, widest), height: geo.size.height * 0.86))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(minHeight: 160)
        .contentShape(Rectangle())
        .gesture(turn, including: reduceMotion ? .none : .all)
    }

    private func stamp(_ box: CGSize) -> some View {
        let scale: CGFloat = achievement.stampScale(in: box)
        return StickerView(achievement: achievement, got: date != nil, box: box, progress: store.progress(achievement))
            .overlay {
                glare
            }
            .overlay(alignment: .bottomTrailing) {
                if let date {
                    // 章的中心離右邊 13、離下面 9，會蓋出郵票外面一點。
                    StampPostmark(date: date, scale: scale)
                        .offset(x: (StampPostmark.radius - 13) * scale, y: (StampPostmark.radius - 9) * scale)
                }
            }
            .rotationEffect(.degrees(-4))
            .rotation3DEffect(.degrees(tilt.y), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(tilt.x), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .scaleEffect(stuck ? 1 : 1.4)
            .rotationEffect(.degrees(stuck ? 0 : -16))
            .offset(y: stuck ? 0 : -36)
            .opacity(stuck ? 1 : 0)
    }

    /// 反光：一條斜的亮帶，左右轉時從一邊掃到另一邊；用郵票的形狀當遮罩，只亮在郵票上
    private var glare: some View {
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
        .mask {
            Image(date != nil ? achievement.imageName : achievement.lockedImageName)
                .resizable()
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

/// 大郵票的角度（度）。沒人碰時微微斜著放。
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
