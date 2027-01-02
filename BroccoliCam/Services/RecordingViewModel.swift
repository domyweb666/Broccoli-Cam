import Foundation
import Combine
import AVFoundation

/// 接好的影片由哪一段、保留哪個範圍（秒，nil 是整段）、照著唸哪一段稿。
struct RecordedPart: Equatable {
    let url: URL
    let start: Double?
    let end: Double?
    let script: String
}

struct RecordedVideo: Identifiable {
    let id = UUID()
    let url: URL
    /// 是否由多段接成。接成的影片在完成頁可以回去重錄其中一段。
    var isStitched = false
    /// 這支影片照著唸的稿子，產生字幕用。沒有稿子就是空字串。
    var script = ""
    /// 是不是橫式 16:9。
    var isLandscape = false
    /// 這支影片有什麼要告訴使用者的（例如結尾沒存到）。這是存檔用的中文原句，畫面上用 notice。
    var savedNotice: String?
    /// 接成這支的各段檔名。單支是空的。
    var takes: [String] = []
    /// 接片時實際用的各段和裁切範圍，字幕逐段對時用。單支、或重開 App 救回來的是空的。
    var parts: [RecordedPart] = []
    /// 一鏡到底那支錄影當下量到的有聲音範圍（秒）。影片本身不裁，只帶去給一鍵剪標開頭、結尾空白。
    /// 接好的那種各段已經照這個裁過了，這裡是 nil。
    var firstSound: Double?
    var lastSound: Double?
    /// 重開 App 救回來的接好影片：當初由哪幾段接成，拿來認字幕專案。各段可能已經不在了。
    var projectTakes: [String] = []
    /// 打開之前就已經存到照片（存完還沒離開完成頁，App 被關掉）。
    var isInPhotos = false
    /// 沒有稿子、看著提綱講的，提綱寫的是哪種語言（CaptionClip.outlineLanguage）。
    var outlineLanguage: String?
    /// 從素材頁打開的字幕專案。原片在專案的資料夾裡，不是剛錄好的那一支：不能重錄、不能丟掉，也不另外找專案。
    var projectID: UUID?

    /// savedNotice 給人看的樣子。
    var notice: String? { savedNotice.map(SavedNotice.shown) }

    /// 整支當成一段。
    var wholeSource: [CaptionSource] {
        [CaptionSource(url: url, script: script, firstSound: firstSound, lastSound: lastSound,
                       outlineLanguage: outlineLanguage)]
    }

    /// 做字幕專案用的來源：拿得到各段就逐段，不然整支加整份稿子。
    var captionSources: [CaptionSource] {
        guard !parts.isEmpty else { return wholeSource }
        return parts.map {
            CaptionSource(url: $0.url, start: $0.start, end: $0.end, script: $0.script, outlineLanguage: outlineLanguage)
        }
    }
}

/// 稿子切出來的段落和已錄的不一樣，等使用者決定。
struct ScriptChange: Identifiable {
    let id = UUID()
    /// 已經錄了幾段。
    let count: Int
}

/// 一段錄好的影片，以及錄影當下量到的「有聲音」範圍（秒）。
struct SegmentTake {
    let url: URL
    let firstSound: Double?
    let lastSound: Double?
}

extension SegmentTake {
    init(_ saved: SavedTake, in store: TakeStore) {
        self.init(url: store.url(saved.file), firstSound: saved.firstSound, lastSound: saved.lastSound)
    }

    var saved: SavedTake {
        SavedTake(file: url.lastPathComponent, firstSound: firstSound, lastSound: lastSound)
    }
}

/// 錄影狀態與流程協調：倒數 → 錄影 → （分段：留用或重錄 → 接片）→ 完成頁。
final class RecordingViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// 錄前檢查：按下錄影後、倒數之前，看一下光線和聲音（約 1.2 秒）。
        case checking
        case countdown(Int)
        case starting
        case recording
        case finishing
    }

    @Published private(set) var phase: Phase = .idle {
        didSet {
            // 語音跟隨優先，錄影的時候不檢查。
            if phase != .idle { checker.hold(.recording, true) }
            // 跟丟只算這一條，錄完回到待機就清掉。
            if phase == .idle, followLost { followLost = false }
            guard phase == .idle, oldValue != .idle else { return }
            // 錄完的那一段要先記下來，再看有沒有等著套用的新稿。
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reconsiderScript()
                // 剛錄完的那一段排最前面，要等它記下來才放行。
                if self.phase == .idle { self.checker.hold(.recording, false) }
            }
        }
    }
    @Published private(set) var elapsed: TimeInterval = 0
    /// 停錄打勾：使用者按停，錄影鍵變綠底白勾，檔案存好再留一下（StopMark）。
    @Published private(set) var stopMark = StopMark()
    /// 錄前檢查找到問題時的小卡。按「照樣錄」或「我改一下」就收掉。
    @Published private(set) var precheck: PrecheckCard?
    /// 這一條錄影中跟讀跟丟了（辨識一直對不上或開不起來，提詞已改回固定速度）。跟讀鈕換成外框樣子，點一下重跟。
    @Published private(set) var followLost = false
    /// 語音辨識權限被拒或受限。跟讀鈕換成灰底加斜線，不再假裝亮著（研究 21 改善 6）。
    @Published private(set) var speechDenied = false
    /// 這支手機跟讀要把聲音送到 Apple 辨識。每種語言不一樣，換語言才重看。
    @Published private(set) var followNeedsNetwork = false
    /// followNeedsNetwork 是哪種語言的。還沒看過是 nil。
    private var followNetworkID: String?
    @Published var review: RecordedVideo?
    /// 主畫面控制列上方的復原條（例：「已丟掉上一條 0:42・復原」「已錄的 2 段先收起來・復原」）。
    @Published var undo: UndoNote?
    /// 「上次沒存」提示條按了關掉。這次開 App 就不再出現，下次開 App 還有沒存的會再出現。
    @Published var unsavedNoticeClosed = false
    /// 上次編輯到一半、App 就被關掉的那支（檔名）。素材縮圖有數字、素材頁出「接著編輯」，打開、關掉提示就清掉。
    @Published private(set) var resumeFile: String?
    /// 最近丟掉：丟掉的影片、作廢或被擠掉的段落。檔案留 TakeStore.keepDays 天，新的排前面。
    @Published private(set) var trash: [TrashedItem] = []
    /// 各影片檔的長度（秒），量過才有。提示條和清單用。
    @Published private(set) var lengths: [String: Double] = [:]

    // 分段錄影
    /// 要錄的各段。
    @Published private(set) var pieces: [ScriptPiece] = [] {
        didSet {
            // 換稿了：語音跟隨要用的拼音先在背景算好，開錄那一刻才不用在主執行緒整篇轉。
            if pieces != oldValue {
                prepareFollow()
            }
        }
    }
    @Published private(set) var currentIndex = 0
    @Published private(set) var takes: [Int: SegmentTake] = [:]
    /// 剛按了留用的是哪一段，分段列那一顆珠子亮一下。只有按留用才設，重開 App 放回段落時不亮。
    @Published private(set) var keptPulse: KeptPulse?
    /// 剛錄完、還沒決定留用或重錄的那一段。
    @Published private(set) var pending: SegmentTake? {
        didSet {
            guard let take = pending else {
                watchingPending = false
                return
            }
            if take.url != oldValue?.url {
                watchingPending = false
                // 「看這段」底下寫這段多長。
                measure([take.url.lastPathComponent])
            }
        }
    }
    /// 正在決定區上面原地播剛錄的那段（「看這段」A 版）。播放中相機停著，音量鍵、藍牙鍵不算數。
    @Published private(set) var watchingPending = false
    @Published private(set) var isMerging = false
    @Published var mergeError: String?
    /// 這一段的手機擺法和前面幾段不一樣時的提示。
    @Published var orientationError: String?
    /// 錄影失敗、或只存到一部分時的提示。
    @Published var recordingError: String?
    /// 換稿會刪掉已錄的段落，等使用者決定。
    @Published var scriptChange: ScriptChange?
    /// 還沒套用的新稿（錄影中、或使用者選了保留已錄的）。
    private var waitingScript: String?
    /// 使用者選了保留時，新稿切出來的段落。同一份不再問。
    private var declinedPieces: [ScriptPiece]?
    /// 收著的段落：切到「不看」、關掉分段錄影、或在全稿和提綱之間換時收起來的。檔案不動，切回來原樣放回去。
    /// 「上次沒存的影片」清單裡列成一張卡，可以接著錄。
    @Published private(set) var shelf: SavedSession?
    /// 分段進度現在收著（選了不看、或分段錄影關著）。
    private var isOff = false
    /// 正在聽檢查出來的那一處。
    @Published var checkPlayback: TakePlayback?
    /// 視窗關掉之後要重錄哪一個檔。
    private var retakeFile: String?
    /// 各檔聽到的字，照檔名記。
    private var hearings: [String: TakeHearing] = [:]
    /// 跳轉、切換之後在畫面上閃一下的字，約 1.2 秒自己消失。
    @Published private(set) var jumpNote: String?
    /// 按下錄影那一刻介面轉的角度，錄影中不跟著手機晃動改變。
    @Published private(set) var lockedAngle: Double = 0

    /// 手機現在的擺法（0 直放、±90 橫放），由畫面隨時更新。
    var deviceAngle: Double = 0
    /// 已經錄好的段落是橫的還是直的。還沒有任何一段時是 nil。
    private var takesLandscape: Bool?

    // 存檔
    private let store = TakeStore.shared
    /// 正在錄的檔（和寫檔失敗、等下次開 App 再看的檔）。
    private var recordings: [SavedRecording] = []
    /// 還沒存到照片的完成影片。
    @Published private(set) var videos: [SavedVideo] = []
    /// 接好的那支已經存到照片，接成它的這幾段不用再留。
    private var stitchedTakes: Set<String> = []
    /// 這次開錄的是哪一個檔。等太久取消之後，晚到的回呼靠它認出來不是這一次的。
    private var activeFile: String?
    /// 完成頁正開著的那支，記進清單。App 在這時被關掉，下次開能接著編輯。
    private var editing: SavedVideo?
    /// 完成頁正在看的那支，關掉之後看要不要刪檔。
    private var shownVideo: URL?
    /// 完成頁開著的期間丟進最近丟掉的（那一支、全部丟掉時的各段）。完成頁關掉後在主畫面出復原條。
    private var reviewTrash: [String] = []
    /// 讀完清單之前不能存，不然會用空的蓋掉上次的。
    private var loaded = false
    /// 清單還沒讀完，先不讓錄。
    private var restoring = true

    let prompter = TeleprompterModel()
    let checker = TakeChecker()
    private let follower = SpeechFollower()

    /// 稿件或設定頁開著的時候，不回應音量鍵。
    var hardwareEnabled = true
    /// 從設定打開了字幕校對頁。這時候回到前景不可以把相機叫起來，會搶走音訊。
    var isCaptionEditing = false

    /// 有視窗或完成頁蓋在主畫面上。這時候音量鍵、藍牙鍵都不算數。
    /// 錄前暖身蓋著主畫面。這時候音量鍵、藍牙快門不開錄。
    var isWarmingUp = false

    var hasWindow: Bool {
        review != nil || scriptChange != nil
            || mergeError != nil || orientationError != nil || recordingError != nil
            || checkPlayback != nil || watchingPending
    }

    private weak var camera: CameraService?
    private weak var settings: SettingsStore?
    private var cancellables = Set<AnyCancellable>()
    private var countdownTimer: Timer?
    /// 第幾次錄前檢查。取消或等太久就換號，晚到的結果認得出來不是這一次的。
    private var precheckRun = 0
    /// 按了「照樣錄」之後這段時間內不再檢查，重錄時不會一直被同一件事擋。
    private var precheckQuietUntil: Date?
    private static let precheckQuiet: TimeInterval = 10 * 60
    /// 錄前檢查最多等這麼久，等不到就照常開始。
    private static let precheckLimit: TimeInterval = 3
    private var elapsedTimer: Timer?
    private var noteTimer: Timer?
    private var startDate: Date?
    private var autoPrompt = false

    // 錄影中的聲音紀錄
    private var firstSound: Double?
    private var lastSound: Double?
    private var wasSpeaking = false
    private var heldByPause = false
    /// 語音跟隨開著的時候，累計「有在講話」的次數（每次 0.1 秒）。
    private var followSpeakingTicks = 0
    /// 什麼時候開始問語音辨識的權限。沒在問是 nil。
    private var speechAskedAt: Date?
    /// 問了這麼久沒有回音，再按就重新問，不要卡住。
    private let speechAskLimit: TimeInterval = 10

    /// 判定「有聲音」的門檻（dBFS），比說話偵測寬鬆，寧可少裁。
    /// 一鍵剪離線掃音量用同一個數字（AutoCut.soundFloor），改那邊這裡跟著變。
    private let soundFloor: Float = AutoCut.soundFloor
    private let trimLead: Double = SilenceTrim.lead
    private let trimTail: Double = SilenceTrim.tail

    var isBusy: Bool {
        phase != .idle || isMerging
    }

    /// 稿件有兩段以上才進分段流程；否則行為和一鏡到底一樣。
    var isSegmented: Bool {
        pieces.count > 1
    }

    /// 目前這一段。
    private var currentPiece: ScriptPiece? {
        guard isSegmented, pieces.indices.contains(currentIndex) else { return pieces.first }
        return pieces[currentIndex]
    }

    /// 目前提詞要顯示的文字。
    var currentText: String {
        currentPiece?.text ?? ""
    }

    /// 目前這段是提綱的重點：字不捲、不跟聲音、不等停頓。
    var currentIsPoint: Bool {
        currentPiece?.isPoint ?? false
    }

    /// 重點太多、一張放不下，要捲著看。由畫面回報。
    @Published private(set) var pointScrolls = false

    func pointScrollsChanged(_ value: Bool) {
        if pointScrolls != value { pointScrolls = value }
    }

    /// 目前的字要不要捲：照念的，或放不下的重點。
    var currentScrolls: Bool {
        !currentIsPoint || pointScrolls
    }

    /// 整支影片照著唸的稿子，重點不算在內。
    private var joinedScript: String {
        pieces.map(\.captionScript).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// 現在這支影片講哪種語言。一支影片一種，看整篇稿子；設定裡選了就照選的。
    var spokenLanguage: SpokenLanguage {
        .pick(pieces: pieces, choice: settings?.spokenChoice ?? .stored)
    }

    /// 提綱寫的是哪種語言，跟著影片存下去，專案那邊才會用同一種去聽。
    private var outlineLanguage: String? { SpokenLanguage.outlineLanguage(of: pieces) }

    /// 設定裡的口播語言改了：跟讀要用的音重算，錄好的重新檢查。
    func spokenChoiceChanged() {
        prepareFollow()
        syncChecks()
    }

    /// 換稿、換語言：跟讀要用的音先在背景算好。
    private func prepareFollow() {
        let language: SpokenLanguage = spokenLanguage
        SpokenScriptCache.shared.prepare(pieces.filter { !$0.isPoint }.map(\.text), language: language)
        refreshFollowNetwork(language)
    }

    private func refreshFollowNetwork(_ language: SpokenLanguage) {
        // 設定還沒接上，語言不準，等 attach。
        guard settings != nil, followNetworkID != language.id else { return }
        followNetworkID = language.id
        let needs: Bool = SpeechFollower.needsNetwork(language: language)
        if followNeedsNetwork != needs { followNeedsNetwork = needs }
    }

    var allRecorded: Bool {
        isSegmented && takes.count == pieces.count
    }

    var currentHasTake: Bool {
        takes[currentIndex] != nil
    }

    func attach(_ camera: CameraService, settings: SettingsStore) {
        guard self.camera == nil else { return }
        self.camera = camera
        self.settings = settings
        isOff = Self.shelvesTakes(settings)
        refreshFollowNetwork(spokenLanguage)
        refreshSpeechPermission()
        camera.onRecordingFinished = { [weak self] url, note in
            self?.recordingFinished(url, damaged: note != nil)
        }
        camera.onRecordingFailed = { [weak self] url, reason in
            self?.recordingFailed(url, reason)
        }
        camera.onCaptureButton = { [weak self] in
            self?.hardwareButtonPressed()
        }
        follower.onProgress = { [weak self] offset in
            guard let self else { return }
            self.prompter.follow(utf16Offset: offset, in: self.currentText)
        }
        follower.onGaveUp = { [weak self] in
            guard let self, self.prompter.isFollowing else { return }
            self.fallBackToFixedSpeed()
        }
        follower.onLog = { [weak camera] message in
            camera?.log(message)
        }
        // 跟隨中按了「回開頭」：提詞停在開頭，語音也回到開頭等。
        prompter.onReset = { [weak self] in
            guard let self, self.prompter.isFollowing else { return }
            self.follower.suspend()
            self.follower.seek(toUTF16: 0)
            self.followSpeakingTicks = 0
        }
        camera.$isRecording
            .removeDuplicates()
            .sink { [weak self] recording in
                self?.recordingChanged(recording)
            }
            .store(in: &cancellables)
        // 語音跟隨開著，唸過的字要變色：變色用的那份排版在排好版之後就先在背景排，不等到按錄影。
        settings.$voiceFollow
            .removeDuplicates()
            .sink { [weak self] on in
                self?.prompter.prefersSpoken = on
            }
            .store(in: &cancellables)
        checker.onLog = { [weak camera] message in
            camera?.log(message)
        }
        checker.onHeard = { [weak self] file, hearing in
            self?.keepHearing(hearing, for: file)
        }
        checker.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        store.onLog = { [weak camera] message in
            camera?.log(message)
        }
        CaptionStore.shared.onLog = { [weak camera] message in
            camera?.log(message)
        }
        CaptionStore.shared.start()
        loadSaved()
    }

    // MARK: - 存檔與接續

    /// 把現在的狀態存下來，存成功之後才刪 urls。狀態一變就呼叫，內容沒變不會重寫。
    private func persist(deleting urls: [URL] = []) {
        guard loaded else { return }
        for url in urls { hearings[url.lastPathComponent] = nil }
        store.save(manifest(), deleting: urls.map { $0.lastPathComponent })
        syncChecks()
    }

    private func manifest() -> TakeManifest {
        var result = TakeManifest()
        let recordingSegment = recordings.contains { $0.index != nil && !$0.failed }
        if isSegmented, recordedCount > 0 || recordingSegment {
            result.session = liveSession()
        }
        result.shelf = shelf
        // 已經存到照片的那幾段不再提，關掉完成頁才真的刪。
        if !stitchedTakes.isEmpty {
            result.session = result.session?.removing(stitchedTakes)
            result.shelf = result.shelf?.removing(stitchedTakes)
        }
        result.recordings = recordings
        result.videos = videos
        // 提示還沒處理之前繼續記著，又被關掉一次下次還會問。
        result.editing = editing ?? videos.first { $0.file == resumeFile }
        result.editing?.hearing = nil
        result.trash = trash.isEmpty ? nil : trash
        return result
    }

    private func liveSession() -> SavedSession {
        SavedSession(
            segments: pieces.map(\.text), currentIndex: currentIndex, takes: takes.mapValues { saved($0) },
            takesLandscape: takesLandscape, pending: pending.map { saved($0) },
            pendingAngle: lockedAngle, declinedSegments: declinedPieces?.map(\.text),
            captionScripts: pieces.map(\.captionScript), points: pieces.map(\.isPoint),
            declinedPoints: declinedPieces?.map(\.isPoint)
        )
    }

    private func saved(_ take: SegmentTake) -> SavedTake {
        var result = take.saved
        result.hearing = hearings[result.file]
        return result
    }

    /// 把存下來的進度放回畫面。
    private func apply(_ saved: SavedSession) {
        for take in saved.takes.values { hearings[take.file] = take.hearing }
        if let take = saved.pending { hearings[take.file] = take.hearing }
        pieces = saved.pieces
        currentIndex = saved.currentIndex
        takes = saved.takes.mapValues { SegmentTake($0, in: store) }
        takesLandscape = saved.takesLandscape
        pending = saved.pending.map { SegmentTake($0, in: store) }
        if saved.pending != nil { lockedAngle = saved.pendingAngle }
        declinedPieces = saved.declinedPieces
        prompter.reset()
    }

    private func loadSaved() {
        Task {
            let result = await self.store.load()
            await MainActor.run {
                self.recover(result)
            }
        }
    }

    /// 開 App 讀回上次留下來的。不再跳視窗問（研究 21 改善 2）：
    /// - 分段錄到一半的段落直接放回來接著錄；現在選了「不看」或分段關著，就先收著。
    /// - 還沒存的影片留在清單裡，主畫面上方出一條「上次沒存 N 支」，想到再處理，不擋錄影。
    private func recover(_ result: TakeStore.Loaded) {
        for note in result.notes {
            camera?.log(note)
        }
        let saved = result.manifest
        recordings = saved.recordings
        videos = saved.videos
        trash = saved.trash ?? []
        for video in videos { hearings[video.file] = video.hearing }
        shelf = saved.shelf
        resumeFile = saved.editing?.file
        loaded = true
        restoring = false
        if let session = saved.session {
            putBack(session)
        }
        let parked: Int = shelf?.count ?? 0
        if !videos.isEmpty || recordedCount > 0 || parked > 0 || !trash.isEmpty {
            camera?.log("上次留下 \(recordedCount) 段、收著 \(parked) 段、\(videos.count) 支沒儲存的影片、最近丟掉 \(trash.count) 筆")
        }
        persist()
        // 稿子和當時不一樣的話，走一般的規則（全稿提綱互換會收著，改了內容才問）。
        updateScript(settings?.activeScript ?? "")
        measureAll()
    }

    // MARK: - 上次沒存的影片、最近丟掉

    /// 「上次沒存的影片」清單裡的影片：還沒存到照片、現在沒在完成頁上的。
    var unsavedVideos: [SavedVideo] {
        let shown: String? = review?.url.lastPathComponent
        return videos.filter { $0.file != shown }
    }

    /// 上次沒存的提醒現在能不能出：待機、手上沒有等著決定的東西。
    private var canShowNotice: Bool {
        loaded && phase == .idle && !isMerging && pending == nil && review == nil
    }

    /// 素材頁最上面「上次編輯到一半・0:42」那一行。
    var resumeNotice: String? {
        guard canShowNotice, let file = resumeFile, unsavedVideos.contains(where: { $0.file == file }) else { return nil }
        guard let seconds = lengths[file] else { return L("上次編輯到一半") }
        return L("上次編輯到一半・\(ScriptSegments.formatDuration(seconds))")
    }

    /// 不想現在編輯。影片還在，設定裡的「上次沒存的影片」找得到；這次開 App 不再提醒。
    func closeResumeNotice() {
        resumeFile = nil
        unsavedNoticeClosed = true
        persist()
    }

    /// 素材頁最上面「上次沒存 1 支・0:42」那一行。
    var unsavedNotice: String? {
        guard !unsavedNoticeClosed, canShowNotice else { return nil }
        let list: [SavedVideo] = unsavedVideos.filter { $0.isInPhotos != true }
        guard !list.isEmpty else { return nil }
        let known: [Double] = list.compactMap { lengths[$0.file] }
        guard known.count == list.count else { return L("上次沒存 \(list.count) 支") }
        return L("上次沒存 \(list.count) 支・\(ScriptSegments.formatDuration(known.reduce(0, +)))")
    }

    /// 素材縮圖上的黃色數字：編輯到一半的和還沒存的一共幾支。按了關掉就不數。
    var waitingCount: Int {
        var files: Set<String> = []
        if resumeNotice != nil, let resumeFile { files.insert(resumeFile) }
        if unsavedNotice != nil {
            files.formUnion(unsavedVideos.filter { $0.isInPhotos != true }.map(\.file))
        }
        return files.count
    }

    /// 現在錄著（還沒接起來）的段數。清單裡講「接著錄」會換掉什麼用。
    var liveCount: Int {
        recordedCount
    }

    /// 打開一支沒存的影片到完成頁。接好的那種，各段還在的話照樣能回去只重錄其中一段。
    func openUnsaved(_ file: String) {
        guard phase == .idle, !isMerging, pending == nil, review == nil,
              let video = videos.first(where: { $0.file == file }) else { return }
        show(RecordedVideo(url: store.url(video.file), isStitched: video.isStitched,
                           script: video.script, isLandscape: video.isLandscape,
                           savedNotice: video.notice, takes: video.takes ?? [],
                           firstSound: video.firstSound, lastSound: video.lastSound,
                           projectTakes: video.sources ?? video.takes ?? [],
                           isInPhotos: video.isInPhotos ?? false, outlineLanguage: video.outlineLanguage))
    }

    /// 清單裡按「儲存到照片」。存好就從清單拿掉，檔案不用再留。completion 帶錯誤訊息，成功是 nil。
    func saveUnsaved(_ file: String, completion: @escaping (Error?) -> Void) {
        PhotoSaver.save(videoAt: store.url(file)) { [weak self] result in
            switch result {
            case .success:
                self?.camera?.log("已儲存到照片圖庫（上次沒存的）")
                self?.unsavedSaved(file)
                completion(nil)
            case .failure(let error):
                self?.camera?.log("儲存失敗：\(error.localizedDescription)")
                completion(error)
            }
        }
    }

    private func unsavedSaved(_ file: String) {
        guard let video = videos.first(where: { $0.file == file }) else { return }
        videos.removeAll { $0.file == file }
        // 接好的那支存好了，接成它的各段跟完成頁存好時一樣不用再留（已經在照片裡）。
        if video.isStitched, let parts = video.takes, phase == .idle, !isMerging {
            discardTakes(Set(parts), trashing: false)
        }
        persist(deleting: [store.url(file)])
    }

    /// 清單裡按「丟掉」：不跳確認框，收進最近丟掉。回傳那一筆的 id，按「復原」時用。
    @discardableResult
    func discardUnsaved(_ file: String) -> String? {
        guard let index = videos.firstIndex(where: { $0.file == file }) else { return nil }
        let video = videos.remove(at: index)
        let id = trashVideo(video)
        persist()
        return id
    }

    /// 從最近丟掉放回來。段落先放、影片後放：接好的那支要對得上放回來的段落，才能回去只重錄其中一段。
    func restore(_ ids: [String]) {
        guard phase == .idle, !isMerging else { return }
        let items: [TrashedItem] = trash.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        trash.removeAll { ids.contains($0.id) }
        for item in items {
            if let session = item.session { putBack(session) }
        }
        for item in items {
            guard var video = item.video, !videos.contains(where: { $0.file == video.file }) else { continue }
            if video.isStitched {
                let owned: Bool = (recordedCount > 0 && liveSession().matches(video.takes))
                    || shelf?.matches(video.takes) == true
                if !owned {
                    video.isStitched = false
                    video.takes = nil
                }
            }
            hearings[video.file] = video.hearing
            videos.append(video)
        }
        persist()
        measureAll()
    }

    /// 清單裡收著的段落按「接著錄」：切回錄它的那一種（全稿或提綱）、打開分段錄影，段落放回來。
    /// 現在正在錄的段落換過去收著，不刪。要在清單收起來之後才叫，換稿的視窗才跳得出來。
    func resumeShelf() {
        guard let saved = shelf, let settings, phase == .idle, !isMerging, review == nil, pending == nil else { return }
        let outlined: Bool = saved.pieces.contains { $0.isPoint }
        let target: PromptAmount = outlined ? PromptAmount.outline : PromptAmount.full
        var changed = false
        if settings.promptAmount != target {
            settings.promptAmount = target
            changed = true
        }
        // 分段錄影關著（第十三輪起預設關）：使用者選了接著錄，就把分段打開，段落才放得回來。
        if !settings.segmentedRecording {
            settings.segmentedRecording = true
            showNote(L("已打開分段錄影"))
            changed = true
        }
        if changed {
            // 設定一改，照收放的規則換回來：不看或分段關著的放回來，全稿提綱互換的對調。
            modeChanged()
            reconsiderScript()
            return
        }
        // 設定本來就對（例如從最近丟掉放回來的）：直接對調。
        let live: SavedSession? = recordedCount > 0 ? liveSession() : nil
        clearLive()
        shelf = live
        apply(saved)
        persist()
        updateScript(settings.activeScript)
    }

    /// 一組段落放回來：現在沒有在錄的段落就直接接上，不然先收著。
    /// 收著的位子只有一個，原本收著的那份進最近丟掉（30 天內找得回來）。
    private func putBack(_ session: SavedSession) {
        if !isOff, recordedCount == 0 {
            apply(session)
            // 稿子跟當時不一樣的話，回到待機時照一般的規則處理。
            waitingScript = settings?.activeScript ?? ""
        } else {
            if let old = shelf { trashSession(old) }
            shelf = session
        }
    }

    /// 一支影片收進最近丟掉。檔案不動。
    @discardableResult
    private func trashVideo(_ video: SavedVideo) -> String {
        var kept = video
        kept.hearing = hearings[video.file] ?? video.hearing
        let item = TrashedItem(video: kept)
        trash.insert(item, at: 0)
        return item.id
    }

    /// 一組段落收進最近丟掉。檔案不動。沒有段落就不收，回傳 nil。
    @discardableResult
    private func trashSession(_ session: SavedSession) -> String? {
        guard session.count > 0 else { return nil }
        let item = TrashedItem(session: session)
        trash.insert(item, at: 0)
        return item.id
    }

    /// 量各支影片多長（背景），提示條和清單用。量過的不再量。
    private func measureAll() {
        let files: [String] = videos.map(\.file) + trash.compactMap { $0.video?.file }
        measure(files)
    }

    private func measure(_ files: [String]) {
        let todo: [String] = files.filter { lengths[$0] == nil }
        guard !todo.isEmpty else { return }
        let urls: [URL] = todo.map { store.url($0) }
        Task {
            var found: [String: Double] = [:]
            for (file, url) in zip(todo, urls) {
                let asset = AVURLAsset(url: url)
                if let time = try? await asset.load(.duration), time.isNumeric {
                    found[file] = time.seconds
                }
            }
            let result = found
            await MainActor.run {
                for (file, seconds) in result { self.lengths[file] = seconds }
            }
        }
    }

    /// 進完成頁。
    private func show(_ video: RecordedVideo) {
        let file = video.url.lastPathComponent
        if !videos.contains(where: { $0.file == file }) {
            videos.append(SavedVideo(file: file, isStitched: video.isStitched, script: video.script,
                                     isLandscape: video.isLandscape, notice: video.savedNotice,
                                     takes: video.isStitched ? video.takes : nil, hearing: hearings[file],
                                     firstSound: video.firstSound, lastSound: video.lastSound,
                                     sources: video.isStitched ? video.takes : nil,
                                     outlineLanguage: video.outlineLanguage))
        }
        editing = videos.first { $0.file == file }
        resumeFile = nil
        shownVideo = video.url
        review = video
        undo = nil
        persist()
        measure([file])
    }

    /// 已經存到照片。檔案等完成頁關掉才刪，還要拿來做字幕。
    /// 完成頁還開著時 App 被關掉也要能接著編輯，所以清單用 editing 繼續提到它。
    func reviewSaved(_ video: RecordedVideo) {
        videos.removeAll { $0.file == video.url.lastPathComponent }
        editing?.isInPhotos = true
        if video.isStitched { stitchedTakes = Set(video.takes) }
        persist()
    }

    /// 使用者不要這一支了。收進最近丟掉（檔案不刪），完成頁關掉後主畫面出「已丟掉上一條・復原」。
    func reviewDiscarded(_ video: RecordedVideo) {
        let file = video.url.lastPathComponent
        editing = nil
        if let index = videos.firstIndex(where: { $0.file == file }) {
            reviewTrash.append(trashVideo(videos.remove(at: index)))
        }
        persist()
    }

    /// 完成頁關掉了。沒存、也沒說不要的，檔案留著；丟掉的在最近丟掉；只有存到照片的才刪。
    func reviewDismissed() {
        editing = nil
        if !stitchedTakes.isEmpty { discardTakes(stitchedTakes, trashing: false) }
        if let url = shownVideo {
            shownVideo = nil
            let file = url.lastPathComponent
            let kept: Bool = videos.contains { $0.file == file } || trash.contains { $0.video?.file == file }
            persist(deleting: kept ? [] : [url])
        }
        syncChecks()
        goRetake()
        offerUndoDiscard()
    }

    /// 完成頁裡丟掉了東西：主畫面出「已丟掉上一條 0:42・復原」，按了放回來、回到完成頁。
    private func offerUndoDiscard() {
        let ids: [String] = reviewTrash
        reviewTrash = []
        guard !ids.isEmpty else { return }
        let file: String? = trash.first(where: { ids.contains($0.id) && $0.video != nil })?.video?.file
        var text = L("已丟掉上一條")
        if let file, let seconds = lengths[file] { text = L("已丟掉上一條 \(ScriptSegments.formatDuration(seconds))") }
        undo = UndoNote(text) { [weak self] in
            self?.undoDiscard(ids, reopen: file)
        }
    }

    private func undoDiscard(_ ids: [String], reopen file: String?) {
        restore(ids)
        // 放回來的段落跟現在的稿子不一樣的話，先照一般規則處理。
        reconsiderScript()
        guard let file, scriptChange == nil else { return }
        openUnsaved(file)
    }

    // MARK: - 稿件

    /// 稿件內容、分段開關變了就重新切段。切出來不同、又已經錄了幾段時先問（force 是已經問過了）。
    /// 只是在全稿和提綱之間換的話不問：已錄的先收著、直接換，主畫面出復原條（40-decisions #7）。
    /// 錄影中先記著，回到待機再套。
    func updateScript(_ script: String, force: Bool = false) {
        // 模式還沒換好就拿新模式的稿子來比，會誤刪已錄的。
        applyMode()
        let next: [ScriptPiece] = split(script)
        guard next != pieces else {
            waitingScript = nil
            declinedPieces = nil
            return
        }
        waitingScript = script
        guard phase == .idle, !isMerging, review == nil else { return }
        if !isOff, isAmountChange(next), recordedCount > 0 || shelf?.pieces == next {
            switchAmount(to: next)
            return
        }
        if force || recordedCount == 0 {
            discardAllTakes()
            return
        }
        guard next != declinedPieces else { return }
        scriptChange = ScriptChange(count: recordedCount)
    }

    /// 全稿和提綱之間換（取代第十輪的換稿詢問）。已錄的先收著不刪；收著的那份剛好是要換過去的就放回來。
    /// 收了東西就在主畫面出「已錄的 N 段先收起來・復原」，按復原換回去。
    private func switchAmount(to next: [ScriptPiece]) {
        let previous: PromptAmount = recordedAmount
        let parked: SavedSession? = shelf
        let live: SavedSession? = recordedCount > 0 ? liveSession() : nil
        let back: Bool = parked?.pieces == next
        if !back, let parked, live != nil {
            // 收著的位子只有一個，原本收著的那份進最近丟掉，30 天內找得回來。
            trashSession(parked)
        }
        if back || live != nil { shelf = live }
        clearLive()
        waitingScript = nil
        declinedPieces = nil
        if back, let parked {
            apply(parked)
        } else {
            pieces = next
            prompter.reset()
        }
        persist()
        if let live {
            undo = UndoNote(L("已錄的 \(live.count) 段先收起來")) { [weak self] in
                self?.switchBack(to: previous)
            }
        } else if back, let parked {
            showNote(L("放回收著的 \(parked.count) 段"))
        }
    }

    /// 復原：換回原本的全稿或提綱，收著的段落跟著放回來（走 switchAmount 的對調）。
    private func switchBack(to amount: PromptAmount) {
        guard let settings, phase == .idle, !isMerging, review == nil else { return }
        settings.promptAmount = amount
        modeChanged()
        reconsiderScript()
    }

    /// 清掉現在錄著的段落，不刪檔（檔案已經交給收著或最近丟掉）。
    private func clearLive() {
        takes = [:]
        takesLandscape = nil
        pending = nil
        currentIndex = 0
    }

    /// 已錄的段落是哪一種切出來的：有重點就是提綱。
    private var recordedAmount: PromptAmount {
        let hasPoint: Bool = pieces.contains { $0.isPoint }
        return hasPoint ? PromptAmount.outline : PromptAmount.full
    }

    /// 和已錄的不一樣，是因為換了看多少字，不是稿子改了。
    private func isAmountChange(_ next: [ScriptPiece]) -> Bool {
        guard let amount = settings?.promptAmount, amount != PromptAmount.none, amount != recordedAmount else {
            return false
        }
        let nextHasPoint: Bool = next.contains { $0.isPoint }
        let hasPoint: Bool = pieces.contains { $0.isPoint }
        return nextHasPoint != hasPoint
    }

    /// 換稿：已錄的各段作廢，收進最近丟掉。
    func acceptScriptChange() {
        scriptChange = nil
        // 視窗開著時用別的辦法開錄了：現在刪會刪到正在錄的。新稿還記著，回到待機會再問一次。
        guard phase == .idle, !isMerging else { return }
        // 沒有等著的新稿就沒有換稿這回事，不能刪。
        guard waitingScript != nil else { return }
        discardAllTakes()
    }

    /// 保留已錄的：沿用原本的段落繼續錄，全部清掉之後才套新稿。
    /// 是換了看多少字才問的，就換回去，不然按鈕寫提綱、畫面上還是全稿。
    func declineScriptChange() {
        scriptChange = nil
        if phase == .idle, let waiting = waitingScript, isAmountChange(split(waiting)) {
            settings?.promptAmount = recordedAmount
        }
        let next: [ScriptPiece]? = waitingScript.map { split($0) }
        if next == pieces {
            // 換回去就和已錄的一樣，沒有等著的新稿了。
            waitingScript = nil
            declinedPieces = nil
        } else {
            declinedPieces = next
        }
        persist()
    }

    /// 換了「看多少字」或分段錄影的開關。有字和不看、分段和一鏡到底之間收放段落；
    /// 全稿和提綱之間換，由 updateScript 收著已錄的、放回收著的。
    /// 這裡不問換稿：選單或設定頁還開著，視窗跳不出來，先記著，等那一頁關掉再由 reconsiderScript 看。
    func modeChanged() {
        applyMode()
        waitingScript = settings?.activeScript ?? ""
        // 一段都還沒錄，沒有東西會不見，馬上換給使用者看。
        if recordedCount == 0 { reconsiderScript() }
        prompter.reset()
    }

    /// 分段進度要不要收著：選不看沒有稿；分段錄影關著是一鏡到底，用不到已錄的各段。
    private static func shelvesTakes(_ settings: SettingsStore) -> Bool {
        settings.promptAmount == PromptAmount.none || !settings.segmentedRecording
    }

    /// 有字和不看、分段和一鏡到底切換。稿子沒有變，已錄的各段先收著（檔案不刪），切回來再放回去。
    /// 關掉分段時不刪已錄的段落，是因為多米可能只是想先一鏡到底試一次，回頭還要接著分段錄。
    /// 有沒有聆聽者和段落無關，不會走到這裡。
    func applyMode() {
        guard let settings else { return }
        let off: Bool = Self.shelvesTakes(settings)
        guard off != isOff else { return }
        guard phase == .idle, !isMerging, review == nil else { return }
        isOff = off
        scriptChange = nil
        if off {
            shelveTakes()
        } else {
            restoreTakes()
        }
    }

    private func shelveTakes() {
        if recordedCount > 0 {
            // 收著的位子已經有一份（全稿提綱互換時收的）：舊的進最近丟掉，不刪。
            if let old = shelf { trashSession(old) }
            shelf = liveSession()
        }
        // 檔案交給 shelf 了，先清空，discardAllTakes 才不會刪到。
        takes = [:]
        pending = nil
        waitingScript = settings?.activeScript ?? ""
        discardAllTakes()
    }

    private func restoreTakes() {
        waitingScript = settings?.activeScript ?? ""
        guard let saved = shelf else {
            discardAllTakes()
            return
        }
        shelf = nil
        apply(saved)
        persist()
    }

    /// 有等著套用的模式或新稿就再看一次能不能套。
    func reconsiderScript() {
        applyMode()
        guard waitingScript != nil else { return }
        // 等的期間可能又換過看多少字，當時記的稿子配現在的切法會比錯，一律拿現在的。
        updateScript(settings?.activeScript ?? "")
    }

    private func split(_ script: String) -> [ScriptPiece] {
        ScriptSegments.pieces(of: script, amount: settings?.promptAmount ?? PromptAmount.full,
                              segmented: settings?.segmentedRecording ?? false)
    }

    private var recordedCount: Int {
        takes.count + (pending == nil ? 0 : 1)
    }

    // MARK: - 錄影鈕

    /// 錄影鈕：待機 → 倒數／開始；倒數中 → 取消；錄影中 → 停止。
    func primaryTapped(countdown: Int, autoPrompt: Bool) {
        // 清單還沒讀完：這時候開錄，讀回來的段落會蓋掉剛錄的。讀清單只要一下子。
        if restoring { return }
        guard !isMerging, pending == nil else { return }
        // 錄前檢查的小卡開著時再按一次錄影（音量鍵、藍牙快門也是）就是「照樣錄」，用遙控器的人不用走回手機前面。
        if precheck != nil {
            precheckGo()
            return
        }
        switch phase {
        case .idle:
            stopMark.clear()
            lockedAngle = deviceAngle
            // 分段錄影：每一段的擺法要一樣，不然接起來會有一段是倒的。
            if isSegmented, !takes.isEmpty, let first = takesLandscape, first != (lockedAngle != 0) {
                orientationError = first
                    ? L("前面幾段是橫著錄的，請把手機橫放再錄這一段。")
                    : L("前面幾段是直著錄的，請把手機直放再錄這一段。")
                return
            }
            // 重點是靜止的，不用播。
            self.autoPrompt = autoPrompt && !currentIsPoint
            // 唸過的字要變色的話，另一套排版先建好，不要錄到一半才卡一下。
            if settings?.voiceFollow ?? false, !currentIsPoint { prompter.prepareSpoken(in: currentText) }
            if wantsPrecheck {
                runPrecheck(countdown: countdown, autoPrompt: autoPrompt)
            } else {
                countdownOrRecord(countdown)
            }
        case .checking:
            cancelPrecheck()
        case .countdown:
            cancelCountdown()
        case .recording:
            stopRecording(byUser: true)
        case .starting, .finishing:
            break
        }
    }

    /// 音量鍵或藍牙遙控器：等同錄影鈕；剛錄完一段時等同「留用」。
    private func hardwareButtonPressed() {
        guard hardwareEnabled, !hasWindow, !isWarmingUp, !isMerging, !restoring, let settings else { return }
        if pending != nil {
            acceptPending(fromHardware: true)
        } else {
            primaryTapped(
                countdown: settings.countdown,
                autoPrompt: settings.autoStartPrompter && settings.usesPrompter
            )
        }
    }

    func togglePrompter() {
        guard !currentIsPoint else { return }
        heldByPause = false
        guard phase == .recording else {
            prompter.toggle()
            return
        }
        if prompter.isPlaying {
            prompter.pause()
            // 暫停中講的話不算在稿子裡。
            if prompter.isFollowing {
                // 先走一步的部分還沒被辨識確認，收回來，繼續時才會從確認過的地方接著聽。
                let confirmed = follower.currentOffset
                let ahead = follower.shownOffset != confirmed
                follower.suspend()
                if ahead { prompter.follow(utf16Offset: confirmed, in: currentText) }
            }
        } else if prompter.isFollowing {
            prompter.play()
            let here = prompter.readingOffset(in: currentText)
            prompter.jump(toUTF16: here, in: currentText)
            follower.resume(atUTF16: here)
            followSpeakingTicks = 0
        } else {
            // 先播再跟：捲到底再按會先回開頭，跟隨才會從開頭開始。
            prompter.play()
            startFollowingIfWanted()
        }
    }

    /// App 進背景等情況：有在錄就收尾，倒數就取消。
    func interrupt() {
        switch phase {
        case .checking:
            cancelPrecheck()
        case .countdown:
            cancelCountdown()
        case .recording, .starting:
            stopRecording(byUser: false)
        case .idle, .finishing:
            break
        }
    }

    // MARK: - 分段

    /// 留用剛錄的這段，跳到下一個還沒錄的段落；全部錄完就接片。
    /// 這一段原本留用過的話，舊的收進最近丟掉（不刪，30 天內找得回來）。
    /// fromHardware：音量鍵、藍牙快門按的，人沒在看畫面，主畫面出「已留用第 1 段・復原」（研究 10 第 15 條）。
    func acceptPending(fromHardware: Bool = false) {
        guard let take = pending, !restoring else { return }
        let index = currentIndex
        let wasLandscape = takesLandscape
        let angle = lockedAngle
        var replacedID: String?
        if let replaced = takes[index] {
            var part = liveSession()
            part.takes = [index: saved(replaced)]
            part.pending = nil
            replacedID = trashSession(part)
        }
        takes[index] = take
        keptPulse = KeptPulse(index: index, serial: (keptPulse?.serial ?? 0) + 1)
        takesLandscape = lockedAngle != 0
        pending = nil
        prompter.reset()
        let next = (0..<pieces.count).first { takes[$0] == nil }
        if let next { currentIndex = next }
        persist()
        // 全部錄完就去接片，接好進完成頁，畫面本身就看得出來。
        guard next != nil else {
            mergeAll()
            return
        }
        guard fromHardware else { return }
        let text = L("已留用第 \(index + 1) 段")
        undo = UndoNote(text) { [weak self] in
            self?.undoAccept(index: index, take: take, replacedID: replacedID, landscape: wasLandscape, angle: angle)
        }
        // 橫放時主畫面不出復原條（第一包），至少閃一下字，看得出按到了。
        if deviceAngle != 0 { showNote(text) }
    }

    /// 復原「留用」：剛那段回到等決定，被換掉的舊的從最近丟掉放回原位。
    private func undoAccept(index: Int, take: SegmentTake, replacedID: String?, landscape: Bool?, angle: Double) {
        guard phase == .idle, !isMerging, !restoring, pending == nil, review == nil,
              pieces.indices.contains(index), takes[index]?.url == take.url else { return }
        if let replacedID, let old = trash.first(where: { $0.id == replacedID })?.session?.takes[index] {
            trash.removeAll { $0.id == replacedID }
            hearings[old.file] = old.hearing
            takes[index] = SegmentTake(old, in: store)
        } else {
            takes[index] = nil
        }
        takesLandscape = takes.isEmpty ? nil : landscape
        lockedAngle = angle
        currentIndex = index
        pending = take
        persist()
        prompter.reset()
    }

    /// 重錄這段：剛錄的先收著不刪（收進最近丟掉），留在同一段準備重錄。
    /// 主畫面出「已收著第 2 段・復原」，按了回到等決定；沒復原的話 30 天內在最近丟掉找得回來（研究 21 改善 1）。
    func retakePending() {
        guard pending != nil, !restoring else { return }
        let index = currentIndex
        let angle = lockedAngle
        var part = liveSession()
        part.takes = [:]
        part.takesLandscape = nil
        let id: String? = trashSession(part)
        pending = nil
        persist()
        prompter.reset()
        guard let id else { return }
        let text = L("已收著第 \(index + 1) 段")
        undo = UndoNote(text) { [weak self] in
            self?.undoRetake(id, index: index, angle: angle)
        }
        if deviceAngle != 0 { showNote(text) }
    }

    /// 復原「重錄這段」：收著的那段放回來，回到等決定。已經開錄了新的就不放（開錄時復原條也收起來了）。
    private func undoRetake(_ id: String, index: Int, angle: Double) {
        guard phase == .idle, !isMerging, !restoring, pending == nil, review == nil,
              let session = trash.first(where: { $0.id == id })?.session, let saved = session.pending,
              session.pieces == pieces, pieces.indices.contains(index) else { return }
        trash.removeAll { $0.id == id }
        hearings[saved.file] = saved.hearing
        currentIndex = index
        lockedAngle = angle
        pending = SegmentTake(saved, in: store)
        persist()
        prompter.reset()
    }

    /// 「看這段」：從頭播剛錄的這段。inSheet 拉起半頁播（B 版），不然在決定區上面原地播（A 版，播放器在畫面那邊）。
    func watchPending(inSheet: Bool) {
        guard let take = pending, phase == .idle, !isMerging, !restoring, !hasWindow else { return }
        if inSheet {
            var title = L("第 \(currentIndex + 1) 段")
            if let seconds = pendingLength {
                title = L("第 \(currentIndex + 1) 段・\(ScriptSegments.formatDuration(seconds))")
            }
            checkPlayback = TakePlayback(url: take.url, title: title, issues: pendingCheck?.issues ?? [],
                                         time: 0, offersRetake: false)
        } else {
            watchingPending = true
        }
    }

    /// 原地播的小卡收起來（播完、按了關掉、或要做別的事）。
    func stopWatching() {
        watchingPending = false
    }

    /// 剛錄的這段多長（秒），量好才有。
    var pendingLength: Double? {
        guard let take = pending else { return nil }
        return lengths[take.url.lastPathComponent]
    }

    /// 切到前一段／後一段（要重錄某一段時用）。
    func step(_ delta: Int) {
        guard !isBusy, pending == nil, isSegmented else { return }
        let target = min(pieces.count - 1, max(0, currentIndex + delta))
        guard target != currentIndex else { return }
        currentIndex = target
        persist()
        prompter.reset()
    }

    /// 把各段照順序接成一支影片，完成後進完成頁。
    func mergeAll() {
        guard allRecorded, !isMerging, pending == nil, !restoring else { return }
        let trim = settings?.trimSilence ?? true
        let parts: [RecordedPart] = (0..<pieces.count).compactMap { index in
            guard let take = takes[index] else { return nil }
            var start: Double?
            var end: Double?
            if trim, let first = take.firstSound, let last = take.lastSound {
                start = max(0, first - trimLead)
                end = last + trimTail
            }
            return RecordedPart(url: take.url, start: start, end: end, script: pieces[index].captionScript)
        }
        // 接片和字幕專案用同一組範圍，時間才對得上。
        let clips: [VideoStitcher.Clip] = parts.map { part in
            VideoStitcher.Clip(url: part.url, start: part.start, end: part.end)
        }
        isMerging = true
        let file = TakeStore.newFileName(merged: true)
        let output = store.url(file)
        let sources = clips.map { $0.url.lastPathComponent }
        // 先記下由哪幾段接成。接完還沒進完成頁就被滑掉，下次才認得出是這一批。
        recordings.append(SavedRecording(file: file, index: nil, script: joinedScript,
                                         angle: lockedAngle, takes: sources, outlineLanguage: outlineLanguage))
        persist()
        camera?.log("開始接片：\(clips.count) 段，裁靜音 \(trim ? "開" : "關")")
        Task {
            do {
                guard self.store.flush() else { throw VideoStitchError.exportFailed(L("手機空間不夠")) }
                try await VideoStitcher.stitch(clips, to: output)
                await MainActor.run {
                    self.isMerging = false
                    self.recordings.removeAll { $0.file == file }
                    self.camera?.log("接片完成")
                    self.show(RecordedVideo(url: output, isStitched: true,
                                            script: self.joinedScript,
                                            isLandscape: self.takesLandscape ?? false, takes: sources,
                                            parts: parts, outlineLanguage: self.outlineLanguage))
                }
            } catch {
                await MainActor.run {
                    self.isMerging = false
                    self.recordings.removeAll { $0.file == file }
                    self.persist(deleting: [output])
                    self.mergeError = error.localizedDescription
                    self.camera?.log("接片失敗：\(error.localizedDescription)")
                }
            }
        }
    }

    /// 丟掉接成這支影片的各段（完成頁「全部丟掉重來」）。收進最近丟掉，完成頁關掉後可以復原。
    func discardTakes(of video: RecordedVideo) {
        reviewTrash += discardTakes(Set(video.takes), trashing: true)
    }

    /// 只丟這幾個檔，不在裡面的段落不動。trashing：收進最近丟掉（檔案不刪）；
    /// false 只給已經存到照片的那幾段用，真的刪檔。回傳收進最近丟掉的那幾筆。
    @discardableResult
    private func discardTakes(_ files: Set<String>, trashing: Bool) -> [String] {
        var ids: [String] = []
        var doomed: [URL] = []
        if let saved = shelf {
            let gone = saved.files.filter { files.contains($0) }
            if !gone.isEmpty {
                shelf = saved.removing(files)
                if trashing {
                    // 只收被丟的那幾段，其他的照樣收著。
                    if let part = saved.removing(Set(saved.files).subtracting(gone)), let id = trashSession(part) {
                        ids.append(id)
                    }
                } else {
                    doomed += gone.map { store.url($0) }
                }
            }
        }
        let kept = takes.filter { !files.contains($0.value.url.lastPathComponent) }
        stitchedTakes = []
        if kept.isEmpty && pending == nil {
            if let id = discardAllTakes(trashing: trashing) { ids.append(id) }
            persist(deleting: doomed)
            return ids
        }
        let gone = takes.filter { files.contains($0.value.url.lastPathComponent) }
        if trashing, !gone.isEmpty {
            var part = liveSession()
            part.takes = gone.mapValues { saved($0) }
            part.pending = nil
            if let id = trashSession(part) { ids.append(id) }
        } else {
            doomed += gone.values.map { $0.url }
        }
        takes = kept
        if kept.isEmpty { takesLandscape = nil }
        persist(deleting: doomed)
        return ids
    }

    /// 丟掉所有已錄的段落，回到第一段。預設收進最近丟掉（檔案不刪，30 天內找得回來）；
    /// trashing false 只給已經存到照片的段落用。回傳收進最近丟掉的那一筆，沒有段落就是 nil。
    @discardableResult
    func discardAllTakes(trashing: Bool = true) -> String? {
        var files = takes.values.map { $0.url }
        if let take = pending { files.append(take.url) }
        let id: String? = trashing && recordedCount > 0 ? trashSession(liveSession()) : nil
        takes = [:]
        takesLandscape = nil
        pending = nil
        currentIndex = 0
        stitchedTakes = []
        if let waiting = waitingScript {
            waitingScript = nil
            declinedPieces = nil
            pieces = split(waiting)
        }
        persist(deleting: trashing ? [] : files)
        prompter.reset()
        return id
    }

    // MARK: - 這段檢查

    /// 現在該檢查哪些，剛錄完的排最前面。任何會增減影片的動作之後都要叫，重複呼叫沒有關係。
    func syncChecks() {
        checker.sync(checkJobs())
    }

    private func checkJobs() -> [TakeChecker.Job] {
        guard loaded, let settings, settings.takeCheck, CaptionBuilder.canListenQuietly else { return [] }
        var jobs: [TakeChecker.Job] = []
        // 和校對頁用同一個斷行長度，兩邊抓到的才會一樣。
        let portrait = Int(settings.captionCharsPortrait)
        let landscape = Int(settings.captionCharsLandscape)
        // 一支影片一種語言，各段不分開猜。
        let current: SpokenLanguage = spokenLanguage
        func add(_ url: URL, _ script: String, isLandscape: Bool, language: SpokenLanguage) {
            // 提綱的重點沒有稿子，不檢查。
            guard TakeChecker.canCheck(script, language: language) else { return }
            jobs.append(TakeChecker.Job(url: url, script: script, maxChars: isLandscape ? landscape : portrait,
                                        hearing: hearings[url.lastPathComponent], languageID: language.id))
        }
        if let pending, pieces.indices.contains(currentIndex) {
            add(pending.url, pieces[currentIndex].captionScript, isLandscape: lockedAngle != 0, language: current)
        }
        // 接好的那種看各段就好，不用整支再聽一次。
        if let review, !review.isStitched {
            // 也在分段裡的照這支的語言，同一個檔不可以一下這種、一下那種。之前錄的看它自己的稿子。
            let file: String = review.url.lastPathComponent
            let isHere: Bool = pending?.url.lastPathComponent == file
                || takes.values.contains { $0.url.lastPathComponent == file }
            let language: SpokenLanguage = isHere ? current
                : .pick(script: review.script, choice: settings.spokenChoice, screen: AppLanguage.code)
            add(review.url, review.script, isLandscape: review.isLandscape, language: language)
        }
        for index in takes.keys.sorted() where pieces.indices.contains(index) {
            if let take = takes[index] {
                add(take.url, pieces[index].captionScript, isLandscape: takesLandscape ?? false, language: current)
            }
        }
        return jobs
    }

    /// 聽到的字存起來，加字幕的時候同一段不用再聽一次。
    private func keepHearing(_ hearing: TakeHearing, for file: String) {
        hearings[file] = hearing
        if let index = videos.firstIndex(where: { $0.file == file }) { videos[index].hearing = hearing }
        persist()
    }

    /// 對字幕時聽到的，自己還沒聽過才收。當成別種語言聽的不收，也不算聽過。
    func adoptHearing(_ hearing: TakeHearing, for file: String) {
        guard hearing.isComplete, let check = checker.checks[file] else { return }
        let language: String = SpokenLanguage.named(check.languageID).id
        guard hearing.languageID == language else { return }
        if let known = hearings[file], known.isComplete, known.languageID == language { return }
        keepHearing(hearing, for: file)
    }

    func hearing(of file: String) -> TakeHearing? {
        hearings[file]
    }

    /// 剛錄完那一段的檢查。沒有要檢查就是 nil。
    var pendingCheck: TakeCheckEntry? {
        guard let take = pending, let check = checker.checks[take.url.lastPathComponent] else { return nil }
        return TakeCheckEntry(title: nil, url: take.url, check: check)
    }

    /// 已經留用、檢查出東西的段落。正在錄、還沒決定留用的時候不提。
    var checkFlags: [TakeCheckFlag] {
        guard !isBusy, pending == nil else { return [] }
        return takes.keys.sorted().compactMap { index -> TakeCheckFlag? in
            guard let take = takes[index], let report = checker.checks[take.url.lastPathComponent]?.report,
                  !report.issues.isEmpty else { return nil }
            return TakeCheckFlag(index: index, count: report.issues.count)
        }
    }

    /// 目前這段已經留用、但沒檢查到或辨識沒把握。
    var currentCheckNote: String? {
        guard pending == nil, let take = takes[currentIndex],
              let check = checker.checks[take.url.lastPathComponent] else { return nil }
        if check.isUnchecked { return L("沒檢查到") }
        let unclear: Int = check.report?.unclear ?? 0
        return unclear > 0 ? L("辨識沒把握") : nil
    }

    /// 正在把聲音送出去檢查，而小卡沒有寫（已經留用、或接著錄的段落）。
    var showsCheckSending: Bool {
        guard checker.sendsAudioOut else { return false }
        return pendingCheck?.check.isFinished ?? true
    }

    /// 剛錄那段檢查出來的一處（或辨識沒把握的那句），從那裡前面一點開始聽。
    func openPendingCheck(at time: Double) {
        guard let entry = pendingCheck else { return }
        // 原地播著的先收起來，改用播放視窗從那一處聽。
        watchingPending = false
        openCheck(entry, title: L("第 \(currentIndex + 1) 段"), at: time)
    }

    /// 跳到那一段，打開第一處。
    func openSegmentCheck(_ index: Int) {
        guard !isBusy, pending == nil, !restoring, !hasWindow, let take = takes[index],
              let check = checker.checks[take.url.lastPathComponent],
              let first = check.report?.issues.first else { return }
        step(index - currentIndex)
        openCheck(TakeCheckEntry(title: nil, url: take.url, check: check), title: L("第 \(index + 1) 段"), at: first.time)
    }

    private func openCheck(_ entry: TakeCheckEntry, title: String, at time: Double) {
        guard phase == .idle, !isMerging, !restoring, !hasWindow else { return }
        checkPlayback = TakePlayback(url: entry.url, title: title, issues: entry.issues, time: time)
    }

    /// 在播放視窗按了重錄。檔案還在播，等視窗（或完成頁）關掉才動手。
    func requestRetake(_ file: String) {
        retakeFile = file
    }

    /// 播放視窗關掉了。
    func playbackClosed() {
        goRetake()
    }

    /// 還沒決定留用的就丟掉重錄；已經留用的跳到那一段，錄好新的、按了留用才會換掉。
    private func goRetake() {
        guard let file = retakeFile else { return }
        retakeFile = nil
        if pending?.url.lastPathComponent == file {
            retakePending()
            return
        }
        guard !isBusy, pending == nil,
              let index = takes.first(where: { $0.value.url.lastPathComponent == file })?.key else { return }
        step(index - currentIndex)
        showNote(L("第 \(index + 1) 段"))
    }

    // MARK: - 錄前檢查

    /// 這次要不要先檢查：設定開著、還沒錄任何一段（分段錄影只在第一段前）、最近沒按過「照樣錄」。
    private var wantsPrecheck: Bool {
        guard settings?.recordPrecheck ?? false else { return false }
        guard takes.isEmpty, pending == nil else { return false }
        if let until = precheckQuietUntil, Date() < until { return false }
        return true
    }

    /// 看一下光線和聲音。沒問題就接著倒數；有問題跳小卡。量不出來（沒臉、沒麥克風、沒畫面）那一項就當沒問題。
    private func runPrecheck(countdown: Int, autoPrompt: Bool) {
        phase = .checking
        precheckRun += 1
        let run = precheckRun
        #if targetEnvironment(simulator)
        if let fake = Self.fakePrecheck {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.phase == .checking, self.precheckRun == run else { return }
                self.precheckFinished(fake, countdown: countdown, autoPrompt: autoPrompt)
            }
            return
        }
        #endif
        guard let camera else {
            precheckFinished([], countdown: countdown, autoPrompt: autoPrompt)
            return
        }
        camera.precheck(landscape: lockedAngle != 0) { [weak self] light, noise in
            guard let self, self.phase == .checking, self.precheckRun == run else { return }
            let issues = RecordPrecheck.issues(light: light, noise: noise)
            let verdict: String = issues.isEmpty ? "沒問題" : issues.map(\.rawValue).joined(separator: "、")  // i18n: 紀錄
            self.camera?.log("錄前檢查 " + RecordPrecheck.note(light: light, noise: noise) + " → " + verdict)
            self.precheckFinished(issues, countdown: countdown, autoPrompt: autoPrompt)
        }
        // 一鍵優化正在跑、佇列卡住：等太久就照常開始，不擋人錄影。
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.precheckLimit) { [weak self] in
            guard let self, self.phase == .checking, self.precheckRun == run else { return }
            self.camera?.log("錄前檢查超過 3 秒沒結果，照常開始")
            self.precheckFinished([], countdown: countdown, autoPrompt: autoPrompt)
        }
    }

    private func precheckFinished(_ issues: [PrecheckIssue], countdown: Int, autoPrompt: Bool) {
        precheckRun += 1
        guard !issues.isEmpty else {
            countdownOrRecord(countdown)
            return
        }
        let kind = camera?.micRoute.kind ?? .builtIn
        let external: Bool = kind != .builtIn && kind != .none
        phase = .idle
        precheck = PrecheckCard(issues: issues, externalMic: external, countdown: countdown, autoPrompt: autoPrompt)
    }

    /// 檢查中又按了錄影鍵、或 App 進背景：不檢查了，回到待機。
    private func cancelPrecheck() {
        precheckRun += 1
        phase = .idle
    }

    /// 小卡的「照樣錄」：照按錄影當下的倒數開始。之後 10 分鐘內不再檢查。
    func precheckGo() {
        guard let card = precheck else { return }
        precheck = nil
        precheckQuietUntil = Date().addingTimeInterval(Self.precheckQuiet)
        primaryTapped(countdown: card.countdown, autoPrompt: card.autoPrompt)
    }

    /// 小卡的「我改一下」：收掉，回到待機。改好再按錄影會再檢查一次。
    func precheckFix() {
        precheck = nil
    }

    #if targetEnvironment(simulator)
    /// 測試用（只在模擬器版）：UserDefaults 的 debugPrecheck 寫 backlight、dark、uneven、noisy（逗號隔開），
    /// 錄前檢查就當成量到這些，截圖用；寫 none 當成都沒問題。沒寫就照真的量（模擬器量不到，一律放行）。
    private static var fakePrecheck: [PrecheckIssue]? {
        guard let text = UserDefaults.standard.string(forKey: "debugPrecheck"), !text.isEmpty else { return nil }
        return text.split(separator: ",").compactMap {
            PrecheckIssue(rawValue: $0.trimmingCharacters(in: .whitespaces))
        }
    }
    #endif

    // MARK: - 倒數

    private func countdownOrRecord(_ countdown: Int) {
        if countdown > 0 {
            startCountdown(countdown)
        } else {
            beginRecording()
        }
    }

    private func startCountdown(_ seconds: Int) {
        phase = .countdown(seconds)
        countdownTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.countdownTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    private func countdownTick() {
        guard case .countdown(let remaining) = phase else {
            countdownTimer?.invalidate()
            countdownTimer = nil
            return
        }
        if remaining <= 1 {
            countdownTimer?.invalidate()
            countdownTimer = nil
            beginRecording()
        } else {
            phase = .countdown(remaining - 1)
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        phase = .idle
    }

    // MARK: - 錄影

    private func beginRecording() {
        #if targetEnvironment(simulator)
        if Self.fakesRolling {
            beginFakeRolling()
            return
        }
        #endif
        stopMark.clear()
        phase = .starting
        elapsed = 0
        // 先記下要寫哪個檔、是哪一段，存好了相機才開錄。錄到一半被滑掉，下次才找得回來。
        let file = TakeStore.newFileName()
        activeFile = file
        // 稿子存這一段的，救成單支時字幕才對得上。
        recordings.append(SavedRecording(file: file, index: isSegmented ? currentIndex : nil,
                                         script: currentPiece?.captionScript ?? "", angle: lockedAngle,
                                         outlineLanguage: outlineLanguage))
        persist()
        let store = self.store
        let url = store.url(file)
        camera?.startRecording(landscape: lockedAngle != 0, to: url) {
            store.flush()
        }
        // 3 秒內沒有真的開始錄，就回到待機，不要卡住。
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.phase == .starting, self.activeFile == file else { return }
            self.activeFile = nil
            self.camera?.cancelStart(url)
            self.camera?.log("錄影未在 3 秒內開始")
            self.phase = .idle
            self.recordingError = L("相機沒有開始錄，請再試一次")
        }
    }

    /// byUser：使用者自己按停的才打勾，進背景、來電不算。
    private func stopRecording(byUser: Bool) {
        #if targetEnvironment(simulator)
        if Self.fakesRolling {
            endFakeRolling()
            return
        }
        #endif
        stopMark.stopped(byUser: byUser)
        phase = .finishing
        prompter.pause()
        camera?.stopRecording()
    }

    private func recordingChanged(_ recording: Bool) {
        // 等太久已經取消的那一個晚點才動起來，不算這一次的。
        guard let activeFile, camera?.recordingURL?.lastPathComponent == activeFile else { return }
        if recording {
            recordingStarted(lag: camera?.recordingLag ?? 0)
        } else {
            elapsedTimer?.invalidate()
            elapsedTimer = nil
            startDate = nil
            stopFollowing()
            prompter.pause()
            // 被系統中斷而停止時，等檔案回呼。
            if phase == .recording {
                phase = .finishing
            }
        }
    }

    /// lag：影片第 0 秒比現在早幾秒。
    private func recordingStarted(lag: Double) {
        phase = .recording
        // 開防抖時影格晚到，影片第 0 秒比現在早，裁靜音的時間要對回去。
        startDate = Date().addingTimeInterval(-lag)
        elapsed = 0
        firstSound = nil
        lastSound = nil
        wasSpeaking = false
        heldByPause = false
        elapsedTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.recordingTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
        if autoPrompt {
            prompter.play()
        }
        if prompter.isPlaying {
            startFollowingIfWanted()
        }
    }

    /// 錄影中每 0.1 秒：更新計時、記下有聲音的範圍、停頓時讓提詞等人。
    private func recordingTick() {
        guard let start = startDate else { return }
        let time = Date().timeIntervalSince(start)
        if Int(time) != Int(elapsed) {
            elapsed = time
        }
        guard let meter = camera?.meter else { return }

        if meter.level > soundFloor {
            if firstSound == nil { firstSound = time }
            lastSound = time
        }

        let speaking = meter.isSpeaking
        if prompter.isFollowing {
            // 辨識結果晚 0.5–1 秒才到：講話中畫面先照語速往前走一點，結果到了再校正。
            // voiced 比 isSpeaking 嚴：isSpeaking 停了 0.7 秒才會變 false，停頓時不該再往前走。
            if prompter.isPlaying {
                follower.tick(speaking: speaking, voiced: speaking && meter.level > soundFloor)
            }
            // 跟著聲音走的時候不用「停頓等人」，沒唸就不會動。
            // 講了一陣子卻一個字都沒對上，代表辨識沒作用，退回固定速度。
            if speaking && prompter.isPlaying { followSpeakingTicks += 1 }
            #if targetEnvironment(simulator)
            // 假的跟讀（debugFakeFollow）沒有辨識結果，不要因為對不上就退回固定速度。
            if Self.fakeFollowTarget > 0 { followSpeakingTicks = 0 }
            #endif
            if followSpeakingTicks > 60 && follower.matchCount == 0 {
                camera?.log("語音跟隨沒有對上稿子，改回固定速度")
                fallBackToFixedSpeed()
            }
        } else if settings?.waitOnPause ?? false, !currentIsPoint {
            if wasSpeaking && !speaking && prompter.isPlaying {
                prompter.pause()
                heldByPause = true
            } else if !wasSpeaking && speaking && heldByPause {
                heldByPause = false
                prompter.play()
            }
        }
        wasSpeaking = speaking
    }

    private func recordingFinished(_ url: URL, damaged: Bool) {
        guard url.lastPathComponent == activeFile else {
            keepForLater(url)
            return
        }
        activeFile = nil
        phase = .idle
        markSaved(damaged: damaged)
        recordings.removeAll { $0.file == url.lastPathComponent }
        AchievementStore.shared.recordTake(url)
        var notes: [String] = []
        if damaged { notes.append(SavedNotice.cutEnd) }
        // 錄到一半外接麥斷線，影片照常存，但後段是另一支麥克風收的，要講清楚。
        if let mic = camera?.takeMicNote(for: url) { notes.append(mic) }
        let notice: String? = notes.isEmpty ? nil : notes.joined(separator: "\n")
        if isSegmented {
            pending = SegmentTake(url: url, firstSound: firstSound, lastSound: lastSound)
            recordingError = notice.map(SavedNotice.shown)
            persist()
        } else {
            // 一鏡到底不自動裁，有聲音的範圍只記下來，之後一鍵剪用。
            show(RecordedVideo(url: url, script: pieces.first?.captionScript ?? "", isLandscape: lockedAngle != 0,
                               savedNotice: notice, firstSound: firstSound, lastSound: lastSound,
                               outlineLanguage: outlineLanguage))
            // 跟隨會從目前讀到的位置開始，下一次重錄要從頭。
            prompter.reset()
        }
    }

    /// 檔案收好了：好好錄完的，勾再留一下才收掉；受損的馬上收。
    private func markSaved(damaged: Bool) {
        guard stopMark.finished(damaged: damaged) else { return }
        let run = stopMark.run
        DispatchQueue.main.asyncAfter(deadline: .now() + StopMark.hold) { [weak self] in
            self?.stopMark.expire(run: run)
        }
    }

    // MARK: - 跳轉

    /// 往下或往上跳。分段錄影沒在錄時是換段；錄影中、或整篇一鏡到底時，在提詞裡跳一段或一行。
    func jump(forward: Bool) {
        guard settings?.usesPrompter ?? false, !isMerging, pending == nil, phase != .finishing else { return }
        if isSegmented && phase == .idle {
            jumpSegment(forward: forward)
            return
        }
        let text = currentText
        // 整張看得到的重點沒有東西要跳。
        guard !text.isEmpty, currentScrolls else { return }
        let starts = TeleprompterModel.paragraphStarts(of: text)
        // 只有一個段落，逐段等於不能跳，改成逐行。
        if settings?.jumpMode == .paragraph && starts.count > 1 {
            jumpParagraph(forward: forward, starts: starts, in: text)
        } else {
            jumpLine(forward: forward, in: text)
        }
    }

    /// 點了提詞裡的某一行。
    func jumpTo(utf16Offset: Int) {
        guard settings?.usesPrompter ?? false, currentScrolls, !isMerging, phase != .finishing else { return }
        moveReading(to: utf16Offset)
    }

    private func jumpSegment(forward: Bool) {
        let target = currentIndex + (forward ? 1 : -1)
        guard pieces.indices.contains(target) else {
            showNote(forward ? L("到結尾了") : L("到開頭了"))
            return
        }
        step(forward ? 1 : -1)
        showNote(L("第 \(currentIndex + 1) 段"))
    }

    private func jumpParagraph(forward: Bool, starts: [Int], in text: String) {
        let here = prompter.readingOffset(in: text)
        let current = starts.lastIndex { $0 <= here } ?? 0
        let target: Int
        if forward {
            guard current + 1 < starts.count else {
                showNote(L("到結尾了"))
                return
            }
            target = current + 1
        } else if current == 0 {
            moveReading(to: starts[0])
            showNote(L("到開頭了"))
            return
        } else {
            // 已經唸進這段了就先回這段開頭，還在開頭附近才到上一段。
            target = spokenCount(from: starts[current], to: here, in: text) > spokenLanguage.follow.enteredKeys
                ? current : current - 1
        }
        moveReading(to: starts[target])
        if currentIsPoint {
            showNote(L("第 \(target + 1) 點"))
            return
        }
        // 分段錄影裡的是「這一段裡的小段」，不要和分段列的第幾段混在一起。
        showNote(isSegmented ? L("第 \(target + 1) 小段") : L("第 \(target + 1) 段"))
    }

    private func jumpLine(forward: Bool, in text: String) {
        let here = prompter.readingOffset(in: text)
        if forward {
            guard let next = prompter.nextLineStart(after: here, in: text) else {
                showNote(L("到結尾了"))
                return
            }
            moveReading(to: next)
            showNote(L("下一行"))
        } else {
            guard let previous = prompter.previousLineStart(before: here, in: text) else {
                moveReading(to: 0)
                showNote(L("到開頭了"))
                return
            }
            moveReading(to: previous)
            showNote(L("上一行"))
        }
    }

    /// 這兩個位置之間有幾個會唸出來的字。
    private func spokenCount(from start: Int, to end: Int, in text: String) -> Int {
        guard end > start else { return 0 }
        return SpokenScriptCache.shared.keys(for: text, language: spokenLanguage)
            .filter { $0.utf16Offset >= start && $0.utf16Offset < end }.count
    }

    /// 提詞捲過去，語音跟隨也從那裡接著聽。
    private func moveReading(to utf16Offset: Int) {
        prompter.jump(toUTF16: utf16Offset, in: currentText)
        guard prompter.isFollowing else { return }
        follower.seek(toUTF16: utf16Offset)
        followSpeakingTicks = 0
    }

    private func showNote(_ text: String) {
        jumpNote = text
        noteTimer?.invalidate()
        let timer = Timer(timeInterval: 1.2, repeats: false) { [weak self] _ in
            self?.jumpNote = nil
        }
        RunLoop.main.add(timer, forMode: .common)
        noteTimer = timer
    }

    // MARK: - 藍牙控制

    /// 踏板、翻頁器、實體鍵盤按下去要做的事。
    func perform(_ action: RemoteAction) {
        guard hardwareEnabled, !hasWindow, !isMerging, let settings else { return }
        switch action {
        case .next:
            jump(forward: true)
        case .previous:
            jump(forward: false)
        case .playPause:
            guard settings.usesPrompter else { return }
            togglePrompter()
        case .toggleVoice:
            guard !currentIsPoint else { return }
            toggleVoiceFollow()
        case .toggleJumpMode:
            let next: JumpMode = settings.jumpMode == .paragraph ? .line : .paragraph
            settings.jumpMode = next
            showNote(next.label)
        case .record:
            hardwareButtonPressed()
        }
    }

    // MARK: - 語音跟隨

    /// 權限可能在系統設定裡改了：回到前景、問完權限都看一次。
    func refreshSpeechPermission() {
        let denied = SpeechFollower.isDenied
        if speechDenied != denied { speechDenied = denied }
    }

    /// 錄影中要不要放那行「聲音送 Apple 辨識中」：這條有在跟讀、這支手機要連網辨識。
    /// 從開錄就看設定決定，跟丟了也不收，錄到一半不會突然冒出來或消失（研究 21 改善 6）。
    var showsFollowSending: Bool {
        guard followNeedsNetwork, !speechDenied, let settings else { return false }
        guard phase == .recording || phase == .finishing else { return false }
        return settings.voiceFollow && settings.usesPrompter && !currentIsPoint
    }

    /// 錄影中跟丟後點跟讀鈕：從提詞目前這一行重新聽。
    private func refollow() {
        followLost = false
        heldByPause = false
        startFollowingIfWanted()
        guard prompter.isFollowing else {
            // 還是開不起來：維持固定速度，鈕回到跟丟的樣子。
            followLost = true
            showNote(L("語音辨識現在不能用"))
            return
        }
        prompter.play()
    }

    /// 開關語音跟隨。還沒有權限就先問，沒給就維持關著。
    func toggleVoiceFollow() {
        // 看起來沒反應的時候，要分得出是沒按到、還是按到了沒效果。
        logVoicePress()
        guard let settings else { return }
        // 跟丟了：這一下是「重跟」，不是關掉。
        if followLost, phase == .recording, settings.voiceFollow, !currentIsPoint {
            refollow()
            return
        }
        if settings.voiceFollow {
            setVoiceFollow(false)
            return
        }
        if SpeechFollower.isAuthorized {
            setVoiceFollow(true)
            return
        }
        if isAskingSpeech {
            showNote(L("正在等語音辨識權限"))
            return
        }
        speechAskedAt = Date()
        SpeechFollower.requestAuthorization { [weak self] granted in
            // 等太久又問了一次的話，兩次會一起回來，只算一次。
            guard let self, self.speechAskedAt != nil else { return }
            self.speechAskedAt = nil
            self.refreshSpeechPermission()
            if granted {
                self.setVoiceFollow(true)
                // 剛錄完那段之前沒有權限，現在可以檢查了。
                self.syncChecks()
            } else {
                if self.settings?.voiceFollow == true { self.settings?.voiceFollow = false }
                self.showNote(L("沒有語音辨識權限"))
            }
        }
    }

    private func logVoicePress() {
        let isOn: Bool = settings?.voiceFollow ?? false
        let asking: Bool = speechAskedAt != nil
        // i18n-off: 紀錄
        var text = "按了語音跟隨：\(phase)，設定 \(isOn ? "開" : "關")"
        text += "，跟隨中 \(prompter.isFollowing ? "是" : "否")，提詞 \(prompter.isPlaying ? "播" : "停")"
        text += "，權限 \(SpeechFollower.authorizationText)，正在問 \(asking ? "是" : "否")"
        // i18n-on
        camera?.log(text)
    }

    /// 權限視窗還沒答。已經有答案、或等太久了都不算在問。
    private var isAskingSpeech: Bool {
        guard let speechAskedAt, SpeechFollower.isUndetermined else { return false }
        return Date().timeIntervalSince(speechAskedAt) < speechAskLimit
    }

    private func setVoiceFollow(_ on: Bool) {
        settings?.voiceFollow = on
        applyVoiceFollowSetting()
        if on && phase == .recording && prompter.isPlaying && !prompter.isFollowing {
            showNote(L("語音辨識現在不能用"))
        } else {
            showNote(on ? L("語音跟隨 開") : L("語音跟隨 關"))
        }
    }

    /// 設定改了：錄影中立刻開始或停止跟隨。不在錄影就不用做什麼，開錄時會照設定。重複呼叫沒有關係。
    func applyVoiceFollowSetting() {
        guard phase == .recording, !currentIsPoint else { return }
        guard settings?.voiceFollow ?? false else {
            followLost = false
            guard prompter.isFollowing else { return }
            // 改回固定速度，播放中的繼續播。
            heldByPause = false
            stopFollowing()
            return
        }
        guard !prompter.isFollowing else { return }
        // 停頓等人、自己捲到底停下來的，都算正在播；人按的暫停不算，按繼續時才會跟。
        guard prompter.isPlaying || heldByPause || prompter.stoppedAtEnd else { return }
        startFollowingIfWanted()
        guard prompter.isFollowing else { return }
        heldByPause = false
        prompter.play()
    }

    /// 設定有開、有授權、辨識可用，提詞就改成從目前讀到的位置跟著聲音走；任何一項不成立就維持固定速度。
    private func startFollowingIfWanted() {
        followSpeakingTicks = 0
        let text = currentText
        guard settings?.voiceFollow ?? false, !currentIsPoint, !text.isEmpty, let camera else { return }
        let here = prompter.readingOffset(in: text)
        #if targetEnvironment(simulator)
        if startFakeFollow(text: text, from: here) { return }
        #endif
        let language: SpokenLanguage = spokenLanguage
        refreshFollowNetwork(language)
        guard follower.start(text: text, from: here, charsPerMinute: settings?.speechRate ?? 220,
                             language: language) else {
            camera.log("語音跟隨無法啟動，使用固定速度")
            // 有權限卻開不起來（辨識暫時不能用）：這一條算跟丟，鈕照實換樣子。
            if phase == .recording, SpeechFollower.isAuthorized { followLost = true }
            return
        }
        followLost = false
        camera.audioSampleHandler = { [weak follower] buffer in
            follower?.append(buffer)
        }
        // 已經讀到結尾時 follower 會從頭開始，提詞跟著它。
        prompter.startFollowing(from: min(here, follower.currentOffset), in: text)
    }

    private func stopFollowing() {
        camera?.audioSampleHandler = nil
        follower.stop()
        prompter.stopFollowing()
    }

    private func fallBackToFixedSpeed() {
        heldByPause = false
        stopFollowing()
        if phase == .recording { followLost = true }
        showNote(L("改回固定速度"))
    }

    private func recordingFailed(_ url: URL, _ reason: String) {
        if url.lastPathComponent == activeFile {
            activeFile = nil
            stopMark.clear()
            phase = .idle
            recordingError = reason
        }
        keepForLater(url)
    }

    /// 檔案還在就留著，下次開 App 再看能不能用。
    private func keepForLater(_ url: URL) {
        let file = url.lastPathComponent
        if let index = recordings.firstIndex(where: { $0.file == file }) {
            if FileManager.default.fileExists(atPath: url.path) {
                // 檔案還在只是現在打不開，下次開 App 再看一次。
                recordings[index].failed = true
            } else {
                recordings.remove(at: index)
            }
        }
        persist()
    }
}

#if targetEnvironment(simulator)
// MARK: - 模擬器的錄影、跟讀（測試用）

extension RecordingViewModel {
    /// 測試用（只在模擬器版）：模擬器沒有相機錄不了。-debugFakeRolling YES 按了錄影就當成已經錄了 17 秒，
    /// 看錄影中的畫面用；不寫檔，按停直接回到待機。
    fileprivate static let fakesRolling: Bool = UserDefaults.standard.bool(forKey: "debugFakeRolling")

    fileprivate func beginFakeRolling() {
        stopMark.clear()
        recordingStarted(lag: 17)
    }

    fileprivate func endFakeRolling() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        startDate = nil
        stopFollowing()
        prompter.pause()
        phase = .idle
    }

    /// 測試用（只在模擬器版）：模擬器沒有麥克風，跟讀聽不到聲音。UserDefaults 的 debugFakeFollow 寫稿子的
    /// 第幾個字（UTF-16），錄影時就不開真的辨識、假裝在跟讀：三秒內把唸過的字變色到那裡、停住，跟讀鈕是在跟的樣子。
    /// 給商店截圖擺「唸過的字變綠」用；沒設就照原本的流程。只看 App 開的時候的值。
    static let fakeFollowTarget: Int = UserDefaults.standard.integer(forKey: "debugFakeFollow")

    /// 設了 debugFakeFollow 就換成假的跟讀。有換回 true。
    fileprivate func startFakeFollow(text: String, from here: Int) -> Bool {
        let target = min(text.utf16.count, Self.fakeFollowTarget)
        guard target > 0, phase == .recording else { return false }
        followLost = false
        prompter.startFollowing(from: here, in: text)
        let began = Date()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self, self.phase == .recording, self.prompter.isFollowing else {
                timer.invalidate()
                return
            }
            let share = min(1, Date().timeIntervalSince(began) / 3)
            let offset = here + Int(Double(max(0, target - here)) * share)
            self.prompter.follow(utf16Offset: offset, in: text)
            if share >= 1 { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return true
    }
}
#endif
