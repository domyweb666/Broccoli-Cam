import SwiftUI
import AVKit
import AVFoundation

/// 錄影完成：影片鋪滿整頁，上面返回、重新錄影、匯出，下面播放列、一鍵整理和四顆工具鍵（剪輯、聲音、字幕、畫面）。
/// 匯出的幾種存法在「匯出」半頁，錄完檢查在右邊那顆提醒鍵。重錄、確認框、存照片的判斷照第十四輪以前的完成頁，一條都沒改。
struct VideoReviewView: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    let video: RecordedVideo
    /// 錄完的檢查。
    @ObservedObject var checker: TakeChecker
    /// 這個檔檢查時聽到的字。
    var hearing: (String) -> TakeHearing?
    /// 對字幕時聽到的字，交回去存。
    var onHeard: (TakeHearing, String) -> Void
    /// 這一頁關掉之後要重錄哪一個檔。
    var onRetake: (String) -> Void
    /// 存到照片成功（原片或成品）。
    var onSaved: () -> Void
    /// 使用者不要這一支了。檔案由外面收進最近丟掉，這裡不刪。
    var onDiscard: () -> Void
    /// 丟掉接成這一支的各段（只有接好的影片會叫）。
    var onDiscardAll: () -> Void

    @StateObject private var finish: FinishModel
    /// 交給校對頁的輸出狀態：校對頁、燒好畫面存了原片，這一頁也算存了；燒好按「完成」直接回這一頁。
    @StateObject private var output = OutputStatus()

    init(video: RecordedVideo, checker: TakeChecker,
         hearing: @escaping (String) -> TakeHearing? = { _ in nil },
         onHeard: @escaping (TakeHearing, String) -> Void = { _, _ in },
         onRetake: @escaping (String) -> Void = { _ in },
         onSaved: @escaping () -> Void = {},
         onDiscard: @escaping () -> Void = {},
         onDiscardAll: @escaping () -> Void = {}) {
        self.video = video
        _checker = ObservedObject(wrappedValue: checker)
        self.hearing = hearing
        self.onHeard = onHeard
        self.onRetake = onRetake
        self.onSaved = onSaved
        self.onDiscard = onDiscard
        self.onDiscardAll = onDiscardAll
        _finish = StateObject(wrappedValue: FinishModel(video: video))
    }

    private enum SaveState: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    /// 原片存到照片（「只存原片」，以前的「儲存到照片」）。
    @State private var saveState: SaveState = .idle
    /// 成品匯出、存進照片了。
    @State private var exportSaved = false
    @State private var confirmDiscard = false
    @State private var showNotice = false
    @State private var subtitleState: SubtitleState = .idle
    @State private var sharedSubtitle: SharedFile?
    /// 完成頁開過了。被校對頁蓋住再回來時，不要重跳提示、也不要自己播。
    @State private var didStart = false
    /// 正在建字幕專案（字幕、剪輯）。
    @State private var isMakingProject = false
    /// 正在建的那份是要開剪一剪的（轉圈畫在「剪輯」那顆）。
    @State private var isMakingCut = false
    @State private var captionProblem: String?
    @State private var captionTicket: CaptionTicket?
    /// 剪一剪要打開的專案。
    @State private var cutTicket: CaptionTicket?
    /// 「畫面」頁要打開的專案。
    @State private var lookTicket: CaptionTicket?
    /// 正在準備「畫面」頁：建專案、第一次要先聽講了什麼。
    @State private var isMakingLook = false
    /// 最近一次打開的專案。
    @State private var openedProject: UUID?
    @State private var sendsAudioOut = false
    /// 正在聽檢查出來的那一處。
    @State private var playback: TakePlayback?
    /// 在播放視窗按了重錄，等視窗關掉。
    @State private var retakeFile: String?
    /// 字幕檔做好的時候播放視窗還開著，等它關掉再分享。
    @State private var waitingSubtitle: SharedFile?
    /// 正在開的存檔視窗。
    @State private var exportFile: ExportFile?
    /// 給存檔視窗取了好認檔名的那一份，視窗關掉要收掉。onDismiss 時 exportFile 已經是 nil 了，另外記。
    @State private var exportPrepared: URL?
    @State private var exportState: ExportState = .idle
    /// 聲音面板（F3）。
    @State private var showsSound = false
    /// 匯出頁。
    @State private var exportTicket: ExportModel.Ticket?
    /// 匯出頁按了「再錄一支」，等它關掉再關這一頁。
    @State private var againAfterExport = false
    /// 要了字幕但還有句子沒確認，按匯出時先問。
    @State private var askBlockedCaptions = false
    /// 整理後又自己改過，按復原先問。
    @State private var askUndoTidy = false
    /// 一鍵整理的說明半頁。
    @State private var showsTidy = false
    /// 收工結算卡的半頁。
    @State private var showsSummary = false
    /// 錄完檢查的半頁。
    @State private var showsCheck = false
    /// 匯出半頁：要存成哪一種。
    @State private var showsExport = false
    /// 正在補錄的那一處或幾處（補錄畫面）。
    @State private var patchJob: PatchJob?
    /// 免費額度和買了沒。
    @ObservedObject private var pass = PurchaseStore.shared
    /// 付費頁開著，記著是為了做哪一件事跳出來的。
    @State private var paywall: PassRequest?
    /// 付費頁關掉之後要接著做的事。直接關掉是 nil。
    @State private var afterPaywall: AfterPaywall?
    /// 從付費頁按了「這次先存原片」：結果用畫面中間那句話說，匯出半頁這時候關著。
    @State private var tellsOriginal = false

    /// 第一支影片的操作提示。
    @ObservedObject private var tips = FinishTips.shared

    /// 要把後製成品帶出去的動作。
    private enum PassAction {
        case export(captions: Bool)
        case subtitles
    }

    private struct PassRequest: Identifiable {
        let id = UUID()
        let action: PassAction
    }

    private enum AfterPaywall {
        case unlocked(PassAction)
        case original
    }

    /// 存到「檔案」。和存到照片分開算：存到檔案不算「已儲存」，各段照樣留著。
    private enum ExportState: Equatable {
        case idle
        case preparing
        case exported
        case failed(String)
    }

    private enum SubtitleState: Equatable {
        case idle
        case working
        case done(String)
        case failed(String)
    }

    /// 從素材頁打開的專案：不是剛錄好的，沒有重錄、丟掉、「上次沒存」這些事，關掉就回素材頁。
    private var isFromMaterials: Bool { video.projectID != nil }

    /// 原片或成品存進照片了。以前只有「儲存到照片」一種，判斷重錄、確認框都看這個。
    private var isSaved: Bool { saveState == .saved || exportSaved || video.isInPhotos }

    // body 拆成幾層（畫面、提示、彈出頁），串太長編譯器會算不完。
    var body: some View {
        covers
            .sheet(item: $sharedSubtitle) { file in
                ShareSheet(items: [file.url])
                    .onAppear {
                        // 字幕檔：分享選單打開了才算帶出去。
                        if let project = file.project { pass.count(project) }
                    }
            }
            .sheet(item: $paywall, onDismiss: paywallClosed) { request in
                PaywallView(onUnlocked: { afterPaywall = .unlocked(request.action) },
                            onOriginal: { afterPaywall = .original })
            }
            .sheet(item: $exportFile, onDismiss: exportClosed) { file in
                FileExportPicker(url: file.url) { done in
                    if done {
                        exportState = .exported
                        camera.log("已存到檔案")
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $playback, onDismiss: playbackClosed) { item in
                TakePlaybackView(playback: item, retakeTitle: retakeTitle,
                                 onRetake: { retakeFile = item.file })
            }
            .sheet(isPresented: $showsSound) {
                SoundPanel(finish: finish, work: finish.sound) { next in
                    updateSound(next)
                }
            }
            .statusBarHidden(true)
    }

    private var lookCover: some View {
        prompts
            .fullScreenCover(item: $lookTicket, onDismiss: captionClosed) { ticket in
                LookEditorView(projectID: ticket.id)
            }
    }

    private var covers: some View {
        lookCover
            .fullScreenCover(item: $captionTicket, onDismiss: captionClosed) { ticket in
                CaptionEditorView(projectID: ticket.id, output: output)
            }
            .fullScreenCover(item: $cutTicket, onDismiss: captionClosed) { ticket in
                CutEditorView(projectID: ticket.id)
            }
            .fullScreenCover(item: $patchJob, onDismiss: patchClosed) { job in
                PatchRecorderView(targets: job.targets) { takes in
                    finish.usePatches(takes)
                }
            }
            .fullScreenCover(item: $exportTicket, onDismiss: exportPageClosed) { ticket in
                ExportView(ticket: ticket,
                           onSaved: {
                               exportSaved = true
                               tips.finishAll()
                               onSaved()
                           },
                           onOriginalSaved: {
                               saveState = .saved
                               onSaved()
                           },
                           onAgain: { againAfterExport = true })
            }
    }

    private var prompts: some View {
        screen
            .alert(discardTitle,
                   isPresented: $confirmDiscard) {
                discardButtons
            }
            .alert("錄影有狀況", isPresented: $showNotice) {
                Button("好") {}
            } message: {
                Text(video.notice ?? "")
            }
            .alert(blockedTitle, isPresented: $askBlockedCaptions) {
                Button("去確認") {
                    showsExport = false
                    addCaptions()
                }
                Button("不加字幕匯出") { beginExport(captions: false) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不確認的話，這次匯出不會加字幕。")
            }
            .alert("退回整理之前？", isPresented: $askUndoTidy) {
                Button("退回", role: .destructive) { finish.undoTidy() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("整理之後改過的剪輯和聲音也會一起退掉。")
            }
            .onAppear(perform: appeared)
            .onDisappear {
                finish.pause()
            }
            .onChange(of: output.original) { _, step in
                // 校對頁、燒好畫面存的原片，跟這裡按「只存原片」一樣算。
                guard step == .saved, saveState != .saved else { return }
                saveState = .saved
                onSaved()
            }
    }

    private var discardTitle: String {
        // 存到檔案的是複本，這裡丟掉不影響那一份，但照片裡還沒有。
        let exported = exportState == .exported
        if video.isStitched {
            return exported ? L("這支已存到「檔案」，還沒存到照片") : L("這支影片還沒儲存")
        }
        return exported ? L("這支已存到「檔案」，還沒存到照片。確定要丟掉重錄？") : L("這支影片還沒儲存，確定要丟掉重錄？")
    }

    @ViewBuilder
    private var discardButtons: some View {
        if video.isStitched {
            // 各段都還留著，回去只重錄想改的那一段。
            Button("回去重錄其中一段") {
                finish.dropPresetProject()
                onDiscard()
                close()
            }
            Button("全部丟掉重來", role: .destructive) {
                finish.dropPresetProject()
                onDiscard()
                onDiscardAll()
                close()
            }
        } else {
            Button("丟掉並重錄", role: .destructive) {
                finish.dropPresetProject()
                onDiscard()
                close()
            }
        }
        Button("取消", role: .cancel) {}
    }

    // MARK: - 版面

    /// 半頁開著時，中間閃一下的那句話要在它上面。
    private var screen: some View {
        stage
            .halfSheet(isPresented: $showsTidy, title: L("一鍵整理")) {
                FinishTidySheet(sendsAudioOut: showsNetworkLine) {
                    showsTidy = false
                    startTidy()
                }
            }
            .halfSheet(isPresented: $showsSummary, title: L("這支收工了")) {
                WrapUpCard(takes: WrapUp.takeCount(video), project: finish.project, sound: finish.sound)
            }
            .halfSheet(isPresented: $showsCheck, title: L("錄完檢查")) { checkSheet }
            .halfSheet(isPresented: $showsExport, title: L("匯出")) { exportSheet }
            .overlay(alignment: .center) {
                noteBubble
            }
    }

    private var stage: some View {
        ZStack {
            FullVideo(isLandscape: video.isLandscape) {
                CutPlayerSurface(player: finish.player)
            }
            .contentShape(Rectangle())
            .onTapGesture { finish.togglePlay() }
            // 旁白用播放列那顆。
            .accessibilityHidden(true)
            .ignoresSafeArea()
            VideoShade()
                .ignoresSafeArea()
            VStack(spacing: 0) {
                topRow
                if tip == .export {
                    TipBubble(text: FinishTip.export.text, arrow: .trailing, pointsUp: true) { tips.finish(.export) }
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                }
                Spacer(minLength: 0)
                player
                panel
                    .padding(.top, 8)
                    // 不寫的話跟上面的空白對半分，面板裡的說明還有位置就先捲起來了。
                    .layoutPriority(1)
            }
        }
    }

    private var topRow: some View {
        // 沒存就返回：影片和做到一半的都留著，主畫面的「上次沒存」打開會回到這一頁。
        VideoTopRow(backLabel: isFromMaterials ? L("回素材頁") : L("回上一頁，影片會自己存好"),
                    isBackDisabled: isListLocked || saveState == .saving || exportState == .preparing,
                    onBack: close) {
            if !isFromMaterials { retakeButton }
            PillKey(L("匯出"), icon: "square.and.arrow.up", isOn: showsWrapUp || finish.hasWork) { openExport() }
        }
    }

    private var retakeButton: some View {
        IconKey(icon: isSaved ? "video" : .redo,
                label: isSaved ? L("再錄一支") : (video.isStitched ? L("回去修改") : L("重新錄影"))) {
            if isSaved {
                // 存好的那支接成它的各段，由外面在這一頁關掉時刪（onSaved 已經記下來了）；
                // 這裡再叫 onDiscardAll 會把它們收進最近丟掉。單支影片和分段沒關係，不動。
                close()
            } else {
                confirmDiscard = true
            }
        }
        // 正在複製到照片、或正在連進字幕專案、整理，這時候丟掉會兩頭空。
        .disabled(saveState == .saving || isMakingProject || isMakingLook || finish.isTidying || finish.isBusy
            || finish.isPatching)
    }

    /// 提醒鍵和播放列。
    private var player: some View {
        let entries: [TakeCheckEntry] = checkEntries
        let summary = TakeCheckSummary(entries, unscripted: unscriptedCount(entries))
        let left: [TakeCheckSummary.Row] = summary.rows.filter {
            $0.issue.kind != .missing || finish.patchInfo(for: $0.issue.script) == nil
        }
        return VStack(spacing: 12) {
            if !entries.isEmpty {
                FinishCheckKey(summary: summary, left: left, action: openCheck)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 14)
            }
            FinishTransport(model: finish, clock: finish.clock, cuts: finish.previewCuts,
                            patches: patchSpans, dots: missingDots(left), onDot: openCheck)
        }
    }

    private var patchSpans: [ClosedRange<Double>] {
        let length: Double = finish.previewLength
        return finish.patchMarks.map { ($0.lowerBound * length)...($0.upperBound * length) }
    }

    /// 進度條上的黃點：還沒補的漏講。
    private func missingDots(_ rows: [TakeCheckSummary.Row]) -> [PlayerDot] {
        let missing: [TakeCheckSummary.Row] = rows.filter { $0.issue.kind == .missing }
        return missing.enumerated().compactMap { index, row -> PlayerDot? in
            guard let time = finish.previewTime(file: row.entry.url.lastPathComponent, fileTime: row.issue.time)
            else { return nil }
            return PlayerDot(id: index, time: time, label: L("看漏講的第 \(index + 1) 句"))
        }
    }

    private func openCheck() {
        finish.pause()
        showsCheck = true
    }

    private func openExport() {
        if showsWrapUp { tips.finish(.export) }
        finish.pause()
        showsExport = true
    }

    /// 現在要出哪一個提示。素材頁打開的是以前的影片，不出。
    private var tip: FinishTip? {
        guard !isFromMaterials else { return nil }
        return tips.current(isTidied: showsWrapUp, isBusy: isListLocked)
    }

    /// 一鍵整理做完了。按復原就回到還沒整理。
    private var showsWrapUp: Bool { finish.tidy == .done && finish.project != nil }

    /// 整理前後的長度。沒剪、沒補錄是 nil。
    private var lengths: (before: Double, after: Double)? {
        guard let project = finish.project, ExportPlan.hasCuts(project) || ExportPlan.hasPatch(project) else { return nil }
        let summary = project.cutSummary
        // 補錄過的話專案比原片長，前面寫原片的長度。
        let original: Double = finish.originalLength > 0 ? finish.originalLength : summary.original
        return (original, summary.result)
    }

    private func problemText(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.yellow)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// 什麼加工都沒有：匯出就是原片。
    private var isFresh: Bool { !finish.hasWork }

    @ViewBuilder
    private var noteBubble: some View {
        if let note = finish.note {
            Text(note)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.black.opacity(0.8), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                .padding(.horizontal, 24)
                .allowsHitTesting(false)
        }
    }

    // MARK: - 這段檢查

    /// 接好的看各段，單支就看自己。沒有檢查的不列：全部都沒有是沒開，只有幾段沒有是那幾段沒有稿子。
    private var checkEntries: [TakeCheckEntry] {
        // 檢查的是剛錄好的那一支，素材頁打開的不列。
        guard !isFromMaterials else { return [] }
        guard video.isStitched else {
            guard let check = checker.checks[video.url.lastPathComponent] else { return [] }
            return [TakeCheckEntry(title: nil, url: video.url, check: check)]
        }
        return video.takes.enumerated().compactMap { index, file -> TakeCheckEntry? in
            guard let check = checker.checks[file] else { return nil }
            return TakeCheckEntry(title: L("第 \(index + 1) 段"), url: TakeStore.shared.url(file), check: check)
        }
    }

    private func unscriptedCount(_ entries: [TakeCheckEntry]) -> Int {
        video.isStitched ? max(0, video.takes.count - entries.count) : 0
    }

    /// 錄完檢查的半頁。補錄完回來還開著，看得到「補好了」。
    private var checkSheet: some View {
        let entries: [TakeCheckEntry] = checkEntries
        return VStack(spacing: 12) {
            if finish.isPatching {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("正在準備…")
                        .font(.footnote)
                }
            }
            if let problem = finish.problem {
                problemText(problem)
            }
            TakeCheckCard(entries: entries, sendsAudioOut: checker.sendsAudioOut,
                          unscripted: unscriptedCount(entries),
                          onOpen: { entry, time in
                              guard playback == nil, captionTicket == nil, cutTicket == nil, exportTicket == nil,
                                    lookTicket == nil, patchJob == nil, !isMakingProject, !isMakingLook,
                                    !finish.isTidying, !finish.isPatching else { return }
                              finish.pause()
                              playback = TakePlayback(url: entry.url, title: entry.title, issues: entry.issues,
                                                      time: time)
                          },
                          onPatch: { row in startPatches([row]) },
                          onPatchAll: { rows in startPatches(rows) },
                          patched: { issue in finish.patchInfo(for: issue.script) },
                          onUndoPatch: { finish.undoPatch() },
                          patchLocked: isListLocked || exportTicket != nil)
        }
    }

    /// 補錄：找到那句漏講（沒有專案就照「字幕」「剪輯」的方式建；沒字幕先對），打開補錄畫面。
    /// 用這段之後插在前後兩句中間，回到這一頁，預覽、剪輯、聲音、字幕、匯出都用插好的版本。
    /// 好幾處就錄一支、照順序唸完，自動分段再一起插。分段要聽一遍，這段時間錄完檢查先讓開。
    private func startPatches(_ rows: [TakeCheckSummary.Row]) {
        guard patchJob == nil, playback == nil, captionTicket == nil, cutTicket == nil, lookTicket == nil,
              exportTicket == nil, !isListLocked else { return }
        let sources = self.sources
        let camera = self.camera
        let checker = self.checker
        let look = PatchFlow.Look(mirrored: settings.mirrorOutput, look: settings.look,
                                  lookEnabled: settings.lookEnabled, stabilization: settings.stabilization)
        let wanted: [FinishModel.PatchWanted] = rows.map { row in
            FinishModel.PatchWanted(script: row.issue.script, file: row.entry.url.lastPathComponent,
                                    fileTime: row.issue.time)
        }
        Task { @MainActor in
            let targets = await finish.preparePatches(
                wanted, look: look,
                sources: sources.parts, whole: sources.whole, style: settings.captionStyle,
                limits: FinishModel.Limits(portrait: Int(settings.captionCharsPortrait),
                                           landscape: Int(settings.captionCharsLandscape)),
                hold: { held in checker.hold(.captions, held) },
                log: { [weak camera] message in camera?.log(message) })
            guard !targets.isEmpty else { return }
            // 補錄時字會跟著聲音走，也要用語音辨識，檢查先讓開。
            checker.hold(.captions, true)
            patchJob = PatchJob(targets: targets)
        }
    }

    /// 補錄畫面關掉了。
    private func patchClosed() {
        finish.patchClosed()
        if captionTicket == nil, cutTicket == nil, !isMakingProject, !isMakingLook {
            checker.hold(.captions, false)
        }
    }

    /// 存到照片之後各段就要收掉了，正在做別的事也不能丟，都不給重錄。
    private var retakeTitle: String? {
        switch saveState {
        case .saving, .saved: return nil
        case .idle, .failed: break
        }
        guard !exportSaved, !isMakingProject, !isMakingLook, !finish.isTidying, subtitleState != .working else { return nil }
        return video.isStitched ? L("重錄這段") : L("重新錄影")
    }

    private func playbackClosed() {
        guard let file = retakeFile else {
            if let waiting = waitingSubtitle {
                waitingSubtitle = nil
                sharedSubtitle = waiting
            }
            return
        }
        retakeFile = nil
        waitingSubtitle = nil
        guard video.isStitched else {
            // 單支丟了就沒了，照樣先問。
            confirmDiscard = true
            return
        }
        // 丟掉的只是接好的這支，各段都還在，重錄完再接一次。
        finish.dropPresetProject()
        onDiscard()
        onRetake(file)
        close()
    }

    // MARK: - 面板

    /// 正在建專案、整理、存設定、對字幕檔的時候，先不給按。
    private var isListLocked: Bool {
        isMakingProject || isMakingLook || finish.isBusy || finish.isTidying || finish.isPatching
            || subtitleState == .working
    }

    private var panel: some View {
        FinishPanel(tidy: finish.tidy, lengths: lengths, show: finish.tidyShow,
                    cut: cutValue, sound: soundValue, soundWork: finish.sound,
                    captions: captionValue, look: lookValue,
                    isLocked: isListLocked, sendsAudioOut: showsNetworkLine, hasNotes: hasPanelNotes,
                    onTidy: {
                        finish.pause()
                        showsTidy = true
                    },
                    onCancelTidy: { finish.cancelTidy() },
                    onUndoTidy: {
                        if finish.changedSinceTidy {
                            askUndoTidy = true
                        } else {
                            finish.undoTidy()
                        }
                    },
                    onSummary: { showsSummary = true },
                    onCut: openCut,
                    onSound: {
                        // 面板只蓋下半頁，預覽照樣播（F3）。
                        showsSound = true
                    },
                    onCaptions: addCaptions,
                    onLook: openLook) {
            panelNotes
        }
    }

    private var cutValue: FinishToolValue {
        if isMakingProject && isMakingCut { return FinishToolValue(text: L("正在準備…"), mark: .working) }
        guard let project = finish.project, ExportPlan.hasCuts(project) else {
            return FinishToolValue(text: L("還沒剪"), mark: .todo)
        }
        let summary = project.cutSummary
        return FinishToolValue(text: L("剪掉 \(summary.count) 處・少 \(CutTime.length(summary.removed))"), mark: .done)
    }

    private var soundValue: FinishToolValue {
        let isOn: Bool = finish.project?.sound.isOn ?? false
        return FinishToolValue(text: isOn ? L("已優化") : L("原音"), mark: isOn ? .done : .todo)
    }

    /// 沿用以前「加字幕」「加字幕（還有 N 句）」「改字幕」的判斷，換成工具鍵的寫法。
    /// 整句被剪掉的句子不算在「還有 N 句」裡（它們不擋匯出）。
    private var captionValue: FinishToolValue {
        if isMakingProject && !isMakingCut { return FinishToolValue(text: L("正在準備…"), mark: .working) }
        guard let project = finish.project, project.wantsCaptions, !project.lines.isEmpty else {
            return FinishToolValue(text: L("還沒做"), mark: .todo)
        }
        let pending = ExportPlan.pendingCount(project)
        if pending > 0 { return FinishToolValue(text: L("還有 \(pending) 句沒確認"), mark: .count(pending)) }
        return FinishToolValue(text: L("已校對 \(ExportPlan.captionLines(project).count) 句"), mark: .done)
    }

    /// 「推近 5 處・配圖 2 張・大標題・人名條」，沒做的不寫。
    private var lookValue: FinishToolValue {
        if isMakingLook {
            // 還沒有句子的要先聽一遍，會等比較久，說清楚在做什麼。
            let isListening: Bool = finish.project?.lines.isEmpty ?? true
            return FinishToolValue(text: isListening ? L("正在準備，先聽你講了什麼…") : L("正在準備…"), mark: .working)
        }
        guard let project = finish.project, finish.hasLook else {
            return FinishToolValue(text: L("還沒加"), mark: .todo)
        }
        let plan: LookPlan = finish.lookPlan
        var parts: [String] = []
        if project.clips.count > 1, project.visuals.pushIn {
            // 分段錄、補錄過的接點要打開影片才知道，這裡算出來的會少，不寫幾處。
            parts.append(L("推近"))
        } else if !plan.pushes.isEmpty {
            parts.append(L("推近 \(plan.pushes.count) 處"))
        }
        if !plan.pictures.isEmpty { parts.append(L("配圖 \(plan.pictures.count) 張")) }
        if plan.opener != nil { parts.append(L("大標題")) }
        if plan.nameTag != nil { parts.append(L("人名條")) }
        guard !parts.isEmpty else { return FinishToolValue(text: L("還沒加"), mark: .todo) }
        return FinishToolValue(text: parts.joined(separator: L("・")), mark: .done)
    }

    /// 一鍵整理沒聽到講什麼：說清楚只剪了空白，給一顆能處理的鈕。
    @ViewBuilder
    private var tidyGapNote: some View {
        if finish.tidy == .done, let gap = finish.tidyGap {
            VStack(spacing: 0) {
                problemText(gap == .notAuthorized
                            ? L("沒有語音辨識的權限，這次只剪了空白和停頓，重講的句子沒剪。")
                            : L("這次沒聽到你講什麼，只剪了空白和停頓，重講的句子沒剪。"))
                if gap == .notAuthorized {
                    CaptionTextButton(title: L("前往設定")) {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                } else {
                    CaptionTextButton(title: L("再試一次"), action: startTidy)
                        .disabled(isListLocked)
                }
            }
        }
    }

    /// 還沒有句子才寫。已經有句子（改字幕、還有 N 句）時打開的是做好的那份，不會再送聲音出去。
    private var showsNetworkLine: Bool {
        sendsAudioOut && (finish.project?.lines.isEmpty ?? true)
    }

    private var saveProblem: String? {
        guard case .failed(let message) = saveState else { return nil }
        return message
    }

    private var hasPanelNotes: Bool {
        tip == .tidy || saveProblem != nil || captionProblem != nil || finish.problem != nil
            || (finish.tidy == .done && finish.tidyGap != nil)
    }

    /// 面板最上面：提示和要處理的問題。
    @ViewBuilder
    private var panelNotes: some View {
        if let saveProblem {
            problemText(saveProblem)
        }
        tidyGapNote
        if let captionProblem {
            problemText(captionProblem)
        }
        if let problem = finish.problem {
            problemText(problem)
        }
        if tip == .tidy {
            TipBubble(text: FinishTip.tidy.text, arrow: .center) { tips.finish(.tidy) }
        }
    }

    private var sources: (parts: [CaptionSource], whole: [CaptionSource]) {
        (heard(video.captionSources), heard(video.wholeSource))
    }

    private func startTidy() {
        tips.finish(.tidy)
        let sources = self.sources
        let camera = self.camera
        let checker = self.checker
        finish.startTidy(sources: sources.parts, whole: sources.whole, style: settings.captionStyle,
                         limits: FinishModel.Limits(portrait: Int(settings.captionCharsPortrait),
                                                    landscape: Int(settings.captionCharsLandscape)),
                         hold: { held in checker.hold(.captions, held) },
                         log: { [weak camera] message in camera?.log(message) })
    }

    private func updateSound(_ next: SoundSettings) {
        let sources = self.sources
        finish.updateSound(next, sources: sources.parts, whole: sources.whole, style: settings.captionStyle)
    }

    /// 字幕：把影片連進字幕專案，再打開校對頁。專案是獨立的一份，這支之後存掉或丟掉都不影響。
    private func addCaptions() {
        openProject(forCut: false)
    }

    /// 剪輯：跟字幕同一份專案，打開的是剪一剪頁。剪一剪要句子，沒有字幕時它自己會先對。
    private func openCut() {
        openProject(forCut: true)
    }

    /// 畫面：跟字幕、剪輯同一份專案。第一次要先聽講了什麼，才有句子可以配圖；沒聽到也進得去。
    private func openLook() {
        guard !isListLocked, captionTicket == nil, cutTicket == nil, lookTicket == nil, exportTicket == nil,
              patchJob == nil, playback == nil else { return }
        isMakingLook = true
        captionProblem = nil
        let sources = self.sources
        let camera = self.camera
        let checker = self.checker
        Task { @MainActor in
            let ready: UUID? = await finish.prepareLook(
                sources: sources.parts, whole: sources.whole, style: settings.captionStyle,
                limits: FinishModel.Limits(portrait: Int(settings.captionCharsPortrait),
                                           landscape: Int(settings.captionCharsLandscape)),
                hold: { held in checker.hold(.captions, held) },
                log: { [weak camera] message in camera?.log(message) })
            isMakingLook = false
            // 沒準備好的原因已經寫在 finish.problem。
            guard let ready else { return }
            openedProject = ready
            lookTicket = CaptionTicket(id: ready)
        }
    }

    private func openProject(forCut: Bool) {
        guard !isMakingProject, !isMakingLook, captionTicket == nil, cutTicket == nil, lookTicket == nil,
              exportTicket == nil, patchJob == nil,
              !finish.isTidying, !finish.isPatching else { return }
        isMakingProject = true
        isMakingCut = forCut
        captionProblem = nil
        finish.pause()
        // 兩邊一起聽會互相打斷，檢查先讓開，校對頁關掉再繼續。
        checker.hold(.captions, true)
        let video = self.video
        let style = settings.captionStyle
        let sources = self.sources
        Task { @MainActor in
            do {
                let project = try await FinishModel.project(for: video, sources: sources.parts, whole: sources.whole,
                                                            style: style)
                openedProject = project.id
                if forCut {
                    cutTicket = CaptionTicket(id: project.id)
                } else {
                    // 從這裡進校對頁才算要字幕，匯出時才會燒。
                    await finish.markWantsCaptions(project.id)
                    // 這一頁存過原片的，校對頁一打開就顯示已存。
                    if saveState == .saved { output.original = .saved }
                    captionTicket = CaptionTicket(id: project.id)
                }
            } catch {
                checker.hold(.captions, false)
                captionProblem = L("字幕專案沒有建成：\(error.localizedDescription)")
            }
            isMakingProject = false
        }
    }

    /// 檢查時聽過的帶進去，同一段不辨識兩次。
    private func heard(_ sources: [CaptionSource]) -> [CaptionSource] {
        sources.map { source in
            var result = source
            result.hearing = hearing(source.url.lastPathComponent)
            return result
        }
    }

    /// 校對頁、剪一剪、「畫面」關掉了。沒對成字幕的空專案收掉，原片還在這一頁。
    private func captionClosed() {
        let video = self.video
        let opened = openedProject
        Task { @MainActor in
            // 素材頁打開的就是使用者的專案本身，空的也不收。
            // 算過額度的也不收：收掉再建一份會換編號，同一支影片就多扣一次。
            if let opened, video.projectID == nil, !pass.ledger.contains(opened), FileManager.default.fileExists(atPath: video.url.path) {
                await CaptionStore.shared.discardIfEmpty(opened)
            }
            await finish.refresh()
            // 校對頁剛聽過的那幾段，檢查就不用再聽。
            for clip in finish.project?.clips ?? [] {
                if let hearing = clip.hearing { onHeard(hearing, clip.file) }
            }
            // 這中間又按了字幕的話，等那一次關掉再放行。
            if captionTicket == nil, cutTicket == nil, !isMakingProject, !isMakingLook { checker.hold(.captions, false) }
        }
    }

    // MARK: - 匯出半頁

    private var exportSheet: some View {
        VStack(spacing: 16) {
            WideKey(L("存到照片"), icon: "photo", action: startExport)
                .disabled(isMakingProject || isMakingLook || finish.isBusy || finish.isTidying || finish.isPatching
                    || saveState == .saving)
                .accessibilityHint(isFresh ? "原片照樣存一支" : "剪輯、聲音、字幕一次做進去；原片留在 App 裡")
            TileRow {
                originalButton
                filesButton
                subtitleButton
            }
            exportNotes
            if let project = finish.project, project.wantsCaptions, !project.lines.isEmpty, !isListLocked {
                CaptionTextButton(title: L("這支不要字幕")) { finish.dropCaptions() }
            }
        }
    }

    /// 沒有要說的就不占位置。
    @ViewBuilder
    private var exportNotes: some View {
        if let note = pass.practiceNote(for: finish.project, script: video.script) {
            plainNote(note)
        }
        if finish.hasOnlyCards, let project = finish.project, let reason = pass.cardsNote(for: project) {
            plainNote(reason)
        }
        if let saveProblem {
            problemText(saveProblem)
        }
        if case .failed(let message) = exportState {
            problemText(message)
        }
        switch subtitleState {
        case .working:
            plainNote(L("正在對字幕…"))
        case .done(let note):
            plainNote(note)
        case .failed(let message):
            problemText(message)
        case .idle:
            EmptyView()
        }
    }

    private func plainNote(_ words: String) -> some View {
        Text(words)
            .font(.footnote)
            .foregroundStyle(CutLook.text72)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// 轉圈或圖示，兩種一樣大，鍵才不會跳。
    @ViewBuilder
    private func tileArt(_ icon: PartIcon, busy: Bool) -> some View {
        if busy {
            ProgressView()
                .tint(.white)
                .frame(width: 30, height: 30)
        } else {
            PartIconView(icon, size: 30)
        }
    }

    private var blockedTitle: String {
        let count: Int = finish.project.map(ExportPlan.pendingCount) ?? 0
        return L("還有 \(count) 句字幕沒確認")
    }

    private func startExport() {
        guard exportTicket == nil, !isMakingProject, !finish.isTidying, !finish.isBusy, !finish.isPatching else { return }
        if let project = finish.project, ExportPlan.captionsBlocked(project) {
            askBlockedCaptions = true
            return
        }
        beginExport(captions: true)
    }

    /// 打開匯出頁。什麼加工都沒有的話，成品就是原片，匯出頁直接存原片、不重壓。
    /// 有加工的先問額度，用完了跳付費頁，不要讓人等算完才知道。
    private func beginExport(captions: Bool, justBought: Bool = false) {
        guard exportTicket == nil, paywall == nil else { return }
        finish.pause()
        if ExportPlan.hasWork(finish.project, captions: captions), !pass.allows(finish.project, script: video.script) {
            showsExport = false
            paywall = PassRequest(action: .export(captions: captions))
            return
        }
        // 完成頁還在算的聲音先停：匯出會自己算（算好存回專案，回來就不用再算）。
        finish.sound.cancel()
        let project = finish.project
        // 由好幾段組成的專案沒有現成的一支原片，照匯出成品那條路做。
        let plain = !ExportPlan.hasWork(project, captions: captions) && !finish.needsJoining
        // 解析度照燒錄的規則：校對頁選過就照那個，沒選過看錄影設定；來源不是 4K 一律 1080p（CaptionExporter 會降）。
        // 720p 錄的也走 hd1080：輸出大小是 min(1, 1080 ÷ 短邊)，只縮不放，成品照原本的 720p。
        let resolution: CaptionResolution = project?.burnedResolution
            ?? (settings.resolution == .uhd4k ? .uhd4K : .hd1080)
        let model: FinishModel = finish
        var joiner: (@MainActor () async throws -> URL)?
        if model.needsJoining { joiner = { try await model.originalFile() } }
        showsExport = false
        exportTicket = ExportModel.Ticket(projectID: project?.id, original: video.url, captions: captions,
                                          resolution: resolution, isPlain: plain,
                                          originalSaved: saveState == .saved, script: video.script,
                                          makeOriginal: joiner,
                                          isFromMaterials: isFromMaterials, justBought: justBought,
                                          isLandscape: video.isLandscape)
    }

    /// 付費頁關掉了：買好就接著做原本要做的，選了存原片就直接存。
    private func paywallClosed() {
        guard let next = afterPaywall else { return }
        afterPaywall = nil
        switch next {
        case .unlocked(.export(let captions)):
            beginExport(captions: captions, justBought: true)
        case .unlocked(.subtitles):
            finish.show(PassText.boughtTitle)
            showsExport = true
            makeSubtitles()
        case .original:
            if saveState == .saved {
                finish.show(PassText.originalSaved)
            } else if saveState != .saving {
                tellsOriginal = true
                save()
            }
        }
    }

    private func exportPageClosed() {
        finish.sound.sync(finish.project)
        guard againAfterExport else { return }
        againAfterExport = false
        // 跟以前存好之後按「再錄一支」一樣。存好的那支接成它的各段，由外面在這一頁關掉時刪。
        close()
    }

    /// 只存原片：以前的「儲存到照片」。
    private var originalButton: some View {
        TileKey(saveState == .saved ? L("原片已存") : L("原片"), height: 96, action: save) {
            tileArt(saveState == .saved ? "checkmark" : "film", busy: saveState == .saving)
        }
        .disabled(saveState == .saving || saveState == .saved)
        .accessibilityLabel(saveState == .saved ? "原片已存到照片" : "只存原片")
    }

    /// 存到「檔案」：可以選 iCloud Drive。存的是原片的複本，原檔照樣在完成頁。
    private var filesButton: some View {
        // 有加工過就寫明是原片：存好頁那顆同名的存的是成品。
        TileKey(isFresh ? L("檔案") : L("檔案（原片）"), height: 96, action: exportToFiles) {
            tileArt(exportState == .exported ? "checkmark" : "folder", busy: exportState == .preparing)
        }
        .disabled(exportState == .preparing || isMakingProject || isMakingLook || playback != nil)
        .accessibilityLabel(exportState == .exported ? L("已存到「檔案」，再存一份")
            : (isFresh ? L("存到「檔案」") : L("原片存到「檔案」")))
    }

    private func appeared() {
        // 回放時先停相機，並把音訊切到播放，聲音才會從喇叭出來。
        camera.stop()
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playback, mode: .moviePlayback)
            try audioSession.setActive(true)
        } catch {
            camera.log("回放音訊設定失敗：\(error.localizedDescription)")
        }
        let logger = camera
        finish.log = { [weak logger] message in logger?.log(message) }
        finish.start()
        guard !didStart else { return }
        didStart = true
        showNotice = video.notice != nil
        finish.player.play()
        sendsAudioOut = CaptionBridge.sendsAudioOut(language: .pick(script: video.script, outline: video.outlineLanguage))
        Task { @MainActor in
            await finish.refresh()
            // 「我的風格」有大標題或人名條的，新影片先放好，直接匯出也會有。
            let sources = self.sources
            await finish.applyPreset(sources: sources.parts, whole: sources.whole, style: settings.captionStyle)
        }
    }

    // MARK: - 字幕檔

    /// 字幕檔：用稿子對這支影片的聲音，做出 SRT，再交給分享選單（存到檔案、AirDrop、傳到剪輯 App）。
    private var subtitleButton: some View {
        TileKey(L("字幕檔"), height: 96, action: makeSubtitles) {
            tileArt(.word(L("字")), busy: subtitleState == .working)
        }
        .disabled(subtitleState == .working || isMakingProject || isMakingLook || finish.isTidying)
        .accessibilityLabel("產生字幕檔（SRT）")
    }

    private func makeSubtitles() {
        guard subtitleState != .working, paywall == nil else { return }
        subtitleState = .working
        finish.pause()
        let video = self.video
        let sources = self.sources
        let style = settings.captionStyle
        let url = video.url
        let script = video.script
        let whole: [CaptionSource] = heard(video.wholeSource)
        let parts: [CaptionSource] = video.parts.isEmpty ? [] : heard(video.captionSources)
        let maxChars = Int(settings.subtitleMaxChars)
        Task { @MainActor in
            // 剛打開就按的話專案可能還沒讀到。
            if finish.project == nil { await finish.refresh() }
            let project: CaptionProject? = finish.project
            // 字幕檔也算後製，先問額度再開始聽。
            guard pass.allows(project, script: script) else {
                subtitleState = .idle
                showsExport = false
                paywall = PassRequest(action: .subtitles)
                return
            }
            checker.hold(.subtitles, true)
            /// 為了記額度才建的專案。字幕檔沒做成就收掉。
            var made: UUID?
            do {
                let counted: CaptionProject
                if let project {
                    counted = project
                } else {
                    // 沒有專案的，先替這支影片建一個，額度才有編號可以記。
                    counted = try await FinishModel.project(for: video, sources: sources.parts, whole: sources.whole,
                                                            style: style)
                    made = counted.id
                }
                let result: SubtitleMaker.Result
                let note: String
                if let project, SubtitleMaker.canUse(project) {
                    // 句子已經有了：用專案裡的字，不再聽一次。
                    result = try SubtitleMaker.make(project: project)
                    note = project.wantsCaptions
                        ? Self.checkedNote(count: result.cueCount, pending: ExportPlan.pendingCount(project))
                        : Self.subtitleNote(result, script: script)
                } else {
                    result = try await SubtitleMaker.make(videoURL: url, whole: whole, parts: parts,
                                                          maxChars: maxChars, edit: project?.editTimeline) { message in
                        camera.log(message)
                    }
                    note = Self.subtitleNote(result, script: script)
                }
                await MainActor.run {
                    checker.hold(.subtitles, false)
                    // 剪過、補錄過的，檔案的時間跟成品走，拿去配原片會對不上。
                    let shifted: Bool = project.map { ExportPlan.hasCuts($0) || ExportPlan.hasPatch($0) } ?? false
                    subtitleState = .done(shifted ? L("\(note)時間照剪好的影片，請配匯出的成品用，配原片會對不上。") : note)
                    let file = SharedFile(url: result.url, project: counted)
                    // 播放視窗或存檔視窗開著，分享選單跳不出來。
                    if playback == nil, exportFile == nil {
                        sharedSubtitle = file
                    } else {
                        waitingSubtitle = file
                    }
                }
            } catch {
                if let made, !pass.ledger.contains(made) { await CaptionStore.shared.discardIfEmpty(made) }
                await MainActor.run {
                    checker.hold(.subtitles, false)
                    subtitleState = .failed(error.localizedDescription)
                    camera.log("字幕失敗：\(error.localizedDescription)")
                }
            }
        }
    }

    /// 進過校對頁的：字就是頁面上的那些。
    private static func checkedNote(count: Int, pending: Int) -> String {
        let waiting: String = pending > 0 ? L("有 \(pending) 句還沒確認，先照現在的字寫。") : ""
        return L("共 \(count) 句，用的是你校對過的字幕。\(waiting)")
    }

    private static func subtitleNote(_ result: SubtitleMaker.Result, script: String) -> String {
        let count: Int = result.cueCount
        // 字幕檔沒有校對頁，這裡不說就沒有人會知道。
        let doubts = result.doubtCount > 0 ? L("有 \(result.doubtCount) 句的數字或字可能和講的不一樣。") : ""
        if script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let failed = result.hasFailures ? L("有一段沒辨識到。") : ""
            return L("沒有稿子，字幕是直接聽出來的，可能有錯字。\(failed)共 \(count) 句。")
        }
        if !result.recognized {
            let language: SpokenLanguage = .named(result.languageID)
            return language.id == SpokenLanguage.taiwanMandarin.id
                ? L("這支手機現在不能辨識中文，時間是照字數平均排的，匯入後請自己調。共 \(count) 句。")
                : L("這支手機現在不能辨識\(language.name)，時間是照字數平均排的，匯入後請自己調。共 \(count) 句。")
        }
        if result.hasFailures {
            // 對不太上可能只是因為沒辨識到，這時候列的也不全是聽到的話。
            return result.coverage < 0.3
                ? L("聲音和稿子對不太上，有一段沒辨識到，時間是猜的，匯入後請自己調。\(doubts)共 \(count) 句。")
                : L("有一段沒辨識到，時間是猜的，匯入後請自己調。\(doubts)共 \(count) 句。")
        }
        if result.coverage < 0.3 {
            return L("聲音和稿子對不太上，列的是聽到的話。共 \(count) 句。")
        }
        if result.heardCount * 2 > result.cueCount {
            return L("大部分是直接聽出來的，可能有錯字。\(doubts)共 \(count) 句。")
        }
        return L("共 \(count) 句，字用的是你的稿子。\(doubts)")
    }

    // MARK: - 存到檔案

    private func exportToFiles() {
        guard exportState != .preparing, exportFile == nil else { return }
        let previous = exportState
        exportState = .preparing
        finish.pause()
        Task { @MainActor in
            do {
                let source: URL = try await finish.originalFile()
                let prepared = try await FileExport.prepare(source)
                // 存過一次的，這次取消也還是存過。
                exportState = previous == .exported ? .exported : .idle
                exportPrepared = prepared
                exportFile = ExportFile(url: prepared)
            } catch {
                exportState = .failed(L("沒辦法存到檔案：\(error.localizedDescription)"))
                camera.log("存到檔案失敗：\(error.localizedDescription)")
            }
        }
    }

    private func exportClosed() {
        // 存檔視窗的 onFinish 會先到，這時候狀態已經更新好了。
        if let prepared = exportPrepared { FileExport.cleanUp(prepared) }
        exportPrepared = nil
        if let waiting = waitingSubtitle, playback == nil {
            waitingSubtitle = nil
            sharedSubtitle = waiting
        }
    }

    // MARK: - 只存原片

    private func save() {
        saveState = .saving
        guard finish.needsJoining else {
            saveOriginal(at: video.url)
            return
        }
        // 素材頁打開、由好幾段組成的，先接成一支。
        Task { @MainActor in
            do {
                let joined: URL = try await finish.originalFile()
                saveOriginal(at: joined)
            } catch {
                saveState = .failed(error.localizedDescription)
                tellOriginal(error.localizedDescription)
                camera.log("原片接不起來：\(error.localizedDescription)")
            }
        }
    }

    private func saveOriginal(at url: URL) {
        PhotoSaver.save(videoAt: url) { result in
            switch result {
            case .success:
                saveState = .saved
                tellOriginal(PassText.originalSaved)
                onSaved()
                camera.log("已儲存到照片圖庫")
            case .failure(let error):
                saveState = .failed(error.localizedDescription)
                tellOriginal(error.localizedDescription)
                camera.log("儲存失敗：\(error.localizedDescription)")
            }
        }
    }

    /// 從付費頁按存原片的，存好或沒存成都說一聲。平常按「原片」看那顆鍵就知道。
    private func tellOriginal(_ words: String) {
        guard tellsOriginal else { return }
        tellsOriginal = false
        finish.show(words)
    }

    private func close() {
        finish.teardown()
        dismiss()
    }
}

/// 要交給分享選單的檔案。
private struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
    /// 字幕檔是哪個專案的，分享時記額度用。
    var project: CaptionProject?
}

/// 系統分享選單。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
