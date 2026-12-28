import CoreGraphics
import Foundation

/// 算「畫面」要的東西，從專案抄一份出來。時間是原時間（還沒剪的）。
struct LookSource: Equatable {
    let lines: [CaptionLine]
    let visuals: VisualSettings
    let style: CaptionStyle
    /// 專案資料夾，配圖在裡面。
    let folder: URL

    /// 漏講的句子沒有真的時間，不算；講話都剪掉、只剩一點空白的也不算，圖才不會閃一下。藏起來的字幕照算：不要字幕也能配圖。
    init(project: CaptionProject, folder: URL) {
        let gone: Set<UUID> = project.cutLineIDs
        var used: [CaptionLine] = project.lines
            .filter { $0.status != .missing && $0.end > $0.start && !gone.contains($0.id) }
            .sorted { $0.start < $1.start }
        // 重點字只有推近在看。挑重點字要斷詞，沒開就不挑，校對頁打字才不會每個字都多算一次。
        if project.visuals.pushIn {
            // 字幕關掉「重點字放大」，重點句照樣推近。
            var marked = project
            marked.style.emphasize = true
            used = marked.withEmphasis(used)
        }
        lines = used
        visuals = project.visuals
        style = project.style
        self.folder = folder
    }
}

/// 成品每一刻的畫面要怎麼推近、放哪張圖、放什麼標題。純計算，時間都是成品時間。
struct LookPlan: Equatable {
    /// 推近的一段。接在剪接點上的那一頭直接切過去，其他的慢慢推。
    struct Push: Equatable {
        let start: Double
        let end: Double
        let easesIn: Bool
        let easesOut: Bool
    }

    struct Picture: Equatable {
        let start: Double
        let end: Double
        let url: URL
        let layout: LinePicture.Layout
    }

    struct Span: Equatable {
        let start: Double
        let end: Double
        func contains(_ time: Double) -> Bool { start <= time && time < end }
    }

    /// 推近放大幾倍。
    static let scale: Double = 1.14
    /// 慢慢推要幾秒。
    static let ease: Double = 0.35
    /// 重點句的推近最短要這麼長，太短只會晃一下。
    static let shortestPush: Double = 0.9
    /// 重點句的推近之間至少隔這麼久。
    static let restBetween: Double = 5

    var pushes: [Push] = []
    var pictures: [Picture] = []
    var opener: Span?
    var nameTag: Span?
    /// 推近的中心（0…1、原點左上）。
    var center = CGPoint(x: 0.5, y: 0.38)
    var visuals = VisualSettings()
    var style = CaptionStyle()

    var isEmpty: Bool { pushes.isEmpty && pictures.isEmpty && opener == nil && nameTag == nil }

    init() {}

    /// clipStarts：各段在成品的起點（分段錄、補錄接起來的地方）。
    init(source: LookSource, timeline: EditTimeline, clipStarts: [Double] = []) {
        let duration: Double = timeline.outputDuration
        guard duration > 0 else { return }
        let lines: [CaptionLine] = timeline.lines(source.lines)
        visuals = source.visuals
        style = source.style
        if let face = source.visuals.face {
            center = CGPoint(x: min(max(face.midX, 0), 1), y: min(max(face.midY, 0), 1))
        }
        if source.visuals.pushIn {
            pushes = Self.pushes(lines: lines, seams: CoverPick.seams(timeline: timeline, clipStarts: clipStarts),
                                 duration: duration)
        }
        pictures = lines.compactMap { line in
            guard let picture = line.picture else { return nil }
            return Picture(start: line.start, end: line.end, url: source.folder.appendingPathComponent(picture.file),
                           layout: picture.layout)
        }
        if source.visuals.opener.shown != nil {
            opener = Span(start: 0, end: min(OpenerCard.length, duration))
        }
        if source.visuals.nameTag.isShown {
            // 有大標題就等它收掉；片子太短放不下兩個，就一起放。
            let after: Double = opener.map { $0.end + 0.3 } ?? 0.5
            let start: Double = after + 1 <= duration ? after : 0
            nameTag = Span(start: start, end: min(start + NameTag.length, duration))
        }
    }

    // MARK: - 推近

    /// 規則：
    /// 1. 每過一個剪接點，大小換一次（原本、推近、原本……），前後大小不同，跳接就不明顯。
    /// 2. 沒推近的地方，有數字或重點字的句子慢慢推近，彼此隔 restBetween 秒以上。
    /// 3. 使用者對某一句指定要或不要的，照他的。
    static func pushes(lines: [CaptionLine], seams rawSeams: [Double], duration: Double) -> [Push] {
        var seams: [Double] = []
        for seam in rawSeams.sorted() where seam > 0.05 && seam < duration - 0.05 {
            if let last = seams.last, seam - last < 0.05 { continue }
            seams.append(seam)
        }
        func isSeam(_ time: Double) -> Bool { seams.contains { abs($0 - time) < 0.001 } }
        func isPushedPiece(_ time: Double) -> Bool { seams.filter { $0 <= time }.count % 2 == 1 }

        // 重點句
        var wanted = Set<UUID>()
        var lastEnd = -Double.greatestFiniteMagnitude
        for line in lines where line.pushIn == nil && !(line.emphasis ?? "").isEmpty {
            let isLong: Bool = line.end - line.start >= shortestPush
            let crossesSeam: Bool = seams.contains { $0 > line.start - 0.6 && $0 < line.end + 0.6 }
            guard isLong, !crossesSeam, !isPushedPiece(line.start), line.start - lastEnd >= restBetween,
                  line.start >= 1 else { continue }
            wanted.insert(line.id)
            lastEnd = line.end
        }

        var marks: Set<Double> = [0, duration]
        for seam in seams { marks.insert(seam) }
        for line in lines where line.pushIn != nil || wanted.contains(line.id) {
            // 句子的頭尾貼著剪接點就當成剪接點，免得留一小截。
            for edge in [line.start, line.end] {
                let snapped: Double = seams.first { abs($0 - edge) < 0.12 } ?? edge
                marks.insert(min(duration, max(0, snapped)))
            }
        }
        let times: [Double] = marks.sorted()
        var spans: [Span] = []
        for (start, end) in zip(times, times.dropFirst()) where end - start > 0.0001 {
            let middle: Double = (start + end) / 2
            let line: CaptionLine? = lines.last { $0.start <= middle && middle < $0.end }
            let isOn: Bool
            if let line, let picked = line.pushIn {
                isOn = picked
            } else if let line, wanted.contains(line.id) {
                isOn = true
            } else {
                isOn = isPushedPiece(middle)
            }
            guard isOn else { continue }
            if let last = spans.last, abs(last.end - start) < 0.001 {
                spans[spans.count - 1] = Span(start: last.start, end: end)
            } else {
                spans.append(Span(start: start, end: end))
            }
        }
        return spans.map { span in
            Push(start: span.start, end: span.end, easesIn: !isSeam(span.start) && span.start > 0,
                 easesOut: !isSeam(span.end) && span.end < duration)
        }
    }

    /// 這一刻放大幾倍。沒推近是 1。
    func scale(at time: Double) -> Double {
        guard let push = pushes.last(where: { $0.start <= time && time < $0.end }) else { return 1 }
        // 兩頭都要慢慢推又很短的，各用一半。
        let ramp: Double = max(0.01, min(Self.ease, (push.end - push.start) / 2))
        var amount: Double = 1
        if push.easesIn { amount = min(amount, (time - push.start) / ramp) }
        if push.easesOut { amount = min(amount, (push.end - time) / ramp) }
        let smooth: Double = amount * amount * (3 - 2 * amount)
        return 1 + (Self.scale - 1) * min(1, max(0, smooth))
    }

    /// 這一段（成品時間）中間有沒有推近。句子清單亮不亮用。
    func isPushed(start: Double, end: Double) -> Bool {
        let middle: Double = (start + end) / 2
        return pushes.contains { $0.start <= middle && middle < $0.end }
    }

    func picture(at time: Double) -> Picture? {
        pictures.last { $0.start <= time && time < $0.end }
    }

    /// start 到 end 這一小段，畫出來會不會跟 other 不一樣。只比這一段看得到的，別的地方改了不算。
    func differs(from other: LookPlan, start: Double, end: Double) -> Bool {
        func near(_ plan: LookPlan) -> LookPlan {
            var part = LookPlan()
            part.pushes = plan.pushes.filter { $0.end > start && $0.start < end }
            if !part.pushes.isEmpty { part.center = plan.center }
            part.pictures = plan.pictures.filter { $0.end > start && $0.start < end }
            if let span = plan.opener, span.end > start, span.start < end {
                part.opener = span
                part.visuals.opener = plan.visuals.opener
                part.visuals.face = plan.visuals.face
                part.style = plan.style
            }
            if let span = plan.nameTag, span.end > start, span.start < end {
                part.nameTag = span
                part.visuals.nameTag = plan.visuals.nameTag
                part.style = plan.style
            }
            return part
        }
        return near(self) != near(other)
    }
}

extension CaptionProject {
    /// 沒有影片檔也算得出來的那一份：畫面上的數字、要不要算加工用。分段的接點不知道在哪，只看剪法。
    var lookPlan: LookPlan {
        LookPlan(source: LookSource(project: self, folder: CaptionStore.shared.folder(id)), timeline: editTimeline)
    }

    /// 用到的配圖檔。
    var pictureFiles: [String] { lines.compactMap { $0.picture?.file } }
}
