import Foundation
import AVFoundation

enum SubtitleError: LocalizedError {
    case notAuthorized
    /// 這支手機現在不能聽這種語言（SpokenLanguage.id）。
    case unavailable(String)
    case noAudio
    case nothingToWrite
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return L("沒有語音辨識的權限。請到「設定 → 河馬相機」打開「語音辨識」。")
        case .unavailable(let id):
            guard id != SpokenLanguage.taiwanMandarin.id else {
                return L("這支手機目前不能辨識中文。請確認有連上網路，或到「設定 → 一般 → 鍵盤」打開「啟用聽寫」。")
            }
            return L("這支手機目前不能辨識\(SpokenLanguage.named(id).name)。請確認有連上網路，或到「設定 → 一般 → 鍵盤」打開「啟用聽寫」。")
        case .noAudio:
            return L("這支影片沒有聲音，沒辦法對字幕。")
        case .nothingToWrite:
            return L("沒有稿子，也沒有辨識到任何內容，產生不了字幕。")
        case .failed(let reason):
            return L("字幕沒有做成功：\(reason)")
        }
    }
}

/// 做字幕檔（SRT）。專案裡已經有句子就照那些句子寫（make(project:)）；還沒有的才用稿子對聲音
/// （怎麼對時、怎麼斷句都在 CaptionBuilder）。剪過的一律用剪好的時間。
enum SubtitleMaker {
    struct Result {
        let url: URL
        let cueCount: Int
        /// 稿子裡有多少比例的字，在聲音裡找到了對應的時間。
        let coverage: Double
        /// 這次有沒有真的做語音辨識。沒有的話，時間是照字數平均排的。
        let recognized: Bool
        /// 有沒有一段沒辨識到。那一段的句子時間是猜的。
        let hasFailures: Bool
        /// 有幾句是直接聽出來的，不是稿子的字。
        let heardCount: Int
        /// 有幾句的數字或字可能和講的不一樣。
        let doubtCount: Int
        /// 講哪種語言（SpokenLanguage.id）。
        let languageID: String
    }

    /// 專案裡的句子直接寫成檔：校對過的字、剪好的時間，不再辨識一次。
    static func make(project: CaptionProject) throws -> Result {
        let lines: [CaptionLine] = Self.lines(for: project)
        guard !lines.isEmpty else { throw SubtitleError.nothingToWrite }
        return Result(url: try write(SubtitleLines.srt(lines)), cueCount: lines.count,
                      coverage: project.recognition?.coverage ?? 1,
                      recognized: project.recognition?.engine != CaptionBuilder.noEngine,
                      hasFailures: lines.contains { $0.status == .unrecognized && !$0.isConfirmed },
                      heardCount: lines.filter { $0.status == .extra || $0.status == .heard }.count,
                      doubtCount: lines.filter { $0.doubt != nil && !$0.isConfirmed }.count,
                      languageID: project.spokenLanguage.id)
    }

    /// 要寫進檔的句子（成品時間）。進過校對頁的照頁面上的寫。
    /// 句子只是一鍵整理、剪輯順便對出來的，沒辨識到而先藏著的沒有人看過，跟 writable 一樣放回來。
    static func lines(for project: CaptionProject) -> [CaptionLine] {
        guard !project.wantsCaptions else { return ExportPlan.subtitleLines(project) }
        var seen: CaptionProject = project
        let length: Double = project.duration > 0 ? project.duration : (project.lines.map(\.end).max() ?? 0)
        seen.lines = writable(project.lines.filter { !$0.isHidden || $0.status == .unrecognized }, duration: length)
        return ExportPlan.subtitleLines(seen)
    }

    /// 專案裡的句子能不能直接拿來寫。整支都沒聽到的（時間全是猜的）重新聽一次比較好；
    /// 補錄過的例外：原片裡沒有補錄那段，重聽會少。
    static func canUse(_ project: CaptionProject) -> Bool {
        guard !project.lines.isEmpty else { return false }
        if project.wantsCaptions || project.isPatched { return true }
        return project.lines.contains { $0.status != .unrecognized && $0.status != .missing }
    }

    /// 寫到暫存，回檔案的位置。
    static func write(_ srt: String) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("河馬相機字幕-\(formatter.string(from: Date())).srt") // i18n: 檔名規則
        try? FileManager.default.removeItem(at: url)
        try srt.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// edit 是剪法，剪過的影片時間要跟著往前移；沒剪是 nil。
    /// parts 是接成這支的各段。有的話一段一段對，每段只拿自己的稿子：提綱的重點沒有稿子，
    /// 整支拿一份稿子去對，會配到別段重講的地方。單支、拿不到各段的用 whole。
    static func make(videoURL: URL, whole: [CaptionSource], parts: [CaptionSource], maxChars: Int,
                     edit: EditTimeline? = nil, log: @escaping (String) -> Void) async throws -> Result {
        // 一支影片一種語言，看整篇稿子。
        let sources: [CaptionSource] = parts.isEmpty ? whole : parts
        let scripts: [String] = sources.map(\.script).filter { !$0.isEmpty }
        let language: SpokenLanguage = .pick(script: scripts.joined(separator: "\n"),
                                             outline: sources.lazy.compactMap(\.outlineLanguage).first)
        let duration = try await AVURLAsset(url: videoURL).load(.duration).seconds
        guard duration > 0 else { throw SubtitleError.noAudio }
        let separate: [CaptionBuilder.Clip] = await placed(parts, log: log)
        let clips: [CaptionBuilder.Clip] = separate.isEmpty
            ? whole.map { clip($0, offset: 0, duration: duration) } : separate
        let built = try await CaptionBuilder.build(
            clips: clips, maxChars: maxChars, language: language, log: log, progress: { _ in }
        )
        // 整支的長度：有各段的話用各段加起來的。
        let length: Double = separate.last.map { $0.offset + $0.duration } ?? duration
        let kept: [CaptionLine] = writable(built.lines, duration: length)
        let lines: [CaptionLine] = edit?.lines(kept) ?? kept
        guard !lines.isEmpty else { throw SubtitleError.nothingToWrite }
        let hasFailures = !built.recognition.failedRanges.isEmpty
            || built.lines.contains { $0.status == .unrecognized }
        // 沒有稿子就沒有對不對得上的問題。
        let coverage = built.recognition.coverage ?? 1
        log(String(format: "字幕 %d 句，對上 %.0f%%", lines.count, coverage * 100))

        return Result(url: try write(SubtitleLines.srt(lines)), cueCount: lines.count, coverage: coverage,
                      recognized: built.recognition.engine != CaptionBuilder.noEngine,
                      hasFailures: hasFailures,
                      heardCount: lines.filter { $0.status == .extra || $0.status == .heard }.count,
                      doubtCount: lines.filter { $0.doubt != nil }.count,
                      languageID: language.id)
    }

    /// 各段在整支影片裡的位置，和接片用同一套算法。沒有各段、或有一段讀不到就回空的。
    private static func placed(_ parts: [CaptionSource], log: (String) -> Void) async -> [CaptionBuilder.Clip] {
        guard !parts.isEmpty else { return [] }
        let clips: [VideoStitcher.Clip] = parts.map { part in
            VideoStitcher.Clip(url: part.url, start: part.start, end: part.end)
        }
        do {
            let timeline = try await VideoStitcher.composition(clips)
            return parts.indices.map { index -> CaptionBuilder.Clip in
                clip(parts[index], offset: timeline.offsets[index], duration: timeline.durations[index])
            }
        } catch {
            log("字幕檔：有一段讀不到，改用接好的整支（\(error.localizedDescription)）")
            return []
        }
    }

    private static func clip(_ source: CaptionSource, offset: Double, duration: Double) -> CaptionBuilder.Clip {
        let item = CaptionClip(file: source.url.lastPathComponent, start: source.start, end: source.end,
                               script: source.script, hearing: source.hearing)
        return (url: source.url, clip: item, offset: offset, duration: duration)
    }

    /// 漏講的不進字幕檔；多講的、要確認的都進，剪輯時看得到。
    /// 沒辨識到又塞不下的句子在校對頁先藏著等人看，字幕檔沒有人會看過，漏掉不會有人發現，所以照進。
    static func writable(_ lines: [CaptionLine], duration: Double) -> [CaptionLine] {
        var result = lines.filter { !($0.isHidden && $0.status == .missing) }
        if result.contains(where: { $0.isHidden }) {
            for index in result.indices { result[index].isHidden = false }
            // 藏著的可以和別句重疊，這裡要排開。最短停留放短，才不會把前後對好的句子推太遠。
            CaptionAligner.tidy(&result, duration: duration, least: CaptionEditing.shortest)
        }
        return result.filter(\.isBurnable)
    }
}
