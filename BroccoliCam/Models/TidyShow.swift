import Foundation

/// 一鍵整理剪掉的一處，變成一張小紙片：從預覽底部時間軸上那個位置往旁邊飛走、淡掉。
struct CutSlip: Identifiable, Equatable {
    let id: Int
    /// 紙片上的字（「停頓 2.4 秒」）。
    let text: String
    /// 在時間軸上的哪裡（0–1，照還沒剪的時間）。
    let place: Double
    /// 等幾秒才出發，一張一張錯開。
    let delay: Double

    /// 某一刻的樣子。位移是從出發點算起的 pt。
    struct Pose: Equatable {
        var x: Double
        var y: Double
        var angle: Double
        var opacity: Double
    }

    /// 最多幾張。
    static let limit = 6
    /// 一張飛多久。
    static let flight: Double = 0.85
    /// 最後一張比第一張晚幾秒出發。
    static let spread: Double = 0.5

    /// 真的有剪到的那幾條（跟「剪掉 N 處」算的是同一批）。超過 limit 就平均挑，頭尾都有。
    static func make(from project: CaptionProject) -> [CutSlip] {
        guard ExportPlan.hasCuts(project), project.duration > 0 else { return [] }
        let removed: [EditTimeline.Span] = project.editTimeline.removed
        let real: [CaptionCut] = project.activeCuts
            .filter { cut in removed.contains { $0.start < cut.end && cut.start < $0.end } }
            .sorted { $0.start < $1.start }
        let count: Int = min(limit, real.count)
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            let cut: CaptionCut = count > 1 ? real[index * (real.count - 1) / (count - 1)] : real[0]
            let middle: Double = (cut.start + cut.end) / 2 / project.duration
            let delay: Double = count > 1 ? spread * Double(index) / Double(count - 1) : 0
            return CutSlip(id: index, text: CutTime.label(cut), place: min(1, max(0, middle)), delay: delay)
        }
    }

    /// 開始之後 time 秒的樣子。左半邊的往左飛、右半邊的往右飛，高低錯開，字才不會全疊在一起。
    func pose(at time: Double) -> Pose {
        let share: Double = min(1, max(0, (time - delay) / Self.flight))
        guard share > 0, share < 1 else { return Pose(x: 0, y: 0, angle: 0, opacity: 0) }
        let gone: Double = 1 - (1 - share) * (1 - share)
        let side: Double = place < 0.5 ? -1 : 1
        let rise: Double = 36 + Double(id % 3) * 40
        let fadeIn: Double = min(1, share / 0.12)
        let fadeOut: Double = 1 - max(0, (share - 0.5) / 0.5)
        return Pose(x: side * 130 * gone, y: -rise * gone, angle: side * (5 + Double(id % 3) * 3) * gone,
                    opacity: fadeIn * fadeOut)
    }
}

/// 一鍵整理剛做完那一下：紙片飛走、結算卡的數字從 0 跳上去。只播這一次，全部 1.4 秒內結束。
struct TidyShow: Equatable {
    static let length: Double = 1.4
    /// 數字跳多久，比紙片早一點停。
    static let counting: Double = 1.2

    let began: Date
    let slips: [CutSlip]

    /// 數字跳到哪（0–1），越後面越慢。
    func progress(at date: Date) -> Double {
        let share: Double = min(1, max(0, date.timeIntervalSince(began) / Self.counting))
        return 1 - (1 - share) * (1 - share)
    }
}
