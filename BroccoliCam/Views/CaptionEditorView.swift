import SwiftUI
import AVFoundation
import UIKit

/// 要打開哪一個字幕專案。
struct CaptionTicket: Identifiable, Equatable {
    let id: UUID
}

/// 字幕校對頁。上面是影片（看到的就是會燒的樣子），下面是句子清單。當 fullScreenCover 的內容。
struct CaptionEditorView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: CaptionEditorModel

    private enum Panel {
        case none
        case style
        case shift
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
    @State private var keyboardUp = false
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
                Button("取消", role: .cancel) {}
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
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardUp = false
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

    private var editor: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topBar
                CaptionPlayerSurface(player: model.player)
                    .frame(width: geo.size.width, height: videoHeight(in: geo.size))
                    .contentShape(Rectangle())
                    .onTapGesture { model.togglePlay() }
                    .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
                    .accessibilityAddTraits(.isButton)
                    .overlay {
                        // 樣式頁：字幕改由這一層畫，可以直接拖、雙指縮放。
                        // 平常字幕由影片畫，手指開始拖才換成這一層；打字、平移時不給拖，免得碰到。
                        if panel == .style || (panel == .none && !keyboardUp && !model.isPicking) {
                            CaptionPlacementLayer(model: model, clock: model.clock, isQuiet: panel != .style,
                                                  onAdjusting: { adjusting in
                                                      if adjusting { model.pause() }
                                                      model.hideCaptionsInVideo(adjusting || panel == .style)
                                                  })
                        }
                    }
                    .overlay { playerProblem }
                CaptionTransport(model: model, clock: model.clock)
                if let message = model.saveError {
                    ScriptErrorBanner(message: message) {
                        model.saveError = nil
                    }
                } else if !keyboardUp, let problem = model.recognitionProblem {
                    // 打字時讓位給句子。
                    ScriptErrorBanner(message: problem) {
                        model.hideRecognitionProblem()
                    }
                }
                if showsCounter {
                    counterRow
                }
                middle
                if !keyboardUp {
                    bottom
                }
            }
        }
        .overlay(alignment: .center) {
            noteBubble
        }
    }

    /// 鍵盤出來時可用的高度變小，影片跟著縮，句子清單才有地方。
    /// 樣式頁要在影片上拖字幕，影片放大一點，下面的按鈕和滑桿捲得到就好。
    private func videoHeight(in size: CGSize) -> CGFloat {
        // 影片載入好就照真的長寬比，沒載入好先照直橫式猜。
        let canvas: CGSize = model.canvasSize
        let ratio: CGFloat = canvas.width > 0 && canvas.height > 0
            ? canvas.height / canvas.width
            : (model.project.isLandscape ? 9.0 / 16.0 : 16.0 / 9.0)
        let natural: CGFloat = size.width * ratio
        // 還有黃句要看的時候影片小一點，句子和「確認」才露得出來。
        let list: CGFloat = model.project.pendingCount > 0 ? 0.30 : 0.42
        let share: CGFloat = keyboardUp ? 0.30 : (panel == .style ? 0.52 : list)
        return max(80, min(natural, size.height * share))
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

    private var topBar: some View {
        HStack(spacing: 0) {
            CaptionIconButton(icon: "xmark", label: "關閉", action: leave)
            Spacer(minLength: 4)
            Text(title)
                .font(.headline)
                .foregroundStyle(model.project.pendingCount > 0 ? Color.yellow : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            CaptionIconButton(icon: "arrow.uturn.backward", label: "復原") {
                CaptionKeyboard.settle { model.undo() }
            }
            .disabled(!model.canUndo || panel == .shift || model.isPicking)
            moreMenu
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    private var title: String {
        let count = model.project.pendingCount
        if count > 0 { return "還有 \(count) 句要確認" }
        return model.project.lines.isEmpty ? "沒有字幕" : "都確認了"
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button("全部確認", systemImage: "checkmark.circle") {
                    CaptionKeyboard.settle { model.confirmAll() }
                }
                .disabled(model.project.pendingCount == 0)
                Button("全部取代", systemImage: "character.cursor.ibeam") {
                    findText = ""
                    replaceText = ""
                    model.pause()
                    CaptionKeyboard.settle { askReplace = true }
                }
                Button("整支平移", systemImage: "arrow.left.and.right") {
                    hideKeyboard()
                    // 收鍵盤時最後的字會在這一輪送進來，等它進來再記下平移的起點。
                    DispatchQueue.main.async {
                        model.beginShift()
                        panel = .shift
                    }
                }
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
                    hideKeyboard()
                    model.pause()
                    askRecognize = true
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多")
        .disabled(panel == .shift || model.isPicking)
    }

    @ViewBuilder
    private var middle: some View {
        if panel == .style {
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
        } else if model.project.lines.isEmpty {
            VStack(spacing: 16) {
                Text("沒有聽到可以做字幕的話")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.8))
                CaptionTextButton(title: "重新對字幕") { model.recognizeAgain() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if model.project.pendingCount > 0, !keyboardUp {
                    // 「確認」是什麼意思（多米 12 月回報）：講清楚黃句是什麼、要做什麼。
                    Text("黃色是沒聽清楚的句子：點一下聽聽看，字對了按確認，不對直接改字。")
                        .font(.footnote)
                        .foregroundStyle(.yellow.opacity(0.9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                }
                if !keyboardUp {
                    if model.project.pendingCount == 0, model.shownCount > 0 {
                        Text("字幕的位置可以直接在影片上拖，兩指撐開、捏小可以改大小。")
                            .font(.footnote)
                            .foregroundStyle(CutLook.text72)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 6)
                    }
                    CaptionListHeader(model: model)
                }
                CaptionLineList(model: model, keyboardUp: keyboardUp, isLocked: panel == .shift)
            }
        }
    }

    private var styleBinding: Binding<CaptionStyle> {
        Binding<CaptionStyle>(
            get: { model.project.style },
            set: { model.setStyle($0) }
        )
    }

    // MARK: - 下面一排

    @ViewBuilder
    private var bottom: some View {
        VStack(spacing: 8) {
            switch panel {
            case .none:
                burnBar
            case .style:
                CaptionWideButton(title: "完成", prominent: true) { panel = .none }
            case .shift:
                shiftBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder
    private var burnBar: some View {
        if model.isPicking {
            pickBar
        } else {
            VStack(spacing: 8) {
                if showsOutput {
                    outputRows
                }
                if fromFinish {
                    finishRow
                } else if model.has4K, !isBurnedClean, model.project.canBurn {
                    HStack(spacing: 10) {
                        ForEach(CaptionResolution.allCases) { resolution in
                            CaptionChip(title: resolution.label, selected: model.resolution == resolution) {
                                model.resolution = resolution
                            }
                        }
                    }
                }
                if !fromFinish {
                HStack(spacing: 10) {
                    // 不用 textformat：中文系統會把它畫成「格式」兩個字，變成「格式 樣式」。
                    CaptionWideButton(title: "樣式", icon: "paintpalette", prominent: false) {
                        hideKeyboard()
                        panel = .style
                    }
                    .frame(maxWidth: isBurnedClean ? 96 : 120)
                    burnButtons
                }
                }
                if !fromFinish, model.project.isBurnStale, model.project.canBurn {
                    Text("照片裡的舊字幕版不會自動刪掉")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// 從完成頁來的底列：樣式、還差幾句或「校對好了，回去匯出」。不燒錄，回完成頁按「匯出到照片」才一次做進去。
    private var finishRow: some View {
        let count = model.project.pendingCount
        return HStack(spacing: 10) {
            CaptionWideButton(title: "樣式", icon: "paintpalette", prominent: false) {
                hideKeyboard()
                panel = .style
            }
            .frame(maxWidth: 120)
            if count > 0 {
                CaptionWideButton(title: "還差 \(count) 句", trailingIcon: "chevron.down", prominent: false) {
                    hideKeyboard()
                    DispatchQueue.main.async {
                        model.stepPending(forward: true)
                    }
                }
                .accessibilityLabel("還差 \(count) 句，跳到下一句要確認的")
            } else {
                CaptionWideButton(title: "校對好了，回去匯出", icon: "checkmark", prominent: true, action: leave)
            }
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

    // MARK: - 計數列（30-prototype-spec E1：標題寫還有幾句，這列寫第幾句／共幾句）

    private var showsCounter: Bool {
        panel == .none && !keyboardUp && model.project.pendingCount > 0
    }

    private var counterText: String {
        let total = model.project.pendingCount
        guard let position = model.pendingPosition else { return "－／\(total)" }
        return "\(position)／\(total)"
    }

    private var counterRow: some View {
        let total = model.project.pendingCount
        let position = model.pendingPosition
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("要確認的句子")
                    .foregroundStyle(.white.opacity(0.85))
                Text(counterText)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(.yellow)
            }
            .font(.subheadline)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(position.map { "要確認的句子，第 \($0) 句，共 \(total) 句" }
                                ?? "要確認的句子，共 \(total) 句")
            Spacer(minLength: 4)
            CaptionIconButton(icon: "chevron.up", label: "上一句要確認的") {
                CaptionKeyboard.settle { model.stepPending(forward: false) }
            }
            CaptionIconButton(icon: "chevron.down", label: "下一句要確認的") {
                CaptionKeyboard.settle { model.stepPending(forward: true) }
            }
        }
        .disabled(model.isPicking || panel == .shift)
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(height: 48)
        .background(Color(white: 0.11))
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
        guard !PurchaseStore.shared.allows(model.id) else { return true }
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

    func makeUIView(context: Context) -> CaptionPlayerUIView {
        let view = CaptionPlayerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: CaptionPlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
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

/// 播放鍵、進度條、時間。只有這一條跟著時間重畫。
private struct CaptionTransport: View {
    @ObservedObject var model: CaptionEditorModel
    @ObservedObject var clock: CaptionClock

    private var duration: Double { max(0.1, model.playLength) }

    var body: some View {
        HStack(spacing: 6) {
            CaptionIconButton(icon: model.isPlaying ? "pause.fill" : "play.fill",
                              label: model.isPlaying ? "暫停" : "播放") {
                model.togglePlay()
            }
            Slider(value: position, in: 0...duration) { editing in
                if editing { model.pause() }
            }
            .accessibilityLabel("播放位置")
            Text(CaptionTime.text(clock.time))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.8))
                .frame(minWidth: 56, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
    }

    private var position: Binding<Double> {
        Binding<Double>(
            get: { min(max(0, clock.time), duration) },
            set: { model.scrub(to: $0) }
        )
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

/// 清單上方一列：左邊「N 句字幕」，右邊「顯示不燒的 N 句」開關。沒有不燒的句子時不放開關。
private struct CaptionListHeader: View {
    @ObservedObject var model: CaptionEditorModel

    var body: some View {
        let hidden: Int = model.hiddenCount
        HStack(spacing: 8) {
            Text("\(model.shownCount) 句字幕")
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .monospacedDigit()
            Spacer(minLength: 8)
            if hidden > 0 {
                Toggle(isOn: $model.showsHidden) {
                    Text("看不會出現的 \(hidden) 句")
                        .font(.subheadline)
                        .foregroundStyle(CutLook.text72)
                        .monospacedDigit()
                }
                .toggleStyle(.switch)
                .tint(Theme.switchOn)
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }
}

/// 要確認的排最前面，其餘照時間。
private struct CaptionLineList: View {
    @ObservedObject var model: CaptionEditorModel
    let keyboardUp: Bool
    /// 整支平移中：點一句照樣跳過去聽，但不能改。
    let isLocked: Bool
    /// 連選拖曳用的各句位置。不是發佈的，捲動時一直在變也不會讓清單重畫。
    @State private var drag = CaptionPickDrag()

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: model.selectedID) { _, _ in
                    scrollToSelected(proxy)
                }
                .onChange(of: model.focusTick) { _, _ in
                    // 上下鍵跳到同一句（只剩一句黃的）也捲回去。
                    scrollToSelected(proxy)
                }
                .onChange(of: keyboardUp) { _, up in
                    guard up else { return }
                    // 等鍵盤把版面推上來，正在改的那句才不會被蓋住。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        scrollToSelected(proxy)
                    }
                }
        }
    }

    private func scrollToSelected(_ proxy: ScrollViewProxy) {
        guard let selected = model.selectedID else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(selected, anchor: .top)
        }
    }

    private var list: some View {
        let gone: Set<UUID> = model.cutIDs
        return List {
            // 打開時黃的在前；確認了停在原位，下次打開才重排（研究 21 改善 9）。
            ForEach(model.front) { line in
                row(line, gone: gone)
            }
            ForEach(model.rest) { line in
                row(line, gone: gone)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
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
        CaptionKeyboard.settle {
            // 等鍵盤的這一輪手指可能已經放開：放開了就只選這一句，不算在拖。
            if drag.pressing == id {
                model.beginDragPick(id)
            } else {
                model.startPicking(id)
            }
        }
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
            showsDone: line.isConfirmed && line.status.needsReview && model.frontIDs.contains(line.id),
            emphasizes: model.project.style.emphasize,
            // 只有展開的那句要知道放大哪個詞，其他句不用每次重算。
            emphasis: model.selectedID == line.id ? model.emphasisWord(of: line.id) : nil,
            drag: drag,
            model: model
        )
        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(.white.opacity(0.12))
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
    /// 這次打開後確認的：停在原位，右邊畫綠勾。
    let showsDone: Bool
    /// 字幕樣式開著重點字放大。
    let emphasizes: Bool
    /// 這句現在放大的詞（自動挑的或自己選的）。沒有是 nil。
    let emphasis: String?
    /// 連選拖曳共用的那一份：各句的位置、現在按著哪一句。
    let drag: CaptionPickDrag
    /// 只拿來叫動作，不跟著它重畫。
    let model: CaptionEditorModel

    private var isExpanded: Bool { isSelected && !isLocked && !isPicking }
    /// 還要人看過。整句剪掉的不用。
    private var needsLook: Bool { line.blocksBurning && !isCut }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(markColor)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 8) {
                meta
                doubtNote
                if isExpanded {
                    expanded
                } else {
                    collapsedText
                }
            }
            if !isExpanded && !isLocked && !isPicking && needsLook {
                confirmButton
            } else if !isExpanded && showsDone {
                doneMark
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background { CaptionRowFrameReader(id: line.id, drag: drag) }
        .accessibilityAction(named: "從這句開始連選") { startPicking() }
    }

    private var rowBackground: Color {
        if isPicked { return Theme.accent.opacity(0.16) }
        return isSelected && !isPicking ? Color.white.opacity(0.07) : Color.clear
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
        CaptionKeyboard.settle { model.startPicking(line.id) }
    }

    private var doneMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.title2)
            .foregroundStyle(Theme.good)
            .frame(width: 48, height: 52)
            .accessibilityLabel("已確認")
    }

    private var markColor: Color {
        if needsLook { return .yellow }
        return isPlaying ? Theme.accent : Color.white.opacity(0.18)
    }

    private var meta: some View {
        HStack(spacing: 8) {
            if !isCut {
                Text("\(CaptionTime.text(start)) – \(CaptionTime.text(end))")
                    .monospacedDigit()
            }
            if line.isHidden {
                Text(line.status == .missing ? "沒講到，不會出現在影片上" : "隱藏了，不會出現在影片上")
            } else if isCut {
                Text("剪掉了，不會出現在影片上")
            }
            if needsLook {
                Text(statusText)
                    .foregroundStyle(.yellow)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.6))
        .contentShape(Rectangle())
        .onTapGesture(perform: tapped)
    }

    /// 數字或關鍵的字不一樣，寫出兩邊各是什麼。
    @ViewBuilder
    private var doubtNote: some View {
        if needsLook, let note = line.doubtNote {
            Text(note)
                .font(.caption)
                .foregroundStyle(.yellow)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: tapped)
        }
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

    private var collapsedText: some View {
        Text(line.text.isEmpty ? " " : line.text)
            .font(.body.weight(isPlaying ? .semibold : .regular))
            .foregroundStyle(.white.opacity(line.isHidden || isCut ? 0.4 : 1))
            .strikethrough(line.isHidden || isCut)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: tapped)
            .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }

    private var confirmButton: some View {
        Button {
            CaptionKeyboard.settle { model.confirm(line.id) }
        } label: {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(.yellow)
                .frame(width: 48, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("確認")
    }

    // MARK: 展開

    @ViewBuilder
    private var expanded: some View {
        CaptionTextBox(
            text: line.text,
            onChange: { model.setText($0, of: line.id) },
            onCursor: { model.moveCursor($0, in: line.id) },
            onBegin: { model.beganTyping(line.id) },
            onEnd: { model.endedTyping() }
        )
        if needsLook, line.status == .uncertain,
           let scriptText = line.scriptText, let heardText = line.heardText {
            choice("用稿子的", scriptText)
            choice("用聽到的", heardText)
        }
        tools
        emphasisPicker
        if needsLook {
            CaptionWideButton(title: "確認", icon: "checkmark", prominent: true) {
                CaptionKeyboard.settle { model.confirm(line.id) }
            }
        }
    }

    private func choice(_ title: String, _ text: String) -> some View {
        Button {
            CaptionKeyboard.settle { model.choose(text, for: line.id) }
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
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tools: some View {
        HStack(spacing: 4) {
            tool("scissors", "拆開") {
                CaptionKeyboard.settle { model.split(line.id) }
            }
            tool("arrow.down.to.line", "併下句") {
                CaptionKeyboard.settle { model.mergeNext(line.id) }
            }
            .disabled(!canMerge)
            .opacity(canMerge ? 1 : 0.35)
            tool(line.isHidden ? "eye" : "eye.slash", line.isHidden ? "顯示" : "隱藏") {
                CaptionKeyboard.settle { model.toggleHidden(line.id) }
            }
            tool("minus.circle", "早 0.1") { model.nudge(line.id, by: -0.1) }
            tool("plus.circle", "晚 0.1") { model.nudge(line.id, by: 0.1) }
        }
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
                            CaptionKeyboard.settle { model.setEmphasis(nil, of: line.id) }
                        } label: {
                            Text("改回自動")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(minHeight: 32)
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
        Button {
            CaptionKeyboard.settle(action)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(selected ? Theme.good : Color.white.opacity(0.10), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tool(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.body)
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 改字用的輸入框。SwiftUI 的輸入框在 iOS 17 拿不到游標位置，所以包 UITextView。
private struct CaptionTextBox: UIViewRepresentable {
    let text: String
    let onChange: (String) -> Void
    let onCursor: (Int) -> Void
    let onBegin: () -> Void
    let onEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        view.layer.cornerRadius = 12
        view.layer.cornerCurve = .continuous
        view.font = UIFont.preferredFont(forTextStyle: .title3)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .white
        view.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        view.returnKeyType = .done
        view.keyboardAppearance = .dark
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.text = text
        context.coordinator.known = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.owner = self
        // 只有外面改了才換字；自己打的不要蓋回去，注音組字才不會斷。
        guard text != context.coordinator.known else { return }
        context.coordinator.known = text
        view.text = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(48, fit.height))
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        // 列被收走時字還在組，先收進來。
        coordinator.report(view)
        view.delegate = nil
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var owner: CaptionTextBox
        /// 外面知道的字。
        var known = ""

        init(_ owner: CaptionTextBox) {
            self.owner = owner
        }

        func report(_ view: UITextView) {
            let value: String = view.text ?? ""
            guard value != known else { return }
            known = value
            let owner = self.owner
            // 可能正在更新畫面，晚一輪再送。
            DispatchQueue.main.async {
                owner.onChange(value)
            }
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            let owner = self.owner
            DispatchQueue.main.async {
                owner.onBegin()
            }
        }

        func textViewDidChange(_ view: UITextView) {
            // 組字中先不送。
            guard view.markedTextRange == nil else { return }
            report(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard view.markedTextRange == nil else { return }
            owner.onCursor(view.selectedRange.location)
        }

        func textViewDidEndEditing(_ view: UITextView) {
            // 收鍵盤才組完的字不一定會通知游標動了，拆句要用，補報一次。
            let owner = self.owner
            owner.onCursor(view.selectedRange.location)
            report(view)
            DispatchQueue.main.async {
                owner.onEnd()
            }
        }

        /// 字幕一句一行：按 Enter 就收鍵盤，貼上的換行改成空格。
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText: String) -> Bool {
            guard replacementText.contains(where: { $0.isNewline }) else { return true }
            if replacementText.count == 1 {
                view.resignFirstResponder()
                return false
            }
            let flat = replacementText.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
            if let start = view.position(from: view.beginningOfDocument, offset: range.location),
               let end = view.position(from: start, offset: range.length),
               let target = view.textRange(from: start, to: end) {
                view.replace(target, withText: flat)
                report(view)
            }
            return false
        }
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
