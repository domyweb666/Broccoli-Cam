import AVFoundation
import Combine
import UIKit

/// 播放到哪裡。一秒更新十次，獨立出來才不會讓整張句子清單跟著重畫。
@MainActor
final class CaptionClock: ObservableObject {
    @Published var time: Double = 0
}

enum CaptionEditorError: LocalizedError {
    case notAuthorized
    /// 重新對的時候整支都沒聽到。
    case heardNothing

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return L("沒有語音辨識的權限")
        case .heardNothing: return L("這次沒有辨識到，字幕維持原樣")
        }
    }
}

/// 校對頁：讀專案、對字幕、改句子、存檔、播放、燒錄。
@MainActor
final class CaptionEditorModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        /// 正在對字幕。
        case recognizing
        case failed(String)
        case ready
    }

    enum Burn: Equatable {
        case none
        case running(Double)
        /// 太燙停下來了，涼了會自己繼續。canLower：還能改成 1080p。
        case hot(canLower: Bool)
        case finished
        case failed(String)
    }

    enum Page {
        /// 一次看一句，只看要確認的。
        case one
        /// 全部句子。
        case all
    }

    typealias Photo = PhotoStep

    struct Limits {
        var portrait: Int
        var landscape: Int
    }

    private struct Snapshot {
        let lines: [CaptionLine]
        let style: CaptionStyle
    }

    let id: UUID
    /// 播放壞掉重新載入時會換一個新的。
    @Published private(set) var player = AVPlayer()
    let clock = CaptionClock()
    let exporter = CaptionExporter()

    @Published private(set) var phase: Phase = .loading
    /// 對字幕的進度 0–1。
    @Published private(set) var progress: Double = 0
    @Published private(set) var project: CaptionProject {
        didSet {
            timeline = project.editTimeline
            cutIDs = timeline.cutLineIDs(project.lines)
            shownCache = nil
        }
    }
    /// 剪一剪的剪法。這一頁播的是剪好的影片，句子的時間（原時間）和播放器的時間（成品時間）靠它換。
    private(set) var timeline = EditTimeline(duration: 0)
    /// 整句被剪掉的句子：不會出現在影片上，也就不用確認。
    private(set) var cutIDs: Set<UUID> = []
    /// 影片上看得到的句子，時間是成品時間。播放時一秒要查十次，專案沒變就用算好的。
    private var shownCache: [CaptionLine]?
    private var shownLines: [CaptionLine] {
        if let shownCache { return shownCache }
        let made: [CaptionLine] = timeline.lines(ExportPlan.captionLines(project))
        shownCache = made
        return made
    }
    @Published private(set) var selectedID: UUID?
    /// 現在播到哪一句。
    @Published private(set) var playingID: UUID?
    @Published private(set) var isPlaying = false
    @Published private(set) var canUndo = false
    /// 來源是 4K 才給選。
    @Published private(set) var has4K = false
    @Published var resolution: CaptionResolution = .hd1080
    @Published private(set) var burn: Burn = .none
    /// 字幕版存到照片。有完成頁那份輸出狀態就跟著寫過去（不是 idle 才寫：重燒時歸零，照片裡舊的那份還在）。
    @Published private(set) var burnPhoto: Photo = .idle {
        didSet { if burnPhoto != .idle { output?.captioned = burnPhoto } }
    }
    /// 原片存到照片。和完成頁共用：哪一邊存了，另一邊都顯示已存。
    @Published private(set) var originalPhoto: Photo = .idle {
        didSet { output?.original = originalPhoto }
    }
    /// 從完成頁打開時，完成頁那份輸出狀態。從字幕清單打開的是 nil。
    let output: OutputStatus?
    /// 存檔沒成功的訊息，存成功就消失。
    @Published var saveError: String?
    /// 沒辨識到的提示被使用者關掉了。
    @Published private var hidesProblem = false
    /// 畫面上閃一下的字。
    @Published private(set) var note: String?
    /// 整支平移了幾秒。nil 是沒在平移。
    @Published private(set) var shiftOffset: Double?
    /// 影片播不出來的訊息。重新載入成功就消失。
    @Published private(set) var playerProblem: String?
    @Published private(set) var isReloading = false
    /// 預覽畫布的大小（1080 那一級，轉正之後）。樣式頁拖字幕用它換算，和燒出來的比例一樣。還沒載入是 0。
    @Published private(set) var canvasSize: CGSize = .zero
    @Published private(set) var page: Page = .all
    /// 這一輪要確認的句子，確認了也留著，分段進度才算得出對到第幾句。下次打開或重新對字幕才重算。
    @Published private(set) var queueIDs: Set<UUID> = []
    /// 連選中的句子，照清單上的順序。只能往上下相鄰的黃句延伸。空的是沒在連選。
    @Published private(set) var picked: [UUID] = [] {
        // 連選不管從哪裡收掉，拖曳也跟著結束，清單才不會一直鎖著不能捲。
        didSet { if picked.isEmpty, dragAnchor != nil { dragAnchor = nil } }
    }
    /// 長按之後手指沒放、拖著選的起點。nil 是沒在拖。
    @Published private(set) var dragAnchor: UUID?
    /// 用燒錄鍵跳句子時加一，清單就算選的是同一句也捲過去。
    @Published private(set) var focusTick = 0
    /// 清單上要不要列出不燒的句子。改錯字時那些句子礙眼，預設收起來。
    @Published var showsHidden = false

    private let store = CaptionStore.shared
    private var video: CaptionVideo?
    private var limits = Limits(portrait: 12, landscape: 18)
    private var log: (String) -> Void = { _ in }

    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var noteTask: Task<Void, Never>?
    /// 每次重新對字幕換一張，晚到的進度不算數。
    private var recognizeTicket = 0

    private var undoStack: [Snapshot] = []
    private let undoLimit = 40
    /// 正在打字的那一句，連續打的字算一步撤銷。
    private var typingID: UUID?
    /// 游標在第幾個字元（UTF-16）。
    private var cursor = 0
    private var shiftBase: Snapshot?
    /// 這次拖曳已經提醒過「只能選黃的」，卡在同一個地方不要一直跳。
    private var dragBlocked = false

    /// 上一次改樣式的時間。連續拉滑桿、拖字幕算一步撤銷。
    private var styledAt: Date?
    /// 樣式頁開著：影片裡先不畫字幕，改由畫面上那一層畫。換播放器也要記得。
    private var captionsHidden = false

    private var dirty = false
    /// 開啟之後改過東西。離開前一定再寫一次。
    private var touched = false

    private var timeObserver: Any?
    private var watches = Set<AnyCancellable>()
    private var seeking = false
    private var scrubTarget: Double?
    /// 一次看一句時，播到這裡就停。
    private var stopTime: Double?
    private var burnFraction: Double = 0

    init(id: UUID, output: OutputStatus? = nil) {
        self.id = id
        self.output = output
        project = CaptionProject(id: id, isLandscape: false, duration: 0, clips: [])
        // 完成頁已經存過的，這裡直接算存過（init 裡不會觸發 didSet）。
        if let output {
            if output.original == .saved { originalPhoto = .saved }
            if output.captioned == .saved { burnPhoto = .saved }
        }
    }

    /// 燒好畫面的「完成」要直接回完成頁（研究 21 改善 3）。
    var returnsToDone: Bool { output != nil }

    // MARK: - 開和關

    /// 這句還要人看過。整句剪掉的不用。
    func needsLook(_ line: CaptionLine) -> Bool { line.blocksBurning && !cutIDs.contains(line.id) }
    /// 剪好的影片有多長（播放列用）。
    var playLength: Double { timeline.outputDuration }
    /// 還要確認的，照時間。
    var pending: [CaptionLine] { project.lines.filter { needsLook($0) } }
    /// 這一輪要對的句子，對過的也在裡面，照時間。
    var queue: [CaptionLine] {
        project.lines.filter { (queueIDs.contains($0.id) || needsLook($0)) && !cutIDs.contains($0.id) }
    }
    var selectedLine: CaptionLine? { project.lines.first { $0.id == selectedID } }
    /// 清單上列得出來的句子：不燒的收起來時就拿掉（跳句子、連選都照清單走，也跟著跳過）。
    var listed: [CaptionLine] { showsHidden ? project.lines : project.lines.filter { !$0.isHidden } }
    /// 不燒的句子有幾句。
    var hiddenCount: Int { project.lines.filter(\.isHidden).count }
    /// 會燒的句子有幾句（「更多」選單上面「N 句字幕」）。
    var shownCount: Int { project.lines.filter { !$0.isHidden && !cutIDs.contains($0.id) }.count }
    var isPicking: Bool { !picked.isEmpty }
    /// 手指還按著在拖選。這時候清單不捲動，上下滑是選句子。
    var isDragPicking: Bool { dragAnchor != nil }
    var isBurning: Bool {
        switch burn {
        case .running, .hot: return true
        default: return false
        }
    }
    /// 整支沒辨識到的原因。那些句子都看過了就不用再提醒。
    var recognitionProblem: String? {
        guard !hidesProblem, let raw = project.recognition?.problem,
              project.lines.contains(where: { $0.status == .unrecognized && !$0.isConfirmed }) else { return nil }
        return CaptionProblem(rawValue: raw)?.label(project.spokenLanguage)
    }
    /// 第一次對字幕，還沒有任何結果。
    var isFirstRecognition: Bool { project.recognition == nil && project.lines.isEmpty }
    var burnedURL: URL? { project.burnedFile.map { store.url($0, in: id) } }

    /// 畫面出現。重複呼叫沒有關係。
    func start(limits: Limits, log: @escaping (String) -> Void) {
        self.limits = limits
        self.log = log
        useAudioForPlayback()
        guard loadTask == nil else { return }
        loadTask = Task { await load() }
    }

    /// 失敗之後再試一次。
    func retry() {
        loadTask?.cancel()
        loadTask = Task { await load() }
    }

    /// 畫面消失：停播放器、寫檔、停掉還在跑的事。
    func teardown() {
        loadTask?.cancel()
        loadTask = nil
        recognizeTicket += 1
        picked = []
        endShift()
        if touched { saveNow(force: true, backup: true) }
        if isBurning { exporter.cancel() }
        burn = .none
        releasePlayer()
        playerProblem = nil
        isReloading = false
    }

    /// 離開前景可能直接被滑掉，先寫進檔案。
    func leaveForeground(toBackground: Bool) {
        if dirty || (toBackground && touched) { saveNow(force: true, backup: toBackground) }
        if toBackground { player.pause() }
    }

    /// 回到前景：停著的那一格可能在背景畫成黑的，重畫一次。
    func returnToForeground() {
        useAudioForPlayback()
        video?.refresh()
    }

    /// 要離開了。寫成功（或沒東西要寫）回 true。
    func finish(_ done: @escaping (Bool) -> Void) {
        player.pause()
        endShift()
        guard touched else {
            done(true)
            return
        }
        saveNow(force: true, backup: true, then: done)
    }

    private func load() async {
        phase = .loading
        do {
            var loaded = try await store.open(id)
            try Task.checkCancellation()
            var timeline: CaptionBridge.Timeline?
            if loaded.duration <= 0 {
                // 剛建好（或從備份救回來）的專案，長度和方向在這裡算。
                let measured = try await CaptionBridge.timeline(loaded)
                try Task.checkCancellation()
                loaded.duration = measured.total
                if let landscape = measured.isLandscape { loaded.isLandscape = landscape }
                timeline = measured
                project = loaded
                save()
            }
            project = loaded
            if isFirstRecognition {
                try await recognize(timeline)
            }
            try await openPlayer()
            freezeOrder()
            selectedID = selectedID ?? pending.first?.id
            phase = .ready
            if page == .one { open(.one) }
        } catch {
            guard !Task.isCancelled else { return }
            log("字幕校對打不開：\(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
        }
    }

    private func useAudioForPlayback() {
        // 相機會把音訊切成錄音，播放前切回來，聲音才會從喇叭出來。
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            log("校對音訊設定失敗：\(error.localizedDescription)")
        }
    }

    // MARK: - 對字幕

    /// keepsOnFailure：整支都沒聽到就丟錯、不換掉現有的字幕。fresh：錄完檢查聽過的也重新辨識。
    private func recognize(_ known: CaptionBridge.Timeline?, keepsOnFailure: Bool = false,
                           fresh: Bool = false) async throws {
        phase = .recognizing
        progress = 0
        guard await authorized() else { throw CaptionEditorError.notAuthorized }
        try Task.checkCancellation()
        recognizeTicket += 1
        let ticket = recognizeTicket
        // 切出去一下不要馬上斷掉。時間到系統會收回，斷掉的段落會標成沒辨識到。
        let background = BackgroundHold(name: "對字幕")  // i18n: 給系統看的名稱，除錯用
        defer { background.end() }

        let source = project
        let timeline: CaptionBridge.Timeline
        if let known {
            timeline = known
        } else {
            timeline = try await CaptionBridge.timeline(source)
        }
        try Task.checkCancellation()
        let maxChars = source.isLandscape ? limits.landscape : limits.portrait
        let result = try await CaptionBridge.build(
            source, timeline: timeline, maxChars: maxChars, fresh: fresh, log: log,
            progress: { @Sendable [weak self] value in
                Task { @MainActor [weak self] in
                    self?.recognitionMoved(value, ticket: ticket)
                }
            }
        )
        try Task.checkCancellation()
        if keepsOnFailure, CaptionBridge.heardNothing(result.lines, result.recognition) {
            throw CaptionEditorError.heardNothing
        }
        let isFirst = isFirstRecognition
        var next = project
        next.lines = LinePicture.carry(from: project.lines, to: CaptionEditing.cleaned(result.lines, duration: next.duration))
        next.recognition = result.recognition
        next.style = next.style.suited(.named(result.recognition.language))
        // 這次聽到的留著，錄完檢查還沒聽的那幾段就不用再聽一次。
        for (index, hearing) in result.hearings.enumerated() where next.clips.indices.contains(index) {
            if let hearing { next.clips[index].hearing = hearing }
        }
        hidesProblem = false
        commit(next)
        // 打開時的備份是空的，第一次對好就換上。重新對的不換，備份留著打開時的字。
        saveNow(force: true, backup: isFirst)
    }

    /// 記下這一輪要對哪幾句。有要對的就一次看一句，沒有就看全部。
    private func freezeOrder() {
        queueIDs = Set(pending.map(\.id))
        page = queueIDs.isEmpty ? .all : .one
        picked = []
    }

    /// 換頁。一次看一句的那頁自己把字幕畫大，影片裡的先不畫；打開就播選中的那句，它對過了就播下一句。
    func open(_ next: Page) {
        page = next
        hideCaptionsInVideo(next == .one)
        if next == .one {
            goToNextPending(after: selectedLine?.start ?? 0)
        } else {
            stopTime = nil
            player.pause()
        }
    }

    func hideRecognitionProblem() {
        hidesProblem = true
    }

    private func recognitionMoved(_ value: Double, ticket: Int) {
        guard ticket == recognizeTicket, value.isFinite else { return }
        progress = max(progress, min(1, value))
    }

    private func authorized() async -> Bool {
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

    /// 重新對一次，改過的字會被蓋掉（可以撤銷）。失敗或取消就維持原樣。
    func recognizeAgain() {
        guard phase == .ready, !isBurning, !isReloading else { return }
        player.pause()
        endShift()
        let before = Snapshot(lines: project.lines, style: project.style)
        loadTask?.cancel()
        loadTask = Task {
            do {
                try await recognize(nil, keepsOnFailure: !before.lines.isEmpty, fresh: true)
                push(before)
                freezeOrder()
                selectedID = pending.first?.id
            } catch {
                if !Task.isCancelled { show(error.localizedDescription) }
            }
            guard !Task.isCancelled else { return }
            phase = .ready
            if page == .one { open(.one) }
        }
    }

    /// 取消「重新對一次」。
    func cancelRecognizeAgain() {
        loadTask?.cancel()
        recognizeTicket += 1
        phase = .ready
    }

    // MARK: - 存檔

    private func save() {
        dirty = true
        touched = true
        saveNow()
    }

    /// 打字時不會停，所以固定隔一下寫一次，不是等停下來才寫。
    private func scheduleSave() {
        dirty = true
        touched = true
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func saveNow(force: Bool = false, deleting files: [String] = [], backup: Bool = false,
                         then: ((Bool) -> Void)? = nil) {
        saveTask?.cancel()
        saveTask = nil
        guard dirty || force else {
            then?(true)
            return
        }
        dirty = false
        store.save(project, deleting: files, backup: backup) { [weak self] error in
            if let error {
                self?.dirty = true
                self?.saveError = L("字幕沒存成功：\(error.localizedDescription)")
            } else if self?.saveError != nil {
                // 本來就沒有錯誤訊息就不要再設一次，設了整頁都會重算。
                self?.saveError = nil
            }
            then?(error == nil)
        }
    }

    // MARK: - 改句子

    /// 一次完整的修改：記一步撤銷、更新畫面、存檔。
    private func change(_ body: (inout CaptionProject) -> Void) {
        // 平移一律從開始時的句子算，中途改的字會被蓋掉，先把平移收尾。
        endShift()
        let before = Snapshot(lines: project.lines, style: project.style)
        var next = project
        body(&next)
        guard next.lines != before.lines || next.style != before.style else { return }
        typingID = nil
        styledAt = nil
        push(before)
        commit(next)
    }

    private func commit(_ changed: CaptionProject) {
        var next = changed
        next.lines = CaptionEditing.sorted(next.lines)
        next.updatedAt = Date()
        if next.burnedFile != nil, burnContentDiffers(next, project) {
            next.isBurnStale = true
        }
        // 後來才變黃的也算進這一輪。
        let wasYellow: [UUID] = pending.map(\.id)
        if !queueIDs.isSuperset(of: wasYellow) { queueIDs.formUnion(wasYellow) }
        project = next
        if !picked.isEmpty {
            let yellow = Set(pending.map(\.id))
            if picked.contains(where: { !yellow.contains($0) }) { picked = [] }
        }
        video?.update(lines: ExportPlan.captionLines(next), style: next.style)
        video?.setLook(CaptionBridge.lookSource(next))
        scheduleSave()
    }

    /// 燒出來會不會不一樣。只是按確認不算改過。
    private func burnContentDiffers(_ a: CaptionProject, _ b: CaptionProject) -> Bool {
        guard a.style == b.style else { return true }
        let first = a.withEmphasis(a.burnLines)
        let second = b.withEmphasis(b.burnLines)
        guard first.count == second.count else { return true }
        return zip(first, second).contains { left, right in
            left.text != right.text || left.start != right.start || left.end != right.end
                || left.emphasis != right.emphasis || left.picture != right.picture || left.pushIn != right.pushIn
        }
    }

    private func push(_ snapshot: Snapshot) {
        undoStack.append(snapshot)
        if undoStack.count > undoLimit { undoStack.removeFirst(undoStack.count - undoLimit) }
        canUndo = true
    }

    func undo() {
        guard shiftBase == nil, let last = undoStack.popLast() else { return }
        let waiting: Set<UUID> = Set(pending.map(\.id))
        canUndo = !undoStack.isEmpty
        typingID = nil
        styledAt = nil
        var next = project
        next.lines = last.lines
        next.style = last.style
        commit(next)
        if let selectedID, !next.lines.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
        guard page == .one else { return }
        if let back = pending.first(where: { !waiting.contains($0.id) }) {
            // 一次看一句時，回到剛剛按「對」的那一句。
            select(back.id)
        } else if selectedLine == nil {
            open(pending.isEmpty ? .all : .one)
        }
    }

    private func update(_ lineID: UUID, _ body: (inout CaptionLine) -> Void) {
        change { project in
            guard let index = project.lines.firstIndex(where: { $0.id == lineID }) else { return }
            body(&project.lines[index])
        }
    }

    /// 打字。連續改同一句算一步撤銷。
    func setText(_ text: String, of lineID: UUID) {
        guard let index = project.lines.firstIndex(where: { $0.id == lineID }),
              project.lines[index].text != text else { return }
        endShift()
        let before = Snapshot(lines: project.lines, style: project.style)
        if typingID != lineID {
            push(before)
            typingID = lineID
        }
        var next = project
        next.lines[index].text = text
        next.lines[index].clearDoubt()
        commit(next)
    }

    /// 在清單上直接改這句：停下來、停在這句上，影片上的字才會跟著打的字變。
    func showForEditing(_ lineID: UUID) {
        player.pause()
        guard let line = project.lines.first(where: { $0.id == lineID }) else { return }
        if selectedID != lineID {
            cursor = 0
            selectedID = lineID
        }
        typingID = nil
        guard !cutIDs.contains(lineID) else { return }
        let start: Double = timeline.outputTime(for: line.start)
        let end: Double = timeline.outputTime(for: line.end)
        if clock.time < start || clock.time >= end { seek(to: start) }
    }

    /// 開始打字，先停下來。
    func beganTyping(_ lineID: UUID) {
        player.pause()
        if selectedID != lineID { selectedID = lineID }
    }

    func endedTyping() {
        typingID = nil
    }

    /// 上一句收起來時會晚到，不是正在改的那句就不算。
    func moveCursor(_ utf16Offset: Int, in lineID: UUID) {
        guard selectedID == lineID else { return }
        cursor = utf16Offset
    }

    /// goesOn：確認完跳到下一句黃的。
    func confirm(_ lineID: UUID, goesOn: Bool = true) {
        let start = project.lines.first { $0.id == lineID }?.start ?? 0
        update(lineID) { $0.isConfirmed = true }
        if goesOn { goToNextPending(after: start) }
    }

    func confirmAll() {
        let ids = Set(pending.map(\.id))
        change { project in
            for index in project.lines.indices where ids.contains(project.lines[index].id) {
                project.lines[index].isConfirmed = true
            }
        }
    }

    /// 用稿子寫的、或用聽到的。選了就算確認。
    func choose(_ text: String, for lineID: UUID) {
        let start = project.lines.first { $0.id == lineID }?.start ?? 0
        update(lineID) { line in
            line.text = text
            line.isConfirmed = true
            line.clearDoubt()
        }
        goToNextPending(after: start)
    }

    private func goToNextPending(after start: Double) {
        let left = pending
        guard let next = left.first(where: { $0.start >= start }) ?? left.first else {
            // 都確認完了。
            selectedID = nil
            player.pause()
            return
        }
        select(next.id)
    }

    /// 左右滑、「還差 N 句」：跳到下一句（或上一句）黃的，到底就從頭（從尾）繞回來。
    func stepPending(forward: Bool) {
        let left = pending
        guard !left.isEmpty, !isPicking else { return }
        let order = listed
        var target: CaptionLine?
        if let selectedID, let here = order.firstIndex(where: { $0.id == selectedID }) {
            target = forward
                ? order[(here + 1)...].first(where: { needsLook($0) })
                : order[..<here].last(where: { needsLook($0) })
        }
        guard let next = target ?? (forward ? left.first : left.last) else { return }
        focusTick += 1
        select(next.id)
    }

    // MARK: - 連選

    /// 長按一句黃的開始連選。
    func startPicking(_ lineID: UUID) {
        guard phase == .ready, shiftBase == nil, !isBurning,
              pending.contains(where: { $0.id == lineID }) else { return }
        player.pause()
        typingID = nil
        picked = [lineID]
    }

    /// 連選中點一句：頭尾上下相鄰的黃句加進來；點頭或尾那句收掉一句。
    func togglePick(_ lineID: UUID) {
        guard let first = picked.first, let last = picked.last else { return }
        if lineID == first || lineID == last {
            if picked.count == 1 {
                picked = []
            } else if lineID == first {
                picked.removeFirst()
            } else {
                picked.removeLast()
            }
            return
        }
        let order = listed
        guard let top = order.firstIndex(where: { $0.id == first }),
              let bottom = order.firstIndex(where: { $0.id == last }),
              let at = order.firstIndex(where: { $0.id == lineID }) else { return }
        guard needsLook(order[at]) else {
            show(L("只能選黃的句子"))
            return
        }
        if at == top - 1 {
            picked.insert(lineID, at: 0)
        } else if at == bottom + 1 {
            picked.append(lineID)
        } else if !picked.contains(lineID) {
            show(L("只能接著選上下相鄰的句子"))
        }
    }

    func cancelPicking() {
        picked = []
    }

    /// 長按之後手指沒放：從這句開始拖著選。已經在連選就不重來，照舊用點的接。
    func beginDragPick(_ lineID: UUID) {
        guard !isPicking else { return }
        startPicking(lineID)
        guard picked == [lineID] else { return }
        dragBlocked = false
        dragAnchor = lineID
    }

    /// 手指拖到這一句：選起點到這句，往回拖就退掉。中間碰到不是黃的就停在它前面，和用點的一樣不能跳著選。
    func dragPick(to lineID: UUID) {
        guard let dragAnchor else { return }
        let order: [CaptionLine] = listed
        let canPick: [Bool] = order.map { needsLook($0) }
        guard let anchor = order.firstIndex(where: { $0.id == dragAnchor }),
              let current = order.firstIndex(where: { $0.id == lineID }),
              let span = CaptionDragSelect.span(anchor: anchor, current: current, canPick: canPick) else { return }
        let next: [UUID] = order[span.lower...span.upper].map(\.id)
        if next != picked { picked = next }
        if span.isBlocked, !dragBlocked { show(L("只能選黃的句子")) }
        dragBlocked = span.isBlocked
    }

    /// 手指放開。選到的留著，可以再用點的接，或按確認。
    func endDragPick() {
        dragBlocked = false
        if dragAnchor != nil { dragAnchor = nil }
    }

    /// 連選的一次確認，算一步撤銷。確認完跳到下一句黃的。
    func confirmPicked() {
        let ids = Set(picked)
        guard !ids.isEmpty else { return }
        let lastStart = project.lines.filter { ids.contains($0.id) }.map(\.start).max() ?? 0
        picked = []
        change { project in
            for index in project.lines.indices where ids.contains(project.lines[index].id) {
                project.lines[index].isConfirmed = true
            }
        }
        goToNextPending(after: lastStart)
    }

    /// 從游標的地方拆開。游標在頭尾、拆不開就回 false。
    func split(_ lineID: UUID) -> Bool {
        guard let line = project.lines.first(where: { $0.id == lineID }) else { return true }
        guard let (first, second) = CaptionEditing.split(line, atUTF16: cursor) else {
            show(L("把游標放在要拆開的地方"))
            return false
        }
        if queueIDs.contains(lineID) { queueIDs.insert(second.id) }
        change { project in
            guard let index = project.lines.firstIndex(where: { $0.id == lineID }) else { return }
            project.lines[index] = first
            project.lines.insert(second, at: index + 1)
        }
        cursor = 0
        return true
    }

    func canMerge(_ line: CaptionLine) -> Bool {
        !line.isHidden && CaptionEditing.next(after: line.id, in: project.lines) != nil
    }

    func mergeNext(_ lineID: UUID) {
        guard let line = project.lines.first(where: { $0.id == lineID }), !line.isHidden,
              let next = CaptionEditing.next(after: lineID, in: project.lines) else { return }
        change { project in
            project.lines.removeAll { $0.id == next.id }
            guard let index = project.lines.firstIndex(where: { $0.id == lineID }) else { return }
            project.lines[index] = CaptionEditing.merged(line, next, language: project.spokenLanguage)
        }
        cursor = 0
    }

    func toggleHidden(_ lineID: UUID) {
        guard let line = project.lines.first(where: { $0.id == lineID }) else { return }
        let wasPending = needsLook(line)
        change { project in
            project.lines = CaptionEditing.toggledHidden(lineID, in: project.lines, duration: project.duration)
        }
        // 不要的那句收掉就往下一句；拿回來的留在原地，可能還要改字。
        if wasPending, !line.isHidden { goToNextPending(after: line.start) }
    }

    func nudge(_ lineID: UUID, by delta: Double) {
        change { project in
            project.lines = CaptionEditing.nudge(lineID, by: delta, in: project.lines, duration: project.duration)
        }
        if let line = project.lines.first(where: { $0.id == lineID }), !cutIDs.contains(lineID) {
            seek(to: timeline.outputTime(for: line.start))
        }
    }

    func replaceAll(_ find: String, with replacement: String) {
        let result = CaptionEditing.replaceAll(find, with: replacement, in: project.lines)
        change { $0.lines = result.lines }
        show(result.count == 0 ? L("沒有找到") : L("換了 \(result.count) 處"))
    }

    /// 改樣式。一秒內接著改（拉滑桿、連拖幾下）算同一步撤銷，不然撤銷會被滑桿的每一格塞滿。
    func setStyle(_ style: CaptionStyle) {
        let now = Date()
        let continuing: Bool = styledAt.map { now.timeIntervalSince($0) < 1 } ?? false
        if continuing, shiftBase == nil {
            guard style != project.style else { return }
            var next = project
            next.style = style
            commit(next)
        } else {
            change { $0.style = style }
        }
        styledAt = now
    }

    /// 樣式頁開、關時叫。開著時影片裡不畫字幕，免得和畫面上可以拖的那一句重疊。
    func hideCaptionsInVideo(_ hidden: Bool) {
        captionsHidden = hidden
        video?.setCaptionsHidden(hidden)
    }

    /// 樣式頁拖曳用的那一句：現在播到的，沒有就用時間最近的一句，畫面上永遠有字可以拖。
    /// time 是播放器的時間。emphasis 是這句要放大的詞，沒有是 nil。
    func caption(near time: Double) -> (text: String, emphasis: String?)? {
        let lines: [CaptionLine] = shownLines
        let found: CaptionLine? = lines.first(where: { $0.start <= time && time < $0.end })
            ?? lines.min { distance($0, to: time) < distance($1, to: time) }
        guard let found else { return nil }
        return (found.text, project.emphasisWord(of: found))
    }

    /// 這句現在放大哪個詞（自動挑的或自己選的），沒有是 nil。校對頁那一句展開時用。
    func emphasisWord(of lineID: UUID) -> String? {
        guard let line = project.lines.first(where: { $0.id == lineID }) else { return nil }
        return project.emphasisWord(of: line)
    }

    /// 重點字放大：自己選這句放大哪個詞。word 是空字串就是這句不放大，nil 是回到自動挑。
    func setEmphasis(_ word: String?, of lineID: UUID) {
        update(lineID) { $0.emphasis = word }
    }

    private func distance(_ line: CaptionLine, to time: Double) -> Double {
        time < line.start ? line.start - time : max(0, time - line.end)
    }

    // MARK: - 整支平移

    func beginShift() {
        guard shiftBase == nil else { return }
        shiftBase = Snapshot(lines: project.lines, style: project.style)
        shiftOffset = 0
    }

    /// 都從一開始的位置算，來回按不會愈切愈短。
    func shift(by delta: Double) {
        guard let base = shiftBase, let offset = shiftOffset else { return }
        let next = ((offset + delta) * 10).rounded() / 10
        shiftOffset = next
        var changed = project
        changed.lines = next == 0
            ? base.lines
            : CaptionEditing.shifted(base.lines, by: next, duration: project.duration)
        commit(changed)
    }

    func endShift() {
        guard let base = shiftBase else { return }
        let gone = shiftedOutCount
        if shiftOffset != 0 { push(base) }
        shiftBase = nil
        shiftOffset = nil
        if gone > 0 { show(Self.shiftedOut(gone)) }
    }

    /// 平移之後整句跑到影片外面、看不到的有幾句。本來就看不到的不算。
    var shiftedOutCount: Int {
        guard let base = shiftBase, shiftOffset != 0 else { return 0 }
        let visible: Set<UUID> = Set(base.lines.filter { Self.isVisible($0) }.map(\.id))
        return project.lines.filter { visible.contains($0.id) && !Self.isVisible($0) }.count
    }

    static func shiftedOut(_ count: Int) -> String {
        L("有 \(count) 句移到影片外面")
    }

    /// 剩不到 0.05 秒等於看不到。
    private static func isVisible(_ line: CaptionLine) -> Bool {
        !line.isHidden && line.end - line.start >= 0.05
            && !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 播放

    /// 點一句：跳過去播。剪掉的那句影片裡沒有，只選起來、說一聲。
    func select(_ lineID: UUID) {
        guard let line = project.lines.first(where: { $0.id == lineID }) else { return }
        if selectedID != lineID { cursor = 0 }
        selectedID = lineID
        typingID = nil
        guard !cutIDs.contains(lineID) else {
            player.pause()
            show(L("這句剪掉了，影片裡聽不到"))
            return
        }
        seek(to: timeline.outputTime(for: line.start))
        // 多播一點點，最後一個字才不會被切掉。
        if page == .one { stopTime = timeline.outputTime(for: line.end) + 0.15 }
        player.play()
    }

    /// 再聽一次選中的這句。
    func replay() {
        if let selectedID { select(selectedID) }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            return
        }
        if page == .one {
            // 這句播完了就從頭再播一次，不會一路播到下一句。
            if stopTime != nil, clock.time < playLength - 0.1 { player.play() } else { replay() }
            return
        }
        if clock.time >= playLength - 0.1 { seek(to: 0) }
        player.play()
    }

    func pause() {
        player.pause()
    }

    func scrub(to time: Double) {
        stopTime = nil
        clock.time = time
        scrubTarget = time
        pumpSeek()
    }

    private func seek(to time: Double) {
        let target = min(max(0, time), max(0, playLength - 0.05))
        scrub(to: target)
    }

    /// 前一次跳完才跳下一次，拖拉時不會塞車，最後停的位置一定會到。
    /// 影片還沒準備好就先記著，準備好會再來一次；這時候硬跳有閃退的紀錄。
    private func pumpSeek() {
        guard !seeking, let target = scrubTarget, player.currentItem?.status == .readyToPlay else { return }
        scrubTarget = nil
        seeking = true
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.seeking = false
                self?.pumpSeek()
            }
        }
    }

    private func openPlayer() async throws {
        releasePlayer()
        // 播剪好的那一支：聽到的、看到的跟匯出的一樣。沒剪過就是原片。
        let video = CaptionBridge.makeFinishedVideo(project)
        try await video.prepare()
        let item: AVPlayerItem = try await video.playerItem()
        try Task.checkCancellation()
        video.update(lines: ExportPlan.captionLines(project), style: project.style)
        video.setCaptionsHidden(captionsHidden)
        self.video = video
        has4K = video.is4K
        if let size = try? video.pixelSize(.hd1080) { canvasSize = size }
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause
        watchPlayer()
        watchItem(item)
    }

    private func watchItem(_ item: AVPlayerItem) {
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.itemMoved(status)
                }
            }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self else { return }
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    self.playbackBroke(error)
                }
            }
            .store(in: &watches)
        // 系統的影音服務重開過，手上的播放器就不能再用了。
        NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.playbackBroke(nil)
                }
            }
            .store(in: &watches)
    }

    private func itemMoved(_ status: AVPlayerItem.Status) {
        switch status {
        case .readyToPlay: pumpSeek()
        case .failed: playbackBroke(player.currentItem?.error)
        default: break
        }
    }

    private func playbackBroke(_ error: Error?) {
        guard playerProblem == nil else { return }
        player.pause()
        playerProblem = L("影片播不出來")
        guard let error else {
            log("字幕預覽停了：影音服務重新啟動")
            return
        }
        let detail = error as NSError
        log("字幕預覽播不出來：\(detail.localizedDescription)（\(detail.domain) \(detail.code)）")
    }

    /// 換一個新的播放器重來，停在原本的位置。字幕不受影響。
    func reloadPlayer() {
        guard phase == .ready, !isBurning, !isReloading else { return }
        isReloading = true
        let time = clock.time
        loadTask?.cancel()
        loadTask = Task {
            do {
                useAudioForPlayback()
                // 監看都掛在舊的播放器上，先拆掉再換。
                releasePlayer()
                player = AVPlayer()
                // 先清掉，新的那支又壞掉時才記得到。
                playerProblem = nil
                try await openPlayer()
                isReloading = false
                scrub(to: time)
            } catch {
                guard !Task.isCancelled else { return }
                isReloading = false
                playerProblem = L("影片播不出來")
                log("字幕預覽重新載入失敗：\(error.localizedDescription)")
            }
        }
    }

    private func watchPlayer() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.isPlaying = status != .paused
                }
            }
            .store(in: &watches)
        let step = CMTime(value: 1, timescale: 10)
        timeObserver = player.addPeriodicTimeObserver(forInterval: step, queue: .main) { [weak self] time in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.ticked(time.seconds)
            }
        }
        exporter.$state
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                MainActor.assumeIsolated {
                    switch state {
                    case .idle: break
                    case .running(let fraction):
                        self.burnFraction = fraction
                        self.burnMoved()
                    case .done(let url): self.burnDone(url)
                    case .failed(let message): self.burnFailed(message)
                    case .cancelled: self.burnCancelled()
                    }
                }
            }
            .store(in: &watches)
        exporter.$isHot
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.burnMoved()
                }
            }
            .store(in: &watches)
    }

    private func ticked(_ seconds: Double) {
        guard seconds.isFinite, !seeking, scrubTarget == nil else { return }
        clock.time = seconds
        if let end = stopTime, seconds >= end {
            stopTime = nil
            player.pause()
        }
        let current = shownLines.first { $0.start <= seconds && seconds < $0.end }?.id
        if current != playingID { playingID = current }
    }

    private func releasePlayer() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        watches.removeAll()
        player.replaceCurrentItem(with: nil)
        video = nil
        seeking = false
        scrubTarget = nil
        isPlaying = false
    }

    // MARK: - 燒錄

    func startBurn() {
        guard phase == .ready, project.canBurn, !isBurning else { return }
        guard let video else {
            // 重新載入還沒好，或沒載入成功。
            show(L("影片還沒載入好"))
            return
        }
        player.pause()
        endShift()
        let wanted: CaptionResolution = has4K ? resolution : .hd1080
        burnFraction = 0
        burn = .running(0)
        burnPhoto = .idle
        saveNow()
        // 第十四輪：燒錄頁照舊，交給同一條匯出管線時套上剪一剪的剪法和聲音設定，整句被剪掉的句子不燒。
        // 沒有剪法、聲音沒開時，影片、句子、聲音都跟以前一模一樣。剪過的另外開一支，不跟預覽共用。
        let lines: [CaptionLine] = ExportPlan.captionLines(project)
        let source: CaptionVideo = project.activeCuts.isEmpty ? video : CaptionBridge.makeFinishedVideo(project)
        log("開始燒字幕 \(wanted.label)，\(lines.count) 句" + (project.activeCuts.isEmpty ? "" : "，套剪法"))
        exporter.start(video: source, lines: lines, style: project.style,
                       resolution: wanted, output: store.url(CaptionStore.newBurnedName(), in: id),
                       sound: project.sound, soundStage: ExportSound.stage(for: project, log: log))
    }

    /// 太燙，改成 1080p 從頭燒。
    func continueAt1080() {
        exporter.continueAt1080()
    }

    /// 太燙也照燒。
    func keepBurning() {
        exporter.keepGoing()
    }

    func cancelBurn() {
        exporter.cancel()
    }

    /// 關掉燒錄的畫面，回去校對。
    func dismissBurn() {
        guard !isBurning else { return }
        burn = .none
    }

    private func burnMoved() {
        guard isBurning, exporter.isBusy else { return }
        burn = exporter.isHot
            ? .hot(canLower: exporter.resolution == .uhd4K)
            : .running(min(1, max(0, burnFraction)))
    }

    private func burnDone(_ url: URL) {
        guard isBurning else { return }
        keepAwake()
        var name = url.lastPathComponent
        let home = store.url(name, in: id)
        if !FileManager.default.fileExists(atPath: home.path) {
            // 不在專案資料夾裡就搬進來。
            name = CaptionStore.newBurnedName()
            do {
                try FileManager.default.moveItem(at: url, to: store.url(name, in: id))
            } catch {
                burnFailed(error.localizedDescription)
                return
            }
        }
        let old = project.burnedFile
        var next = project
        next.burnedFile = name
        // 選 4K 但中途改 1080p 的話，以實際輸出的為準。
        next.burnedResolution = exporter.resolution
        next.isBurnStale = false
        next.updatedAt = Date()
        project = next
        touched = true
        burn = .finished
        log("字幕燒好了")
        // 新的記下來之後才刪舊的。
        let outdated: [String] = old.map { $0 == name ? [] : [$0] } ?? []
        saveNow(force: true, deleting: outdated)
        saveBurnedToPhotos()
    }

    private func burnFailed(_ message: String) {
        guard isBurning else { return }
        keepAwake()
        burn = .failed(message)
        log("燒字幕失敗：\(message)")
    }

    private func burnCancelled() {
        guard isBurning else { return }
        keepAwake()
        burn = .none
    }

    /// 整個 app 開著都不熄螢幕，燒錄那邊收尾時可能會關掉。
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = true
    }

    // MARK: - 存到照片

    func saveBurnedToPhotos() {
        guard let url = burnedURL, burnPhoto != .saving else { return }
        burnPhoto = .saving
        PhotoSaver.save(videoAt: url) { [weak self] result in
            guard let self else { return }
            MainActor.assumeIsolated {
                // 結果寫在底列的輸出狀態列和燒好畫面上，不再只閃一下。
                self.burnPhoto = PhotoStep(result)
                if self.burnPhoto == .saved { self.countPass() }
            }
        }
    }

    /// 這個專案的後製成品能不能帶出去。
    var allowsPass: Bool { PurchaseStore.shared.allows(project, script: "") }

    /// 後製成品帶出去了（字幕版存進照片、分享、存到「檔案」，或分享字幕檔），記一支額度。記過的不會多扣。
    func countPass() {
        PurchaseStore.shared.count(project)
    }

    /// 原片存到照片。多段的在這裡接起來，接好的只放暫存。
    /// 存過的不再存（完成頁存過的也算）。
    func saveOriginal() {
        guard originalPhoto != .saving, originalPhoto != .saved else { return }
        originalPhoto = .saving
        let source = self.project
        Task {
            let result = await Self.exportOriginal(source)
            originalPhoto = PhotoStep(result)
        }
    }

    /// 沒有照片權限，從「設定」回來之後讓人再按一次。
    func forgetDenied() {
        if originalPhoto == .denied { originalPhoto = .idle }
        if burnPhoto == .denied { burnPhoto = .idle }
    }

    /// 素材頁的付費頁按「這次先存原片」也走這裡。
    static func exportOriginal(_ project: CaptionProject) async -> Result<Void, Error> {
        let clips = CaptionBridge.originalClips(project)
        guard let first = clips.first else { return .failure(CaptionStoreError.videoMissing) }
        if clips.count == 1, first.start == nil, first.end == nil {
            return await savePhoto(first.url)
        }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("original-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: output) }
        do {
            try await VideoStitcher.stitch(clips, to: output)
        } catch {
            return .failure(error)
        }
        return await savePhoto(output)
    }

    private static func savePhoto(_ url: URL) async -> Result<Void, Error> {
        await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            PhotoSaver.save(videoAt: url) { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// 寫一份 SRT 到暫存，給分享用。
    func srtFile() throws -> URL {
        try SubtitleMaker.write(CaptionBridge.srt(project))
    }

    // MARK: - 提示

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

/// 連選拖曳選到哪幾句。只算清單上的第幾格，不碰畫面，測得到。
enum CaptionDragSelect {
    struct Span: Equatable {
        /// 選到的第一格和最後一格（清單由上到下，頭尾都算）。
        var lower: Int
        var upper: Int
        /// 中間卡到不能選的句子，沒選到手指那一句。
        var isBlocked: Bool
    }

    /// anchor：長按的那一格。current：手指現在在哪一格，超出清單就當成頭或尾。canPick：每一格能不能選（黃的才能）。
    /// 從起點往手指的方向一格一格接，碰到不能選的就停：連選等於一次確認，中間不能夾著沒選到的句子。
    /// 起點不在清單上或不能選回 nil。
    static func span(anchor: Int, current: Int, canPick: [Bool]) -> Span? {
        guard canPick.indices.contains(anchor), canPick[anchor] else { return nil }
        let target: Int = min(max(current, 0), canPick.count - 1)
        let step: Int = target >= anchor ? 1 : -1
        var reach: Int = anchor
        while reach != target, canPick[reach + step] {
            reach += step
        }
        return Span(lower: min(anchor, reach), upper: max(anchor, reach), isBlocked: reach != target)
    }
}

/// 向系統借一點背景時間。時間到或做完就還。
private final class BackgroundHold: @unchecked Sendable {
    private var token: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    init(name: String) {
        token = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.end()
            }
        }
    }

    @MainActor
    func end() {
        guard token != .invalid else { return }
        let finished = token
        token = .invalid
        UIApplication.shared.endBackgroundTask(finished)
    }
}
