import AVFoundation
import Combine
import UIKit

/// 匯出頁背後的事：叫匯出管線（CaptionExporter，purpose .export）、存成品到照片、存原片。
@MainActor
final class ExportModel: ObservableObject {
    enum Phase: Equatable {
        case working(Double)
        /// 太燙先停下來。canLower：還能改成 1080p。
        case hot(canLower: Bool)
        /// 匯出好了，已存到照片。
        case done
        /// 匯出好了但存不進照片，成品還在 App 裡。
        case photoFailed(denied: Bool, message: String)
        /// 沒有匯出成功（原片沒動）。
        case failed(String)
    }

    enum Original: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    /// 要匯出什麼。
    struct Ticket: Identifiable {
        let id = UUID()
        /// 字幕專案。isPlain 時可以是 nil。
        let projectID: UUID?
        /// 原片（完成頁那一支）。
        let original: URL
        /// 這次要不要燒字幕。
        let captions: Bool
        let resolution: CaptionResolution
        /// 沒有任何加工：成品就是原片，直接存，不重壓。
        let isPlain: Bool
        /// 原片已經存到照片了。
        let originalSaved: Bool
        /// 照著唸的稿子，做封面時拿第一句當標題。
        var script: String = ""
        /// 原片要先接起來才有檔案的（素材頁打開、由好幾段組成），存原片時叫這個。nil 是直接用 original。
        var makeOriginal: (@MainActor () async throws -> URL)?
        /// 從素材頁打開的，關掉之後回素材頁，不是再錄一支。
        var isFromMaterials = false
        /// 剛在付費頁買好、直接接著匯出的：匯出中那一頁先說買好了。
        var justBought = false
        /// 影片是橫的，匯出頁的底圖要照著擺。
        var isLandscape = false
    }

    let ticket: Ticket
    let exporter = CaptionExporter()
    @Published private(set) var phase: Phase = .working(0)
    @Published private(set) var original: Original
    /// 成品檔。isPlain 時就是原片。
    @Published private(set) var output: URL?
    /// 成品長度（秒）。
    @Published private(set) var length: Double = 0

    /// 成品存進照片了。
    var onSaved: () -> Void = {}
    /// 原片存進照片了。
    var onOriginalSaved: () -> Void = {}
    /// 使用者取消了匯出。
    var onCancelled: () -> Void = {}
    var log: (String) -> Void = { _ in }

    private var started = false
    private var video: CaptionVideo?
    /// 這次匯出的專案，有加工的才有。帶出去要記一支額度；沒加工的（只是把好幾段接起來）是 nil，不記。
    private(set) var passProject: CaptionProject?
    private var watches = Set<AnyCancellable>()
    private let store = CaptionStore.shared

    init(ticket: Ticket) {
        self.ticket = ticket
        original = ticket.originalSaved ? .saved : .idle
    }

    var isWorking: Bool {
        switch phase {
        case .working, .hot: return true
        default: return false
        }
    }

    // MARK: - 匯出

    func start() {
        guard !started else { return }
        started = true
        if ticket.isPlain {
            savePlain()
            return
        }
        watch()
        Task { await run() }
    }

    /// 沒有加工：原片就是成品，直接存進照片。
    private func savePlain() {
        output = ticket.original
        let url = ticket.original
        Task {
            let seconds: Double = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            length = seconds.isFinite ? seconds : 0
            phase = .working(1)
            log("匯出：沒有加工，原片直接存到照片")
            save(url, plain: true)
        }
    }

    private func run() async {
        guard let id = ticket.projectID else {
            phase = .failed(CaptionStoreError.notFound.localizedDescription)
            return
        }
        do {
            var project = try await store.open(id)
            if project.duration <= 0 {
                let measured = try await CaptionBridge.timeline(project)
                project.duration = measured.total
            }
            passProject = ExportPlan.hasWork(project, captions: ticket.captions) ? project : nil
            let video = CaptionBridge.makeFinishedVideo(project)
            self.video = video
            let lines: [CaptionLine] = ticket.captions && ExportPlan.burnsCaptions(project)
                ? ExportPlan.captionLines(project) : []
            log("開始匯出 \(ticket.resolution.label)：剪法 \(project.activeCuts.count) 條、字幕 \(lines.count) 句、聲音優化\(project.sound.isOn ? "開" : "關")")
            exporter.start(video: video, lines: lines, style: project.style, resolution: ticket.resolution,
                           output: store.url(CaptionStore.exportedName, in: id),
                           sound: project.sound, soundStage: ExportSound.stage(for: project, log: log),
                           purpose: .export)
        } catch {
            phase = .failed(L("沒有匯出成功：\(error.localizedDescription)"))
        }
    }

    private func watch() {
        exporter.$state
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    self?.exported(state)
                }
            }
            .store(in: &watches)
        exporter.$isHot
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.moved()
                }
            }
            .store(in: &watches)
    }

    private func exported(_ state: CaptionExporter.State) {
        switch state {
        case .idle:
            break
        case .running:
            moved()
        case .done(let url):
            output = url
            length = video?.duration ?? 0
            phase = .working(1)
            log("匯出好了")
            save(url, plain: false)
        case .failed(let message):
            phase = .failed(message)
            log("匯出失敗：\(message)")
        case .cancelled:
            onCancelled()
        }
    }

    private func moved() {
        guard isWorking, case .running(let fraction) = exporter.state else { return }
        phase = exporter.isHot
            ? .hot(canLower: exporter.resolution == .uhd4K)
            : .working(min(1, max(0, fraction)))
    }

    func cancel() {
        exporter.cancel()
    }

    func keepGoing() {
        exporter.keepGoing()
    }

    func continueAt1080() {
        exporter.continueAt1080()
    }

    /// 再匯出一次（失敗之後）。
    func retry() {
        guard case .failed = phase, !ticket.isPlain else { return }
        phase = .working(0)
        Task { await run() }
    }

    // MARK: - 照片

    private func save(_ url: URL, plain: Bool) {
        PhotoSaver.save(videoAt: url) { [weak self] result in
            MainActor.assumeIsolated {
                self?.saved(result, plain: plain, url: url)
            }
        }
    }

    private func saved(_ result: Result<Void, Error>, plain: Bool, url: URL) {
        switch result {
        case .success:
            phase = .done
            countPass()
            AchievementStore.shared.record(.export)
            // 素材頁：成品在 iCloud Drive（或「檔案」App）另存一份。預設關，使用者打開才存。
            MaterialsFolder.keep(url) { [weak self] place in
                guard let place else { return }
                self?.log(place.isCloud ? "成品另存到 iCloud Drive" : "成品另存到「檔案」App")
            }
            onSaved()
            if plain {
                original = .saved
                onOriginalSaved()
            }
        case .failure(let error):
            if let known = error as? PhotoSaveError, case .denied = known {
                phase = .photoFailed(denied: true, message: L("沒有照片權限"))
            } else {
                phase = .photoFailed(denied: false, message: error.localizedDescription)
            }
            log("成品沒存進照片：\(error.localizedDescription)")
        }
    }

    /// 成品帶出去了（存進照片、存到「檔案」、按了分享），記一支額度。記過的不會多扣。
    func countPass() {
        guard let passProject else { return }
        PurchaseStore.shared.count(passProject)
    }

    /// 存不進照片之後再存一次（從設定回來、或按了再存一次）。
    func retrySave() {
        guard case .photoFailed = phase, let output else { return }
        save(output, plain: ticket.isPlain)
    }

    /// 存原片到照片。
    func saveOriginal() {
        guard original != .saving, original != .saved else { return }
        original = .saving
        guard let makeOriginal = ticket.makeOriginal else {
            saveOriginal(at: ticket.original)
            return
        }
        Task { @MainActor [weak self] in
            do {
                let url: URL = try await makeOriginal()
                self?.saveOriginal(at: url)
            } catch {
                self?.original = .failed(error.localizedDescription)
            }
        }
    }

    private func saveOriginal(at url: URL) {
        PhotoSaver.save(videoAt: url) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch result {
                case .success:
                    self.original = .saved
                    self.onOriginalSaved()
                case .failure(let error):
                    if let known = error as? PhotoSaveError, case .denied = known {
                        self.original = .failed(L("沒有照片權限"))
                    } else {
                        self.original = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }
}
