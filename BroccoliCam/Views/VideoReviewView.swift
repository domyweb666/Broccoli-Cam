import SwiftUI
import AVKit
import AVFoundation

/// 錄影完成：預覽、輸出狀態、儲存到照片、加字幕、重新錄影。
///
/// 第十四輪（研究 21 改善 1、3、5，40-decisions #2 #5 #6 #14，30-prototype-spec C1～C3）：
/// - 只有一顆實心主鈕：「儲存到照片」；存好或字幕版存好之後換「再錄一支」。「加字幕」退成次要文字鍵。
/// - 預覽下面兩列輸出狀態（原片、字幕版），和校對頁、燒好畫面共用同一份 OutputStatus。
/// - 存照片的過程與結果寫在主鈕上；沒權限時主鈕變「前往設定」，正下方一行原因。
/// - 「重新錄影」不再先問，直接丟進最近丟掉，主畫面出復原條。
/// - 預覽保底一個高度，整頁可以捲。
struct VideoReviewView: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let video: RecordedVideo
    /// 錄完的檢查。
    @ObservedObject var checker: TakeChecker
    /// 這個檔檢查時聽到的字。
    var hearing: (String) -> TakeHearing? = { _ in nil }
    /// 對字幕時聽到的字，交回去存。
    var onHeard: (TakeHearing, String) -> Void = { _, _ in }
    /// 這一頁關掉之後要重錄哪一個檔。
    var onRetake: (String) -> Void = { _ in }
    /// 原片存到照片成功（不管是在這一頁還是校對頁存的）。
    var onSaved: () -> Void = {}
    /// 使用者不要這一支了。檔案由外面收進最近丟掉，這裡不刪。
    var onDiscard: () -> Void = {}
    /// 丟掉接成這一支的各段（只有接好的影片會叫）。
    var onDiscardAll: () -> Void = {}

    /// 原片、字幕版存到哪了。校對頁打開時交進去同一份。
    @StateObject private var output = OutputStatus()
    @State private var player: AVPlayer?
    /// 接好的影片按「回去修改」：要選回去重錄一段還是全部丟掉，這個框留著（不是確認，是二選一）。
    @State private var confirmDiscard = false
    @State private var sharedFile: SharedFile?
    /// 完成頁開過了。被校對頁蓋住再回來時，不要自己播。
    @State private var didStart = false
    /// 正在建字幕專案。
    @State private var isMakingProject = false
    @State private var captionProblem: String?
    @State private var captionTicket: CaptionTicket?
    /// 最近一次打開的專案。
    @State private var openedProject: UUID?
    /// 這支影片已經有字幕專案了。
    @State private var captionProject: CaptionProject?
    @State private var sendsAudioOut = false
    /// 正在聽檢查出來的那一處。
    @State private var playback: TakePlayback?
    /// 在播放視窗按了重錄，等視窗關掉。
    @State private var retakeFile: String?
    /// 正在開的存檔視窗。
    @State private var exportFile: ExportFile?
    /// 給存檔視窗取了好認檔名的那一份，視窗關掉要收掉。onDismiss 時 exportFile 已經是 nil 了，另外記。
    @State private var exportPrepared: URL?
    @State private var exportState: ExportState = .idle
    /// 影片長度（秒），事實數字那一行用。
    @State private var length: Double?

    /// 預覽的保底高度。30-prototype-spec C1 暫定 400，研究 21 建議從 448 往下找，待真機。
    private static let minPreviewHeight: CGFloat = 400

    /// 存到「檔案」。和存到照片分開算：存到檔案不算「已儲存」，各段照樣留著。
    private enum ExportState: Equatable {
        case idle
        case preparing
        case exported
        case failed(String)
    }

    // body 拆成幾層（畫面、提示、彈出頁），串太長編譯器會算不完。
    var body: some View {
        prompts
            .sheet(item: $sharedFile) { file in
                ShareSheet(items: [file.url])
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
            .fullScreenCover(item: $captionTicket, onDismiss: captionClosed) { ticket in
                CaptionEditorView(projectID: ticket.id, output: output)
            }
            .statusBarHidden(true)
    }

    private var prompts: some View {
        screen
            .alert(discardTitle, isPresented: $confirmDiscard) {
                discardButtons
            }
            .onAppear(perform: appeared)
            .onDisappear {
                player?.pause()
                player = nil
            }
            .onChange(of: output.original) { _, step in
                // 這一頁、校對頁、燒好畫面哪裡存的都算。
                if step == .saved {
                    onSaved()
                    camera.log("已儲存到照片圖庫")
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // 可能剛去「設定」打開照片權限，主鈕換回「儲存到照片」讓人再按一次。
                if phase == .active, output.original == .denied { output.original = .idle }
            }
    }

    private var discardTitle: String {
        // 存到檔案的是複本，這裡丟掉不影響那一份，但照片裡還沒有。
        exportState == .exported ? "這支已存到「檔案」，還沒存到照片" : "這支影片還沒儲存"
    }

    @ViewBuilder
    private var discardButtons: some View {
        // 各段都還留著，回去只重錄想改的那一段。
        Button("回去重錄其中一段") {
            onDiscard()
            close()
        }
        Button("全部丟掉重來", role: .destructive) {
            onDiscard()
            onDiscardAll()
            close()
        }
        Button("取消", role: .cancel) {}
    }

    // MARK: - 畫面

    private var screen: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 14) {
                    factsLine
                    preview(in: geo.size)
                    checkRow
                    noticeRow
                    outputRows
                    mainArea
                    secondaryArea
                    tailButton
                }
                .padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.black.ignoresSafeArea())
    }

    /// 「1:44・稿子 420 字」：只寫事實，不加誇獎（40-decisions #6）。
    @ViewBuilder
    private var factsLine: some View {
        if let facts {
            Text(facts)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity)
        }
    }

    private var facts: String? {
        var parts: [String] = []
        if let length { parts.append(ScriptSegments.formatDuration(length)) }
        let count: Int = video.script.filter { $0.isLetter || $0.isNumber }.count
        if count > 0 { parts.append("稿子 \(count) 字") }
        return parts.isEmpty ? nil : parts.joined(separator: "・")
    }

    private func preview(in size: CGSize) -> some View {
        let frame: CGSize = previewSize(in: size)
        return Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                Color.white.opacity(0.06)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxWidth: .infinity)
    }

    /// 直的：約佔半個畫面、至少保底高度；橫的：滿寬。整頁可以捲，不再吃剩下的高度。
    private func previewSize(in size: CGSize) -> CGSize {
        let width: CGFloat = max(0, size.width - 32)
        if video.isLandscape {
            return CGSize(width: width, height: width * 9 / 16)
        }
        let height: CGFloat = min(max(Self.minPreviewHeight, size.height * 0.5), width * 16 / 9)
        return CGSize(width: height * 9 / 16, height: height)
    }

    /// 「錄影有狀況」不再一打開就跳框，改成常駐一行（研究 21 改善 5）。
    @ViewBuilder
    private var noticeRow: some View {
        if let notice = video.notice {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.white.opacity(0.72))
                    .accessibilityHidden(true)
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
        }
    }

    // MARK: - 輸出狀態列

    /// 原片或字幕版存好了：主鈕換「再錄一支」（40-decisions #14、30-prototype-spec C2）。
    private var isFinished: Bool {
        output.original == .saved || output.captioned == .saved
    }

    /// 字幕版做好了（燒過）。
    private var burnedURL: URL? {
        guard let project = captionProject, let file = project.burnedFile else { return nil }
        let url: URL = CaptionStore.shared.url(file, in: project.id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private var outputRows: some View {
        OutputStatusBox {
            originalRow
            Divider().overlay(Color.white.opacity(0.12))
            captionedRow
        }
        .padding(.horizontal, 16)
    }

    private var originalRow: OutputStatusRow {
        switch output.original {
        case .saving:
            return OutputStatusRow(label: "原片", value: "儲存中…", busy: true)
        case .saved:
            return OutputStatusRow(label: "原片", value: "已存到照片", done: true)
        case .idle, .denied, .failed:
            break
        }
        // 主鈕還是「儲存到照片」時，結果寫在主鈕上，這一列只寫還沒存。
        guard isFinished else { return OutputStatusRow(label: "原片", value: "還沒存") }
        // 字幕版存好、主鈕已經換成「再錄一支」：原片在這一列存。
        switch output.original {
        case .denied:
            return OutputStatusRow(label: "原片", value: "沒有照片權限，存不進去", tone: .yellow,
                                   actionTitle: "前往設定", action: openSettings)
        case .failed:
            return OutputStatusRow(label: "原片", value: "影片還在，沒存進照片", tone: .yellow,
                                   actionTitle: "再存一次", actionLabel: "原片再存一次到照片", action: save)
        default:
            return OutputStatusRow(label: "原片", value: "還沒存", actionTitle: "儲存到照片",
                                   actionLabel: "原片儲存到照片", action: save)
        }
    }

    private var captionedRow: OutputStatusRow {
        switch output.captioned {
        case .saved:
            return OutputStatusRow(label: "字幕版", value: "已存到照片", done: true)
        case .saving:
            return OutputStatusRow(label: "字幕版", value: "儲存中…", busy: true)
        case .denied, .failed:
            // 字幕版在專案裡，到校對頁可以再存。
            return OutputStatusRow(label: "字幕版", value: "做好了，還沒存到照片", tone: .yellow)
        case .idle:
            // 這次沒經手存照片（例如上次就燒好了），不知道照片裡有沒有，只寫做好了。
            return OutputStatusRow(label: "字幕版", value: burnedURL == nil ? "還沒做" : "做好了")
        }
    }

    // MARK: - 主鈕

    @ViewBuilder
    private var mainArea: some View {
        VStack(spacing: 6) {
            if isFinished {
                CaptionWideButton(title: "再錄一支", icon: "video", prominent: true, action: recordNext)
            } else {
                switch output.original {
                case .denied:
                    CaptionWideButton(title: "前往設定", icon: "arrow.up.forward.app", prominent: true,
                                      action: openSettings)
                    reasonLine("沒有照片權限，存不進去")
                case .saving:
                    // 不用停用樣子：藕荷底不變淡，按了不做事。
                    CaptionWideButton(title: "儲存中…", prominent: true, busy: true) {}
                        .accessibilityAddTraits(.updatesFrequently)
                case .failed(let message):
                    CaptionWideButton(title: "儲存到照片", icon: "photo", prominent: true, action: save)
                    // 第一句先講東西還在。
                    reasonLine("影片還在，沒存進照片：\(message)")
                case .idle, .saved:
                    CaptionWideButton(title: "儲存到照片", icon: "photo", prominent: true, action: save)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func reasonLine(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.yellow)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    // MARK: - 次要鍵

    /// 左邊：字幕版做好了是「分享」，不然是「加字幕」；右邊「存到「檔案」」。
    private var secondaryArea: some View {
        VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 0) {
                    if burnedURL != nil {
                        DoneTextButton(title: "分享", icon: "square.and.arrow.up", action: shareCaptioned)
                            .accessibilityLabel("分享字幕版")
                    } else {
                        captionButton
                        // 已經有字幕專案（「改字幕」「還有 N 句」）時打開的是做好的那份，不會再送聲音出去。
                        if sendsAudioOut && (captionProject?.lines.isEmpty ?? true) {
                            CaptionNetworkLine()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                DoneTextButton(title: exportState == .exported ? "已存到「檔案」" : "存到「檔案」",
                               icon: exportState == .exported ? "checkmark" : "folder",
                               busy: exportState == .preparing, action: exportToFiles)
                    .disabled(exportState == .preparing || isMakingProject || playback != nil)
                    .frame(maxWidth: .infinity)
            }
            if let captionProblem {
                reasonLine(captionProblem)
            }
            if case .failed(let message) = exportState {
                reasonLine(message)
            }
        }
        .padding(.horizontal, 16)
    }

    private var captionButton: some View {
        DoneTextButton(title: captionTitle, icon: "captions.bubble", busy: isMakingProject, action: addCaptions)
            .disabled(isMakingProject)
    }

    /// 最下面：字幕版做好了放「改字幕」；原片還沒存放「重新錄影」（接好的是「回去修改」）。
    @ViewBuilder
    private var tailButton: some View {
        if burnedURL != nil {
            captionButton
        } else if !isFinished {
            DoneTextButton(title: video.isStitched ? "回去修改" : "重新錄影", icon: "arrow.counterclockwise",
                           action: retake)
                // 正在複製到照片、或正在連進字幕專案，這時候丟掉會兩頭空。
                .disabled(output.original == .saving || isMakingProject)
        }
    }

    private func shareCaptioned() {
        guard let url = burnedURL else { return }
        player?.pause()
        sharedFile = SharedFile(url: url)
    }

    /// 「重新錄影」不再先問（40-decisions #2）：收進最近丟掉，回主畫面出「已丟掉上一條・復原」。
    private func retake() {
        guard video.isStitched else {
            onDiscard()
            close()
            return
        }
        confirmDiscard = true
    }

    /// 存好之後的「再錄一支」。接好的那幾段由外面在完成頁關掉時收掉（已存的才刪）；
    /// 只存了字幕版、原片沒存的，這支照樣留在「上次沒存的影片」。
    private func recordNext() {
        close()
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - 這段檢查

    /// 接好的看各段，單支就看自己。沒有檢查的不列：全部都沒有是沒開，只有幾段沒有是那幾段沒有稿子。
    private var checkEntries: [TakeCheckEntry] {
        guard video.isStitched else {
            guard let check = checker.checks[video.url.lastPathComponent] else { return [] }
            return [TakeCheckEntry(title: nil, url: video.url, check: check)]
        }
        return video.takes.enumerated().compactMap { index, file -> TakeCheckEntry? in
            guard let check = checker.checks[file] else { return nil }
            return TakeCheckEntry(title: "第 \(index + 1) 段", url: TakeStore.shared.url(file), check: check)
        }
    }

    @ViewBuilder
    private var checkRow: some View {
        let entries: [TakeCheckEntry] = checkEntries
        let unscripted: Int = video.isStitched ? max(0, video.takes.count - entries.count) : 0
        if !entries.isEmpty {
            TakeCheckCard(entries: entries, sendsAudioOut: checker.sendsAudioOut,
                          unscripted: unscripted) { entry, issue in
                guard playback == nil, captionTicket == nil, !isMakingProject else { return }
                player?.pause()
                playback = TakePlayback(url: entry.url, title: entry.title, issues: entry.issues, time: issue.time)
            }
            .padding(.horizontal, 16)
        }
    }

    /// 存到照片之後各段就要收掉了，正在做別的事也不能丟，都不給重錄。
    private var retakeTitle: String? {
        switch output.original {
        case .saving, .saved: return nil
        case .idle, .failed, .denied: break
        }
        guard !isMakingProject, output.captioned != .saved else { return nil }
        return video.isStitched ? "重錄這段" : "重新錄影"
    }

    private func playbackClosed() {
        guard let file = retakeFile else { return }
        retakeFile = nil
        guard video.isStitched else {
            // 單支也不再先問：收進最近丟掉，主畫面可以復原。
            onDiscard()
            close()
            return
        }
        // 丟掉的只是接好的這支，各段都還在，重錄完再接一次。
        onDiscard()
        onRetake(file)
        close()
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
        if player == nil {
            player = AVPlayer(url: video.url)
        }
        guard !didStart else { return }
        didStart = true
        player?.play()
        sendsAudioOut = CaptionBridge.sendsAudioOut
        refreshCaptionProject()
        let url = video.url
        Task { @MainActor in
            if let time = try? await AVURLAsset(url: url).load(.duration), time.isNumeric {
                length = time.seconds
            }
        }
    }

    // MARK: - 字幕燒進影片

    private var captionTitle: String {
        guard let project = captionProject, !project.lines.isEmpty else { return "加字幕" }
        return project.pendingCount > 0 ? "加字幕（還有 \(project.pendingCount) 句）" : "改字幕"
    }

    /// 把影片連進字幕專案，再打開校對頁。專案是獨立的一份，這支之後存掉或丟掉都不影響。
    private func addCaptions() {
        guard !isMakingProject, captionTicket == nil else { return }
        isMakingProject = true
        captionProblem = nil
        player?.pause()
        // 兩邊一起聽會互相打斷，檢查先讓開，校對頁關掉再繼續。
        checker.hold(.captions, true)
        let video = self.video
        let style = settings.captionStyle
        let sources = heard(video.captionSources)
        let whole = heard(video.wholeSource)
        Task { @MainActor in
            do {
                let project = try await Self.project(for: video, sources: sources, whole: whole, style: style)
                openedProject = project.id
                captionTicket = CaptionTicket(id: project.id)
            } catch {
                checker.hold(.captions, false)
                captionProblem = "字幕專案沒有建成：\(error.localizedDescription)"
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

    private static func project(for video: RecordedVideo, sources: [CaptionSource], whole: [CaptionSource],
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

    private static func existingProject(for video: RecordedVideo) async -> CaptionProject? {
        let store = CaptionStore.shared
        if let made = await store.existing(for: video.captionSources) { return made }
        if !video.parts.isEmpty { return await store.existing(for: video.wholeSource) }
        // 重開 App 救回來的接好影片沒有各段的裁切，專案當初是用各段建的，拿段落檔名和總長去對。
        guard video.isStitched, !video.takes.isEmpty else { return nil }
        let length: Double? = try? await AVURLAsset(url: video.url).load(.duration).seconds
        return await store.existing(takes: video.takes, length: length)
    }

    private func refreshCaptionProject() {
        let video = self.video
        Task { @MainActor in
            captionProject = await Self.existingProject(for: video)
        }
    }

    /// 校對頁關掉了。沒對成字幕的空專案收掉，原片還在這一頁。
    private func captionClosed() {
        let video = self.video
        let opened = openedProject
        Task { @MainActor in
            if let opened, FileManager.default.fileExists(atPath: video.url.path) {
                await CaptionStore.shared.discardIfEmpty(opened)
            }
            let project = await Self.existingProject(for: video)
            captionProject = project
            // 校對頁剛聽過的那幾段，檢查就不用再聽。
            for clip in project?.clips ?? [] {
                if let hearing = clip.hearing { onHeard(hearing, clip.file) }
            }
            // 這中間又按了加字幕的話，等那一次關掉再放行。
            if captionTicket == nil, !isMakingProject { checker.hold(.captions, false) }
        }
    }

    // MARK: - 存到檔案

    /// 存到「檔案」：可以選 iCloud Drive。存的是複本，原檔照樣在完成頁。
    private func exportToFiles() {
        guard exportState != .preparing, exportFile == nil else { return }
        let previous = exportState
        exportState = .preparing
        player?.pause()
        let source = video.url
        Task { @MainActor in
            do {
                let prepared = try await FileExport.prepare(source)
                // 存過一次的，這次取消也還是存過。
                exportState = previous == .exported ? .exported : .idle
                exportPrepared = prepared
                exportFile = ExportFile(url: prepared)
            } catch {
                exportState = .failed("沒辦法存到檔案：\(error.localizedDescription)")
                camera.log("存到檔案失敗：\(error.localizedDescription)")
            }
        }
    }

    private func exportClosed() {
        // 存檔視窗的 onFinish 會先到，這時候狀態已經更新好了。
        if let prepared = exportPrepared { FileExport.cleanUp(prepared) }
        exportPrepared = nil
    }

    /// 原片存到照片。過程和結果寫在主鈕上，輸出狀態列同步（研究 21 改善 5）。
    private func save() {
        switch output.original {
        case .saving, .saved: return
        case .idle, .failed, .denied: break
        }
        output.original = .saving
        PhotoSaver.save(videoAt: video.url) { result in
            MainActor.assumeIsolated {
                output.original = PhotoStep(result)
                if case .failure(let error) = result {
                    camera.log("儲存失敗：\(error.localizedDescription)")
                }
            }
        }
    }

    private func close() {
        player?.pause()
        dismiss()
    }
}

/// 完成頁的次要鍵：藕荷字＋圖示，沒有底色，點擊範圍 44 高（30-prototype-spec `.bc-btn-text`）。
private struct DoneTextButton: View {
    let title: String
    let icon: String
    var busy = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView()
                        .tint(Theme.accent)
                        .controlSize(.small)
                } else {
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .opacity(isEnabled ? 1 : 0.4)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 要交給分享選單的檔案。
private struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// 系統分享選單。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
