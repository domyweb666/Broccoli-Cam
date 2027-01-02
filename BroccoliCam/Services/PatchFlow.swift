import AVFoundation
import UIKit
import Vision

/// 要補錄的一句：打開補錄畫面要的東西都在這裡。完成頁和剪一剪頁都用。
struct PatchTarget: Identifiable {
    let id = UUID()
    let projectID: UUID
    /// 專案裡漏講的那幾句（檢查小卡把連著漏掉的併成一處，這裡可能是好幾句，插好時併成一句）。
    let lineIDs: [UUID]
    /// 要講的那句。
    let sentence: String
    /// sentence 是由哪幾句接起來的。一次補錄拿聽到的字對稿子時，一句一行才對得準。
    var lines: [String] = []
    /// 給人照著唸的字：稿子原本的標點、換行、空行都在。對不回稿子時一句一行。
    var prompt: String = ""
    /// 前一句、後一句（講了的）。沒有是 nil。
    let before: String?
    let after: String?
    let match: PatchMatch
    /// 原片在補錄那裡的一格畫面（直立、和成品同一個方向）。拿不到是 nil。
    let reference: UIImage?
    /// 那一格裡臉在哪（0…1、原點左上，成品的方向）。沒找到是 nil，補錄畫面就不畫框線。
    let referenceFace: CGRect?
    /// 這支影片講哪種語言（SpokenLanguage.id）。nil 是國語。
    var languageID: String?

    /// 畫面上顯示、語音跟著走的字。
    var promptText: String { prompt.isEmpty ? script : prompt }

    /// 對稿子用的字，一句一行。
    var script: String { lines.isEmpty ? sentence : lines.joined(separator: "\n") }
}

/// 一次補錄要錄的幾處，照影片的先後。只補一處就只有一個。
struct PatchJob: Identifiable {
    let id = UUID()
    let targets: [PatchTarget]
}

/// 錄好、要插進影片的一處。
struct PatchTake {
    let target: PatchTarget
    let url: URL
    /// 只用這個檔的哪一段（秒）。一支錄完好幾處時，幾處共用一個檔；nil 是整個檔。
    var range: ClosedRange<Double>?
}

/// 不能自動分段、一處一處錄時錄到哪、哪幾處錄好了。跟分段錄影一樣：留用就跳到下一處還沒錄的，可以前後換、可以重錄換掉。
struct PatchProgress: Equatable {
    let count: Int
    private(set) var index = 0
    private(set) var kept: [Int: URL] = [:]

    init(count: Int) {
        self.count = max(1, count)
    }

    var isAllKept: Bool { kept.count == count }
    var hasCurrent: Bool { kept[index] != nil }

    /// 留用這一處，跳到下一處還沒錄的。回被換掉的舊檔（重錄換掉時才有）。
    mutating func keep(_ url: URL) -> URL? {
        let old: URL? = kept[index]
        kept[index] = url
        let open: [Int] = (0..<count).filter { kept[$0] == nil }
        if let next = open.first(where: { $0 > index }) ?? open.first { index = next }
        return old
    }

    mutating func step(_ offset: Int) {
        index = min(max(0, index + offset), count - 1)
    }
}

/// 補錄的共用流程：準備補錄畫面、把錄好的那段插進專案。完成頁（FinishModel）和剪一剪頁（CutEditorModel）都叫這裡。
enum PatchFlow {
    enum PatchError: LocalizedError {
        case unreadable
        case noLine

        var errorDescription: String? {
            switch self {
            case .unreadable: return L("補錄的影片讀不到")
            case .noLine: return L("找不到要補的那句")
            }
        }
    }

    /// 錄影設定裡和畫質有關的那幾個，補錄照著錄。
    struct Look {
        var mirrored: Bool
        var look: LookParams
        var lookEnabled: Bool
        var stabilization: StabilizationLevel
    }

    /// 準備補錄畫面：讀原片的寬高、幀率、編碼，取補錄那裡的一格畫面、找臉。
    static func target(project: CaptionProject, lineIDs: [UUID], look: Look) async -> PatchTarget? {
        let ids = Set(lineIDs)
        let chosen: [CaptionLine] = project.lines.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
        guard let first = chosen.first else { return nil }
        let language: SpokenLanguage = project.spokenLanguage
        let sentence: String = language.join(chosen.map { $0.scriptText ?? $0.text })
        let neighbours = project.patchNeighbours(for: lineIDs)
        // 寬高、幀率照原片的第一段（接片時整支的方向也是照第一段）。
        let source: URL? = project.clips.first.map { CaptionStore.shared.url($0.file, in: project.id) }
        let match: PatchMatch
        if let source {
            match = await PatchMatch.load(from: source, mirrored: look.mirrored, look: look.look,
                                          lookEnabled: look.lookEnabled, stabilization: look.stabilization)
        } else {
            match = PatchMatch.standard(mirrored: look.mirrored, look: look.look, lookEnabled: look.lookEnabled,
                                        stabilization: look.stabilization)
        }
        var reference: UIImage?
        var face: CGRect?
        if !match.isLandscape {
            let time: Double = project.patchTime(for: first)
            if let frame = await referenceFrame(project: project, at: time) {
                reference = UIImage(cgImage: frame)
                face = await findFace(in: frame)
            }
        }
        return PatchTarget(projectID: project.id, lineIDs: chosen.map(\.id), sentence: sentence,
                           lines: chosen.map { $0.scriptText ?? $0.text },
                           prompt: project.promptText(for: lineIDs),
                           before: neighbours.before, after: neighbours.after, match: match,
                           reference: reference, referenceFace: face, languageID: language.id)
    }

    /// 好幾處一起準備。一處準備不好就跳過。
    static func targets(project: CaptionProject, groups: [[UUID]], look: Look) async -> [PatchTarget] {
        var made: [PatchTarget] = []
        for ids in groups {
            if let next = await target(project: project, lineIDs: ids, look: look) { made.append(next) }
        }
        return made
    }

    /// 原片在 time（原時間）前一點的那一格。補錄插在兩句中間，前一句剛講完的樣子最接近要接的畫面。
    private static func referenceFrame(project: CaptionProject, at time: Double) async -> CGImage? {
        guard let built = try? await VideoStitcher.composition(CaptionBridge.stitchClips(project)) else { return nil }
        let generator = AVAssetImageGenerator(asset: built.composition)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
        let at: Double = max(0, min(time - 0.2, project.duration - 0.1))
        return try? await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
    }

    /// 這一格裡最大的那張臉（0…1、原點左上）。
    private static func findFace(in image: CGImage) async -> CGRect? {
        await Task.detached(priority: .userInitiated) { () -> CGRect? in
            let request = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            guard (try? handler.perform([request])) != nil else { return nil }
            let faces: [VNFaceObservation] = request.results ?? []
            guard let biggest = faces.max(by: { $0.boundingBox.width * $0.boundingBox.height
                < $1.boundingBox.width * $1.boundingBox.height }) else { return nil }
            let box: CGRect = biggest.boundingBox
            // Vision 的原點在左下。
            return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }.value
    }

    /// 錄好的檔搬進專案資料夾，回檔名。
    private static func store(_ recorded: URL, in projectID: UUID, lineID: UUID) throws -> String {
        let name = "patch-\(Int(Date().timeIntervalSince1970))-\(lineID.uuidString.prefix(6)).mov"
        let destination: URL = CaptionStore.shared.url(name, in: projectID)
        let files = FileManager.default
        if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
        do {
            try files.moveItem(at: recorded, to: destination)
        } catch {
            try files.copyItem(at: recorded, to: destination)
        }
        return name
    }

    /// 已經在專案資料夾裡的檔（或其中一段）插進專案。回插好的專案和復原用的快照；插不進去會丟錯，專案不動。
    /// 沒有存檔：存檔由呼叫的那一頁自己做（各頁的存法不一樣）。
    private static func insert(file: String, range: ClosedRange<Double>?, into project: CaptionProject,
                               lineIDs: [UUID]) async throws -> (project: CaptionProject, snapshot: PatchSnapshot) {
        let length: Double
        if let range {
            length = range.upperBound - range.lowerBound
        } else {
            length = try await AVURLAsset(url: CaptionStore.shared.url(file, in: project.id)).load(.duration).seconds
        }
        let timeline = try await CaptionBridge.timeline(project)
        var next: CaptionProject = project
        guard length.isFinite, length > 0.2,
              let snapshot = next.applyPatch(file: file, range: range, length: length, for: lineIDs,
                                             offsets: timeline.offsets, durations: timeline.durations) else {
            throw PatchError.unreadable
        }
        return (next, snapshot)
    }

    /// 錄好的幾處一處一處插進去。有一處插不進去就跳過，其他照插。snapshots 照插的先後，復原從最後一個開始退。
    /// 幾處共用同一個檔時只搬一次。
    static func insert(takes: [PatchTake], into project: CaptionProject) async
        -> (project: CaptionProject, snapshots: [PatchSnapshot], error: Error?) {
        var current: CaptionProject = project
        var snapshots: [PatchSnapshot] = []
        var problem: Error?
        var stored: [URL: String] = [:]
        for take in takes {
            do {
                guard let firstID = take.target.lineIDs.first else { throw PatchError.noLine }
                let file: String
                if let known = stored[take.url] {
                    file = known
                } else {
                    file = try store(take.url, in: project.id, lineID: firstID)
                    stored[take.url] = file
                }
                let made = try await insert(file: file, range: take.range, into: current, lineIDs: take.target.lineIDs)
                current = made.project
                snapshots.append(made.snapshot)
            } catch {
                problem = error
            }
        }
        // 搬進來卻一處都沒插成的檔不留著。
        for file in stored.values { discard(file, unlessUsedBy: current) }
        return (current, snapshots, problem)
    }

    /// 復原之後，補錄那段的檔案沒有人用了就收掉。project 是復原之後的專案，裡面還有別處在用同一個檔就留著。
    static func discardFile(of snapshot: PatchSnapshot, unlessUsedBy project: CaptionProject) {
        discard(snapshot.patch.file, unlessUsedBy: project)
    }

    private static func discard(_ file: String, unlessUsedBy project: CaptionProject) {
        guard !project.usesFile(file) else { return }
        try? FileManager.default.removeItem(at: CaptionStore.shared.url(file, in: project.id))
    }
}
