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
    /// 這支影片的字幕專案。沒有是 nil。換了之後看補錄還能不能復原（之後又剪過、改過字就不能）。
    @Published private(set) var project: CaptionProject? {
        didSet {
            if project != oldValue { measureWork() }
            checkPatchUndo()
        }
    }
    // 下面四樣跟著 project 走，換專案時算一次存著。要斷詞、排推近，不能每次重畫都算。
    /// 推近、配圖、標題。沒有專案是空的。
    private(set) var lookPlan = LookPlan()
    /// 「畫面」有加東西（ExportPlan.hasLook）。
    private(set) var hasLook = false
    /// 有加工，要字幕的也算（ExportPlan.hasWork）。
    private(set) var hasWork = false
    /// 只因為大標題、人名條才算加工（ExportPlan.hasOnlyCards）。
    private(set) var hasOnlyCards = false
    /// 正在準備補錄畫面、或把補錄插進去、復原。
    @Published private(set) var isPatching = false
    /// 這次開著完成頁補錄的，照先後。復原從最後一筆開始，退掉一筆，前一筆就接著能退。
    @Published private var patchSteps: [PatchStep] = []
    /// 現在能復原的那一筆。
    var patchUndo: PatchSnapshot? { patchSteps.last?.snapshot }
    @Published private(set) var tidy: Tidy = .idle
    /// 一鍵整理剛做完那一下：紙片飛走、長度往下跳。播完就清掉；沒剪到東西不播。
    @Published private(set) var tidyShow: TidyShow?
    /// 剛補好、檢查小卡上要亮一下的那幾筆。
    @Published private var litPatches: [CaptionPatch] = []
    /// 正在為一鍵整理、聲音建專案或存檔。
    @Published private(set) var isBusy = false
    /// 黃字的問題（一鍵整理、聲音存不進去）。
    @Published var problem: String?
    /// 一鍵整理時沒聽到講什麼，只剪了空白：完成頁要說，不然看起來像整理好了。nil 是聽到了。
    @Published private(set) var tidyGap: TidyGap?

    enum TidyGap: Equatable {
        /// 沒有語音辨識的權限。
        case notAuthorized
        /// 沒網路、沒辨識到、出錯。
        case notHeard
    }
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
    /// 剛整理完的樣子。跟現在不一樣，就是整理後又自己改過，復原前先問。
    private var afterTidy: (cuts: [CaptionCut], sound: SoundSettings)?
    /// 一鍵整理之前有沒有開自動推近，「復原」退回去。
    private var pushInBeforeTidy: Bool?
    private var pushInAfterTidy: Bool?
    /// 為了自動放大標題、人名條才建的專案。影片丟掉、完成頁關掉時，沒動過的一起收掉。素材頁打開的不會有。
    private var presetProject: (id: UUID, visuals: VisualSettings)?
    /// 完成頁關掉了。
    private var isClosed = false

    var changedSinceTidy: Bool {
        guard tidy == .done, let project, let after = afterTidy else { return false }
        return project.cuts != after.cuts || project.sound != after.sound
            || project.visuals.pushIn != (pushInAfterTidy ?? project.visuals.pushIn)
    }
    private var tidyTask: Task<Void, Never>?
    /// 一鍵整理要對字幕時叫：true 讓錄完檢查先讓開，false 放行。
    private var tidyHold: (Bool) -> Void = { _ in }
    private var tidyLog: (String) -> Void = { _ in }
    private var noteTask: Task<Void, Never>?
    private var showTask: Task<Void, Never>?
    private var freshTask: Task<Void, Never>?
    /// 補錄畫面還蓋著，等它關掉才亮的那幾筆。
    private var waitingPatches: [CaptionPatch] = []
    private var isPatchScreenUp = false
    private var previewKey: PreviewKey?
    private var previewVideo: CaptionVideo?
    private var previewTask: Task<Void, Never>?
    private var timeObserver: Any?
    /// 拖進度條要跳到哪裡。
    private var scrubTarget: Double?
    private var isSeeking = false
    private var watches = Set<AnyCancellable>()
    /// 預覽多放了處理好的聲音時，兩組 audio mix（聽處理好的／聽原音）。
    private var soundMix: CaptionVideo.SoundMix?
    /// 一筆能復原的補錄。tidyCuts 是補這筆之前「一鍵整理」記下的剪法：補錄會把那份往後挪，復原時換回來。
    private struct PatchStep {
        let snapshot: PatchSnapshot
        var tidyCuts: [CaptionCut]?
    }
    /// 補錄剛插好時的片段、句子、剪法。專案之後又變了（剪過、改過字），復原就會蓋掉那些改動，所以不給復原。
    private var patchAfter: (clips: [CaptionClip], lines: [CaptionLine], cuts: [CaptionCut])?

    /// 預覽要不要換：片段（補錄）、剪法、要燒的字幕、樣式、處理好的聲音檔有變才重做。
    private struct PreviewKey: Equatable {
        let clips: [CaptionClip]
        let cuts: [CaptionCut]
        let lines: [CaptionLine]
        let style: CaptionStyle
        let sound: URL?
        /// 推近、配圖、標題。都沒有是 nil。
        let look: LookSource?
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
                guard let self, time.seconds.isFinite, !self.isSeeking else { return }
                self.clock.time = time.seconds
            }
        }
    }

    // MARK: - 給畫面的

    /// 專案換了，跟著算一次。
    private func measureWork() {
        guard let project else {
            lookPlan = LookPlan()
            hasLook = false
            hasWork = false
            hasOnlyCards = false
            return
        }
        lookPlan = project.lookPlan
        hasLook = ExportPlan.hasLook(project, plan: lookPlan)
        hasWork = hasLook || ExportPlan.hasOtherWork(project, captions: true)
        hasOnlyCards = ExportPlan.hasOnlyCards(project, plan: lookPlan)
    }

    var isTidying: Bool {
        if case .working = tidy { return true }
        return false
    }

    /// 一鍵整理在對字幕（會用到語音辨識，檢查要讓開）。
    var tidyProgress: Double? {
        if case .working(let progress) = tidy { return progress }
        return nil
    }

    // MARK: - 從素材頁打開的專案

    /// 專案的原片接成一支暫存檔（多段的才要）。關掉完成頁時收掉。
    private var joinedOriginal: URL?

    /// 把專案當成一支影片打開完成頁。影片檔都在專案的資料夾裡，這裡不搬、不接，也不會刪。
    /// 補錄過的用補錄之前的片段，跟剛錄完時的原片一樣。
    nonisolated static func video(for project: CaptionProject) -> RecordedVideo? {
        let store = CaptionStore.shared
        let clips: [CaptionClip] = project.matchClips
        guard let first = clips.first else { return nil }
        let isWhole: Bool = clips.count == 1 && first.start == nil && first.end == nil
        var video = RecordedVideo(url: store.url(first.file, in: project.id), script: project.script,
                                  isLandscape: project.isLandscape)
        if !isWhole {
            video.parts = clips.map { clip in
                RecordedPart(url: store.url(clip.file, in: project.id), start: clip.start, end: clip.end,
                             script: clip.script)
            }
        }
        if clips.count > 1 { video.projectTakes = clips.map(\.file) }
        video.outlineLanguage = clips.lazy.compactMap(\.outlineLanguage).first
        video.projectID = project.id
        return video
    }

    /// 原片要先接起來才有一支完整的檔。
    var needsJoining: Bool { video.projectID != nil && !video.parts.isEmpty }

    /// 原片的檔案。剛錄好的就是那一支；素材頁打開、由好幾段組成的在這裡接好。
    func originalFile() async throws -> URL {
        guard needsJoining else { return video.url }
        if let joinedOriginal { return joinedOriginal }
        let clips: [VideoStitcher.Clip] = video.parts.map { VideoStitcher.Clip(url: $0.url, start: $0.start, end: $0.end) }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("original-\(UUID().uuidString).mov")
        try await VideoStitcher.stitch(clips, to: output)
        joinedOriginal = output
        return output
    }

    // MARK: - 開頁

    /// 讀原片長度、找專案、做預覽。重複叫沒關係。
    func start() {
        // 素材頁打開的：長度和預覽等專案讀到了一起做（refresh）。
        guard video.projectID == nil else { return }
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
        if video.projectID != nil {
            if let project {
                originalLength = project.unpatchedDuration
                if previewLength <= 0 { previewLength = originalLength }
            } else {
                problem = L("這個專案這次讀不到，等一下再試。")
            }
        }
        sound.sync(project)
        reloadPreview()
    }

    // MARK: - 專案

    /// 用同一批影片、同樣的裁切和稿子建過的專案。
    static func existingProject(for video: RecordedVideo) async -> CaptionProject? {
        let store = CaptionStore.shared
        if let id = video.projectID { return await measured(try? await store.open(id)) }
        if let made = await store.existing(for: video.captionSources) { return made }
        if !video.parts.isEmpty { return await store.existing(for: video.wholeSource) }
        // 重開 App 救回來的接好影片沒有各段的裁切，專案當初是用各段建的，拿段落檔名和總長去對。
        // 各段已經清掉（或換了稿）的，takes 是空的，改看 projectTakes。
        let takes: [String] = video.takes.isEmpty ? video.projectTakes : video.takes
        guard !takes.isEmpty else { return nil }
        let length: Double? = try? await AVURLAsset(url: video.url).load(.duration).seconds
        return await store.existing(takes: takes, length: length)
    }

    /// 長度還沒算過的專案補算（剛建好、從備份救回來的），畫面上的長度和剪法才對。
    private static func measured(_ project: CaptionProject?) async -> CaptionProject? {
        guard let project else { return nil }
        guard project.duration <= 0, let timeline = try? await CaptionBridge.timeline(project) else { return project }
        var filled: CaptionProject = project
        filled.duration = timeline.total
        if let landscape = timeline.isLandscape { filled.isLandscape = landscape }
        return filled
    }

    /// 找專案，沒有就建一個（不辨識）。專案是獨立的一份，這支之後存掉或丟掉都不影響。
    static func project(for video: RecordedVideo, sources: [CaptionSource], whole: [CaptionSource],
                        style: CaptionStyle) async throws -> CaptionProject {
        if let made = await existingProject(for: video) { return made }
        // 素材頁打開的一定有專案，讀不到就說讀不到，不要另外建一份。
        guard video.projectID == nil else { throw CaptionStoreError.notFound }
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

    /// 「這支不要字幕」：匯出時不燒，校對好的句子留在專案裡，再按「字幕」就回來。
    func dropCaptions() {
        guard !isBusy, !isTidying, let id = project?.id else { return }
        isBusy = true
        Task {
            do {
                var current = try await store.open(id)
                current.wantsCaptions = false
                current.updatedAt = Date()
                try await save(current, backup: true)
                project = current
                show(L("這支不加字幕了"))
            } catch {
                problem = L("沒有改成功：\(error.localizedDescription)")
            }
            isBusy = false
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
            problem = L("字幕專案沒存成功：\(error.localizedDescription)")
        }
    }

    // MARK: - 畫面

    /// 進「畫面」頁之前：找或建專案，還沒有句子的先對字幕（hold 讓錄完檢查先讓開）。回專案 id，沒成功回 nil。
    /// 沒聽到講什麼也讓人進去：標題、人名條、剪接處的推近不用句子。
    func prepareLook(sources: [CaptionSource], whole: [CaptionSource], style: CaptionStyle, limits: Limits,
                     hold: @escaping (Bool) -> Void, log: @escaping (String) -> Void) async -> UUID? {
        guard !isBusy, !isTidying, !isPatching else { return nil }
        isBusy = true
        problem = nil
        player.pause()
        defer { isBusy = false }
        do {
            let fresh = try await freshProject(sources: sources, whole: whole, style: style)
            var current: CaptionProject = fresh.0
            if current.recognition == nil && current.lines.isEmpty {
                hold(true)
                tidyLog = log
                let heard = await recognize(current, known: fresh.1, limits: limits)
                hold(false)
                if let heard {
                    current = heard
                    try await save(current, backup: true)
                }
            }
            project = current
            return current.id
        } catch {
            problem = L("「畫面」打不開：\(error.localizedDescription)")
            return nil
        }
    }

    /// 「我的風格」有要自動放的大標題或人名條，這支又還沒有專案：先建一個，按匯出就帶著。
    func applyPreset(sources: [CaptionSource], whole: [CaptionSource], style: CaptionStyle) async {
        guard project == nil, video.projectID == nil, LookPreset.load().hasCards, !isBusy, !isTidying else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let made: CaptionProject = try await freshProject(sources: sources, whole: whole, style: style).0
            presetProject = (made.id, made.visuals)
            guard !isClosed else {
                // 還在建的時候頁面就關掉了。
                leavePresetProject()
                return
            }
            project = made
            sound.sync(made)
            reloadPreview()
            // 大標題要避開臉。
            guard made.visuals.opener.shown != nil, made.visuals.face == nil,
                  let face = await FaceFinder.find(made), !isClosed else { return }
            var latest: CaptionProject = try await store.open(made.id)
            guard latest.visuals.face == nil else { return }
            latest.visuals.face = face
            try await save(latest)
            project = latest
            reloadPreview()
        } catch {
            problem = L("「我的風格」沒套上：\(error.localizedDescription)")
        }
    }

    /// 使用者不要這支影片了。
    func dropPresetProject() {
        guard let made = presetProject else { return }
        presetProject = nil
        Task { await CaptionStore.shared.discardIfEmpty(made.id, preset: made.visuals) }
    }

    /// 完成頁關掉：自動建的那份，沒動過、沒匯出過的收掉，不然素材頁會多一份沒人做過的。同一支再打開會重新建。
    /// 算過額度的留著：收掉再建會換編號，同一支影片就多扣一次。原片不見了的也留著，那份是最後一份。
    private func leavePresetProject() {
        guard let made = presetProject, !PurchaseStore.shared.ledger.contains(made.id),
              FileManager.default.fileExists(atPath: video.url.path) else { return }
        dropPresetProject()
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
                problem = L("聲音設定沒存成功：\(error.localizedDescription)")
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
        guard let current = project,
              ExportPlan.hasCuts(current) || ExportPlan.hasPatch(current) || video.projectID != nil else {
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
        tidyGap = nil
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
                    let heard = await recognize(current, known: known, limits: limits)
                    if let heard {
                        current = heard
                        try await save(current, backup: true)
                    }
                    tidyHold(false)
                    held = false
                    try Task.checkCancellation()
                    if heard == nil { tidyGap = await Self.authorized() ? TidyGap.notHeard : TidyGap.notAuthorized }
                    tidy = .working(progress: nil)
                }
                let levels: SoundLevels?
                do {
                    levels = try await SoundLevelScanner.scan(current)
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    tidyLog("一鍵整理掃音量失敗：\(error.localizedDescription)")  // i18n: 紀錄
                    levels = nil
                }
                try Task.checkCancellation()
                // 跟剪一剪頁的一鍵剪一樣：之前一鍵剪出來、又救回的不沿用，自己剪的照舊。
                var base = current
                base.cuts = base.cuts.filter { $0.reason == .manual }
                let before = (cuts: current.cuts, sound: current.sound)
                let pushedBefore: Bool = current.visuals.pushIn
                current.cuts = base.oneTapCuts(levels: levels)
                current.sound.isOn = true
                if LookPreset.load().pushIn, !current.visuals.pushIn {
                    current.visuals.pushIn = true
                    if current.visuals.face == nil { current.visuals.face = await FaceFinder.find(current) }
                    try Task.checkCancellation()
                }
                current.updatedAt = Date()
                try await save(current, backup: true)
                project = current
                // 沒聽到、再試一次的，復原要回到第一次整理之前。
                beforeTidy = beforeTidy ?? before
                pushInBeforeTidy = pushInBeforeTidy ?? pushedBefore
                afterTidy = (cuts: current.cuts, sound: current.sound)
                pushInAfterTidy = current.visuals.pushIn
                for index in patchSteps.indices { patchSteps[index].tidyCuts = nil }
                play(TidyShow(began: Date(), slips: CutSlip.make(from: current)))
                tidy = .done
                AchievementStore.shared.record(.tidy)
                sound.sync(current)
                let summary = current.cutSummary
                if summary.isTooShort {
                    show(L("剪完太短，這次整支沒剪"))
                } else if summary.count == 0 {
                    show(L("沒有找到要剪的地方"))
                }
                tidyLog("一鍵整理：剪掉 \(summary.count) 處，聲音優化打開")  // i18n: 紀錄
                reloadPreview()
            } catch {
                if held { tidyHold(false) }
                tidy = .idle
                if !(error is CancellationError), !Task.isCancelled {
                    problem = L("一鍵整理沒有做完：\(error.localizedDescription)")
                    tidyLog("一鍵整理失敗：\(error.localizedDescription)")  // i18n: 紀錄
                }
                // 對到一半的字幕可能已經存了，專案重讀一次。
                project = await Self.existingProject(for: video)
            }
            tidyTask = nil
        }
    }

    /// 播一次剛整理完的那一下，播完自己清掉。一張紙片都沒有就不播。
    private func play(_ show: TidyShow?) {
        showTask?.cancel()
        showTask = nil
        guard let show, !show.slips.isEmpty else {
            tidyShow = nil
            return
        }
        tidyShow = show
        showTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((TidyShow.length + 0.1) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.tidyShow = nil
        }
    }

    func cancelTidy() {
        tidyTask?.cancel()
    }

    /// 復原：把這次一鍵整理改的剪法和聲音設定都退回去。之後在剪一剪頁改的也一起退掉。
    func undoTidy() {
        guard tidy == .done, let before = beforeTidy, let id = project?.id, !isBusy else { return }
        isBusy = true
        play(nil)
        Task {
            do {
                var current = try await store.open(id)
                current.cuts = before.cuts
                current.sound = before.sound
                if let pushInBeforeTidy { current.visuals.pushIn = pushInBeforeTidy }
                current.updatedAt = Date()
                try await save(current, backup: true)
                project = current
                beforeTidy = nil
                afterTidy = nil
                pushInBeforeTidy = nil
                tidyGap = nil
                tidy = .idle
                sound.sync(current)
                reloadPreview()
            } catch {
                problem = L("沒有復原成功：\(error.localizedDescription)")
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
            next.lines = LinePicture.carry(from: source.lines, to: CaptionEditing.cleaned(result.lines, duration: next.duration))
            next.recognition = result.recognition
            next.style = next.style.suited(.named(result.recognition.language))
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

    // MARK: - 補錄

    /// 補好的一處：插在成品的第幾秒、多長、還能不能復原。檢查小卡那一列用。
    struct PatchInfo: Equatable {
        let script: String
        /// 插在哪（成品時間，剪過的話是剪完的時間，和預覽進度條一樣）。
        let at: Double
        let length: Double
        let canUndo: Bool
        /// 剛補好的，那一列亮一下。
        let isFresh: Bool
    }

    /// 檢查小卡的一處漏講補過了沒。
    func patchInfo(for script: String) -> PatchInfo? {
        guard let current = project, let patch = current.patch(for: script) else { return nil }
        let at: Double = current.editTimeline.outputTime(for: patch.time)
        return PatchInfo(script: patch.script, at: at, length: patch.length,
                         canUndo: patchUndo?.patch.isSame(as: patch) ?? false,
                         isFresh: litPatches.contains { $0.isSame(as: patch) })
    }

    /// 預覽進度條上補錄那幾段（0–1）。預覽播的是原片（還沒換成專案）時是空的。
    var patchMarks: [ClosedRange<Double>] {
        guard previewKey != nil, previewLength > 0, let current = project, ExportPlan.hasPatch(current) else { return [] }
        let timeline: EditTimeline = current.editTimeline
        return current.patches.compactMap { patch -> ClosedRange<Double>? in
            let start: Double = timeline.outputTime(for: patch.time) / previewLength
            let end: Double = timeline.outputTime(for: patch.time + patch.length) / previewLength
            let low: Double = min(1, max(0, start))
            let high: Double = min(1, max(0, end))
            return high > low ? low...high : nil
        }
    }

    /// 預覽進度條上剪掉的接點（成品的秒數）。預覽播的是原片時是空的。
    var previewCuts: [ClosedRange<Double>] {
        guard previewKey != nil, let current = project, ExportPlan.hasCuts(current) else { return [] }
        let timeline: EditTimeline = current.editTimeline
        return timeline.removed.map { span in
            let at: Double = timeline.outputTime(for: span.start)
            return at...at
        }
    }

    /// 檢查記的「哪一段影片檔的第幾秒」，換成預覽進度條的第幾秒。對不到回 nil。
    func previewTime(file: String, fileTime: Double) -> Double? {
        if previewKey != nil, let current = project {
            let offsets: [Double] = Self.offsets(current.clips.map { ($0.start, $0.end) })
            return current.wholeTime(file: file, fileTime: fileTime, offsets: offsets)
                .map { current.editTimeline.outputTime(for: $0) }
        }
        guard !video.parts.isEmpty else { return fileTime }
        let offsets: [Double] = Self.offsets(video.parts.map { ($0.start, $0.end) })
        for (part, offset) in zip(video.parts, offsets) where part.url.lastPathComponent == file {
            return offset + max(0, fileTime - (part.start ?? 0))
        }
        return nil
    }

    /// 每一段從整支的第幾秒開始。有一段不知道講到哪裡，後面的就算不出來。
    private static func offsets(_ parts: [(start: Double?, end: Double?)]) -> [Double] {
        var result: [Double] = []
        var cursor: Double = 0
        for part in parts {
            result.append(cursor)
            guard let end = part.end else { break }
            cursor += max(0, end - (part.start ?? 0))
        }
        return result
    }

    /// 檢查小卡上要補的一處。script 是小卡寫的那句；file、fileTime 是在哪一段影片檔的第幾秒（分辨同樣字的句子）。
    struct PatchWanted {
        let script: String
        let file: String?
        let fileTime: Double
    }

    /// 按了「補錄」：找或建專案；還沒有句子的先對字幕（hold 讓錄完檢查先讓開）；找到那幾處漏講，準備補錄畫面。
    /// 找不到的跳過；一處都準備不好回空的，原因寫在 problem。
    func preparePatches(_ wanted: [PatchWanted], look: PatchFlow.Look,
                        sources: [CaptionSource], whole: [CaptionSource], style: CaptionStyle, limits: Limits,
                        hold: @escaping (Bool) -> Void, log: @escaping (String) -> Void) async -> [PatchTarget] {
        guard !isPatching, !isTidying, !isBusy else { return [] }
        isPatching = true
        problem = nil
        player.pause()
        defer { isPatching = false }
        var held = false
        do {
            let fresh = try await freshProject(sources: sources, whole: whole, style: style)
            var current: CaptionProject = fresh.0
            var known: CaptionBridge.Timeline? = fresh.1
            if current.recognition == nil && current.lines.isEmpty {
                // 要先有句子才知道漏講的那句在哪。跟一鍵整理同一條路。
                held = true
                hold(true)
                tidyLog = log
                if let heard = await recognize(current, known: known, limits: limits) {
                    current = heard
                    try await save(current, backup: true)
                }
                hold(false)
                held = false
            }
            project = current
            guard !current.lines.isEmpty else {
                problem = L("沒有對到字幕，找不到漏講的那句")
                return []
            }
            if known == nil { known = try await CaptionBridge.timeline(current) }
            let offsets: [Double] = known?.offsets ?? []
            var found: [[UUID]] = []
            var used = Set<UUID>()
            for item in wanted {
                let near: Double? = item.file.flatMap {
                    current.wholeTime(file: $0, fileTime: item.fileTime, offsets: offsets)
                }
                let ids: [UUID] = current.missingLineIDs(for: item.script, near: near)
                guard !ids.isEmpty, used.isDisjoint(with: ids) else {
                    log("補錄：專案裡找不到「\(item.script)」")
                    continue
                }
                used.formUnion(ids)
                found.append(ids)
            }
            guard !found.isEmpty else {
                problem = L("字幕裡找不到這句漏講，可以到「剪輯」裡補錄")
                return []
            }
            let targets: [PatchTarget] = await PatchFlow.targets(project: current, groups: found, look: look)
            if targets.isEmpty { problem = L("補錄畫面打不開，再試一次") }
            isPatchScreenUp = !targets.isEmpty
            return targets
        } catch {
            if held { hold(false) }
            problem = L("補錄畫面打不開：\(error.localizedDescription)")
            log("補錄準備失敗：\(error.localizedDescription)")
            return []
        }
    }

    /// 錄好了：一處或好幾處插進專案、存檔，每一處記一筆可以復原的。預覽、聲音都換成插好的版本。
    func usePatches(_ takes: [PatchTake]) {
        guard !isPatching, let projectID = takes.first?.target.projectID else { return }
        isPatching = true
        problem = nil
        Task {
            do {
                let latest: CaptionProject = try await store.open(projectID)
                let made = await PatchFlow.insert(takes: takes, into: latest)
                guard !made.snapshots.isEmpty else { throw made.error ?? PatchFlow.PatchError.unreadable }
                do {
                    try await save(made.project, backup: true)
                } catch {
                    for snapshot in made.snapshots { PatchFlow.discardFile(of: snapshot, unlessUsedBy: latest) }
                    throw error
                }
                // 先記好復原要的，再換專案（換專案時會檢查還能不能復原）。
                for snapshot in made.snapshots {
                    let patch: CaptionPatch = snapshot.patch
                    patchSteps.append(PatchStep(snapshot: snapshot, tidyCuts: beforeTidy?.cuts))
                    if let before = beforeTidy {
                        beforeTidy = (cuts: CaptionProject.shiftedCuts(before.cuts, at: patch.time, by: patch.length),
                                      sound: before.sound)
                    }
                    AchievementStore.shared.record(.patch)
                    log("補錄插在 \(patch.time) 秒，長 \(patch.length) 秒")
                }
                patchAfter = (made.project.clips, made.project.lines, made.project.cuts)
                project = made.project
                lightUp(made.snapshots.map(\.patch))
                sound.sync(made.project)
                reloadPreview()
                show(made.snapshots.count > 1 ? L("補好 \(made.snapshots.count) 處") : L("補好了"))
                if let error = made.error {
                    problem = L("有 \(takes.count - made.snapshots.count) 處沒加進去：\(error.localizedDescription)")
                    log("補錄有幾處沒加進去：\(error.localizedDescription)")
                }
            } catch {
                problem = L("補錄沒加進去：\(error.localizedDescription)")
                log("補錄沒加進去：\(error.localizedDescription)")
            }
            isPatching = false
        }
    }

    /// 復原最後一筆補錄：片段、句子、剪法回到補那筆之前，檔案收掉。前一筆接著能復原。
    func undoPatch() {
        guard let step = patchSteps.last, !isPatching, !isBusy, !isTidying else { return }
        let snapshot: PatchSnapshot = step.snapshot
        isPatching = true
        problem = nil
        player.pause()
        Task {
            do {
                var current: CaptionProject = try await store.open(snapshot.projectID)
                current.undoPatch(snapshot)
                try await save(current, backup: true)
                if !patchSteps.isEmpty { patchSteps.removeLast() }
                patchAfter = (current.clips, current.lines, current.cuts)
                if let cuts = step.tidyCuts, let before = beforeTidy {
                    beforeTidy = (cuts: cuts, sound: before.sound)
                }
                project = current
                PatchFlow.discardFile(of: snapshot, unlessUsedBy: current)
                sound.sync(current)
                reloadPreview()
                show(L("復原了"))
            } catch {
                problem = L("沒有復原成功：\(error.localizedDescription)")
            }
            isPatching = false
        }
    }

    /// 剛補好的那幾筆要亮一下。補錄畫面還蓋著就等它關掉（最多 2 秒），不然亮完了都沒看到。
    private func lightUp(_ patches: [CaptionPatch]) {
        waitingPatches = patches
        guard isPatchScreenUp else {
            lightWaiting()
            return
        }
        freshTask?.cancel()
        freshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(FreshPatch.wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.lightWaiting()
        }
    }

    private func lightWaiting() {
        guard !waitingPatches.isEmpty else { return }
        litPatches = waitingPatches
        waitingPatches = []
        freshTask?.cancel()
        freshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(FreshPatch.hold * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.litPatches = []
        }
    }

    /// 補錄畫面關掉了：剛補好的亮一下；聲音切回播放，喇叭才有聲音。
    func patchClosed() {
        isPatchScreenUp = false
        lightWaiting()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            log("補錄後音訊設定失敗：\(error.localizedDescription)")
        }
    }

    /// 專案換了：補錄之後又剪過、改過字、整理過，復原就不給了（會把那些改動一起蓋掉）。
    private func checkPatchUndo() {
        guard !patchSteps.isEmpty else { return }
        guard let after = patchAfter, let current = project, current.id == patchUndo?.projectID,
              current.clips == after.clips, current.lines == after.lines, current.cuts == after.cuts else {
            patchSteps = []
            patchAfter = nil
            return
        }
    }

    // MARK: - 預覽

    /// 預覽播的是現在的成品：補錄過就用專案的片段、有剪法就是剪過的、要燒字幕就疊上字幕、
    /// 聲音優化好了就多放處理好的聲音；都沒有就是原片。
    func reloadPreview() {
        let soundFile: URL? = (project?.sound.isOn ?? false) ? sound.file : nil
        let key: PreviewKey? = project.flatMap { current in
            let lines: [CaptionLine] = ExportPlan.burnsCaptions(current) ? ExportPlan.captionLines(current) : []
            let cuts: [CaptionCut] = ExportPlan.hasCuts(current) ? current.activeCuts : []
            let patched: Bool = ExportPlan.hasPatch(current)
            let look: LookSource? = hasLook ? CaptionBridge.lookSource(current) : nil
            guard patched || look != nil || video.projectID != nil || !cuts.isEmpty || !lines.isEmpty || soundFile != nil else { return nil }
            return PreviewKey(clips: patched ? current.clips : [], cuts: cuts, lines: lines,
                              style: current.style, sound: soundFile, look: look)
        }
        guard key != previewKey else { return }
        // 只換聲音（片段、剪法沒變）時接著原本的位置播，不要跳回開頭。
        let sameTimeline: Bool = (key?.cuts ?? []) == (previewKey?.cuts ?? [])
            && (key?.clips ?? []) == (previewKey?.clips ?? [])
        let keepTime: Double? = sameTimeline ? clock.time : nil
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
        let edited = CaptionBridge.makeFinishedVideo(current)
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

    /// 拖進度條。前一次還沒跳到就先記著最新的，拖快了才不會卡。
    func scrub(to time: Double) {
        clock.time = time
        scrubTarget = time
        pumpSeek()
    }

    private func pumpSeek() {
        guard !isSeeking, let target = scrubTarget, player.currentItem?.status == .readyToPlay else { return }
        scrubTarget = nil
        isSeeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSeeking = false
                self?.pumpSeek()
            }
        }
    }

    /// 完成頁關掉了。
    func teardown() {
        player.pause()
        if let joinedOriginal { try? FileManager.default.removeItem(at: joinedOriginal) }
        joinedOriginal = nil
        tidyTask?.cancel()
        play(nil)
        freshTask?.cancel()
        previewTask?.cancel()
        sound.cancel()
        isClosed = true
        leavePresetProject()
    }

    func show(_ text: String) {
        note = text
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.note = nil
        }
    }
}
