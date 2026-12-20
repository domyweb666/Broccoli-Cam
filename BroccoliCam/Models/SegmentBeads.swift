import Foundation

/// 分段錄影的進度珠：一段一顆，錄好留用的亮起來。只算每一顆的樣子，畫在分段列裡（SegmentBeadsRow）。
struct SegmentBeads: Equatable {
    struct Bead: Equatable, Identifiable {
        /// 第幾段，從 0 開始。
        let index: Int
        /// 錄好、留用了：實心綠。
        let isKept: Bool
        /// 現在這段：白圈，比別顆大一點。已經留用、回頭要重錄的是綠的外面加白圈。
        let isCurrent: Bool

        var id: Int { index }
    }

    /// 超過這麼多段就不畫，只留「第 3／15 段」那行字。
    static let limit = 12

    let beads: [Bead]

    init(count: Int, kept: Set<Int>, current: Int) {
        guard (2...Self.limit).contains(count) else {
            beads = []
            return
        }
        beads = (0..<count).map { index in
            Bead(index: index, isKept: kept.contains(index), isCurrent: index == current)
        }
    }
}

/// 剛按了留用的是哪一段。同一段重錄再留用也要亮，所以帶次數。
struct KeptPulse: Equatable {
    let index: Int
    let serial: Int
}
