import Foundation

/// 匯出要做進去哪些東西，照專案算。純函式，給完成頁、匯出頁、校對頁的燒錄和測試用。
///
/// 規則：
/// - 剪法：專案裡啟用的那幾條（帶剪法的 CaptionVideo 自己會剪）。剪完太短整支不剪。
/// - 字幕：要了字幕（wantsCaptions）、有燒得出來的句子、沒有還沒確認的，才燒。
///   整句被剪掉的句子（cutLineIDs）不擋、也不燒。
/// - 聲音：sound.isOn。
/// - 補錄：片段清單和原片不一樣（isPatched），成品要用專案的片段接。
/// - 畫面：推近、配圖、開場大標題、人名條（hasLook）。
/// 都沒有的話，匯出出來就是原片，完成頁直接存原片、不重壓。
enum ExportPlan {
    /// 要燒的句子：燒得出來的、照時間排，整句被剪掉的拿掉。時間是原時間，交給 CaptionExporter 自己換成成品時間。
    /// 每句的 emphasis 已經換成要放大的詞（CaptionProject.withEmphasis），燒出來和校對頁看到的一樣。
    static func captionLines(_ project: CaptionProject) -> [CaptionLine] {
        let gone: Set<UUID> = project.cutLineIDs
        return project.withEmphasis(project.burnLines.filter { !gone.contains($0.id) })
    }

    /// 寫進字幕檔（SRT）的句子：字用專案裡校對過的，時間換成剪好的影片的時間。剪掉的、藏起來的不寫。
    static func subtitleLines(_ project: CaptionProject) -> [CaptionLine] {
        project.editTimeline.lines(captionLines(project))
    }

    /// 還擋著字幕的句子：要看過、還沒確認的。整句被剪掉的不算。
    static func pendingCount(_ project: CaptionProject) -> Int {
        let gone: Set<UUID> = project.cutLineIDs
        return project.lines.filter { $0.blocksBurning && !gone.contains($0.id) }.count
    }

    /// 這次匯出會燒字幕。
    static func burnsCaptions(_ project: CaptionProject) -> Bool {
        project.wantsCaptions && pendingCount(project) == 0 && !captionLines(project).isEmpty
    }

    /// 要了字幕、也有句子，但還有句子沒確認，所以這次燒不了。完成頁按匯出時先問。
    static func captionsBlocked(_ project: CaptionProject) -> Bool {
        project.wantsCaptions && !project.lines.isEmpty && pendingCount(project) > 0
    }

    /// 真的有剪到東西。
    static func hasCuts(_ project: CaptionProject) -> Bool {
        let summary: CutSummary = project.cutSummary
        return summary.count > 0 && !summary.isTooShort
    }

    /// 補錄過：片段清單和原片不一樣，預覽、剪輯、聲音、字幕、匯出一律用專案的片段。
    static func hasPatch(_ project: CaptionProject) -> Bool {
        project.isPatched
    }

    /// 畫面有沒有加東西。分段錄的接點這裡算不出來，打開推近、又不只一段，就當有。
    static func hasLook(_ project: CaptionProject) -> Bool {
        hasLook(project, plan: project.lookPlan)
    }

    /// plan 是這個專案的 lookPlan。已經算好的直接給，不用再算一次。
    static func hasLook(_ project: CaptionProject, plan: @autoclosure () -> LookPlan) -> Bool {
        if project.visuals.hasCards { return true }
        if project.visuals.pushIn { return project.clips.count > 1 || !plan().isEmpty }
        // 沒有配圖就不用算。
        guard project.lines.contains(where: { $0.picture != nil }) else { return false }
        return !plan().isEmpty
    }

    /// 只因為開場大標題、人名條才算加工，別的都沒做。完成頁要說為什麼算後製。
    static func hasOnlyCards(_ project: CaptionProject, plan: LookPlan) -> Bool {
        guard project.visuals.hasCards, plan.pictures.isEmpty else { return false }
        let pushes: Bool = project.visuals.pushIn && (project.clips.count > 1 || !plan.pushes.isEmpty)
        return !pushes && !hasOtherWork(project, captions: true)
    }

    /// 有沒有任何加工。captions：這次要不要燒字幕（被問過「不加字幕匯出」的是 false）。
    /// 補錄過也算：原片裡沒有補錄的那段，不能直接存原片。
    static func hasWork(_ project: CaptionProject?, captions: Bool) -> Bool {
        guard let project else { return false }
        return hasOtherWork(project, captions: captions) || hasLook(project)
    }

    /// 「畫面」以外的加工。
    static func hasOtherWork(_ project: CaptionProject, captions: Bool) -> Bool {
        hasCuts(project) || hasPatch(project) || project.sound.isOn || (captions && burnsCaptions(project))
    }
}
