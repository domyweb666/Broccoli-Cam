import AVFoundation
import Combine
import UIKit

/// 完成頁（F1 B 版）背後的事：找或建字幕專案、一鍵整理與復原、聲音開關、預覽播放器。
/// 存照片、存到「檔案」、字幕檔、重錄與確認框這些完成頁原本就有的，留在 VideoReviewView 照舊。
///
/// 剪法、聲音設定、字幕都掛在字幕專案上（CaptionProject）。沒加過字幕的影片，按一鍵整理、聲音、匯出時
/// 用跟「加字幕」同一份來源建一個沒有辨識的專案（CaptionStore.create）；一鍵整理要句子，才在這裡對字幕。
@MainActor
final class FinishModel: ObservableObject {
    enum Tidy: Equatable {
        case idle
        /// 正在整理。progress 是對字幕的進度；掃音量、存檔的時候是 nil。
        case working(progress: Double?)
        /// 這次開著完成頁按過一鍵整理，還能復原。
        case done
    }

    struct Limits {
        var portrait: Int
        var landscape: Int
    }

    let video: RecordedVideo
    /// 這支影片的字幕專案。沒有是 nil。
    @Published private(set) var project: CaptionProject?
    @Published private(set) var tidy: Tidy = .idle
    /// 正在為一鍵整理、聲音建專案或存檔。
    @Published private(set) var isBusy = false
    /// 黃字的問題（一鍵整理、聲音存不進去）。
    @Published var problem: String?
    /// 閃一下的字（剪完太短之類）。
    @Published private(set) var note: String?
    /// 原片長度（秒）。還沒讀到是 0。
    @Published private(set) var originalLength: Double = 0

    // 預覽
    let player = AVPlayer()
    let clock = CaptionClock()
    @Published private(set) var isPlaying = false
    /// 預覽在播的那一支有多長：剪過就是成品長度。
    @Published private(set) var previewLength: Double = 0
    /// 聲音優化（F3 面板）：處理好的聲音、波形、兩行結果。
    let sound: SoundPolishModel
    /// 正按著「按住聽原音」。
    @Published private(set) var isHoldingOriginal = false
    /// 除錯 log（CameraService.log）。聲音處理也寫這裡。
    var log: (String) -> Void {
        get { sound.log }
        set { sound.log = newValue }
    }

    private let store = CaptionStore.shared
    /// 一鍵整理之前的剪法和聲音設定，「復原」退回這一份。
    private var beforeTidy: (cuts: [CaptionCut], sound: SoundSettings)?
    private var tidyTask: Task<Void, Never>?
    /// 一鍵整理要對字幕時叫：true 讓錄完檢查先讓開，false 放行。
    private var tidyHold: (Bool) -> Void = { _ in }
    private var tidyLog: (String) -> Void = { _ in }
    private var noteTask: Task<Void, Never>?
    private var previewKey: PreviewKey?
    private var previewVideo: CaptionVideo?
    private var previewTask: Task<Void, Never>?
    private var timeObserver: Any?
    private var watches = Set<AnyCancellable>()
    /// 預覽多放了處理好的聲音時，兩組 audio mix（聽處理好的／聽原音）。
    private var soundMix: CaptionVideo.SoundMix?

    /// 預覽要不要換：剪法、要燒的字幕、樣式、處理好的聲音檔有變才重做。
    private struct PreviewKey: Equatable {
        let cuts: [CaptionCut]
        let lines: [CaptionLine]
        let style: CaptionStyle
        let sound: URL?
    }

    init(video: RecordedVideo) {
        self.video = video
        sound = SoundPolishModel()
        player.actionAtItemEnd = .pause
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    self?.isPlaying = status != .paused
                }
            }
            .store(in: &watches)
        // 聲音處理好了（或設定改了、要重算）就換預覽的聲音。
        sound.$file
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reloadPreview()
                }
            }
            .store(in: &watches)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.seconds.isFinite else { return }
                self.clock.time = time.seconds
            }
        }
    }

    // MARK: - 給畫面的

    var isTidying: Bool {
        if case .working = tidy { return true }
        return false
    }

    /// 一鍵整理在對字幕（會用到語音辨識，檢查要讓開）。
    var tidyProgress: Double? {
        if case .working(let progress) = tidy { return progress }
        return nil
    }

    // MARK: - 開頁

    /// 讀原片長度、找專案、做預覽。重複叫沒關係。
    func start() {
        if originalLength <= 0 {
            let url = video.url
            Task {
                let length: Double = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
                if length.isFinite, length > 0 { originalLength = length }
                if previewLength <= 0 { previewLength = originalLength }
            }
        }
        if player.currentItem == nil {
            player.replaceCurrentItem(with: AVPlayerItem(url: video.url))
        }
    }

    /// 重新找這支影片的專案（校對頁、剪一剪關掉之後）。
    func refresh() async {
        project = await Self.existingProject(for: video)
        sound.sync(project)
        reloadPreview()
    }

    // MARK: - 專案

    /// 用同一批影片、同樣的裁切和稿子建過的專案。
    static func existingProject(for video: RecordedVideo) async -> CaptionProject? {
        let store = CaptionStore.shared
        if let made = await store.existing(for: video.captionSources) { return made }
        if !video.parts.isEmpty { return await store.existing(for: video.wholeSource) }
        // 重開 App 救回來的接好影片沒有各段的裁切，專案當初是用各段建的，拿段落檔名和總長去對。
        guard video.isStitched, !video.takes.isEmpty else { return nil }
        let length: Double? = try? await AVURLAsset(url: video.url).load(.duration).seconds
        return await store.existing(takes: video.takes, length: length)
    }

    /// 找專案，沒有就建一個（不辨識）。專案是獨立的一份，這支之後存掉或丟掉都不影響。
    static func project(for video: RecordedVideo, sources: [CaptionSource], whole: [CaptionSource],
                        style: CaptionStyle) async throws -> CaptionProject {
        if let made = await existingProject(for: video) { return made }
        let store = CaptionStore.shared
        do {
            return try await store.create(sources: sources, isLandscape: video.isLandscape, style: style)
        } catch {
            // 有一段連不到，就拿接好的整支來做。
            guard !video.parts.isEmpty else { throw error }
            return try await store.create(sources: whole, isLandscape: video.isLandscape, style: style)
        }
    }

    /// 找或建專案，再從檔案讀最新的一份；長度還沒算過的在這裡算（跟校對頁、剪一剪一樣）。
    private func freshProject(sources: [CaptionSource], whole: [CaptionSource],
                              style: CaptionStyle) async throws -> (CaptionProject, CaptionBridge.Timeline?) {
        let made = try await Self.project(for: video, sources: sources, whole: whole, style: style)
        var current = try await store.open(made.id)
        var known: CaptionBridge.Timeline?
        if current.duration <= 0 {
            let measured = try await CaptionBridge.timeline(current)
            current.duration = measured.total
            if let landscape = measured.isLandscape { current.isLandscape = landscape }
            known = measured
            try await save(current)
        }
        return (current, known)
    }

    /// 存檔，等寫完。
    private func save(_ project: CaptionProject, backup: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.save(project, backup: backup) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// 按「字幕」進校對頁之前：記下這支要字幕。之後匯出才會燒。寫完才回來，校對頁讀到的就是這一份。
    func markWantsCaptions(_ id: UUID) async {
        guard var current = try? await store.open(id), !current.wantsCaptions else { return }
        current.wantsCaptions = true
        current.updatedAt = Date()
        AchievementStore.shared.record(.caption)
        do {
            try await save(current)
            project = current
        } catch {
            problem = "字幕專案沒存成功：\(error.localizedDescription)"
        }
    }

    // MARK: - 聲音

    /// 聲音優化開或關（F3 的「一鍵優化聲音」、「聲音優化」開關）。
    func setSound(_ on: Bool, sources: [CaptionSource], whole: [CaptionSource], style: CaptionStyle) {
        var next: SoundSettings = project?.sound ?? SoundSettings()
        guard next.isOn != on else { return }
        next.isOn = on
        updateSound(next, sources: sources, whole: whole, style: style)
    }

    /// 存聲音設定（開關、降噪、細調），存好就照新設定處理聲音（設定沒變過的會直接用存著的那份）。
    func updateSound(_ next: SoundSettings, sources: [CaptionSource], whole: [CaptionSource], style: CaptionStyle) {
        guard !isBusy, !isTidying, project?.sound != next else { return }
        isBusy = true
        problem = nil
        Task {
            do {
                var current: CaptionProject = try await freshProject(sources: sources, whole: whole, style: style).0
                current.sound = next
                current.updatedAt = Date()
                try await save(current, backup: true)
                project = current
                sound.sync(current)
                reloadPreview()
            } catch {
                problem = "聲音設定沒存成功：\(error.localizedDescription)"
            }
            isBusy = false
        }
    }

    /// 聲音處理失敗之後再試一次。
    func retrySound() {
        sound.retry(project)
    }

    /// 按住聽原音：播的是同一條時間軸，只換聽哪一條聲音。
    func holdOriginal(_ on: Bool) {
        guard isHoldingOriginal != on else { return }
        isHoldingOriginal = on
        guard let soundMix else { return }
        player.currentItem?.audioMix = on ? soundMix.original : soundMix.polished
    }

    /// 聲音面板還沒優化時畫的原音波形：有剪法掃剪過的時間軸，沒有就掃原片。
    func loadFreshWave() {
        guard let current = project, ExportPlan.hasCuts(current) else {
            let url = video.url
            Task {
                let asset = AVURLAsset(url: url)
                guard let length = try? await asset.load(.duration), length.isNumeric, length.seconds > 0 else { return }
                sound.loadFreshWave(asset: asset, duration: length, id: url.path)
            }
            return
        }
        let edited = CaptionBridge.makeEditedVideo(current)
        let id: String = SoundPolishKey(project: current).cuts.description + current.id.uuidString
        Task {
            guard (try? await edited.prepare()) != nil, let media = try? edited.media() else { return }
            sound.loadFreshWave(asset: media.composition, duration: media.duration, id: id)
        }
    }

    // MARK: - 一鍵整理

    /// 一鍵整理：一鍵剪（跟剪一剪頁同一套）＋把聲音優化打開。還沒有句子的先對字幕（hold 讓錄完檢查先讓開）。
    func startTidy(sources: [CaptionSource], whole: [CaptionSource], style: CaptionStyle, limits: Limits,
                   hold: @escaping (Bool) -> Void, log: @escaping (String) -> Void) {
        guard !isTidying, !isBusy else { return }
        tidy = .working(progress: nil)
        problem = nil
        player.pause()
        tidyHold = hold
        tidyLog = log
        tidyTask = Task {
            var held = false
            do {
                let fresh = try await freshProject(sources: sources, whole: whole, style: style)
                var current: CaptionProject = fresh.0
                let known: CaptionBridge.Timeline? = fresh.1
                try Task.checkCancellation()
                if current.recognition == nil && current.lines.isEmpty {
                    held = true
                    tidyHold(true)
                    tidy = .working(progress: 0)
                    if let heard = await recognize(current, known: known, limits: limits) {
                        current = heard
                        try await save(current, backup: true)
                    }
                    tidyHold(false)
                    held = false
                    try Task.checkCancellation()
                    tidy = .working(progress: nil)
                }
                let levels: SoundLevels?
                do {
                    levels = try await SoundLevelScanner.scan(current)
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    tidyLog("一鍵整理掃音量失敗：\(error.localizedDescription)")
                    levels = nil
                }
                try Task.checkCancellation()
                // 跟剪一剪頁的一鍵剪一樣：之前一鍵剪出來、又救回的不沿用，自己剪的照舊。
                var base = current
                base.cuts = base.cuts.filter { $0.reason == .manual }
                let before = (cuts: current.cuts, sound: current.sound)
                current.cuts = base.oneTapCuts(levels: levels)
                current.sound.isOn = true
                current.updatedAt = Date()
                try await save(current, backup: true)
                project = current
                beforeTidy = before
                tidy = .done
                sound.sync(current)
                let summary = current.cutSummary
                if summary.isTooShort {
                    show("剪完太短，這次整支沒剪")
                } else if summary.count == 0 {
                    show("沒有找到要剪的地方")
                }
                tidyLog("一鍵整理：剪掉 \(summary.count) 處，聲音優化打開")
                reloadPreview()
            } catch {
                if held { tidyHold(false) }
                tidy = .idle
                if !(error is CancellationError), !Task.isCancelled {
                    problem = "一鍵整理沒有做完：\(error.localizedDescription)"
                    tidyLog("一鍵整理失敗：\(error.localizedDescription)")
                }
                // 對到一半的字幕可能已經存了，專案重讀一次。
                project = await Self.existingProject(for: video)
            }
            tidyTask = nil
        }
    }

    func cancelTidy() {
        tidyTask?.cancel()
    }

    /// 復原：把這次一鍵整理改的剪法和聲音設定都退回去。之後在剪一剪頁改的也一起退掉。
    func undoTidy() {
        guard tidy == .done, let before = beforeTidy, let id = project?.id, !isBusy else { return }
        isBusy = true
        Task {
            do {
                var current = try await store.open(id)
                current.cuts = before.cuts
                current.sound = before.sound
                current.updatedAt = Date()
                try await save(current, backup: true)
                project = current
                beforeTidy = nil
                tidy = .idle
                sound.sync(current)
                reloadPreview()
            } catch {
                problem = "沒有復原成功：\(error.localizedDescription)"
            }
            isBusy = false
        }
    }

    /// 對字幕。跟剪一剪頁一樣：辨識完全不能用（沒權限、整支沒聽到、出錯）時不存字幕，只靠音量剪。
    private func recognize(_ source: CaptionProject, known: CaptionBridge.Timeline?,
                           limits: Limits) async -> CaptionProject? {
        let log: (String) -> Void = tidyLog
        guard await Self.authorized() else {
            log("一鍵整理：\(CaptionEditorError.notAuthorized.localizedDescription)，只看音量剪")
            return nil
        }
        do {
            let timeline: CaptionBridge.Timeline
            if let known {
                timeline = known
            } else {
                timeline = try await CaptionBridge.timeline(source)
            }
            try Task.checkCancellation()
            let limit: Int = source.isLandscape ? limits.landscape : limits.portrait
            let result = try await CaptionBridge.build(
                source, timeline: timeline, maxChars: limit, fresh: false, log: log,
                progress: { @Sendable [weak self] value in
                    Task { @MainActor [weak self] in
                        self?.recognitionMoved(value)
                    }
                }
            )
            try Task.checkCancellation()
            if CaptionBridge.heardNothing(result.lines, result.recognition) {
                log("一鍵整理：這次沒辨識到聲音，只看音量剪")
                return nil
            }
            var next = source
            next.lines = CaptionEditing.cleaned(result.lines, duration: next.duration)
            next.recognition = result.recognition
            for (index, hearing) in result.hearings.enumerated() where next.clips.indices.contains(index) {
                if let hearing { next.clips[index].hearing = hearing }
            }
            next.updatedAt = Date()
            return next
        } catch {
            log("一鍵整理對字幕失敗：\(error.localizedDescription)")
            return nil
        }
    }

    private func recognitionMoved(_ value: Double) {
        guard case .working(let shown?) = tidy, value.isFinite else { return }
        tidy = .working(progress: max(shown, min(1, value)))
    }

    private static func authorized() async -> Bool {
        #if targetEnvironment(simulator)
        // 模擬器用假的辨識引擎，不用權限。
        if UserDefaults.standard.object(forKey: "debugFakeCaptions") != nil { return true }
        #endif
        if SpeechFollower.isAuthorized { return true }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SpeechFollower.requestAuthorization { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    // MARK: - 預覽

    /// 預覽播的是現在的成品：有剪法就是剪過的、要燒字幕就疊上字幕、聲音優化好了就多放處理好的聲音；都沒有就是原片。
    func reloadPreview() {
        let soundFile: URL? = (project?.sound.isOn ?? false) ? sound.file : nil
        let key: PreviewKey? = project.flatMap { current in
            let lines: [CaptionLine] = ExportPlan.burnsCaptions(current) ? ExportPlan.captionLines(current) : []
            let cuts: [CaptionCut] = ExportPlan.hasCuts(current) ? current.activeCuts : []
            guard !cuts.isEmpty || !lines.isEmpty || soundFile != nil else { return nil }
            return PreviewKey(cuts: cuts, lines: lines, style: current.style, sound: soundFile)
        }
        guard key != previewKey else { return }
        // 只換聲音（剪法沒變）時接著原本的位置播，不要跳回開頭。
        let keepTime: Double? = (key?.cuts ?? []) == (previewKey?.cuts ?? []) ? clock.time : nil
        previewKey = key
        previewTask?.cancel()
        let wasPlaying = isPlaying
        player.pause()
        soundMix = nil
        guard let key, let current = project else {
            previewVideo = nil
            player.replaceCurrentItem(with: AVPlayerItem(url: video.url))
            previewLength = originalLength
            resume(at: keepTime, playing: wasPlaying)
            return
        }
        let edited = CaptionBridge.makeEditedVideo(current)
        previewTask = Task {
            do {
                try await edited.prepare()
                edited.update(lines: key.lines, style: key.style)
                let item: AVPlayerItem
                var mix: CaptionVideo.SoundMix?
                if let file = key.sound {
                    let made = try await edited.playerItem(sound: file)
                    item = made.item
                    mix = made.mix
                } else {
                    item = try await edited.playerItem()
                }
                try Task.checkCancellation()
                previewVideo = edited
                soundMix = mix
                if let mix, isHoldingOriginal { item.audioMix = mix.original }
                player.replaceCurrentItem(with: item)
                previewLength = edited.duration
                resume(at: keepTime, playing: wasPlaying)
            } catch {
                guard !Task.isCancelled else { return }
                // 做不出來就播原片，匯出時會再說。
                previewVideo = nil
                player.replaceCurrentItem(with: AVPlayerItem(url: video.url))
                previewLength = originalLength
                clock.time = 0
            }
        }
    }

    /// 換了播放器的內容之後，回到 time（nil 從頭），原本在播就接著播。
    private func resume(at time: Double?, playing: Bool) {
        if let time, time > 0.05 {
            player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            clock.time = time
        } else {
            clock.time = 0
        }
        if playing { player.play() }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            return
        }
        if previewLength > 0, clock.time >= previewLength - 0.1 {
            player.seek(to: .zero)
        }
        player.play()
    }

    func pause() {
        player.pause()
    }

    /// 完成頁關掉了。
    func teardown() {
        player.pause()
        tidyTask?.cancel()
        previewTask?.cancel()
        sound.cancel()
    }

    private func show(_ text: String) {
        note = text
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.note = nil
        }
    }
}
