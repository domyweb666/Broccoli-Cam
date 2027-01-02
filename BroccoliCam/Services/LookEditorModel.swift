import AVFoundation
import Combine
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 「畫面」頁清單的一列：成品裡還在的一句。
struct LookRow: Identifiable, Equatable {
    /// 時間已經換成成品時間，字也是剪完之後的字。
    let line: CaptionLine
    /// 這句中間有沒有推近。
    let isPushed: Bool

    var id: UUID { line.id }
    var middle: Double { (line.start + line.end) / 2 }
}

/// 「畫面」頁：讀專案、播成品、自動推近、開場大標題、人名條、每句的推近和配圖、復原、存檔。
/// 播放和存檔的做法照剪一剪頁（CutEditorModel），差在這裡播的是成品，時間一律是成品時間。
@MainActor
final class LookEditorModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case failed(String)
        case ready
    }

    /// 正在打字的欄位。同一欄連著打算一步復原。
    enum Field: Hashable {
        case title, name, role
    }

    let id: UUID
    let player = AVPlayer()
    let clock = CaptionClock()

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var project: CaptionProject
    /// 現在這支影片實際的推近、配圖、標題。
    @Published private(set) var plan = LookPlan()
    @Published private(set) var rows: [LookRow] = []
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var canUndo = false
    /// 現在播到哪一句。
    @Published private(set) var playingID: UUID?
    /// 正在量臉在哪裡。
    @Published private(set) var isFindingFace = false
    /// 正在放圖進來的句子。
    @Published private(set) var loadingPictures: Set<UUID> = []
    /// 剛按過「以後每支都這樣」，之後還沒改過。
    @Published private(set) var isRemembered = false
    /// 存檔沒成功的訊息，存成功就消失。
    @Published var saveError: String?
    /// 畫面上閃一下的字。
    @Published private(set) var note: String?
    /// 影片播不出來的訊息。
    @Published private(set) var playerProblem: String?

    private let store = CaptionStore.shared
    private var video: CaptionVideo?
    private var log: (String) -> Void = { _ in }

    private var loadTask: Task<Void, Never>?
    private var faceTask: Task<Void, Never>?
    private var lookTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var noteTask: Task<Void, Never>?
    private var pictureTasks: [UUID: Task<Void, Never>] = [:]

    /// 這一頁只改得到這兩樣，復原退回改之前的這一份。
    private struct Snapshot {
        let lines: [CaptionLine]
        let visuals: VisualSettings
    }

    private var undoStack: [Snapshot] = []
    private let undoLimit = 40
    private var typingField: Field?
    /// 開啟之後改過東西。離開前一定再寫一次。
    private var touched = false
    private var dirty = false

    private var timeObserver: Any?
    private var watches = Set<AnyCancellable>()
    private var seeking = false
    private var scrubTarget: Double?

    init(id: UUID) {
        self.id = id
        project = CaptionProject(id: id, isLandscape: false, duration: 0, clips: [])
    }

    // MARK: - 給畫面的

    /// 專案資料夾，配圖在裡面。
    var folder: URL { store.folder(id) }
    /// 有句子，只是全部被剪掉了。
    var isAllCut: Bool { rows.isEmpty && project.lines.contains { $0.status != .missing } }

    // MARK: - 開和關

    /// 畫面出現。重複呼叫沒有關係。
    func start(log: @escaping (String) -> Void) {
        self.log = log
        useAudioForPlayback()
        guard loadTask == nil else { return }
        loadTask = Task { await load() }
    }

    func retry() {
        loadTask?.cancel()
        loadTask = Task { await load() }
    }

    /// 畫面消失：停掉還在做的事、寫檔、放掉播放器。
    func teardown() {
        loadTask?.cancel()
        loadTask = nil
        faceTask?.cancel()
        faceTask = nil
        isFindingFace = false
        lookTask?.cancel()
        lookTask = nil
        for task in pictureTasks.values { task.cancel() }
        pictureTasks = [:]
        loadingPictures = []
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
            if loaded.duration <= 0 {
                // 剛建好的專案，長度和方向在這裡算（跟剪一剪頁一樣）。
                let measured = try await CaptionBridge.timeline(loaded)
                try Task.checkCancellation()
                loaded.duration = measured.total
                if let landscape = measured.isLandscape { loaded.isLandscape = landscape }
                project = loaded
                scheduleSave()
            }
            project = loaded
            try await openPlayer()
            replan()
            phase = .ready
            findFaceIfNeeded()
        } catch {
            guard !Task.isCancelled else { return }
            log("「畫面」打不開：\(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
        }
    }

    private func useAudioForPlayback() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            log("「畫面」音訊設定失敗：\(error.localizedDescription)")
        }
    }

    // MARK: - 整支的開關

    func setPushIn(_ on: Bool) {
        change { next in
            next.visuals.pushIn = on
        }
        findFaceIfNeeded()
    }

    func setOpener(_ on: Bool) {
        change { next in
            next.visuals.opener.isOn = on
            if on, next.visuals.opener.shown == nil {
                let captions: [String] = ExportPlan.captionLines(next).map(\.text)
                next.visuals.opener.text = CoverPick.defaultTitle(script: next.script, captions: captions)
            }
        }
        findFaceIfNeeded()
        if on, let span = plan.opener { reveal((span.start + span.end) / 2) }
    }

    func setNameTag(_ on: Bool) {
        change { next in
            next.visuals.nameTag.isOn = on
            guard on, next.visuals.nameTag.trimmedName.isEmpty else { return }
            // 「我的風格」記過名字就先帶進來。
            let saved: NameTag = LookPreset.load().nameTag
            next.visuals.nameTag.name = saved.name
            if next.visuals.nameTag.trimmedRole.isEmpty { next.visuals.nameTag.role = saved.role }
        }
        if on, let span = plan.nameTag { reveal((span.start + span.end) / 2) }
    }

    func typed(_ text: String, in field: Field) {
        change(typing: field) { next in
            switch field {
            case .title: next.visuals.opener.text = text
            case .name: next.visuals.nameTag.name = text
            case .role: next.visuals.nameTag.role = text
            }
        }
    }

    /// 換一欄、或收鍵盤：下一次打字另外算一步。
    func endTyping() {
        typingField = nil
    }

    /// 推近要對準臉、大標題要避開臉。還沒量過就在背景量，量好存起來；量不到就照預設的位置。
    private func findFaceIfNeeded() {
        guard phase == .ready, faceTask == nil, project.visuals.face == nil,
              project.visuals.pushIn || project.visuals.opener.isOn else { return }
        isFindingFace = true
        let source: CaptionProject = project
        faceTask = Task { [weak self] in
            let face: CGRect? = await FaceFinder.find(source)
            guard !Task.isCancelled, let self else { return }
            self.faceTask = nil
            self.isFindingFace = false
            guard let face, self.project.visuals.face == nil else { return }
            var next: CaptionProject = self.project
            next.visuals.face = face
            // 不是使用者改的，不算一步復原。
            self.commit(next)
        }
    }

    // MARK: - 一句的推近和配圖

    /// 換成跟現在相反的：有推近就不推，沒有就推。
    func togglePush(_ row: LookRow) {
        let wanted: Bool = !row.isPushed
        change { next in
            guard let index = next.lines.firstIndex(where: { $0.id == row.id }) else { return }
            next.lines[index].pushIn = wanted
        }
        reveal(row.middle)
    }

    /// 選好一張圖：在背景讀進來、縮小、寫進專案資料夾，寫成功才放到句子上。
    func setPicture(_ item: PhotosPickerItem, for lineID: UUID) {
        guard phase == .ready, !loadingPictures.contains(lineID) else { return }
        loadingPictures.insert(lineID)
        let folder: URL = self.folder
        pictureTasks[lineID] = Task { [weak self] in
            var file: String?
            var problem = L("這張圖讀不到，換一張試試")
            do {
                if let data = try await item.loadTransferable(type: Data.self) {
                    file = try await Task.detached(priority: .userInitiated) {
                        try LookPictureFile.save(data, in: folder)
                    }.value
                }
            } catch LookPictureError.unreadable {
                // 用上面那句。
            } catch {
                problem = L("圖沒有放成功：\(error.localizedDescription)")
            }
            // 頁面關掉了就算了，沒用到的檔專案打開時會收掉。
            guard !Task.isCancelled, let self else { return }
            self.loadingPictures.remove(lineID)
            self.pictureTasks[lineID] = nil
            guard let file else {
                self.show(problem)
                return
            }
            self.change { next in
                guard let index = next.lines.firstIndex(where: { $0.id == lineID }) else { return }
                // 換一張的時候，原本的放法留著。
                next.lines[index].picture = LinePicture(file: file, layout: next.lines[index].picture?.layout ?? .full)
            }
            if let row = self.rows.first(where: { $0.id == lineID }) { self.reveal(row.middle) }
        }
    }

    func setLayout(_ layout: LinePicture.Layout, for row: LookRow) {
        change { next in
            guard let index = next.lines.firstIndex(where: { $0.id == row.id }) else { return }
            next.lines[index].picture?.layout = layout
        }
        reveal(row.middle)
    }

    /// 只是不放了，檔案還在，復原拿得回來。
    func removePicture(for row: LookRow) {
        change { next in
            guard let index = next.lines.firstIndex(where: { $0.id == row.id }) else { return }
            next.lines[index].picture = nil
        }
        reveal(row.middle)
    }

    // MARK: - 以後每支都這樣

    func remember(in settings: SettingsStore) {
        var preset = LookPreset.load()
        preset.pushIn = project.visuals.pushIn
        preset.opener = project.visuals.opener.isOn
        preset.nameTag = project.visuals.nameTag
        preset.save()
        if settings.captionStyle != project.style { settings.captionStyle = project.style }
        isRemembered = true
        show(L("記住了"))
    }

    // MARK: - 改、復原

    /// 一次修改：記一步復原、換上新的、更新影片、存檔。沒有變就什麼都不做。
    private func change(typing field: Field? = nil, _ body: (inout CaptionProject) -> Void) {
        guard phase == .ready else { return }
        var next: CaptionProject = project
        body(&next)
        guard next.lines != project.lines || next.visuals != project.visuals else { return }
        if field == nil || field != typingField {
            undoStack.append(Snapshot(lines: project.lines, visuals: project.visuals))
            if undoStack.count > undoLimit { undoStack.removeFirst(undoStack.count - undoLimit) }
            canUndo = true
        }
        typingField = field
        isRemembered = false
        commit(next, isTyping: field != nil)
    }

    /// 復原上一步。可以一直按到開啟這一頁的時候。
    func undo() {
        guard let last = undoStack.popLast() else { return }
        canUndo = !undoStack.isEmpty
        typingField = nil
        isRemembered = false
        var next: CaptionProject = project
        next.lines = last.lines
        next.visuals = last.visuals
        // 臉是量出來的，不是使用者改的，留著。
        if next.visuals.face == nil { next.visuals.face = project.visuals.face }
        commit(next)
    }

    private func commit(_ changed: CaptionProject, isTyping: Bool = false) {
        var next: CaptionProject = changed
        next.updatedAt = Date()
        if next.burnedFile != nil { next.isBurnStale = true }
        project = next
        lookTask?.cancel()
        lookTask = nil
        if isTyping {
            // 大標題每個字都要重畫，停手一下再換。
            lookTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                self?.applyLook()
            }
        } else {
            applyLook()
        }
        scheduleSave()
    }

    /// 影片換上現在的「畫面」，停著的那一格也會重畫。
    private func applyLook() {
        video?.setLook(CaptionBridge.lookSource(project))
        replan()
    }

    /// 計畫照影片實際的接點算（分段錄、補錄的接點只有影片知道），影片還沒準備好就照專案算。
    private func replan() {
        let made: LookPlan
        let timeline: EditTimeline
        if let video, let media = try? video.media() {
            made = video.lookPlan(media)
            timeline = media.timeline
        } else {
            made = project.lookPlan
            timeline = project.editTimeline
        }
        plan = made
        // 講話的地方剪掉了、只剩一點空白的句子不列；配了圖的還是列，才拿得掉。
        let gone: Set<UUID> = project.cutLineIDs
        let lines: [CaptionLine] = project.lines.filter { line in
            guard line.status != .missing, line.end > line.start else { return false }
            if line.picture != nil { return true }
            return !gone.contains(line.id) && !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        rows = timeline.lines(lines).sorted { $0.start < $1.start }.map { line in
            LookRow(line: line, isPushed: made.isPushed(start: line.start, end: line.end))
        }
    }

    // MARK: - 存檔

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

    private func saveNow(force: Bool = false, backup: Bool = false, then: ((Bool) -> Void)? = nil) {
        saveTask?.cancel()
        saveTask = nil
        guard dirty || force else {
            then?(true)
            return
        }
        dirty = false
        store.save(project, backup: backup) { [weak self] error in
            if let error {
                self?.dirty = true
                self?.saveError = L("「畫面」沒存成功：\(error.localizedDescription)")
            } else if self?.saveError != nil {
                self?.saveError = nil
            }
            then?(error == nil)
        }
    }

    // MARK: - 播放（成品）

    /// 點一句：跳到那一句。在播就從那句開頭接著播；停著就停在那句中間，看得到這句的樣子。
    func jump(to row: LookRow) {
        seek(to: isPlaying ? row.line.start : row.middle)
    }

    /// 剛改的地方給人看。在播的時候不打斷。
    private func reveal(_ time: Double) {
        guard !isPlaying else { return }
        seek(to: time)
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            return
        }
        if clock.time >= duration - 0.1 { seek(to: 0) }
        player.play()
    }

    func pause() {
        player.pause()
    }

    func scrub(to time: Double) {
        clock.time = time
        scrubTarget = time
        pumpSeek()
    }

    private func seek(to time: Double) {
        scrub(to: min(max(0, time), max(0, duration - 0.05)))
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

    /// 播的是成品：剪好的那支，加上推近、配圖、標題；要燒字幕的也疊上字幕（規則跟完成頁的預覽一樣）。
    private func openPlayer() async throws {
        releasePlayer()
        playerProblem = nil
        let video = CaptionBridge.makeFinishedVideo(project)
        try await video.prepare()
        let lines: [CaptionLine] = ExportPlan.burnsCaptions(project) ? ExportPlan.captionLines(project) : []
        video.update(lines: lines, style: project.style)
        let item: AVPlayerItem = try await video.playerItem()
        try Task.checkCancellation()
        self.video = video
        duration = video.duration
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
        playerProblem = L("影片播不出來")
        log("「畫面」預覽播不出來：\(error?.localizedDescription ?? "影音服務重新啟動")")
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
        let current: UUID? = rows.last { $0.line.start <= seconds && seconds < $0.line.end }?.id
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
        UIAccessibility.post(notification: .announcement, argument: text)
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.note = nil
        }
    }
}

// MARK: - 配圖的檔案

enum LookPictureError: LocalizedError {
    case unreadable

    var errorDescription: String? { L("這張圖讀不到。") }
}

/// 把選來的圖存成專案裡的配圖。任何執行緒都能叫。
enum LookPictureFile {
    /// 長邊最多這麼多像素，4K 成品也夠清楚。
    static let longest = 3000

    /// 縮小、照拍攝方向轉正、存成 JPEG，回檔名。寫一半失敗不會留下壞檔。
    static func save(_ data: Data, in folder: URL) throws -> String {
        let reading: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longest
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, reading as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw LookPictureError.unreadable
        }
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString,
                                                            1, nil) else {
            throw LookPictureError.unreadable
        }
        let quality: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(target, image, quality as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw LookPictureError.unreadable }
        let name: String = LinePicture.newFileName()
        try (output as Data).write(to: folder.appendingPathComponent(name), options: .atomic)
        return name
    }
}

/// 清單上的小縮圖，讀過的留著。檔名不會重複用，圖換了檔名就不同。
enum LookThumbnails {
    private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 80
        return cache
    }()

    /// 檔案不見了或讀不懂回 nil。
    static func image(at url: URL) async -> UIImage? {
        if let kept = cache.object(forKey: url as NSURL) { return kept }
        let made: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 180
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
        if let made { cache.setObject(made, forKey: url as NSURL) }
        return made
    }
}
