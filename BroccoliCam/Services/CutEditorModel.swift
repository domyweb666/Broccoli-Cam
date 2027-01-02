import AVFoundation
import Combine
import SwiftUI
import UIKit

/// 剪一剪清單的一列。留著的句子、剪掉的一段、被別的剪法整句剪掉的句子、或漏講的一處。
struct CutRow: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 留著的句子，右邊是剪刀。
        case line(CaptionLine)
        /// 剪掉的一段。lines 是這段剪掉的句子（重講、自己剪的那句，或整句落在裡面的），可能是空的。
        case cut(CaptionCut, lines: [CaptionLine])
        /// 整句被剪掉、但不屬於哪一條剪法（落在兩條相連的剪法中間）。
        case gone(CaptionLine)
        /// 漏講的一處（連著漏掉的幾句），可以補錄。
        case missing([CaptionLine])
    }

    let id: UUID
    /// 時間碼（原時間）。
    let time: Double
    let kind: Kind
}

/// 剪一剪頁：讀專案、沒字幕先對字幕、一鍵剪、剪一句、救回、復原、存檔、播放剪好的樣子。
/// 存檔和播放的做法照校對頁（CaptionEditorModel）。原片不動，改的只有專案裡的剪法。
@MainActor
final class CutEditorModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        /// 還沒有字幕，正在對。
        case recognizing
        case failed(String)
        case ready
    }

    let id: UUID
    @Published private(set) var player = AVPlayer()
    let clock = CaptionClock()

    @Published private(set) var phase: Phase = .loading
    /// 對字幕的進度 0–1。
    @Published private(set) var progress: Double = 0
    @Published private(set) var project: CaptionProject
    @Published private(set) var isPlaying = false
    @Published private(set) var canUndo = false
    /// 一鍵剪正在掃音量。
    @Published private(set) var isScanning = false
    /// 現在播到哪一句。
    @Published private(set) var playingID: UUID?
    /// 存檔沒成功的訊息，存成功就消失。
    @Published var saveError: String?
    /// 畫面上閃一下的字。
    @Published private(set) var note: String?
    /// 為什麼清單裡沒有句子（辨識完全不能用）。有句子是 nil。
    @Published private(set) var noLinesReason: String?
    /// 影片播不出來的訊息。
    @Published private(set) var playerProblem: String?
    /// 正在準備補錄畫面。
    @Published private(set) var isPreparingPatch = false
    /// 剛補錄進來的句子，清單裡展開、亮一下。平常是 nil。
    @Published private(set) var fresh: FreshPatch?

    private let store = CaptionStore.shared
    private var video: CaptionVideo?
    private var maxChars = Limits(portrait: 12, landscape: 18)
    private var log: (String) -> Void = { _ in }

    private var loadTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var noteTask: Task<Void, Never>?
    private var freshTask: Task<Void, Never>?
    /// 補錄畫面還蓋著。
    private var isPatchScreenUp = false
    private var recognizeTicket = 0

    /// 能復原的一步。
    private enum UndoStep {
        /// 改之前的整串剪法。一鍵剪、剪一句、救回、全部救回各算一步。
        case cuts([CaptionCut])
        /// 一次補錄（可能好幾處）。lines 是剛補好時的句子，用來認出之後改過的字。
        case patches([PatchSnapshot], lines: [CaptionLine])
    }

    private var undoStack: [UndoStep] = []
    /// 正在插補錄、或把補錄退掉：影片在換，這時候不能剪、不能復原。
    @Published private(set) var isSwapping = false
    private let undoLimit = 40
    /// 開啟之後改過東西。離開前一定再寫一次。
    private var touched = false
    private var dirty = false

    // 播放。時間一律用原時間（跟句子、剪法同一個基準），要跳的時候才換成播放器上的。
    private var timeObserver: Any?
    private var watches = Set<AnyCancellable>()
    private var itemWatches = Set<AnyCancellable>()
    /// 播放器裡這一份（或正在換上的那一份）套的是哪些剪法。
    private var mounted = EditTimeline(duration: 0)
    private var mountTask: Task<Void, Never>?
    /// 剪法改了，新的一份還在準備。
    private var isMounting = false
    /// 換好、跳好就接著播。
    private var resumes = false
    private var seeking = false
    /// 換了影片就加一，上一份還沒跳完的不算。
    private var seekTicket = 0
    private var scrubTarget: Double?
    /// 正在試聽，播到這裡（原時間）就停。
    private var auditionEnd: Double?

    struct Limits {
        var portrait: Int
        var landscape: Int
    }

    /// 點一句從它前面幾秒開始播，跟校對頁「點了從那句前 0.5 秒播」一樣。
    static let leadIn: Double = 0.5
    /// 試聽：那一處講完再多播幾秒才停，聽得到後面接什麼。
    static let auditionTail: Double = 0.8

    init(id: UUID) {
        self.id = id
        project = CaptionProject(id: id, isLandscape: false, duration: 0, clips: [])
    }

    // MARK: - 給畫面的

    /// 有在剪的（有啟用的剪法）。
    var hasCuts: Bool { !project.activeCuts.isEmpty }
    var summary: CutSummary { project.cutSummary }
    var timeline: EditTimeline { project.editTimeline }
    /// 找到的口頭禪（照現在的字幕找，每次重算）。
    var fillers: [FillerWords.Candidate] { project.fillers }

    /// 清單：句子、剪掉的段落、漏講的地方照時間排。救回的剪法不列（那句變回留著的）。
    /// 漏講的時間是猜的，前後順序照稿子，補錄也插在同一個地方（patchTime）；猜不出來的放最後。沒有字的不列。
    var rows: [CutRow] {
        let lines: [CaptionLine] = project.lines
            .filter { $0.status != .missing && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
        let removed: Set<UUID> = timeline.cutLineIDs(lines)
        let slack: Double = 1 / EditTimeline.timescale
        var claimed: Set<UUID> = []
        var result: [CutRow] = []
        for cut in project.activeCuts.sorted(by: { $0.start < $1.start }) {
            var attached: [CaptionLine] = []
            if let lineID = cut.lineID, let line = lines.first(where: { $0.id == lineID }), !claimed.contains(lineID) {
                attached.append(line)
                claimed.insert(lineID)
            }
            for line in lines where removed.contains(line.id) && !claimed.contains(line.id) {
                let span = line.speechSpan ?? EditTimeline.Span(start: line.start, end: line.start)
                if cut.start <= span.start + slack && span.end <= cut.end + slack {
                    attached.append(line)
                    claimed.insert(line.id)
                }
            }
            let time: Double = attached.first?.start ?? cut.start
            result.append(CutRow(id: cut.id, time: time, kind: .cut(cut, lines: attached)))
        }
        for line in lines where !claimed.contains(line.id) {
            let kind: CutRow.Kind = removed.contains(line.id) ? .gone(line) : .line(line)
            result.append(CutRow(id: line.id, time: line.start, kind: kind))
        }
        for group in project.missingGroups {
            guard let first = group.first else { continue }
            result.append(CutRow(id: first.id, time: first.start.isFinite ? first.start : .infinity, kind: .missing(group)))
        }
        // 同一秒的話剪掉的排前面（剪掉的段落多半在句子前面）。
        return result.enumerated().sorted { first, second in
            if first.element.time != second.element.time { return first.element.time < second.element.time }
            return first.offset < second.offset
        }.map(\.element)
    }

    // MARK: - 開和關

    /// 畫面出現。重複呼叫沒有關係。
    func start(limits: Limits, log: @escaping (String) -> Void) {
        maxChars = limits
        self.log = log
        useAudioForPlayback()
        guard loadTask == nil else { return }
        loadTask = Task { await load() }
    }

    func retry() {
        loadTask?.cancel()
        loadTask = Task { await load() }
    }

    /// 畫面消失：停播放器、停掃描、寫檔。
    func teardown() {
        loadTask?.cancel()
        loadTask = nil
        scanTask?.cancel()
        scanTask = nil
        freshTask?.cancel()
        fresh = nil
        isScanning = false
        recognizeTicket += 1
        if touched { saveNow(force: true, backup: true) }
        releasePlayer()
    }

    func leaveForeground(toBackground: Bool) {
        if dirty || (toBackground && touched) { saveNow(force: true, backup: toBackground) }
        if toBackground { pause() }
    }

    func returnToForeground() {
        useAudioForPlayback()
        video?.refresh()
    }

    /// 要離開了。寫成功（或沒東西要寫）回 true。
    func finish(_ done: @escaping (Bool) -> Void) {
        halt()
        scanTask?.cancel()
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
            var known: CaptionBridge.Timeline?
            if loaded.duration <= 0 {
                // 剛建好的專案，長度和方向在這裡算（跟校對頁一樣）。
                let measured = try await CaptionBridge.timeline(loaded)
                try Task.checkCancellation()
                loaded.duration = measured.total
                if let landscape = measured.isLandscape { loaded.isLandscape = landscape }
                known = measured
                project = loaded
                save()
            }
            project = loaded
            if project.recognition == nil && project.lines.isEmpty {
                // 剪一剪要句子。還沒有字幕就先對，跟「加字幕」走同一條路。
                await recognize(known)
                try Task.checkCancellation()
            }
            try await openPlayer()
            phase = .ready
        } catch {
            guard !Task.isCancelled else { return }
            log("剪一剪打不開：\(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
        }
    }

    private func useAudioForPlayback() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            log("剪一剪音訊設定失敗：\(error.localizedDescription)")
        }
    }

    // MARK: - 對字幕

    /// 對字幕。辨識完全不能用（沒權限、整支沒聽到、辨識出錯）時不存字幕，清單只放掃音量剪得到的，
    /// 並記下原因給畫面寫一行說明。之後到校對頁還是會重新對。
    private func recognize(_ known: CaptionBridge.Timeline?) async {
        phase = .recognizing
        progress = 0
        guard await authorized() else {
            noLinesReason = CaptionEditorError.notAuthorized.localizedDescription
            return
        }
        recognizeTicket += 1
        let ticket = recognizeTicket
        let source = project
        do {
            let timeline: CaptionBridge.Timeline
            if let known {
                timeline = known
            } else {
                timeline = try await CaptionBridge.timeline(source)
            }
            try Task.checkCancellation()
            let limit = source.isLandscape ? maxChars.landscape : maxChars.portrait
            let result = try await CaptionBridge.build(
                source, timeline: timeline, maxChars: limit, fresh: false, log: log,
                progress: { @Sendable [weak self] value in
                    Task { @MainActor [weak self] in
                        self?.recognitionMoved(value, ticket: ticket)
                    }
                }
            )
            try Task.checkCancellation()
            if CaptionBridge.heardNothing(result.lines, result.recognition) {
                let heardAs: SpokenLanguage = .named(result.recognition.language)
                let reason = result.recognition.problem.flatMap { CaptionProblem(rawValue: $0)?.label(heardAs) }
                noLinesReason = reason ?? L("這次沒辨識到聲音")
                return
            }
            var next = project
            next.lines = LinePicture.carry(from: project.lines, to: CaptionEditing.cleaned(result.lines, duration: next.duration))
            next.recognition = result.recognition
            next.style = next.style.suited(.named(result.recognition.language))
            for (index, hearing) in result.hearings.enumerated() where next.clips.indices.contains(index) {
                if let hearing { next.clips[index].hearing = hearing }
            }
            next.updatedAt = Date()
            project = next
            noLinesReason = nil
            // 第一次對好，備份也換上（跟校對頁一樣）。
            dirty = true
            touched = true
            saveNow(force: true, backup: true)
        } catch {
            guard !Task.isCancelled else { return }
            log("剪一剪對字幕失敗：\(error.localizedDescription)")
            noLinesReason = error.localizedDescription
        }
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

    // MARK: - 剪

    /// 一鍵剪：先掃音量（可以取消），掃不到就只靠字和錄影時量到的範圍剪。
    func oneTap() {
        guard phase == .ready, !isScanning else { return }
        isScanning = true
        let source = project
        scanTask = Task {
            let levels: SoundLevels?
            do {
                levels = try await SoundLevelScanner.scan(source)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    isScanning = false
                    return
                }
                log("一鍵剪掃音量失敗：\(error.localizedDescription)")
                levels = nil
            }
            guard !Task.isCancelled else {
                isScanning = false
                return
            }
            isScanning = false
            // 「一鍵剪」只在什麼都沒剪的時候出現，按了就是要剪：之前一鍵剪出來、又救回的那些不沿用
            // （沿用的話會照 AutoCut.applied 的規則維持救回，按了等於沒反應）。自己剪的照舊留著。
            var base = project
            base.cuts = base.cuts.filter { $0.reason == .manual }
            apply(base.oneTapCuts(levels: levels))
            if summary.isTooShort {
                show(L("剪完太短，這次整支沒剪"))
            } else if !hasCuts {
                show(L("沒有找到要剪的地方"))
            }
        }
    }

    /// 掃到一半不要了。
    func cancelOneTap() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    /// 剪刀鈕：剪掉這一句。剪完整支太短就不剪。
    func cut(_ line: CaptionLine) {
        guard phase == .ready, !isScanning, let made = project.manualCut(for: line) else { return }
        // 之前自己剪過、又救回的同一句，換成這一條，不留兩條。
        var next = project.cuts.filter { !($0.reason == .manual && $0.lineID == line.id && !$0.isEnabled) }
        next.append(made)
        guard !EditTimeline(duration: project.duration, cuts: next).isTooShort else {
            show(L("剪完太短，這句先留著"))
            return
        }
        apply(next.sorted { $0.start < $1.start })
    }

    /// 救回一條。
    func restore(_ cut: CaptionCut) {
        guard !isScanning else { return }
        var next = project
        guard next.setCut(cut.id, enabled: false) else { return }
        apply(next.cuts)
    }

    /// 救回一句：這句被好幾條相連的剪法一起剪掉，把碰得到它的都關掉。算一步。
    func restore(_ line: CaptionLine) {
        guard !isScanning else { return }
        let span = line.speechSpan ?? EditTimeline.Span(start: line.start, end: line.end)
        var next = project
        for cut in project.activeCuts where cut.start < span.end && span.start < cut.end {
            next.setCut(cut.id, enabled: false)
        }
        apply(next.cuts)
    }

    /// 全部救回。
    func restoreAll() {
        guard !isScanning else { return }
        var next = project
        next.restoreAllCuts()
        apply(next.cuts)
    }

    // MARK: - 口頭禪

    /// 還留在影片裡的那幾處。
    func keptFillers(_ found: [FillerWords.Candidate]) -> [FillerWords.Candidate] {
        let edited: EditTimeline = timeline
        return found.filter { FillerWords.state(of: $0, cuts: project.cuts, timeline: edited) == .kept }
    }

    /// 救回一處剪掉的口頭禪。
    func restoreFiller(_ candidate: FillerWords.Candidate) {
        guard phase == .ready, !isScanning else { return }
        apply(FillerWords.toggled(candidate, on: false, in: project.cuts))
    }

    /// 一次剪好幾處，算一步（復原一次全部回來）。勾了是多一條自己剪的剪法，救回、復原跟剪一句一樣。
    /// 剪完太短、或會多吃到旁邊的字的那幾處跳過。
    func cutFillers(_ candidates: [FillerWords.Candidate]) {
        guard phase == .ready, !isScanning else { return }
        var next: [CaptionCut] = project.cuts
        var skipped: Int = 0
        for candidate in candidates {
            if FillerWords.isSafe(candidate, in: next, duration: project.duration) {
                next = FillerWords.toggled(candidate, on: true, in: next)
            } else {
                skipped += 1
            }
        }
        apply(next)
        if skipped > 0 { show(L("有 \(skipped) 處先不剪：剪了會太短，或吃到旁邊的字")) }
    }

    /// 試聽一處：從前面 0.5 秒播到講完再多一點就停。那裡有剪掉的地方就先換上整支原片，剪了也聽得到。
    func audition(start: Double, end: Double) {
        guard phase == .ready, !isSwapping else { return }
        auditionEnd = nil
        let from: Double = max(0, start - Self.leadIn)
        let to: Double = min(project.duration - 0.1, end + Self.auditionTail)
        if mounted.removed.contains(where: { $0.start < to && from < $0.end }) || playerProblem != nil {
            mount([], at: from, playing: true)
        } else {
            seek(to: from)
            resume()
        }
        auditionEnd = to
    }

    /// 復原上一步。可以一直按到開啟這一頁的時候。
    func undo() {
        guard !isScanning, !isSwapping, let last = undoStack.popLast() else { return }
        canUndo = !undoStack.isEmpty
        switch last {
        case .cuts(let cuts): commit(cuts)
        case .patches(let snapshots, let lines): takeOut(snapshots, after: lines)
        }
    }

    /// 復原補錄：片段、句子、剪法回到補之前，重開播放器。存好了才收掉補錄的檔案。
    /// 剪法也回到補之前那一份，再往前的步驟可以接著復原。
    private func takeOut(_ snapshots: [PatchSnapshot], after lines: [CaptionLine]) {
        guard let first = snapshots.first else { return }
        isSwapping = true
        freshTask?.cancel()
        fresh = nil
        halt()
        var next: CaptionProject = project
        next.undoPatches(snapshots, after: lines)
        project = next
        dirty = true
        touched = true
        saveNow(force: true, backup: true) { saved in
            // 沒存成功的話檔案先留著，不然下次打開會找不到。
            guard saved else { return }
            for snapshot in snapshots { PatchFlow.discardFile(of: snapshot, unlessUsedBy: next) }
        }
        Task {
            do {
                try await openPlayer()
                seek(to: first.patch.time - Self.leadIn)
                show(L("補錄拿掉了"))
            } catch {
                log("復原補錄後影片打不開：\(error.localizedDescription)")
                playerProblem = L("影片播不出來")
            }
            isSwapping = false
        }
    }

    /// 剪過、但都是自己剪的：還沒用過一鍵剪。
    var canStillOneTap: Bool { !project.cuts.contains { $0.reason != .manual } }

    /// 一步：記下改之前的、換上新的、存檔。
    private func apply(_ cuts: [CaptionCut]) {
        guard cuts != project.cuts, !isSwapping else { return }
        if cuts.filter(\.isEnabled).count > project.activeCuts.count { AchievementStore.shared.record(.cut) }
        push(.cuts(project.cuts))
        commit(cuts)
    }

    private func push(_ step: UndoStep) {
        undoStack.append(step)
        if undoStack.count > undoLimit { undoStack.removeFirst(undoStack.count - undoLimit) }
        canUndo = true
    }

    private func commit(_ cuts: [CaptionCut]) {
        var next = project
        next.cuts = cuts
        next.updatedAt = Date()
        project = next
        save()
        followCuts()
    }

    // MARK: - 改字、補錄

    /// 改一句的字（長按「改字」）。改的是字幕，影片不動。
    func rename(_ lineID: UUID, to text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSwapping, !clean.isEmpty, let index = project.lines.firstIndex(where: { $0.id == lineID }),
              project.lines[index].text != clean else { return }
        var next = project
        next.lines[index].text = clean
        next.lines[index].clearDoubt()
        next.lines[index].isConfirmed = true
        if next.burnedFile != nil { next.isBurnStale = true }
        next.updatedAt = Date()
        project = next
        save()
        show(L("改好了"))
    }

    /// 打開補錄畫面要的東西（原片的畫質、前後句、原片那一格畫面）。一處是連著漏掉的幾句。準備不好回空的。
    func patchTargets(for groups: [[CaptionLine]], look: PatchFlow.Look) async -> [PatchTarget] {
        guard phase == .ready, !isScanning, !isPreparingPatch else { return [] }
        isPreparingPatch = true
        defer { isPreparingPatch = false }
        pause()
        let targets = await PatchFlow.targets(project: project, groups: groups.map { $0.map(\.id) }, look: look)
        isPatchScreenUp = !targets.isEmpty
        return targets
    }

    /// 補錄畫面關掉了：剛插進來的那句展開。還沒插好的，插好再展開。
    func patchClosed() {
        isPatchScreenUp = false
        if fresh?.stage == .folded { unfoldFresh() }
    }

    /// 剛補錄的那幾句先收著。補錄畫面還蓋著就等它關掉（最多 2 秒）；已經關了就等清單捲到那裡再展開。
    private func foldFresh(_ ids: Set<UUID>) {
        freshTask?.cancel()
        guard !ids.isEmpty else {
            fresh = nil
            return
        }
        fresh = FreshPatch(ids: ids, stage: .folded)
        let wait: Double = isPatchScreenUp ? FreshPatch.wait : 0.1
        freshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.unfoldFresh()
        }
    }

    /// 展開、亮一下，2.5 秒後淡掉。開了「減少動態效果」就直接出現，不亮。
    private func unfoldFresh() {
        guard var next = fresh else { return }
        freshTask?.cancel()
        let isPlain: Bool = UIAccessibility.isReduceMotionEnabled
        next.stage = isPlain ? .plain : .lit
        withAnimation(isPlain ? nil : .easeOut(duration: 0.35)) {
            fresh = next
        }
        freshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(FreshPatch.hold * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(isPlain ? nil : .easeOut(duration: 0.5)) {
                self.fresh = nil
            }
        }
    }

    /// 補錄好的一段插進影片：放進專案資料夾、切開那一段、後面的句子和剪法往後挪、重開播放器。
    /// 插的做法和完成頁同一套（PatchFlow.insert → CaptionProject.applyPatch）。
    /// 算一步，按復原就整次拿掉。
    func addPatches(_ takes: [PatchTake]) {
        guard phase == .ready, !isScanning, !isSwapping, takes.first?.target.projectID == id else { return }
        halt()
        isSwapping = true
        Task {
            do {
                let made = await PatchFlow.insert(takes: takes, into: project)
                guard let first = made.snapshots.first else { throw made.error ?? PatchFlow.PatchError.unreadable }
                let time: Double = first.patch.time
                push(.patches(made.snapshots, lines: made.project.lines))
                project = made.project
                foldFresh(made.project.patchedLineIDs(made.snapshots))
                dirty = true
                touched = true
                saveNow(force: true, backup: true)
                try await openPlayer()
                seek(to: time)
                for snapshot in made.snapshots {
                    AchievementStore.shared.record(.patch)
                    log("補錄插在 \(snapshot.patch.time) 秒，長 \(snapshot.patch.length) 秒")
                }
                if let error = made.error {
                    log("補錄有幾處沒加進去：\(error.localizedDescription)")
                    show(L("補好 \(made.snapshots.count) 處，有 \(takes.count - made.snapshots.count) 處沒加進去"))
                } else if made.snapshots.count > 1 {
                    show(L("補好 \(made.snapshots.count) 處"))
                } else {
                    show(L("補好了，插在 \(CutTime.position(time))"))
                }
            } catch {
                log("補錄沒加進去：\(error.localizedDescription)")
                show(L("補錄沒加進去，再試一次"))
            }
            isSwapping = false
        }
    }

    // MARK: - 存檔

    private func save() {
        dirty = true
        touched = true
        saveNow()
    }

    private func saveNow(force: Bool = false, backup: Bool = false, then: ((Bool) -> Void)? = nil) {
        guard dirty || force else {
            then?(true)
            return
        }
        dirty = false
        store.save(project, backup: backup) { [weak self] error in
            if let error {
                self?.dirty = true
                self?.saveError = L("剪法沒存成功：\(error.localizedDescription)")
            } else if self?.saveError != nil {
                self?.saveError = nil
            }
            then?(error == nil)
        }
    }

    // MARK: - 播放（剪好的樣子）

    /// 點一句：從它前 0.5 秒開始播。前面剪掉了就從剪好的樣子往前算，不會播到剪掉的。
    func play(from time: Double) {
        guard !isSwapping else { return }
        let edited: EditTimeline = timeline
        let target: Double = edited.sourceTime(for: max(0, edited.outputTime(for: time) - Self.leadIn))
        playEdited(from: target)
    }

    func togglePlay() {
        guard !isSwapping else { return }
        if isPlaying {
            pause()
            return
        }
        let edited: EditTimeline = timeline
        let isAtEnd: Bool = edited.outputTime(for: clock.time) >= edited.outputDuration - 0.1
        playEdited(from: isAtEnd ? 0 : clock.time)
    }

    func pause() {
        halt()
        guard auditionEnd != nil else { return }
        auditionEnd = nil
        followCuts()
    }

    func scrub(to time: Double) {
        if auditionEnd != nil { pause() }
        // 剪掉的地方停不住，落在接點後面。
        let target: Double = mounted.sourceTime(for: mounted.outputTime(for: time))
        clock.time = target
        scrubTarget = target
        pumpSeek()
    }

    private func seek(to time: Double) {
        scrub(to: min(max(0, time), max(0, project.duration - 0.05)))
    }

    private func playEdited(from time: Double) {
        auditionEnd = nil
        if mounted.removed != timeline.removed || playerProblem != nil {
            mount(project.activeCuts, at: time, playing: true)
        } else {
            if abs(time - clock.time) > 0.001 { seek(to: time) }
            resume()
        }
    }

    /// 停下來，換影片換到一半的也不接著播。
    private func halt() {
        resumes = false
        player.pause()
        if isPlaying { isPlaying = false }
    }

    /// 接著播。影片正在換、位置還沒跳到，就等好了再播，不會先漏出別的地方的聲音。
    private func resume() {
        resumes = true
        if !isPlaying { isPlaying = true }
        playWhenSettled()
    }

    private func playWhenSettled() {
        guard resumes, !isMounting, !seeking, scrubTarget == nil, player.currentItem?.status == .readyToPlay else { return }
        resumes = false
        player.play()
    }

    /// 剪法改了，播放器跟著換成新的樣子。本來在播的接著播；正好播到剛剪掉的地方，就從它後面接。
    private func followCuts() {
        let wasPlaying: Bool = isPlaying && auditionEnd == nil
        auditionEnd = nil
        if mounted.removed != timeline.removed {
            mount(project.activeCuts, at: clock.time, playing: wasPlaying)
        } else if !wasPlaying {
            halt()
        }
    }

    /// 換上套了這些剪法的影片，停在 time（原時間）。連著剪好幾刀，只換最後一次的。
    private func mount(_ cuts: [CaptionCut], at time: Double, playing: Bool) {
        mountTask?.cancel()
        halt()
        isMounting = true
        mounted = EditTimeline(duration: project.duration, cuts: cuts)
        seek(to: time)
        resumes = playing
        isPlaying = playing
        var wanted: CaptionProject = project
        wanted.cuts = cuts
        let next: CaptionVideo = CaptionBridge.makeEditedVideo(wanted)
        mountTask = Task { [weak self] in
            do {
                let item: AVPlayerItem = try await next.playerItem()
                try Task.checkCancellation()
                self?.install(next, item)
            } catch {
                guard !Task.isCancelled else { return }
                self?.isMounting = false
                self?.playbackBroke(error)
            }
        }
    }

    private func install(_ next: CaptionVideo, _ item: AVPlayerItem) {
        isMounting = false
        seekTicket += 1
        seeking = false
        playerProblem = nil
        video = next
        itemWatches.removeAll()
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause
        if timeObserver == nil { watchPlayer() }
        watchItem(item)
    }

    private func pumpSeek() {
        guard !isMounting, !seeking, let target = scrubTarget, let video,
              player.currentItem?.status == .readyToPlay else { return }
        scrubTarget = nil
        seeking = true
        let ticket: Int = seekTicket
        let seconds: Double = min(max(0, video.outputTime(for: target)), max(0, video.duration - 0.05))
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seekTicket == ticket else { return }
                self.seeking = false
                self.pumpSeek()
                self.playWhenSettled()
            }
        }
    }

    /// 從頭開播放器：播的是剪好的樣子，不畫字幕。
    private func openPlayer() async throws {
        releasePlayer()
        let timeline: EditTimeline = project.editTimeline
        let next: CaptionVideo = CaptionBridge.makeEditedVideo(project)
        let item: AVPlayerItem = try await next.playerItem()
        try Task.checkCancellation()
        mounted = timeline
        install(next, item)
    }

    private func watchItem(_ item: AVPlayerItem) {
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                MainActor.assumeIsolated {
                    switch status {
                    case .readyToPlay:
                        self.pumpSeek()
                        self.playWhenSettled()
                    case .failed: self.playbackBroke(self.player.currentItem?.error)
                    default: break
                    }
                }
            }
            .store(in: &itemWatches)
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self else { return }
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    self.playbackBroke(error)
                }
            }
            .store(in: &itemWatches)
    }

    private func playbackBroke(_ error: Error?) {
        halt()
        guard playerProblem == nil else { return }
        playerProblem = L("影片播不出來")
        log("剪一剪預覽播不出來：\(error?.localizedDescription ?? "影音服務重新啟動")")
    }

    private func watchPlayer() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                MainActor.assumeIsolated {
                    // 等著接著播的時候播放器是停的，畫面上還是算在播。
                    self.isPlaying = status != .paused || self.resumes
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
    }

    private func ticked(_ seconds: Double) {
        guard seconds.isFinite, !isMounting, !seeking, scrubTarget == nil, let video else { return }
        let now: Double = video.sourceTime(for: seconds)
        clock.time = now
        let current = project.lines.first { $0.status != .missing && $0.start <= now && now < $0.end }?.id
        if current != playingID { playingID = current }
        if let end = auditionEnd, now >= end { pause() }
    }

    private func releasePlayer() {
        mountTask?.cancel()
        halt()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        watches.removeAll()
        itemWatches.removeAll()
        player.replaceCurrentItem(with: nil)
        video = nil
        isMounting = false
        seekTicket += 1
        seeking = false
        scrubTarget = nil
        auditionEnd = nil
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
