import AVFoundation
import Combine
import SwiftUI
import UIKit

/// 剪一剪清單的一列。留著的句子、剪掉的一段、或被別的剪法整句剪掉的句子。
struct CutRow: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 留著的句子，右邊是剪刀。
        case line(CaptionLine)
        /// 剪掉的一段。lines 是這段剪掉的句子（重講、自己剪的那句，或整句落在裡面的），可能是空的。
        case cut(CaptionCut, lines: [CaptionLine])
        /// 整句被剪掉、但不屬於任何一條剪法（落在兩條相連的剪法中間）。只顯示，不能按。
        case gone(CaptionLine)
    }

    let id: UUID
    /// 時間碼（原時間）。
    let time: Double
    let kind: Kind
}

/// 剪一剪頁：讀專案、沒字幕先對字幕、一鍵剪、剪一句、救回、復原、存檔、播放原片。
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
    /// 試聽口頭禪，播過那一處就停。
    private var auditionTask: Task<Void, Never>?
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

    private var timeObserver: Any?
    private var watches = Set<AnyCancellable>()
    private var seeking = false
    private var scrubTarget: Double?

    struct Limits {
        var portrait: Int
        var landscape: Int
    }

    /// 點一句從它前面幾秒開始播，跟校對頁「點了從那句前 0.5 秒播」一樣。
    static let leadIn: Double = 0.5
    /// 試聽口頭禪：那一處講完再多播幾秒才停，聽得到後面接什麼。
    static let auditionTail: Double = 0.8

    init(id: UUID) {
        self.id = id
        project = CaptionProject(id: id, isLandscape: false, duration: 0, clips: [])
    }

    // MARK: - 給畫面的

    /// 有在剪的（有啟用的剪法）。畫面用它決定底列是「一鍵剪」還是「看成品／完成」。
    var hasCuts: Bool { !project.activeCuts.isEmpty }
    var summary: CutSummary { project.cutSummary }
    var timeline: EditTimeline { project.editTimeline }
    /// 找到的口頭禪（照現在的字幕找，每次重算）。
    var fillers: [FillerWords.Candidate] { project.fillers }

    /// 清單：句子和剪掉的段落照時間排。救回的剪法不列（那句變回留著的）。
    /// 漏講的句子（時間是猜的、沒有講）不列；沒有字的也不列。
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
        auditionTask?.cancel()
        fresh = nil
        isScanning = false
        recognizeTicket += 1
        if touched { saveNow(force: true, backup: true) }
        releasePlayer()
    }

    func leaveForeground(toBackground: Bool) {
        if dirty || (toBackground && touched) { saveNow(force: true, backup: toBackground) }
        if toBackground { player.pause() }
    }

    func returnToForeground() {
        useAudioForPlayback()
        video?.refresh()
    }

    /// 要離開了。寫成功（或沒東西要寫）回 true。
    func finish(_ done: @escaping (Bool) -> Void) {
        player.pause()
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
                let reason = result.recognition.problem.flatMap { CaptionProblem(rawValue: $0)?.label }
                noLinesReason = reason ?? "這次沒辨識到聲音"
                return
            }
            var next = project
            next.lines = LinePicture.carry(from: project.lines, to: CaptionEditing.cleaned(result.lines, duration: next.duration))
            next.recognition = result.recognition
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
                show("剪完太短，這次整支沒剪")
            } else if !hasCuts {
                show("沒有找到要剪的地方")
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
            show("剪完太短，這句先留著")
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

    /// 全部救回。
    func restoreAll() {
        guard !isScanning else { return }
        var next = project
        next.restoreAllCuts()
        apply(next.cuts)
    }

    // MARK: - 口頭禪

    /// 勾或不勾一處口頭禪。勾了是多一條自己剪的剪法，救回、復原跟剪一句一樣。
    /// 剪完太短、或會多吃到旁邊的字就不剪。
    func setFiller(_ candidate: FillerWords.Candidate, cut: Bool) {
        guard phase == .ready, !isScanning else { return }
        if cut, !FillerWords.isSafe(candidate, in: project.cuts, duration: project.duration) {
            show("這裡先不剪：剪了會太短，或吃到旁邊的字")
            return
        }
        apply(FillerWords.toggled(candidate, on: cut, in: project.cuts))
    }

    /// 一次勾好幾處，算一步（復原一次全部回來）。不安全的那幾處跳過。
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
        if skipped > 0 { show("有 \(skipped) 處先不剪：剪了會太短，或吃到旁邊的字") }
    }

    /// 試聽一處：從前面 0.5 秒播到講完再多一點就停。播的是原片，勾了也聽得到那一聲。
    func audition(_ candidate: FillerWords.Candidate) {
        guard phase == .ready else { return }
        play(from: candidate.start)
        let length: Double = Self.leadIn + max(0, candidate.end - candidate.start) + Self.auditionTail
        auditionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(length * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.player.pause()
        }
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
        auditionTask?.cancel()
        freshTask?.cancel()
        fresh = nil
        player.pause()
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
                show("補錄拿掉了")
            } catch {
                log("復原補錄後影片打不開：\(error.localizedDescription)")
                playerProblem = "影片播不出來"
            }
            isSwapping = false
        }
    }

    /// 一步：記下改之前的、換上新的、存檔。
    /// 剪過、但都是自己剪的：還沒用過一鍵剪。
    var canStillOneTap: Bool { !project.cuts.contains { $0.reason != .manual } }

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
        show("改好了")
    }

    /// 打開補錄畫面要的東西（原片的畫質、前後句、原片那一格畫面）。一處是連著漏掉的幾句。準備不好回空的。
    func patchTargets(for groups: [[CaptionLine]], look: PatchFlow.Look) async -> [PatchTarget] {
        guard phase == .ready, !isScanning, !isPreparingPatch else { return [] }
        isPreparingPatch = true
        defer { isPreparingPatch = false }
        player.pause()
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
        player.pause()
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
                    show("補好 \(made.snapshots.count) 處，有 \(takes.count - made.snapshots.count) 處沒加進去")
                } else if made.snapshots.count > 1 {
                    show("補好 \(made.snapshots.count) 處")
                } else {
                    show("補好了，插在 \(CutTime.position(time))")
                }
            } catch {
                log("補錄沒加進去：\(error.localizedDescription)")
                show("補錄沒加進去，再試一次")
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
                self?.saveError = "剪法沒存成功：\(error.localizedDescription)"
            } else if self?.saveError != nil {
                self?.saveError = nil
            }
            then?(error == nil)
        }
    }

    // MARK: - 播放（原片）

    /// 點一列：從那裡前 0.5 秒開始播。
    func play(from time: Double) {
        auditionTask?.cancel()
        seek(to: time - Self.leadIn)
        player.play()
    }

    func togglePlay() {
        auditionTask?.cancel()
        if isPlaying {
            player.pause()
            return
        }
        if clock.time >= project.duration - 0.1 { seek(to: 0) }
        player.play()
    }

    func pause() {
        auditionTask?.cancel()
        player.pause()
    }

    func scrub(to time: Double) {
        clock.time = time
        scrubTarget = time
        pumpSeek()
    }

    private func seek(to time: Double) {
        let target = min(max(0, time), max(0, project.duration - 0.05))
        scrub(to: target)
    }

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

    /// 播的是原片（不套剪法、不畫字幕）。
    private func openPlayer() async throws {
        releasePlayer()
        let video = CaptionBridge.makeVideo(project)
        try await video.prepare()
        let item: AVPlayerItem = try await video.playerItem()
        try Task.checkCancellation()
        self.video = video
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
                    switch status {
                    case .readyToPlay: self.pumpSeek()
                    case .failed: self.playbackBroke(self.player.currentItem?.error)
                    default: break
                    }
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
    }

    private func playbackBroke(_ error: Error?) {
        guard playerProblem == nil else { return }
        player.pause()
        playerProblem = "影片播不出來"
        log("剪一剪預覽播不出來：\(error?.localizedDescription ?? "影音服務重新啟動")")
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
    }

    private func ticked(_ seconds: Double) {
        guard seconds.isFinite, !seeking, scrubTarget == nil else { return }
        clock.time = seconds
        let current = project.lines.first { $0.start <= seconds && seconds < $0.end }?.id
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
