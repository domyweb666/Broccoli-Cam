import SwiftUI

/// 一條進度線：同一種數字的幾個成就，由少到多排在一條線上。
struct AchievementTrack: Identifiable {
    let id: String
    let title: String
    let unit: AchievementUnit
    let achievements: [Achievement]

    /// 三條線。存進照片算的是次數（同一支存兩次算兩次），所以標題寫動作、單位寫「次」。
    static let all: [AchievementTrack] = [
        AchievementTrack(id: "recording", title: L("錄影"), unit: .recording, achievements: counting(.recording)),
        AchievementTrack(id: "days", title: L("有錄影的日子"), unit: .day,
                         achievements: Achievement.all.filter { achievement in
            if case .days = achievement.rule { return true }
            return false
        }),
        AchievementTrack(id: "export", title: L("存進照片"), unit: .save, achievements: counting(.export))
    ]

    /// 不在線上的，做過一次就拿到。
    static let once: [Achievement] = {
        let onTracks: Set<String> = Set(all.flatMap { track in track.achievements.map(\.id) })
        return Achievement.all.filter { !onTracks.contains($0.id) }
    }()

    var goals: [Int] { achievements.map(\.goal) }

    /// 現在數到多少，沒有封頂。
    func value(in store: AchievementStore) -> Int {
        guard let first = achievements.first else { return 0 }
        return AchievementRules.value(first, counts: store.counts, dayCount: store.dayCount)
    }

    /// 標題那一列唸成一句：「錄影，12 段」。
    func spoken(_ value: Int) -> Text {
        switch unit {
        case .recording: return Text("錄影，\(value) 段")
        case .day: return Text("有錄影的日子，\(value) 天")
        case .save: return Text("存進照片，\(value) 次")
        }
    }

    private static func counting(_ event: AchievementEvent) -> [Achievement] {
        Achievement.all.filter { achievement in
            if case .count(let counted, _) = achievement.rule { return counted == event }
            return false
        }
    }
}

/// 進度線上每個東西的水平位置。純計算，給畫線和排圓圈共用。
struct AchievementTrackPlan {
    /// 圓圈直徑
    static let node: CGFloat = 46
    /// 紅線離圓圈中心至少多遠，才不會壓到圓圈
    static let clearance: CGFloat = 31

    /// 一個圓圈和底下的字可以用多寬
    let nodeWidth: CGFloat
    /// 每個圓圈的中心
    let nodes: [CGFloat]
    /// 線從哪裡開始
    let start: CGFloat
    /// 紅線的位置。圓圈一樣寬、目標差很多，所以只是大概，準的數字看右上角
    let playhead: CGFloat

    init(width: CGFloat, goals: [Int], value: Int) {
        let count: Int = goals.count
        let firstGoal: Int = goals.first ?? 1
        // 第一個目標不是 1 的，前面留一段路給紅線走。
        let leadsIn: Bool = firstGoal > 1
        let column: CGFloat = min(92, width / CGFloat(max(1, count)))
        let lastX: CGFloat = width - column / 2
        let firstX: CGFloat = leadsIn ? width * 0.44 : column / 2
        var spots: [CGFloat] = []
        for index in 0..<count {
            let part: CGFloat = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 1
            spots.append(firstX + (lastX - firstX) * part)
        }

        var line: CGFloat = 0
        if let next = goals.firstIndex(where: { value < $0 }) {
            let right: CGFloat = max(0, spots[next] - Self.clearance)
            if next == 0 {
                line = leadsIn ? right * CGFloat(max(0, value)) / CGFloat(firstGoal) : right
            } else {
                let left: CGFloat = min(right, spots[next - 1] + Self.clearance)
                let passed: CGFloat = CGFloat(value - goals[next - 1]) / CGFloat(goals[next] - goals[next - 1])
                line = left + (right - left) * passed
            }
        } else if let last = spots.last {
            line = min(width, last + Self.clearance)
        }

        nodeWidth = column
        nodes = spots
        playhead = line
        start = leadsIn ? 0 : min(line, spots.first ?? 0)
    }
}

/// 一張進度線的卡片：標題、現在的數字、一條線。線上的圓圈是成就，紅線是現在走到哪裡。
/// 輔助使用的大字放不下橫的線，改成直排的清單。
struct AchievementTrackCard: View {
    let track: AchievementTrack
    @ObservedObject var store: AchievementStore
    let onOpen: (Achievement) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var numberSize: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    ForEach(track.achievements) { achievement in
                        AchievementRow(achievement: achievement, store: store, onOpen: onOpen)
                    }
                }
            } else {
                line
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AchievementPalette.trackCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder private var header: some View {
        let value: Int = track.value(in: store)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    title
                    number(value)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    number(value)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(track.spoken(value))
        .accessibilityAddTraits(.isHeader)
    }

    private var title: some View {
        Text(track.title)
            .font(.callout.weight(.medium))
            .foregroundStyle(AchievementPalette.trackLabel)
    }

    private func number(_ value: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: "\(value)")
                .font(.system(size: numberSize, weight: .black).monospacedDigit())
            Text(track.unit.word(value))
                .font(.callout.weight(.bold))
        }
        .foregroundStyle(AchievementPalette.accent)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var line: some View {
        AchievementNodeRow(goals: track.goals) {
            ForEach(track.achievements) { achievement in
                node(achievement)
            }
        }
        .padding(.top, AchievementTrackLine.top)
        .background {
            AchievementTrackLine(goals: track.goals, value: track.value(in: store))
        }
    }

    /// 線上的一個圓圈，下面是名稱和「12/13 拿到」，還沒拿到的寫要多少。整欄都能點。
    private func node(_ achievement: Achievement) -> some View {
        let date: Date? = store.date(achievement)
        let isNew: Bool = store.fresh.contains(achievement.id)
        return Button {
            onOpen(achievement)
        } label: {
            VStack(spacing: 0) {
                AchievementDisc(achievement: achievement, got: date != nil, size: AchievementTrackPlan.node, hasRim: true)
                    .padding(.bottom, 7)
                Text(achievement.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(date != nil ? AchievementPalette.cream : AchievementPalette.trackLabel)
                if isNew {
                    AchievementNewTag()
                        .padding(.top, 2)
                } else {
                    Text(date.map { AchievementText.gotOn($0) } ?? L("\(achievement.goal) \(achievement.unit.word(achievement.goal))"))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(AchievementPalette.creamSecondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(StickerPressStyle())
        .accessibilityLabel(AchievementText.spoken(achievement, date: date, progress: store.progress(achievement)))
        .accessibilityValue(isNew ? AchievementText.newTag : "")
    }
}

/// 清單的一列：圓圈、名稱、條件，右邊寫哪天拿到。輔助使用的大字時，右邊那句移到下面。
struct AchievementRow: View {
    let achievement: Achievement
    @ObservedObject var store: AchievementStore
    let onOpen: (Achievement) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let date: Date? = store.date(achievement)
        let isNew: Bool = store.fresh.contains(achievement.id)
        let isLarge: Bool = typeSize.isAccessibilitySize
        Button {
            onOpen(achievement)
        } label: {
            HStack(spacing: 14) {
                AchievementDisc(achievement: achievement, got: date != nil, size: 44, hasRim: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AchievementText.shownName(achievement, got: date != nil))
                        .font(.callout.weight(.bold))
                        .foregroundStyle(AchievementPalette.cream)
                    Text(AchievementText.shownCondition(achievement, got: date != nil))
                        .font(.subheadline)
                        .foregroundStyle(AchievementPalette.creamSecondary)
                    if isLarge {
                        status(date: date, isNew: isNew)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !isLarge {
                    // 外文長，折成兩行，名稱和條件才有地方放。
                    status(date: date, isNew: isNew)
                        .multilineTextAlignment(.trailing)
                        .hug(most: AppLanguage.isChinese ? .infinity : 128)
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(StickerPressStyle())
        .accessibilityLabel(AchievementText.spoken(achievement, date: date, progress: store.progress(achievement)))
        .accessibilityValue(isNew ? AchievementText.newTag : "")
    }

    /// 「新」「12/13 拿到」「5／7 天，還差 2 天」「還沒拿到」
    @ViewBuilder private func status(date: Date?, isNew: Bool) -> some View {
        if isNew {
            AchievementNewTag()
        } else {
            Text(statusText(date))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AchievementPalette.creamSecondary)
        }
    }

    private func statusText(_ date: Date?) -> String {
        if let date { return AchievementText.gotOn(date) }
        if let progress = store.progress(achievement) { return AchievementText.progress(progress, of: achievement) }
        return AchievementText.notYet
    }
}

/// 圓圈裡放小圖示：拿到的是深棕底、奶油色的線，還沒拿到的是灰的。
private struct AchievementDisc: View {
    let achievement: Achievement
    let got: Bool
    let size: CGFloat
    /// 進度線上的要描框，底色跟卡片一樣，才蓋得住後面的線
    let hasRim: Bool

    var body: some View {
        let off: Color = hasRim ? AchievementPalette.trackCard : AchievementPalette.rowOff
        ZStack {
            Circle()
                .fill(got ? AchievementPalette.ink : off)
            if hasRim {
                Circle()
                    .strokeBorder(got ? AchievementPalette.accent : AchievementPalette.nodeOff, lineWidth: 2)
            }
            AchievementGlyph(achievement: achievement, got: got, size: 26)
        }
        .frame(width: size, height: size)
    }
}

/// 把圓圈排到 AchievementTrackPlan 算好的位置。
private struct AchievementNodeRow: Layout {
    let goals: [Int]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width: CGFloat = proposal.width ?? 311
        let column = ProposedViewSize(width: places(width).nodeWidth, height: nil)
        let height: CGFloat = subviews.map { $0.sizeThatFits(column).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan: AchievementTrackPlan = places(bounds.width)
        let column = ProposedViewSize(width: plan.nodeWidth, height: nil)
        for (x, subview) in zip(plan.nodes, subviews) {
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY), anchor: .top, proposal: column)
        }
    }

    /// 排圓圈用不到數到多少。
    private func places(_ width: CGFloat) -> AchievementTrackPlan {
        AchievementTrackPlan(width: width, goals: goals, value: 0)
    }
}

/// 圓圈後面的線：刻度、底線、走過的奶油色、紅色播放線。
private struct AchievementTrackLine: View {
    /// 圓圈上面留多少給紅線的頭
    static let top: CGFloat = 6

    let goals: [Int]
    let value: Int

    var body: some View {
        GeometryReader { geo in
            let plan = AchievementTrackPlan(width: geo.size.width, goals: goals, value: value)
            let middle: CGFloat = Self.top + AchievementTrackPlan.node / 2
            let end: CGFloat = plan.nodes.last ?? 0
            let thick = StrokeStyle(lineWidth: 5, lineCap: .round)
            ZStack {
                ticks(from: plan.start, to: end, bottom: middle - 3)
                    .stroke(AchievementPalette.trackTick, lineWidth: 1.5)
                across(from: plan.start, to: end, at: middle)
                    .stroke(AchievementPalette.trackBase, style: thick)
                if value > 0 {
                    across(from: plan.start, to: plan.playhead, at: middle)
                        .stroke(AchievementPalette.accent, style: thick)
                }
                Path { path in
                    path.move(to: CGPoint(x: plan.playhead, y: middle - 24))
                    path.addLine(to: CGPoint(x: plan.playhead, y: middle + 16))
                }
                .stroke(AchievementPalette.red, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle()
                    .fill(AchievementPalette.red)
                    .frame(width: 11, height: 11)
                    .position(x: plan.playhead, y: middle - 24)
            }
        }
        .accessibilityHidden(true)
    }

    private func across(from: CGFloat, to: CGFloat, at y: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: from, y: y))
            path.addLine(to: CGPoint(x: to, y: y))
        }
    }

    private func ticks(from: CGFloat, to: CGFloat, bottom: CGFloat) -> Path {
        Path { path in
            for x in stride(from: from, through: to, by: 8) {
                path.move(to: CGPoint(x: x, y: bottom - 4))
                path.addLine(to: CGPoint(x: x, y: bottom))
            }
        }
    }
}
