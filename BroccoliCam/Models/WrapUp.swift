import Foundation

/// 收工結算卡的內容：一鍵整理做完，這支做到了哪些事。只算字，不碰畫面（Views/WrapUpCard.swift）。
/// 沒做到的不列：剪了 0 處、太短沒剪、沒有補錄、聲音沒處理成，那一列就不出現。
struct WrapUp: Equatable {
    enum Item: Hashable {
        case takes
        case cuts
        case shorter
        case patched
        case sound
    }

    /// 錄了幾段。
    let takes: Int
    /// 剪掉幾處。0 是沒剪（或太短整支沒剪）。
    let cuts: Int
    /// 裡面有自己剪的，不能全說成停頓和重講。
    let hasManual: Bool
    /// 變短了幾秒。
    let removed: Double
    /// 補錄救回幾句。補了又整句剪掉的不算。
    let patched: Int
    /// 聲音做到了什麼。沒有是 nil。
    let sound: String?
    /// 要了字幕、還沒確認的句子。0 是不擋。
    let pending: Int

    init(takes: Int, project: CaptionProject?, sound: String?) {
        self.takes = max(1, takes)
        self.sound = sound
        guard let project else {
            cuts = 0
            hasManual = false
            removed = 0
            patched = 0
            pending = 0
            return
        }
        let summary: CutSummary = project.cutSummary
        let hasCuts: Bool = ExportPlan.hasCuts(project)
        cuts = hasCuts ? summary.count : 0
        hasManual = hasCuts && project.activeCuts.contains { $0.reason == .manual }
        removed = hasCuts ? summary.removed : 0
        let gone: Set<UUID> = project.cutLineIDs
        patched = project.patches.reduce(0) { total, patch in
            let lines: [CaptionLine] = project.patchedLines(of: patch)
            // 校對頁把補錄那句併進前一句之後，對不到自己的句子：那一段沒有整段剪掉就算一句。
            if lines.isEmpty { return total + (Self.isGone(patch, in: project) ? 0 : 1) }
            return total + lines.filter { !gone.contains($0.id) }.count
        }
        pending = ExportPlan.captionsBlocked(project) ? ExportPlan.pendingCount(project) : 0
    }

    /// 補錄那一段整段都被剪掉了。
    private static func isGone(_ patch: CaptionPatch, in project: CaptionProject) -> Bool {
        let timeline: EditTimeline = project.editTimeline
        guard !timeline.isIdentity else { return false }
        let slack: Double = 1 / EditTimeline.timescale
        let end: Double = patch.time + patch.length
        return timeline.removed.contains { $0.start <= patch.time + slack && end <= $0.end + slack }
    }

    /// 要列的幾列，照順序。
    var items: [Item] {
        var result: [Item] = [.takes]
        if cuts > 0 {
            result.append(.cuts)
            // 剪不到半秒會寫成 0:00，不列。
            if removed >= 0.5 { result.append(.shorter) }
        }
        if patched > 0 { result.append(.patched) }
        if sound != nil { result.append(.sound) }
        return result
    }

    func label(_ item: Item) -> String {
        switch item {
        case .takes: return "錄了"
        case .cuts: return hasManual ? "剪掉" : "剪掉停頓和重講"
        case .shorter: return "變短了"
        case .patched: return "補錄救回"
        case .sound: return "聲音"
        }
    }

    /// 那一列右邊的字。progress 是處數、秒數跳到哪（0–1），1 就是最後的值；其他列不跟著跳。
    func value(_ item: Item, progress: Double = 1) -> String {
        let share: Double = min(1, max(0, progress))
        switch item {
        case .takes: return "\(takes) 段"
        case .cuts: return "\(Int((Double(cuts) * share).rounded())) 處"
        case .shorter: return CutTime.length(removed * share)
        case .patched: return "\(patched) 句"
        case .sound: return sound ?? ""
        }
    }

    /// 最後一行。
    var closing: String {
        pending > 0 ? "還有 \(pending) 句字幕沒確認" : "可以出片了"
    }

    // MARK: - 從哪裡來

    /// 這支錄了幾段。接好的看各段；重開 App 救回來、各段已經不在的看 projectTakes；單支是 1。
    static func takeCount(_ video: RecordedVideo) -> Int {
        max(1, video.takes.isEmpty ? video.projectTakes.count : video.takes.count)
    }

    /// 聲音那一列：用聲音面板同一套白話結果，只留做到的。處理中寫「處理中」，沒開、失敗、都沒做到是 nil。
    static func soundText(_ state: SoundPolishModel.State, settings: SoundSettings) -> String? {
        guard settings.isOn else { return nil }
        switch state {
        case .idle, .failed:
            return nil
        case .working:
            return "處理中"
        case .ready(let result):
            let done: [SoundResultLine] = SoundWords.lines(result, settings: settings).filter(\.isDone)
            guard !done.isEmpty else { return nil }
            return done.map { $0.label + $0.text }.joined(separator: "\n")
        }
    }
}
