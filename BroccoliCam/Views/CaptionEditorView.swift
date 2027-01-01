import SwiftUI
import AVFoundation
import UIKit

/// 要打開哪一個字幕專案。
struct CaptionTicket: Identifiable, Equatable {
    let id: UUID
}

/// 字幕校對頁，當 fullScreenCover 的內容。有要確認的句子就一次看一句：影片鋪滿、自動播那句，按「對」到下一句，
/// 對完自己存好離開。沒有要確認的，或按了「看全部句子」，是上面影片、下面清單的那頁。
struct CaptionEditorView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var model: CaptionEditorModel

    private enum Panel {
        case none
        case style
        case shift
    }

    /// 正在改的那一句。
    private struct Edit: Equatable {
        let id: UUID
        /// 是要拆開，不是改字。
        let splits: Bool
        /// 打開時的字。
        let before: String
    }

    private enum Sheet: Identifiable {
        case srt(String)
        case share(URL)
        /// 存到「檔案」。
        case files(URL)
        /// 免費的用完了，記著是為了做哪一件事跳出來的。
        case paywall(PassAction)

        var id: String {
            switch self {
            case .srt: return "srt"
            case .share(let url): return url.path
            case .files(let url): return "files:" + url.path
            case .paywall: return "paywall"
            }
        }
    }

    /// 會把後製成品帶出去的動作，做之前都要先問額度（passed）。
    private enum PassAction {
        case burn, saveBurned, shareBurned, exportBurned, srt
    }

    private enum AfterPaywall {
        case unlocked(PassAction)
        case original
    }

    /// 付費頁關掉之後要接著做的事。直接關掉是 nil。
    @State private var afterPaywall: AfterPaywall?

    @State private var panel: Panel = .none
    @State private var edit: Edit?
    /// 全部句子是從「一次看一句」打開的，返回就回去那裡。
    @State private var listFromOne = false
    @State private var sheet: Sheet?
    /// 給存檔視窗取了好認檔名的那一份，視窗關掉要收掉。
    @State private var exportPrepared: URL?
    @State private var askReplace = false
    @State private var findText = ""
    @State private var replaceText = ""
    @State private var askRecognize = false
    @State private var askLeave = false
    @State private var sendsAudioOut = false

    /// output：從完成頁打開時帶完成頁那份輸出狀態，存了原片兩邊一起更新。
    init(projectID: UUID, output: OutputStatus? = nil) {
        _model = StateObject(wrappedValue: CaptionEditorModel(id: projectID, output: output))
        fromFinish = output != nil
    }

    /// 從完成頁打開的：這裡只校對，不燒錄、不匯出。校對好回完成頁，在那裡決定要不要匯出（12 月改版）。
    private let fromFinish: Bool

    // body 拆成幾層（畫面、生命週期、彈出視窗），串太長編譯器會算不完。
    var body: some View {
        presented
            .tint(Theme.accent)
            .statusBarHidden(true)
    }

    private var presented: some View {
        alerts
            .sheet(item: $sheet, onDismiss: sheetClosed) { item in
                switch item {
                case .srt(let text):
                    CaptionSRTView(text: text, projectID: model.id, onShare: { model.countPass() },
                                   makeFile: { try model.srtFile() })
                case .share(let url):
                    ShareSheet(items: [url])
                case .files(let url):
                    FileExportPicker(url: url) { done in
                        if done { model.countPass() }
                    }
                    .ignoresSafeArea()
                case .paywall(let action):
                    PaywallView(onUnlocked: { afterPaywall = .unlocked(action) },
                                onOriginal: { afterPaywall = .original })
                }
            }
    }

    private var alerts: some View {
        lifecycle
            .alert("全部取代", isPresented: $askReplace) {
                TextField("原本的字", text: $findText)
                TextField("換成", text: $replaceText)
                Button("取代") {
                    CaptionKeyboard.settle { model.replaceAll(findText, with: replaceText) }
                }
                Button("取消", role: .cancel) {}
            }
            .alert("重新對字幕？", isPresented: $askRecognize) {
                Button("重新對", role: .destructive) { model.recognizeAgain() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("改過的字會被蓋掉。")
            }
            .alert("字幕還沒存成功", isPresented: $askLeave) {
                Button("再存一次") { leave() }
                Button("不存離開", role: .destructive) { dismiss() }
                Button("取消", role: .cancel) {
                    // 已經沒有要對的句子，留在一次看一句那頁沒事可做。
                    if model.page == .one, model.pending.isEmpty { model.open(.all) }
                }
            } message: {
                Text(model.saveError ?? "")
            }
    }

    private var lifecycle: some View {
        screen
            .onAppear(perform: appeared)
            .onDisappear {
                model.teardown()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.returnToForeground()
                    // 可能剛去「設定」打開照片權限。
                    model.forgetDenied()
                } else {
                    model.leaveForeground(toBackground: phase == .background)
                }
            }
            .onChange(of: panel) { _, now in
                // 樣式頁開著時影片裡先不畫字幕，免得和上面那層可以拖的字重疊。
                model.hideCaptionsInVideo(now == .style)
            }
            .onChange(of: model.shiftOffset) { _, offset in
                // 別的動作把平移收尾了，面板也跟著收。
                if offset == nil, panel == .shift { panel = .none }
            }
    }

    private func appeared() {
        // 鏡頭和麥克風先放掉，音訊才切得到播放。
        camera.stop()
        sendsAudioOut = CaptionBridge.sendsAudioOut
        let camera = self.camera
        model.start(
            limits: CaptionEditorModel.Limits(portrait: Int(settings.captionCharsPortrait),
                                              landscape: Int(settings.captionCharsLandscape)),
            log: { [weak camera] message in
                camera?.log(message)
            }
        )
    }

    private var screen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.phase {
            case .loading:
                waiting
            case .recognizing:
                recognizing
            case .failed(let message):
                failed(message)
            case .ready:
                editor
            }
            if model.burn != .none {
                CaptionBurnView(model: model, onShare: shareBurned, onExport: exportBurned, onShowSRT: showSRT,
                                onDone: burnDone)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.burn == .none)
    }

    // MARK: - 還沒準備好

    private var waiting: some View {
        VStack(spacing: 24) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            CaptionTextButton(title: "取消") { dismiss() }
        }
    }

    private var recognizing: some View {
        VStack(spacing: 22) {
            CaptionProgressRing(fraction: model.progress)
            Text("正在對字幕")
                .font(.headline)
                .foregroundStyle(.white)
            if sendsAudioOut {
                CaptionNetworkLine()
            }
            CaptionWideButton(title: "取消", prominent: false) {
                if model.isFirstRecognition {
                    dismiss()
                } else {
                    model.cancelRecognizeAgain()
                }
            }
            .frame(maxWidth: 220)
        }
        .padding(24)
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
            Text(message)
                .font(.body)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            if message == CaptionEditorError.notAuthorized.localizedDescription {
                CaptionWideButton(title: "前往設定", prominent: true, action: openSettings)
            } else {
                CaptionWideButton(title: "再試一次", prominent: true) { model.retry() }
            }
            CaptionWideButton(title: "關閉", prominent: false) { dismiss() }
        }
        .padding(24)
    }

    // MARK: - 校對

    @ViewBuilder
    private var editor: some View {
        Group {
            if panel == .style {
                stylePage
            } else if edit != nil || model.page == .one {
                fullPage
            } else {
                allPage
            }
        }
        .overlay(alignment: .center) {
            noteBubble
        }
    }

    /// 影片的高除以寬。載入好就照真的，沒載入好先照直橫式猜。
    private var pictureRatio: CGFloat {
        let canvas: CGSize = model.canvasSize
        guard canvas.width > 0, canvas.height > 0 else { return model.project.isLandscape ? 9.0 / 16.0 : 16.0 / 9.0 }
        return canvas.height / canvas.width
    }

    @ViewBuilder
    private var playerProblem: some View {
        if model.isReloading {
            ZStack {
                Color.black
                ProgressView().tint(.white)
            }
        } else if let message = model.playerProblem {
            ZStack {
                Color.black
                VStack(spacing: 2) {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.yellow)
                    CaptionTextButton(title: "重新載入") { model.reloadPlayer() }
                }
            }
        }
    }

    @ViewBuilder
    private var banners: some View {
        if let message = model.saveError {
            ScriptErrorBanner(message: message) {
                model.saveError = nil
            }
        } else if edit == nil, let problem = model.recognitionProblem {
            // 打字時讓位給句子。
            ScriptErrorBanner(message: problem) {
                model.hideRecognitionProblem()
            }
        }
    }

    private var undoKey: some View {
        IconKey(icon: "arrow.uturn.backward", label: "復原") { model.undo() }
            .disabled(!canUndo)
    }

    /// 改字時只復原這次打的字，不會動到前面的句子。
    private var canUndo: Bool {
        guard model.canUndo else { return false }
        if let edit { return model.selectedLine?.text != edit.before }
        return panel != .shift && !model.isPicking
    }

    // MARK: - 一次看一句

    private var fullPage: some View {
        VStack(spacing: 0) {
            fullTopRow
            banners
            Spacer(minLength: 8)
            if let edit {
                editArea(edit)
            } else {
                oneArea
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 影片只當背景。跟上面那層並排的話，漸暗的高度比鍵盤上面剩的還高，整頁會被撐大，輸入框就掉到鍵盤後面。
        .background { fullVideo }
    }

    private var fullVideo: some View {
        ZStack {
            // 橫的影片填滿會裁掉大半，整個放進來。
            CaptionPlayerSurface(player: model.player, fills: pictureRatio > 1)
                .contentShape(Rectangle())
                .onTapGesture { model.togglePlay() }
                .gesture(swipe)
                .accessibilityElement()
                .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
                .accessibilityAddTraits(.isButton)
            VideoShade(top: 150, bottom: 424)
            playerProblem
        }
        .ignoresSafeArea()
    }

    /// 左右滑：先跳過這句看下一句，或回上一句。
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let across: CGFloat = value.translation.width
                guard edit == nil, abs(across) > 60, abs(across) > abs(value.translation.height) * 1.5 else { return }
                model.stepPending(forward: across < 0)
            }
    }

    private var fullTopRow: some View {
        VideoTopRow(backLabel: edit == nil ? Self.leaveLabel : "回上一步，改的字會留著", onBack: backFromFull) {
            undoKey
            if edit == nil {
                IconKey(icon: "list.bullet", label: "看全部句子", name: "全部句子") {
                    listFromOne = true
                    model.open(.all)
                }
            }
        }
    }

    private static let leaveLabel = "回上一頁，字幕會自己存好"

    private func backFromFull() {
        if edit == nil {
            leave()
        } else {
            CaptionKeyboard.settle { edit = nil }
        }
    }

    private var oneArea: some View {
        let line: CaptionLine? = model.selectedLine
        return VStack(spacing: 22) {
            if let line {
                CaptionBigLine(line: line, needsLook: model.needsLook(line))
            }
            VStack(spacing: 16) {
                steps
                if let line {
                    oneKeys(line)
                } else {
                    Label("都對好了", systemImage: "checkmark")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.good)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
            }
            .padding(.top, 18)
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
                    .fill(CutLook.panel)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private var steps: some View {
        let queue: [CaptionLine] = model.queue
        let marks: [CaptionSteps.Step] = queue.map { line -> CaptionSteps.Step in
            if line.id == model.selectedID { return .current }
            return model.needsLook(line) ? .todo : .done
        }
        return CaptionSteps(steps: marks,
                            onPick: { index in
                                if queue.indices.contains(index) { model.select(queue[index].id) }
                            },
                            onStep: { model.stepPending(forward: $0) })
            // 點的範圍 44 點高，版面上只占那條線的 5 點。
            .padding(.vertical, -19.5)
    }

    @ViewBuilder
    private func oneKeys(_ line: CaptionLine) -> some View {
        if model.needsLook(line), let choice = line.choice {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    CaptionChoiceKey(words: choice.script, icon: "doc.text", source: "稿子") {
                        take(line.text, for: line)
                    }
                    CaptionChoiceKey(words: choice.heard, icon: "ear", source: "聽到") {
                        take(choice.heardText, for: line)
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                HStack(spacing: 10) {
                    CaptionBigKey(title: "再聽一次", icon: "arrow.counterclockwise", isSmall: true) { model.replay() }
                    CaptionBigKey(title: "改字", icon: "pencil", isSmall: true) { startEdit(line, splits: false) }
                }
            }
        } else {
            HStack(spacing: 10) {
                CaptionBigKey(icon: "arrow.counterclockwise", label: "再聽一次") { model.replay() }
                    .frame(width: 72)
                CaptionBigKey(title: "改字", icon: "pencil") { startEdit(line, splits: false) }
                CaptionBigKey(title: "對", icon: "checkmark", isPrimary: true) { accept(line) }
            }
        }
    }

    /// 這句對了，到下一句。清單上的「對」也走這裡。
    private func accept(_ line: CaptionLine) {
        model.confirm(line.id)
        closeIfDone()
    }

    private func take(_ text: String, for line: CaptionLine) {
        model.choose(text, for: line.id)
        closeIfDone()
    }

    /// 一次看一句都對完了：存好回完成頁。從字幕清單打開的還要燒錄，換到全部句子那頁。
    private func closeIfDone() {
        guard model.page == .one, model.pending.isEmpty else { return }
        if fromFinish {
            leave()
        } else {
            model.open(.all)
        }
    }

    // MARK: - 改字、拆開

    private func startEdit(_ line: CaptionLine, splits: Bool) {
        model.pause()
        edit = Edit(id: line.id, splits: splits, before: line.text)
    }

    private func editArea(_ edit: Edit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if edit.splits {
                Text("把游標點到要拆開的地方")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.leading, 4)
            }
            HStack(spacing: 10) {
                CaptionTextBox(
                    text: model.selectedLine?.text ?? "",
                    startsInMiddle: edit.splits,
                    onChange: { model.setText($0, of: edit.id) },
                    onCursor: { model.moveCursor($0, in: edit.id) },
                    onBegin: { model.beganTyping(edit.id) },
                    onEnd: { model.endedTyping() },
                    onReturn: finishEdit
                )
                .padding(.horizontal, 4)
                .background(CutLook.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                }
                Button(action: finishEdit) {
                    IconKeyFace(icon: edit.splits ? "scissors" : "checkmark", isOn: true, size: 60)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(edit.splits ? "從這裡拆開" : "改好了")
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 20)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.95)], startPoint: .top, endPoint: .bottom)
                .frame(height: 260)
                .allowsHitTesting(false)
        }
    }

    /// 改好的字就是對的：算確認過。一次看一句時接著到下一句，清單上改的留在原地。
    private func finishEdit() {
        guard let doing = edit else { return }
        CaptionKeyboard.settle {
            guard edit == doing else { return }
            if doing.splits {
                // 拆不開就留著，讓人再點一次。
                if model.split(doing.id) { edit = nil }
                return
            }
            edit = nil
            let isOne: Bool = model.page == .one
            model.confirm(doing.id, goesOn: isOne)
            if isOne { closeIfDone() }
        }
    }

    // MARK: - 全部句子

    private var allPage: some View {
        GeometryReader { geo in
            let island: CGFloat = geo.safeAreaInsets.top
            let whole: CGFloat = geo.size.height + island + geo.safeAreaInsets.bottom
            VStack(spacing: 0) {
                videoArea(size: CGSize(width: geo.size.width, height: max(260, whole * 0.41)), island: island)
                banners
                lineArea
                bottom
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    private func videoArea(size: CGSize, island: CGFloat) -> some View {
        ZStack(alignment: .top) {
            videoWindow(size)
            VideoShade(top: 130, bottom: 114)
            playerProblem
            VStack(spacing: 0) {
                allTopRow
                Spacer(minLength: 0)
                CaptionPlayerBar(model: model, clock: model.clock)
                    .padding(.bottom, 8)
            }
            .padding(.top, island)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        // 影片比這塊高，看不到的地方不可以接到手指。
        .contentShape(Rectangle())
    }

    /// 影片照寬度填滿，只露出字幕那一截。字幕照真的位置畫，手指可以直接拖、雙指縮放。
    private func videoWindow(_ size: CGSize) -> some View {
        let full: CGFloat = size.width * pictureRatio
        let top: CGFloat = windowTop(full: full, visible: size.height)
        return ZStack {
            CaptionPlayerSurface(player: model.player)
                .contentShape(Rectangle())
                .onTapGesture { model.togglePlay() }
                .accessibilityHidden(true)
            // 字幕平常由影片畫，手指開始拖才換成這一層；平移、連選時不給拖，免得碰到。
            if panel == .none && !model.isPicking {
                CaptionPlacementLayer(model: model, clock: model.clock, isQuiet: true,
                                      onAdjusting: { adjusting in
                                          if adjusting { model.pause() }
                                          model.hideCaptionsInVideo(adjusting)
                                      })
            }
        }
        .frame(width: size.width, height: full)
        .offset(y: top)
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: top)
    }

    /// 影片往上推多少，字幕才會在播放列上面一點。沒拖過的位置是大概的高度。
    private func windowTop(full: CGFloat, visible: CGFloat) -> CGFloat {
        guard full > visible else { return (visible - full) / 2 }
        let style: CaptionStyle = model.project.style
        let middle: CGFloat
        if let spot = style.spot {
            middle = CGFloat(spot.y)
        } else {
            switch style.position {
            case .top: middle = 0.17
            case .middle: middle = 0.5
            case .bottom: middle = 0.62
            }
        }
        return min(0, max(visible - full, visible * 0.72 - middle * full))
    }

    private var allTopRow: some View {
        VideoTopRow(backLabel: backsToStep ? "回上一步" : Self.leaveLabel, onBack: backFromAll) {
            // 沒有東西可以復原時不占位子。
            if model.canUndo {
                undoKey
            }
            // 不用 textformat：中文系統會把它畫成「格式」兩個字。
            IconKey(icon: "paintpalette", label: "樣式") { panel = .style }
                .disabled(panel == .shift || model.isPicking)
            moreMenu
        }
    }

    /// 返回是不是還留在校對裡。
    private var backsToStep: Bool {
        panel == .shift || model.isPicking || (listFromOne && !model.pending.isEmpty)
    }

    private func backFromAll() {
        if panel == .shift {
            model.endShift()
            panel = .none
        } else if model.isPicking {
            model.cancelPicking()
        } else if listFromOne, !model.pending.isEmpty {
            model.open(.one)
        } else {
            leave()
        }
    }

    private var menuTitle: String {
        let count = model.project.pendingCount
        return count > 0 ? "還有 \(count) 句要確認" : "\(model.shownCount) 句字幕"
    }

    private var moreMenu: some View {
        Menu {
            Section(menuTitle) {
                Button("全部確認", systemImage: "checkmark.circle") { model.confirmAll() }
                    .disabled(model.project.pendingCount == 0)
                Button("全部取代", systemImage: "character.cursor.ibeam") {
                    findText = ""
                    replaceText = ""
                    model.pause()
                    askReplace = true
                }
                Button("整支平移", systemImage: "arrow.left.and.right") {
                    model.beginShift()
                    panel = .shift
                }
                // 在影片上就能直接拖，這裡是給不知道的人：樣式頁有寫怎麼做。
                Button("移動字幕、改大小", systemImage: "hand.draw") { panel = .style }
            }
            Section {
                Button("看 SRT", systemImage: "doc.text", action: showSRT)
                // 存過的停用，跟燒好畫面、完成頁一致；結果寫在底列的輸出狀態列。
                Button("原片儲存到照片", systemImage: "film") { model.saveOriginal() }
                    .disabled(model.originalPhoto == .saving || model.originalPhoto == .saved)
                if isBurnedClean {
                    // 燒好沒改過時底列不放「重新燒錄」（研究 21 改善 3），想換解析度再燒從這裡。
                    Button("重新燒錄", systemImage: "flame", action: burn)
                }
                if model.burnedURL != nil {
                    Button("字幕版儲存到照片", systemImage: "photo", action: saveBurned)
                        .disabled(model.burnPhoto == .saving || model.burnPhoto == .saved)
                    Button("分享字幕版", systemImage: "square.and.arrow.up", action: shareBurned)
                    Button("字幕版存到「檔案」", systemImage: "folder", action: exportBurned)
                }
            }
            Section {
                Button("重新對字幕", systemImage: "waveform") {
                    model.pause()
                    askRecognize = true
                }
            }
        } label: {
            IconKeyFace(icon: "ellipsis")
        }
        .accessibilityLabel("更多")
        .disabled(panel == .shift || model.isPicking)
    }

    @ViewBuilder
    private var lineArea: some View {
        if model.project.lines.isEmpty {
            VStack(spacing: 16) {
                Text("沒有聽到可以做字幕的話")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.8))
                CaptionTextButton(title: "重新對字幕") { model.recognizeAgain() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            CaptionLineList(model: model, isLocked: panel == .shift,
                            onEdit: { startEdit($0, splits: false) },
                            onSplit: { startEdit($0, splits: true) },
                            onConfirm: accept)
        }
    }

    // MARK: - 樣式

    /// 影片整個放進來，字幕可以直接拖、雙指縮放。
    private var stylePage: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                VideoTopRow(backLabel: "回上一步", onBack: { panel = .none }) { undoKey }
                CaptionPlayerSurface(player: model.player)
                    .accessibilityHidden(true)
                    .overlay {
                        CaptionPlacementLayer(model: model, clock: model.clock)
                    }
                    .overlay { playerProblem }
                    .frame(width: geo.size.width,
                           height: max(80, min(geo.size.width * pictureRatio, geo.size.height * 0.46)))
                CaptionPlayerBar(model: model, clock: model.clock)
                banners
                styleControls
                bar {
                    CaptionWideButton(title: "完成", prominent: true) { panel = .none }
                }
            }
        }
    }

    private var styleControls: some View {
        ScrollView {
            VStack(spacing: 4) {
                Text("在影片上拖字幕可以換位置，兩指撐開、捏小可以改大小。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                CaptionStylePicker(style: styleBinding)
                    .padding(.top, 8)
                // 新的字幕專案用設定裡的預設樣式；想沿用這次調好的，按這裡存成預設。
                CaptionTextButton(title: "以後的新字幕都用這個樣式") {
                    settings.captionStyle = model.project.style
                    model.show("新的字幕專案會用這個樣式")
                }
                .disabled(settings.captionStyle == model.project.style)
                .opacity(settings.captionStyle == model.project.style ? 0.4 : 1)
            }
            .padding(16)
        }
        .frame(maxHeight: .infinity)
    }

    private var styleBinding: Binding<CaptionStyle> {
        Binding<CaptionStyle>(
            get: { model.project.style },
            set: { model.setStyle($0) }
        )
    }

    // MARK: - 下面一排

    /// 從完成頁來的平常不放：不燒錄，按返回回完成頁，在那裡匯出時才一次做進去。
    @ViewBuilder
    private var bottom: some View {
        if panel == .shift {
            bar { shiftBar }
        } else if model.isPicking {
            bar { pickBar }
        } else if !fromFinish {
            bar { burnBar }
        } else if showsOutput {
            bar { outputRows }
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 8) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(CutLook.editorBar.ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder
    private var burnBar: some View {
        if showsOutput {
            outputRows
        }
        if model.has4K, !isBurnedClean, model.project.canBurn {
            HStack(spacing: 10) {
                ForEach(CaptionResolution.allCases) { resolution in
                    CaptionChip(title: resolution.label, selected: model.resolution == resolution) {
                        model.resolution = resolution
                    }
                }
            }
        }
        HStack(spacing: 10) {
            burnButtons
        }
        if model.project.isBurnStale, model.project.canBurn {
            Text("照片裡的舊字幕版不會自動刪掉")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity)
        }
    }

    /// 燒錄鍵：還有黃的寫「還差 N 句」，點了跳到下一句黃的；燒好沒改過換成分享、存到「檔案」（30-prototype-spec E1、E2）。
    @ViewBuilder
    private var burnButtons: some View {
        let count = model.project.pendingCount
        if count > 0 {
            CaptionWideButton(title: "還差 \(count) 句", trailingIcon: "chevron.down", prominent: false) {
                hideKeyboard()
                DispatchQueue.main.async {
                    model.stepPending(forward: true)
                }
            }
            .accessibilityLabel("還差 \(count) 句，跳到下一句要確認的")
        } else if isBurnedClean {
            CaptionWideButton(title: "分享", icon: "square.and.arrow.up", prominent: true, action: shareBurned)
            CaptionWideButton(title: "存到「檔案」", icon: "folder", prominent: false, action: exportBurned)
        } else {
            CaptionWideButton(title: burnTitle, prominent: true, action: burn)
                .disabled(!model.project.canBurn)
        }
    }

    /// 燒好了、之後沒改過字幕或樣式。
    private var isBurnedClean: Bool {
        model.burnedURL != nil && !model.project.isBurnStale && model.project.pendingCount == 0
    }

    private func burn() {
        hideKeyboard()
        // 開始燒之前先問，不要讓人等完才看到付費頁。
        guard passed(.burn) else { return }
        DispatchQueue.main.async {
            model.startBurn()
        }
    }

    /// 連選中：取消、確認這 N 句。
    private var pickBar: some View {
        VStack(spacing: 8) {
            Text("點上下相鄰的黃句可以接著選")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.72))
            HStack(spacing: 10) {
                CaptionWideButton(title: "取消", prominent: false) { model.cancelPicking() }
                    .frame(maxWidth: 120)
                CaptionWideButton(title: "確認這 \(model.picked.count) 句", icon: "checkmark", prominent: true) {
                    model.confirmPicked()
                }
            }
        }
    }

    // MARK: - 輸出狀態列（30-prototype-spec E2，和完成頁同一份）

    /// 燒好了、或動過原片才列；還沒燒也沒存過時底列照舊。
    private var showsOutput: Bool {
        model.burnedURL != nil || model.originalPhoto != .idle
    }

    private var outputRows: some View {
        OutputStatusBox {
            originalRow
            Divider().overlay(Color.white.opacity(0.12))
            captionedRow
        }
    }

    private var originalRow: OutputStatusRow {
        switch model.originalPhoto {
        case .idle:
            return OutputStatusRow(label: "原片", value: "還沒存", actionTitle: "儲存到照片",
                                   actionLabel: "原片儲存到照片") { model.saveOriginal() }
        case .saving:
            return OutputStatusRow(label: "原片", value: "儲存中…", busy: true)
        case .saved:
            return OutputStatusRow(label: "原片", value: "已存到照片", done: true)
        case .denied:
            return OutputStatusRow(label: "原片", value: "沒有照片權限，存不進去", tone: .yellow,
                                   actionTitle: "前往設定", action: openSettings)
        case .failed:
            return OutputStatusRow(label: "原片", value: "原片還在，沒存進照片", tone: .yellow,
                                   actionTitle: "再存一次", actionLabel: "原片再存一次到照片") { model.saveOriginal() }
        }
    }

    private var captionedRow: OutputStatusRow {
        guard model.burnedURL != nil else {
            return OutputStatusRow(label: "字幕版", value: "還沒做")
        }
        switch model.burnPhoto {
        case .saved:
            if model.project.isBurnStale {
                return OutputStatusRow(label: "字幕版", value: "已燒好・照片裡是改之前的版本",
                                       tone: .white.opacity(0.72))
            }
            return OutputStatusRow(label: "字幕版", value: "已燒好・已存到照片", done: true)
        case .saving:
            return OutputStatusRow(label: "字幕版", value: "已燒好・儲存中…", busy: true)
        case .denied:
            return OutputStatusRow(label: "字幕版", value: "已燒好・沒有照片權限", tone: .yellow,
                                   actionTitle: "前往設定", action: openSettings)
        case .failed:
            return OutputStatusRow(label: "字幕版", value: "已燒好・沒存進照片", tone: .yellow,
                                   actionTitle: "再存一次", actionLabel: "字幕版再存一次到照片", action: saveBurned)
        case .idle:
            // 這次沒經手存照片（例如從字幕清單打開），不知道照片裡有沒有，只寫燒好了。
            return OutputStatusRow(label: "字幕版", value: model.project.isBurnStale ? "已燒好・之後改過字幕" : "已燒好")
        }
    }

    private var burnTitle: String {
        let count = model.project.pendingCount
        if count > 0 { return "還差 \(count) 句" }
        if !model.project.canBurn { return "沒有要燒的句子" }
        return model.project.burnedFile == nil ? "燒錄" : "重新燒錄"
    }

    @ViewBuilder
    private var shiftBar: some View {
        let gone = model.shiftedOutCount
        if gone > 0 {
            Text(CaptionEditorModel.shiftedOut(gone))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.yellow)
        }
        HStack(spacing: 10) {
            CaptionChip(title: "－0.1", selected: false) { model.shift(by: -0.1) }
                .accessibilityLabel("全部早 0.1 秒")
            Text(shiftText)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(minWidth: 84)
            CaptionChip(title: "＋0.1", selected: false) { model.shift(by: 0.1) }
                .accessibilityLabel("全部晚 0.1 秒")
            CaptionChip(title: "完成", selected: true) {
                model.endShift()
                panel = .none
            }
        }
    }

    private var shiftText: String {
        let offset = model.shiftOffset ?? 0
        return String(format: "%+.1f 秒", offset == 0 ? 0 : offset)
    }

    @ViewBuilder
    private var noteBubble: some View {
        if let note = model.note {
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

    // MARK: - 動作

    /// 最後的字先寫進檔案再關。
    private func leave() {
        hideKeyboard()
        // 收鍵盤時，正在組的字會在這一輪送進來，等它進來再存。
        DispatchQueue.main.async {
            model.finish { saved in
                if saved {
                    dismiss()
                } else {
                    askLeave = true
                }
            }
        }
    }

    /// 燒好畫面按「完成」：從完成頁來的直接回完成頁，完成頁會照實寫字幕版存到哪了。
    private func burnDone() {
        if model.returnsToDone {
            leave()
        } else {
            model.dismissBurn()
        }
    }

    /// 後製成品帶出去之前先問額度。不行就跳付費頁，回 false。
    private func passed(_ action: PassAction) -> Bool {
        guard !model.allowsPass else { return true }
        hideKeyboard()
        model.pause()
        sheet = .paywall(action)
        return false
    }

    /// 付費頁關掉了：買好就接著做原本要做的，選了存原片就直接存。
    private func paywallClosed() {
        guard let next = afterPaywall else { return }
        afterPaywall = nil
        switch next {
        case .unlocked(let action):
            model.show(PassText.boughtTitle)
            switch action {
            case .burn: burn()
            case .saveBurned: saveBurned()
            case .shareBurned: shareBurned()
            case .exportBurned: exportBurned()
            case .srt: showSRT()
            }
        case .original:
            // 存到哪一步寫在底列的輸出狀態列。
            if model.originalPhoto == .saved { model.show(PassText.originalSaved) }
            model.saveOriginal()
        }
    }

    private func saveBurned() {
        guard passed(.saveBurned) else { return }
        model.saveBurnedToPhotos()
    }

    private func showSRT() {
        guard passed(.srt) else { return }
        hideKeyboard()
        model.pause()
        sheet = .srt(CaptionBridge.srt(model.project))
    }

    private func shareBurned() {
        guard let url = model.burnedURL, passed(.shareBurned) else { return }
        hideKeyboard()
        model.pause()
        model.countPass()
        sheet = .share(url)
    }

    /// 字幕版存到「檔案」，可以選 iCloud Drive。存的是複本。
    private func exportBurned() {
        guard let url = model.burnedURL, sheet == nil, exportPrepared == nil, passed(.exportBurned) else { return }
        hideKeyboard()
        model.pause()
        Task { @MainActor in
            do {
                let prepared = try await FileExport.prepare(url, label: "字幕版")
                exportPrepared = prepared
                sheet = .files(prepared)
            } catch {
                model.show("沒辦法存到檔案：\(error.localizedDescription)")
            }
        }
    }

    private func sheetClosed() {
        if let prepared = exportPrepared { FileExport.cleanUp(prepared) }
        exportPrepared = nil
        paywallClosed()
    }

    private func hideKeyboard() {
        CaptionKeyboard.hide()
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

@MainActor
private enum CaptionKeyboard {
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// 先收鍵盤，等最後的字（注音組到一半的）在這一輪送進來，再做會動到句子的事。
    static func settle(_ action: @escaping () -> Void) {
        hide()
        DispatchQueue.main.async {
            action()
        }
    }
}

/// 連網辨識的提醒，按鈕旁邊那一行小字。
struct CaptionNetworkLine: View {
    var body: some View {
        Text("聲音會送到 Apple 辨識")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.6))
    }
}

/// 44pt 以上的圖示按鈕。
struct CaptionIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.white.opacity(isEnabled ? 1 : 0.3))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - 影片

/// 只有畫面，沒有系統的播放控制，不會蓋住字幕。
private struct CaptionPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    /// 填滿、裁掉多的；不然就整個放進來。
    var fills = false

    func makeUIView(context: Context) -> CaptionPlayerUIView {
        let view = CaptionPlayerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: CaptionPlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        let gravity: AVLayerVideoGravity = fills ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
    }

    static func dismantleUIView(_ view: CaptionPlayerUIView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

private final class CaptionPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass 已經指定，一定是它。
        layer as! AVPlayerLayer
    }
}

/// 只有這一條跟著時間重畫。
private struct CaptionPlayerBar: View {
    @ObservedObject var model: CaptionEditorModel
    @ObservedObject var clock: CaptionClock

    var body: some View {
        PlayerBar(time: clock.time, length: model.playLength, isPlaying: model.isPlaying,
                  onPlay: { model.togglePlay() },
                  onScrub: { model.scrub(to: $0) },
                  onScrubBegan: { model.pause() })
    }
}

enum CaptionTime {
    /// 1:03.4
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00.0" }
        let tenths = Int((seconds * 10).rounded(.down))
        return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}

// MARK: - 句子清單

/// 照時間排，要確認的是黃字。
private struct CaptionLineList: View {
    @ObservedObject var model: CaptionEditorModel
    /// 整支平移中：點一句照樣跳過去聽，但不能改。
    let isLocked: Bool
    let onEdit: (CaptionLine) -> Void
    let onSplit: (CaptionLine) -> Void
    let onConfirm: (CaptionLine) -> Void
    /// 連選拖曳用的各句位置。不是發佈的，捲動時一直在變也不會讓清單重畫。
    @State private var drag = CaptionPickDrag()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onAppear {
                    // 清單排好了才捲得過去。
                    DispatchQueue.main.async {
                        if let selected = model.selectedID { proxy.scrollTo(selected, anchor: .center) }
                    }
                }
                .onChange(of: model.selectedID) { _, _ in
                    scrollToSelected(proxy)
                }
                .onChange(of: model.focusTick) { _, _ in
                    // 「還差 N 句」跳到同一句（只剩一句黃的）也捲回去。
                    scrollToSelected(proxy)
                }
        }
    }

    private func scrollToSelected(_ proxy: ScrollViewProxy) {
        guard let selected = model.selectedID else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            proxy.scrollTo(selected, anchor: .center)
        }
    }

    private var list: some View {
        let gone: Set<UUID> = model.cutIDs
        return List {
            if model.hiddenCount > 0 {
                hiddenSwitch
            }
            ForEach(model.listed) { line in
                row(line, gone: gone)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(maxHeight: .infinity)
        // 長按黃的一句、不放直接滑：滑過的黃句都選起來。
        .background { LongPressDrag(onBegan: pressBegan, onMoved: dragMoved, onEnded: pressEnded) }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { drag.bounds = geo.frame(in: .global) }
                    .onChange(of: geo.frame(in: .global)) { _, frame in drag.bounds = frame }
            }
        }
        .sensoryFeedback(.selection, trigger: model.picked.count) { old, now in now > 0 && old != now }
    }

    /// 長按成立。按在不是黃的句子上就什麼都不做。
    private func pressBegan(at place: CGPoint) {
        guard !isLocked, !model.isPicking, let id = drag.line(atY: place.y),
              model.pending.contains(where: { $0.id == id }) else { return }
        drag.pressing = id
        drag.hover = nil
        model.beginDragPick(id)
    }

    private func dragMoved(to place: CGPoint) {
        guard model.isDragPicking, drag.pressing != nil,
              let over = drag.line(atY: place.y), drag.hover != over else { return }
        drag.hover = over
        model.dragPick(to: over)
    }

    private func pressEnded() {
        guard drag.pressing != nil else { return }
        drag.lifted()
        model.endDragPick()
    }

    private var hiddenSwitch: some View {
        Toggle(isOn: $model.showsHidden) {
            Text("看不會出現的 \(model.hiddenCount) 句")
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .monospacedDigit()
        }
        .toggleStyle(.switch)
        .tint(Theme.switchOn)
        .listRowInsets(EdgeInsets(top: 2, leading: 26, bottom: 2, trailing: 26))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func row(_ line: CaptionLine, gone: Set<UUID>) -> some View {
        CaptionLineRow(
            line: line,
            isCut: gone.contains(line.id),
            // 跟影片上的播放時間同一個基準，剪過的往前移。
            start: model.timeline.outputTime(for: line.start),
            end: model.timeline.outputTime(for: line.end),
            isSelected: model.selectedID == line.id,
            isPlaying: model.playingID == line.id,
            canMerge: model.selectedID == line.id && model.canMerge(line),
            isLocked: isLocked,
            isPicking: model.isPicking,
            isPicked: model.picked.contains(line.id),
            emphasizes: model.project.style.emphasize,
            // 只有展開的那句要知道放大哪個詞，其他句不用每次重算。
            emphasis: model.selectedID == line.id ? model.emphasisWord(of: line.id) : nil,
            drag: drag,
            model: model,
            onEdit: { onEdit(line) },
            onSplit: { onSplit(line) },
            onConfirm: { onConfirm(line) }
        )
        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// 連選拖曳：各句在螢幕上的位置，和這次按壓的狀態。
/// 故意不發佈：捲動時位置一直在變，只有手指拖的時候才來查。
private final class CaptionPickDrag {
    /// 清單在螢幕上的範圍。手指拖出清單外就當成在最上面或最下面那一句。
    var bounds: CGRect = .zero
    /// 長按成立、手指還沒放開的那一句。
    var pressing: UUID?
    /// 手指上一次在哪一句上，換句才去算選取。
    var hover: UUID?
    private var frames: [UUID: CGRect] = [:]
    private var liftedAt: Date?

    func setFrame(_ frame: CGRect, of id: UUID) {
        frames[id] = frame
    }

    func removeFrame(of id: UUID) {
        frames[id] = nil
    }

    func lifted() {
        pressing = nil
        hover = nil
        liftedAt = Date()
    }

    /// 長按的手指剛放開：這時候跟著來的點擊不算，不然剛選起來的那句又被點掉。
    var justLifted: Bool {
        guard let liftedAt else { return false }
        return Date().timeIntervalSince(liftedAt) < 0.3
    }

    /// 這個高度落在哪一句上。落在兩句中間的縫就算比較近的那句。
    func line(atY y: CGFloat) -> UUID? {
        let inside: CGFloat = bounds.height > 0 ? min(max(y, bounds.minY), bounds.maxY) : y
        var best: UUID?
        var bestGap: CGFloat = .greatestFiniteMagnitude
        for (id, frame) in frames {
            let gap: CGFloat = inside < frame.minY ? frame.minY - inside : max(0, inside - frame.maxY)
            if gap < bestGap {
                best = id
                bestGap = gap
            }
        }
        return best
    }
}

/// 把這一句在螢幕上的位置報給連選拖曳。捲動時跟著更新，滑出畫面就拿掉。
private struct CaptionRowFrameReader: View {
    let id: UUID
    let drag: CaptionPickDrag

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { drag.setFrame(geo.frame(in: .global), of: id) }
                .onChange(of: geo.frame(in: .global)) { _, frame in drag.setFrame(frame, of: id) }
                .onDisappear { drag.removeFrame(of: id) }
        }
        .allowsHitTesting(false)
    }
}

private struct CaptionLineRow: View {
    let line: CaptionLine
    /// 整句被剪輯剪掉了。
    let isCut: Bool
    /// 在剪好的影片裡從第幾秒到第幾秒。
    let start: Double
    let end: Double
    let isSelected: Bool
    let isPlaying: Bool
    let canMerge: Bool
    let isLocked: Bool
    /// 連選中：句子都收起來，點一句是接著選。
    let isPicking: Bool
    let isPicked: Bool
    /// 字幕樣式開著重點字放大。
    let emphasizes: Bool
    /// 這句現在放大的詞（自動挑的或自己選的）。沒有是 nil。
    let emphasis: String?
    /// 連選拖曳共用的那一份：各句的位置、現在按著哪一句。
    let drag: CaptionPickDrag
    /// 只拿來叫動作，不跟著它重畫。
    let model: CaptionEditorModel
    let onEdit: () -> Void
    let onSplit: () -> Void
    let onConfirm: () -> Void

    private var isExpanded: Bool { isSelected && !isLocked && !isPicking }
    /// 還要人看過。整句剪掉的不用。
    private var needsLook: Bool { line.blocksBurning && !isCut }
    private var isGone: Bool { line.isHidden || isCut }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                words
                if isExpanded {
                    editKey
                } else if !needsLook && !isGone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.good)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, isExpanded ? 4 : 0)
            if isExpanded {
                expanded
            }
        }
        .padding(.top, isExpanded ? 6 : 0)
        .padding(.bottom, isExpanded ? 12 : 0)
        .padding(.horizontal, isExpanded ? 12 : 16)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background { CaptionRowFrameReader(id: line.id, drag: drag) }
        .accessibilityAction(named: "從這句開始連選") { startPicking() }
    }

    private var rowBackground: Color {
        if isPicked { return Theme.accent.opacity(0.16) }
        return isExpanded ? CutLook.key : Color.clear
    }

    /// 點句子：平常是選這句、跳過去播；連選中是接著選。
    private func tapped() {
        if isPicking {
            guard !model.isDragPicking, !drag.justLifted else { return }
            model.togglePick(line.id)
        } else {
            guard drag.pressing == nil, !drag.justLifted else { return }
            model.select(line.id)
        }
    }

    /// 長按黃的那句開始連選，只能往上下相鄰的黃句延伸（帳本 #11：連選算確認過）。
    private func startPicking() {
        guard !isLocked, !isPicking, needsLook else { return }
        model.startPicking(line.id)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.text.isEmpty ? " " : line.text)
                .font(.title3.weight(weight))
                .foregroundStyle(ink)
                .strikethrough(isGone)
                .accessibilityValue(spokenState)
                .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(needsLook ? CutLook.warn : CutLook.text60)
            }
        }
        .frame(maxWidth: .infinity, minHeight: isExpanded ? 52 : 60, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: tapped)
    }

    private var weight: Font.Weight {
        if isExpanded { return .bold }
        return isPlaying ? .semibold : .medium
    }

    private var ink: Color {
        if isGone { return Color.white.opacity(0.4) }
        if needsLook { return CutLook.warn }
        return isExpanded ? Theme.accent : Color.white
    }

    private var spokenState: String {
        if isGone { return "" }
        return needsLook ? "要確認" : "已確認"
    }

    /// 為什麼不會出現；點開的黃句寫為什麼要看，數字或關鍵的字不一樣就寫兩邊各是什麼。
    private var note: String? {
        if line.isHidden {
            return line.status == .missing ? "沒講到，不會出現在影片上" : "隱藏了，不會出現在影片上"
        }
        if isCut { return "剪掉了，不會出現在影片上" }
        guard needsLook, isExpanded else { return nil }
        return [statusText, line.doubtNote ?? ""].filter { !$0.isEmpty }.joined(separator: "・")
    }

    private var statusText: String {
        switch line.status {
        case .matched: return ""
        case .uncertain: return "對不太上"
        case .missing: return "沒講到"
        case .extra: return "稿子沒有"
        case .heard: return "聽出來的"
        case .unrecognized: return "沒辨識到"
        }
    }

    private var editKey: some View {
        Button(action: onEdit) {
            PartIconView("pencil", size: 24)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("改字")
    }

    // MARK: 展開

    @ViewBuilder
    private var expanded: some View {
        if needsLook, line.status == .uncertain,
           let scriptText = line.scriptText, let heardText = line.heardText, scriptText != heardText {
            choice("用稿子的", scriptText)
            choice("用聽到的", heardText)
        }
        TileRow {
            TileKey("拆開", icon: "arrow.left.and.line.vertical.and.arrow.right", height: 76, action: onSplit)
            TileKey("併下句", icon: "arrow.down.to.line", height: 76) { model.mergeNext(line.id) }
                .disabled(!canMerge)
            TileKey(line.isHidden ? "顯示" : "隱藏", icon: line.isHidden ? "eye" : "eye.slash", height: 76) {
                model.toggleHidden(line.id)
            }
        }
        timeRow
        emphasisPicker
        if needsLook {
            WideKey("對", icon: "checkmark", height: 52, action: onConfirm)
        }
    }

    private func choice(_ title: String, _ text: String) -> some View {
        Button {
            model.choose(text, for: line.id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Text(text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var timeRow: some View {
        HStack(spacing: 0) {
            nudgeKey("minus", "早 0.1 秒出現", by: -0.1)
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Image(systemName: "clock")
                if !isCut {
                    Text(CaptionTime.text(start))
                        .monospacedDigit()
                }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isCut ? "剪掉了" : "從 \(CaptionTime.text(start)) 到 \(CaptionTime.text(end))")
            Spacer(minLength: 4)
            nudgeKey("plus", "晚 0.1 秒出現", by: 0.1)
        }
        .frame(minHeight: 48)
        .background(CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func nudgeKey(_ icon: String, _ label: String, by delta: Double) -> some View {
        Button {
            model.nudge(line.id, by: delta)
        } label: {
            PartIconView(.symbol(icon), size: 24)
                .foregroundStyle(.white)
                .frame(width: 52, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 重點字放大：這句放大哪個詞，或不放大。自己選過的存在句子裡（CaptionLine.emphasis）。
    @ViewBuilder
    private var emphasisPicker: some View {
        let choices: [String] = emphasizes ? CaptionEmphasis.choices(in: line.text) : []
        if !choices.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(line.emphasis == nil ? "放大的字（自動挑的）" : "放大的字")
                        .font(.caption)
                        .foregroundStyle(CutLook.text72)
                    Spacer(minLength: 4)
                    if line.emphasis != nil {
                        Button {
                            model.setEmphasis(nil, of: line.id)
                        } label: {
                            Text("改回自動")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(choices, id: \.self) { word in
                            emphasisChip(word, selected: emphasis == word, label: "放大「\(word)」") {
                                model.setEmphasis(word, of: line.id)
                            }
                        }
                        emphasisChip("不放大", selected: emphasis == nil, label: "這句不放大") {
                            model.setEmphasis("", of: line.id)
                        }
                    }
                }
            }
        }
    }

    private func emphasisChip(_ title: String, selected: Bool, label: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(selected ? Theme.good : CutLook.sheetKey, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - SRT

/// 看 SRT 的內容，可以分享成檔案。看不扣額度；按了分享才記一支，記過（或買過）的字才可以直接複製。
private struct CaptionSRTView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var pass = PurchaseStore.shared
    let text: String
    let projectID: UUID
    let onShare: () -> Void
    let makeFile: () throws -> URL

    @State private var file: URL?
    @State private var problem: String?
    @State private var shared: ExportFile?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 16)
                }
                if pass.ledger.wouldCount(projectID) {
                    // 這時候複製走就等於沒記到，先不給選字。
                    Text("想複製這些字，先按右上角的分享。")
                        .font(.footnote)
                        .foregroundStyle(CutLook.text72)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    words
                        .textSelection(.disabled)
                } else {
                    words
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("SRT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let file {
                        Button {
                            onShare()
                            shared = ExportFile(url: file)
                        } label: {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .labelStyle(.iconOnly)
                        }
                    }
                }
            }
        }
        .sheet(item: $shared) { file in
            ShareSheet(items: [file.url])
        }
        .onAppear {
            do {
                file = try makeFile()
            } catch {
                problem = "SRT 檔寫不出來：\(error.localizedDescription)"
            }
        }
    }

    private var words: some View {
        Text(text)
            .font(.body.monospaced())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
    }
}
