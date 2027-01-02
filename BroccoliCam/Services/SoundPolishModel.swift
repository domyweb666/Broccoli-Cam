import AVFoundation
import Combine

/// 完成頁的聲音優化（F3 面板背後的事）：照專案現在的設定算出處理好的聲音、存在專案資料夾，給預覽播、給匯出用。
/// 設定沒變（SoundCache 認得）就不重算；設定、剪法改了才重算。可以取消，處理中有進度。
@MainActor
final class SoundPolishModel: ObservableObject {
    enum State: Equatable {
        /// 聲音優化沒開。
        case idle
        case working(Double)
        case ready(SoundPolishResult)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    /// 處理好的聲音檔（預覽播這個）。還沒好、設定改了是 nil。
    @Published private(set) var file: URL?
    /// 還沒優化時的原音波形（0–1）。nil 是還沒掃、或掃不到（畫面改用規格的固定高度）。
    @Published private(set) var freshWave: [Float]?
    var log: (String) -> Void = { _ in }

    private var key: SoundPolishKey?
    private var task: Task<Void, Never>?
    private var stop: SoundStopFlag?
    private var waveTask: Task<Void, Never>?
    private var waveID: String?

    var result: SoundPolishResult? {
        if case .ready(let result) = state { return result }
        return nil
    }

    var isWorking: Bool {
        if case .working = state { return true }
        return false
    }

    // MARK: - 跟著專案走

    /// 專案變了（開頁、改設定、一鍵整理、復原）叫這個。聲音優化開著就確保有算好的那一份。
    func sync(_ project: CaptionProject?) {
        guard let project, project.sound.isOn else {
            cancel()
            key = nil
            file = nil
            state = .idle
            return
        }
        let next = SoundPolishKey(project: project)
        if next == key {
            switch state {
            case .working, .ready: return
            case .idle, .failed: break
            }
        }
        start(project, key: next)
    }

    /// 處理失敗之後再試一次。
    func retry(_ project: CaptionProject?) {
        key = nil
        sync(project)
    }

    /// 停掉正在算的（離開完成頁、開始匯出）。算好存著的不動；下次 sync 會接著用或重算。
    func cancel() {
        stop?.set()
        stop = nil
        task?.cancel()
        task = nil
        waveTask?.cancel()
        waveTask = nil
        if isWorking {
            state = .idle
            key = nil
        }
    }

    private func start(_ project: CaptionProject, key next: SoundPolishKey) {
        stop?.set()
        task?.cancel()
        key = next
        let cache = SoundCache(project: project)
        if let hit = cache.load() {
            file = hit.url
            state = .ready(hit.result)
            return
        }
        file = nil
        state = .working(0)
        let flag = SoundStopFlag()
        stop = flag
        let sink = SoundLog(log)
        let settings = project.sound
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                self?.moved(to: value, flag: flag)
            }
        }
        task = Task { [weak self] in
            let folder: URL = cache.folder
            let work: URL = folder.appendingPathComponent(SoundPolisher.workPrefix + UUID().uuidString + ".caf")
            do {
                let video = CaptionBridge.makeEditedVideo(project)
                try await video.prepare()
                let media = try video.media()
                guard let audio = media.audio else { throw SoundPolishError.noSound }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                SoundPolisher.clearLeftovers(in: folder)
                let request = SoundPolisher.Request(asset: media.composition, duration: media.duration,
                                                    channels: audio.channels, settings: settings, output: work,
                                                    scratch: folder, tempPrefix: SoundPolisher.workPrefix,
                                                    isCancelled: { flag.isSet })
                let result = try await SoundPolisher.run(request, progress: report, log: { sink.write($0) })
                if flag.isSet { throw CancellationError() }
                let stored: URL = try cache.store(work, result: result, move: true)
                guard let self, !flag.isSet else { return }
                self.file = stored
                self.state = .ready(result)
            } catch {
                try? FileManager.default.removeItem(at: work)
                guard !flag.isSet, !(error is CancellationError), let self else { return }
                sink.write("聲音優化失敗：\(error.localizedDescription)")  // i18n: 紀錄
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    private func moved(to value: Double, flag: SoundStopFlag) {
        guard stop === flag, case .working(let shown) = state, value > shown else { return }
        state = .working(min(1, value))
    }

    // MARK: - 還沒優化時的波形

    /// 掃原音的波形。id 一樣（同一條時間軸）掃過就不再掃。
    func loadFreshWave(asset: AVAsset, duration: CMTime, id: String) {
        guard waveID != id else { return }
        waveID = id
        freshWave = nil
        waveTask?.cancel()
        let flag = SoundStopFlag()
        waveTask = Task { [weak self] in
            let bars: [Float]? = try? await withTaskCancellationHandler {
                try await SoundPolisher.wave(of: asset, duration: duration, isCancelled: { flag.isSet })
            } onCancel: {
                flag.set()
            }
            guard !Task.isCancelled, let self, self.waveID == id else { return }
            self.freshWave = bars
            if bars == nil { self.waveID = nil }
        }
    }
}
