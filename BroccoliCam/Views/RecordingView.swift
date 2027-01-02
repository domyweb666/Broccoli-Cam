import SwiftUI
import AVFoundation

/// 拍攝主畫面：前鏡頭預覽（直放鋪滿螢幕）、提詞、構圖線、錄影控制。
struct RecordingView: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var library: ScriptLibrary
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @StateObject private var viewModel = RecordingViewModel()
    @StateObject private var orientation = OrientationMonitor()
    @StateObject private var companion = CompanionModel()
    @StateObject private var clipPlayer = CompanionClipPlayer()
    /// 分段等決定時「看這段」原地播用的播放器。
    @StateObject private var segmentPlayer = SegmentPreviewPlayer()

    @State private var showScript = false
    @State private var showSettings = false
    /// 主畫面直放時的「素材」「成就」。
    @State private var libraryPage: LibraryPage?
    @State private var showModes = false
    /// 拍攝模式裡正在拉的構圖滑桿。拉的時候半頁只剩那一條。
    @State private var guideDragging: GuideSliderDrag?
    /// 怎麼錄橫式 16:9 的說明。直放從「更多」開，橫放點比例小標。
    @State private var showRatioInfo = false
    @State private var showLook = false
    /// 提詞框調整模式（拖位置、改大小、字級）。錄影中不能進。
    @State private var adjusting = false
    /// 「更多」半頁。
    @State private var showMore = false
    /// 點了提詞，那排鍵出來幾秒。每點一次加一、重新計時；0 是收著。
    @State private var promptTaps = 0
    /// 拖提詞框時的草稿（預覽區座標），放開才存進設定。
    @State private var promptDraft: CGRect?
    /// 「上次沒存的影片」半頁清單。
    @State private var showUnsaved = false
    /// 清單（或設定頁）收起來之後要做的事：打開哪一支、接著錄收著的段落、打開清單。
    @State private var afterSheet: AfterSheet?
    /// 直放時下面那一疊（分段列、收音、錄影鍵）實際量到多高，自己的小窗要在這之上。
    @State private var overlayHeight: CGFloat = 0
    /// 右邊那排鍵量到多高。錄影中收起來也留著，提詞框才不會跳。
    @State private var railHeight: CGFloat = 0
    /// 錄前暖身正在跑（按了「暖身」才有）。
    @State private var warmup: WarmupModel?
    /// 更新後的「新功能」頁蓋滿畫面。這時音量鍵、藍牙鍵都不算數；不能放進 remoteActive，isQuiet 也看它，頁面會自己收掉。
    @State private var noticeCovers = false

    private enum AfterSheet {
        case open(String)
        case resume
        case unsaved
        /// 再看一次教學。
        case guide
    }

    // body 拆成好幾層（版面、狀態監聽、彈出視窗），一整串寫在一起編譯器會算不完。
    var body: some View {
        presented
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .updateNotice(canShow: isQuiet) { covering in
                noticeCovers = covering
                updateHardwareEnabled()
            }
    }

    /// 主畫面安靜、沒有東西蓋著，可以出更新提示。條件照 startWarmup，再加各種視窗和面板。
    private var isQuiet: Bool {
        guard scenePhase == .active, remoteActive, !viewModel.isBusy, viewModel.pending == nil,
              viewModel.precheck == nil, !viewModel.isCaptionEditing else { return false }
        // afterSheet：一頁正在收、下一頁等著打開，中間那一下不算安靜。
        return warmup == nil && !showLook && !showRatioInfo && afterSheet == nil
    }

    /// 版面：預覽、控制列、側邊的快速開關、橫放時的側邊列、畫面優化面板。
    private var layout: some View {
        GeometryReader { geo in
            screen(in: geo.size, insets: geo.safeAreaInsets)
        }
        .background {
            remoteCatcher
        }
    }

    private func screen(in screen: CGSize, insets: EdgeInsets) -> some View {
        let frame: HomeFrame = homeFrame(in: screen, insets: insets)
        let preview: CGSize = frame.preview
        let rect: CGRect = promptRect(in: preview)
        let portrait: Bool = uiAngle == 0

        return ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            previewStack(frame, rect: rect)

            // 要在開關和控制列底下，不然會蓋住、吃掉點擊。往下放一點，跳出來的提示才看得到。
            if settings.showDebug {
                DebugOverlayView()
                    .padding(.top, preview.height * 0.44)
            }

            if isAdjusting {
                promptEditor(preview, rect: rect)
                adjustPanel
            } else {
                // 錄前暖身時主畫面的鍵全部藏起來，只留暖身自己的字和鈕（暖身只在直放出現）。
                Group {
                    if portrait {
                        promptSide(preview, rect: rect)
                        portraitControls
                    } else {
                        sideControls(preview, screenHeight: screen.height)
                        sidewaysControls
                    }
                }
                .opacity(warmup == nil ? 1 : 0)
                .allowsHitTesting(warmup == nil)
            }

            if !portrait {
                sideStrip(previewHeight: preview.height)
            }

            if showLook {
                lookPanel(height: screen.height * 0.38)
            }

            // 錄前檢查有問題時的小卡，蓋在所有東西上面；點小卡外面等於「我改一下」。
            if let card = viewModel.precheck {
                PrecheckCardLayer(card: card, angle: uiAngle,
                                  onGo: { viewModel.precheckGo() },
                                  onFix: { viewModel.precheckFix() })
                    .transition(.opacity)
                    .zIndex(20)
            }

            // 錄前暖身：蓋在預覽上，看得到自己；底下的鍵按不到。
            if let warmup {
                WarmupLayer(model: warmup,
                            onSkip: { endWarmup() },
                            onRecord: { endWarmup(thenRecord: true) },
                            onClose: { endWarmup() },
                            onDone: { companion.nodOnce() })
                    .transition(.opacity)
                    .zIndex(19)
            }
        }
        .frame(width: screen.width, height: screen.height)
        .animation(.easeOut(duration: 0.2), value: viewModel.precheck)
        .animation(.easeOut(duration: 0.2), value: warmup != nil)
        .animation(.easeOut(duration: 0.25), value: showLook)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: frame)
    }

    // MARK: - 版面（直放鋪滿整個螢幕，橫放照舊）

    /// 下面那排離安全區底多遠。
    private static let bottomGap: CGFloat = 10

    /// 直放：提詞和鍵排在安全區裡，自己的畫面鋪到螢幕邊。一律放一個完整的 9:16、超出螢幕的部分看不到，
    /// 臉和構圖線的座標才不用跟著改。「看完整」時縮到剛好放得下、貼著鏡頭。
    /// 橫放照舊：滿寬的 9:16 貼頂，控制列壓在下緣。
    private func homeFrame(in screen: CGSize, insets: EdgeInsets) -> HomeFrame {
        guard uiAngle == 0 else {
            let height: CGFloat = min(screen.width * 16 / 9, screen.height)
            let size = CGSize(width: height * 9 / 16, height: height)
            let full = CGRect(origin: .zero, size: size)
            return HomeFrame(preview: size, stage: full, camera: full, stageCorner: 14, cameraCorner: 0)
        }
        let stage = CGRect(x: -insets.leading, y: -insets.top,
                           width: screen.width + insets.leading + insets.trailing,
                           height: screen.height + insets.top + insets.bottom)
        let filled: CGFloat = max(stage.width, stage.height * 9 / 16)
        let whole: CGFloat = min(stage.width, stage.height * 9 / 16)
        let width: CGFloat = settings.previewFills ? filled : whole
        let height: CGFloat = width * 16 / 9
        let y: CGFloat = settings.previewFills ? stage.midY - height / 2 : min(0, stage.maxY - height)
        return HomeFrame(preview: screen, stage: stage,
                         camera: CGRect(x: stage.midX - width / 2, y: y, width: width, height: height),
                         stageCorner: 0, cameraCorner: settings.previewFills ? 0 : 22)
    }

    /// 已經按了錄影（檢查、倒數、錄影、收尾）：只留提詞、時間、停止、收音。
    private var isLive: Bool {
        viewModel.phase != .idle
    }

    /// 直放：疊在畫面上的鍵，由下往上是錄影鍵那排、收音那排、分段列、提示條、右邊那排。
    private var portraitControls: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            inlinePlayback
                .padding(.bottom, 10)
            if showsRail {
                rail
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        railHeight = height
                    }
                    .padding(.trailing, 12)
                    .padding(.bottom, viewModel.undo != nil ? 12 : railGap)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
            }
            noticeLayer
                .padding(.bottom, 10)
            // 錄影中分段列的「接成一支影片」會收掉，高度照開錄前的留著，提詞框和自己的小窗才不會跳。
            bottomStack
                .frame(minHeight: isLive ? overlayHeight : nil, alignment: .bottom)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    overlayHeight = height
                }
        }
        .padding(.bottom, Self.bottomGap)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showsRail)
        .accessibilityHidden(showLook)
    }

    /// 右邊那排離下面那一疊多遠。
    private var railGap: CGFloat {
        viewModel.isSegmented ? 12 : 38
    }

    /// 提詞框要讓開的鍵。錄影中右邊那排收起來也照算；復原條只出現幾秒，不算進去。
    private func promptObstacles(in preview: CGSize) -> PromptObstacles {
        // 還沒量到就先當沒有。
        guard overlayHeight > 0, railHeight > 0 else { return PromptObstacles(controls: controlsOverlap) }
        // 多留 8 點，字不貼著鍵。
        return PromptObstacles(controls: controlsOverlap,
                               railTop: preview.height - controlsOverlap - railGap - railHeight - 8)
    }

    /// 錄影中分段列只是藏起來，位置照留。
    private var bottomStack: some View {
        VStack(spacing: 0) {
            if viewModel.isSegmented {
                segmentBar
                    .opacity(isLive ? 0 : 1)
                    .allowsHitTesting(!isLive)
                    .accessibilityHidden(isLive)
                    .padding(.bottom, 10)
            }
            HomeInfoRow(isLive: isLive, estimate: viewModel.isSegmented ? nil : estimate,
                        sendsVoice: viewModel.showsFollowSending, showsWholeKey: showsWholeKey)
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            shutterRow
                .padding(.horizontal, 20)
        }
    }

    /// 聆聽者滿版、自己是小窗時，小窗本來就是完整的，這顆沒有作用，不放。
    private var showsWholeKey: Bool {
        switch ListenerPlace.layout(settings, angle: 0) {
        case .fullCall?, .fullFrame?: return false
        default: return true
        }
    }

    private var shutterRow: some View {
        ZStack {
            if isLive {
                LiveRow(isRecording: viewModel.phase == .recording || viewModel.phase == .finishing,
                        elapsed: viewModel.elapsed,
                        piece: viewModel.isSegmented ? viewModel.currentIndex + 1 : nil,
                        pieceCount: viewModel.pieces.count)
            } else {
                homeKeys
            }
            // 放最上面：兩邊那排橫跨整個寬度，疊在上面會擋到錄影鍵。
            RecordButton(phase: viewModel.phase, isDone: viewModel.stopMark.isShown, angle: 0, isLarge: true) {
                recordTapped()
            }
            .disabled(dimsRecord)
            .opacity(dimsRecord ? 0.35 : 1)
        }
        .frame(height: 78)
    }

    private var homeKeys: some View {
        HStack(spacing: 0) {
            MaterialsThumbKey(newest: newestUnsaved, refresh: thumbRefresh, count: viewModel.waitingCount,
                              label: materialsLabel) {
                libraryPage = .materials
            }
            .disabled(viewModel.isBusy)
            Spacer(minLength: 0)
            HomeKey(name: L("腳本"), label: L("腳本")) {
                showScript = true
            } glyph: {
                Image(systemName: "doc.text")
                    .font(.system(size: 24, weight: .medium))
            }
            .disabled(viewModel.isBusy)
            Spacer(minLength: 0)
            Color.clear
                .frame(width: 78, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            HomeKey(name: L("拍攝模式"), label: ModeWords.name(settings)) {
                showModes = true
            } glyph: {
                ModeGlyph()
            }
            .disabled(viewModel.isBusy || viewModel.pending != nil)
            .accessibilityHint("打開拍攝模式選單")
            Spacer(minLength: 0)
            HomeKey(name: L("設定"), label: L("設定")) {
                showSettings = true
            } glyph: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 24, weight: .medium))
            }
            .disabled(viewModel.isBusy)
        }
    }

    /// 等決定留不留、接片中，錄影鍵變淡不能按。停錄的勾還在時先不變淡（.plain 一停用就會自己變暗），
    /// 這時候按了也沒事，primaryTapped 會擋。
    private var dimsRecord: Bool {
        (viewModel.pending != nil || viewModel.isMerging) && !viewModel.stopMark.isShown
    }

    private func recordTapped() {
        viewModel.primaryTapped(
            countdown: settings.countdown,
            autoPrompt: settings.autoStartPrompter && settings.usesPrompter
        )
    }

    // MARK: - 素材縮圖

    private var newestUnsaved: URL? {
        viewModel.unsavedVideos.last.map { TakeStore.shared.url($0.file) }
    }

    private var thumbRefresh: Int {
        (libraryPage == nil ? 0 : 1) + (viewModel.review == nil ? 0 : 2)
    }

    private var materialsLabel: String {
        let count: Int = viewModel.waitingCount
        guard count > 0 else { return L("素材") }
        return viewModel.unsavedNotice == nil ? L("素材，上次編輯到一半") : L("素材，有 \(count) 支還沒存")
    }

    /// 素材頁最上面那一條：編輯到一半的優先，其次是上次沒存的。要做的事等素材頁收起來才做，完成頁才開得出來。
    private var materialsNotice: MaterialsNotice? {
        if let text = viewModel.resumeNotice, let file = viewModel.resumeFile {
            return MaterialsNotice(text: text, actionTitle: L("接著編輯"), onAction: {
                afterSheet = .open(file)
                libraryPage = nil
            }, onClose: { viewModel.closeResumeNotice() })
        }
        if let text = viewModel.unsavedNotice {
            return MaterialsNotice(text: text, actionTitle: L("處理"), onAction: {
                afterSheet = .unsaved
                libraryPage = nil
            }, onClose: { viewModel.unsavedNoticeClosed = true })
        }
        return nil
    }

    // MARK: - 右邊那排

    /// 錄影中收起來；看剛錄的那段、調畫面時也讓開。
    private var showsRail: Bool {
        !isLive && !showLook && !viewModel.watchingPending && viewModel.pendingCheck == nil
    }

    private var rail: some View {
        VStack(spacing: 14) {
            ExtraQuickKeys(isBusy: viewModel.isBusy)
            if promptTools.showsVoice {
                VoiceKey(state: voiceState) { voiceTapped() }
            }
            IconKey(icon: "wand.and.stars", label: L("一鍵優化"), name: L("優化"), isOn: settings.lookEnabled) {
                showLook = true
            }
            .accessibilityValue(settings.lookEnabled ? "開" : "關")
            IconKey(icon: "ellipsis", label: L("更多")) {
                showMore = true
            }
        }
        .disabled(viewModel.isBusy)
    }

    private var moreTools: some View {
        MoreTools(prompter: viewModel.prompter, tools: promptTools, fontSize: $settings.fontSize,
                  onWarmup: warmupAction, onSideways: { showRatioInfo = true }, close: { showMore = false })
    }

    // MARK: - 錄前暖身

    /// 設定開著、直放才有「暖身」這顆。橫放不放（橫放錄影預設關，暖身畫面也只排直的）。
    private var warmupAction: (() -> Void)? {
        guard settings.recordWarmup, uiAngle == 0 else { return nil }
        return { startWarmup() }
    }

    /// 只有按了才開始。待機、沒有剛錄完等決定的段落、沒開著小卡時才開。
    private func startWarmup() {
        guard warmup == nil, viewModel.phase == .idle, !viewModel.isBusy, viewModel.pending == nil,
              viewModel.precheck == nil, !viewModel.hasWindow else { return }
        showLook = false
        let model = WarmupModel()
        warmup = model
        viewModel.isWarmingUp = true
        model.start()
    }

    /// 跳過、好了、開始錄都從這裡收。開始錄走原本的錄影鍵流程（錄前檢查照常）。
    private func endWarmup(thenRecord: Bool = false) {
        warmup?.stop()
        warmup = nil
        viewModel.isWarmingUp = false
        guard thenRecord else { return }
        recordTapped()
    }

    /// 橫放：控制列照舊壓在預覽下緣（半透明圓角底），計時和分段列在側邊。
    private var sidewaysControls: some View {
        VStack(spacing: 10) {
            Spacer()
            controlBar
        }
        .padding(.bottom, 6)
        .accessibilityHidden(showLook)
    }

    private var controlBar: some View {
        ControlBar(
            viewModel: viewModel,
            prompter: viewModel.prompter,
            angle: uiAngle,
            showScript: $showScript,
            showSettings: $showSettings,
            onRecord: { recordTapped() }
        )
    }

    private func previewStack(_ frame: HomeFrame, rect: CGRect) -> some View {
        let preview: CGSize = frame.preview
        // 除錯層開著時，橫放的臉框和頭像框座標記進除錯 log（真機查頭像框用）。
        let log: ((String) -> Void)? = settings.showDebug ? { [camera] line in camera.log(line) } : nil
        return PreviewStack(
            prompter: viewModel.prompter,
            clipPlayer: clipPlayer,
            phase: viewModel.phase,
            text: viewModel.currentText,
            isPoint: viewModel.currentIsPoint,
            isMerging: viewModel.isMerging,
            angle: uiAngle,
            size: preview,
            stage: frame.stage,
            cameraArea: frame.camera,
            cameraCorner: frame.cameraCorner,
            bottomInset: controlsOverlap,
            railInset: uiAngle == 0 ? PromptFrame.railWidth : 0,
            onLog: log,
            promptRect: rect,
            boxesPrompt: uiAngle != 0 || promptDraft != nil || settings.promptFrame != nil,
            noteY: jumpNoteY(rect, in: preview),
            jumpNote: viewModel.jumpNote,
            onTapOffset: { offset in
                viewModel.jumpTo(utf16Offset: offset)
            },
            onTap: { promptTapped() },
            onPointScrolls: { value in
                viewModel.pointScrollsChanged(value)
            },
            warmingUp: warmup != nil
        )
        .frame(width: preview.width, height: preview.height)
        .clipShape(StageShape(rect: frame.stage, corner: frame.stageCorner))
    }

    /// 剛做完的復原條，疊在畫面上、幾秒後自己收。上次沒存的改在素材縮圖的數字和素材頁。
    @ViewBuilder
    private var noticeLayer: some View {
        if viewModel.undo != nil {
            UndoToastHost(note: $viewModel.undo)
                .padding(.horizontal, 10)
        }
    }

    /// 「看這段」A 版：決定區上面原地播剛錄的那段（30-prototype-spec B1 第 3 項）。只在直放時出現，橫放一律拉起半頁播。
    @ViewBuilder
    private var inlinePlayback: some View {
        if viewModel.watchingPending, viewModel.pending != nil {
            SegmentInlinePlayer(player: segmentPlayer, title: L("第 \(viewModel.currentIndex + 1) 段")) {
                viewModel.stopWatching()
            }
            .padding(.horizontal, 10)
            .transition(.opacity)
        }
    }

    /// 「看這段」要用哪一種播法。橫放時決定區轉到側邊放不下小卡，改拉起半頁。
    private var watchesInSheet: Bool {
        settings.segmentPlayback == .sheet || uiAngle != 0
    }

    /// 原地播開始或收起：開始時先停相機、音訊切到播放，聲音才會從喇叭出來；收起時把相機叫回來。
    private func watchingChanged(_ watching: Bool) {
        if watching, let take = viewModel.pending {
            camera.stop()
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .moviePlayback)
                try session.setActive(true)
            } catch {
                camera.log("看這段的音訊設定失敗：\(error.localizedDescription)")
            }
            let model: RecordingViewModel = viewModel
            segmentPlayer.onEnd = { [weak model] in
                // 播完回到同一個決定（研究 21 改善 1）。
                model?.stopWatching()
            }
            segmentPlayer.open(take.url)
        } else {
            segmentPlayer.close()
            guard scenePhase == .active, viewModel.review == nil, viewModel.checkPlayback == nil,
                  !viewModel.isCaptionEditing else { return }
            startCamera()
        }
    }

    /// 提詞的工具：能不能按、按了做什麼。
    private var promptTools: PromptTools {
        let prompts: Bool = settings.usesPrompter
        return PromptTools(
            rewinds: prompts && viewModel.currentScrolls,
            jumps: prompts && (viewModel.currentScrolls || viewModel.isSegmented),
            scrolls: prompts && !viewModel.currentIsPoint,
            showsVoice: prompts && !viewModel.currentIsPoint,
            voice: voiceState,
            hasPrompt: prompts,
            canAdjust: canAdjust,
            isBusy: viewModel.isBusy,
            onRewind: { keepPromptKeys(); viewModel.prompter.reset() },
            onJump: { forward in keepPromptKeys(); viewModel.jump(forward: forward) },
            // 試捲時鍵一直在，計時早就到了；按暫停要重新算，不然鍵馬上不見。
            onPlay: { promptTaps += 1; viewModel.togglePrompter() },
            onVoice: { keepPromptKeys(); voiceTapped() },
            onAdjust: { startAdjusting() }
        )
    }

    /// 跟讀鈕現在的樣子。沒權限優先：設定開著也不假裝亮著（研究 21 改善 6）。
    private var voiceState: VoiceState {
        if viewModel.speechDenied { return .noPermission }
        guard settings.voiceFollow else { return .off }
        return viewModel.followLost ? .lost : .on
    }

    /// 跟讀鈕：沒權限時直接開系統設定；錄影中離開 App 會把這條收掉，改成只說一聲。
    private func voiceTapped() {
        guard viewModel.speechDenied else {
            viewModel.toggleVoiceFollow()
            return
        }
        // 也許剛在系統設定打開了，先重看一次。
        viewModel.refreshSpeechPermission()
        guard viewModel.speechDenied else {
            viewModel.toggleVoiceFollow()
            return
        }
        if viewModel.isBusy {
            viewModel.toggleVoiceFollow()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    /// 點了提詞。錄影中那排鍵還沒出來，第一下只叫出鍵、不跳行，免得想暫停卻跳走；鍵在的時候才照點的那行跳。
    private func promptTapped() -> Bool {
        guard uiAngle == 0 else { return false }
        let onlyReveals: Bool = viewModel.phase == .recording && !showsPromptKeys
        promptTaps += 1
        return onlyReveals
    }

    /// 鍵還在用，重新計時。
    private func keepPromptKeys() {
        if promptTaps > 0 { promptTaps += 1 }
    }

    /// 旁白和切換控制點不到「提詞」再等鍵出來，一直留著。
    private var showsPromptKeys: Bool {
        promptTaps > 0 || voiceOver || switchControl
    }

    /// 直放：提詞下面那排鍵、倒數的「回開頭」、沒稿時的貼上。
    private func promptSide(_ preview: CGSize, rect: CGRect) -> some View {
        let bar: CGRect = PromptFrame.toolbarFrame(below: rect, in: preview, reserved: controlsOverlap)
        return ZStack {
            if settings.usesPrompter {
                PromptKeys(prompter: viewModel.prompter, tools: promptTools, isRevealed: showsPromptKeys)
                    .position(x: bar.midX, y: bar.midY)
                    .accessibilityHidden(showLook)
            }

            if showsBackPill {
                backPill(rect)
            }

            if showsEmptyPrompt {
                EmptyPromptView(rect: rect) { pasted in
                    usePasted(pasted)
                } onNoScript: {
                    settings.promptAmount = .none
                }
            }
        }
        .frame(width: preview.width, height: preview.height)
        .task(id: promptTaps) {
            guard promptTaps > 0 else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            promptTaps = 0
        }
    }

    /// 橫放：快速開關和跳轉鍵照第十三輪之前的排法，都排在使用者看到的上緣，下緣是計時和分段列。
    private func sideControls(_ preview: CGSize, screenHeight: CGFloat) -> some View {
        let bandBottom: CGFloat = PromptBand.bottom(previewHeight: preview.height)
        let bottom: CGFloat = sidewaysOverlap(screenHeight: screenHeight, previewHeight: preview.height) + 10
        // 跳轉鍵和開關排在同一側的上面，要多留一列。
        let room: CGFloat = preview.height - bandBottom - bottom - 60
        let columnVoice: Bool = settings.usesPrompter && !viewModel.currentIsPoint
        // 顆數和 QuickToggles 裡實際排的用同一套規則算，大小才不會估錯。
        let toggleCount: Int = QuickToggles.count(showsVoice: columnVoice,
                                                  showsAll: settings.showAllQuickToggles,
                                                  stabilizationChoices: camera.availableStabilizations.count)
        let fullHeight: CGFloat = QuickToggles.fullHeight(side: 48, count: toggleCount, sideways: true)
        let side: CGFloat = room >= fullHeight ? 48 : 44
        let onRight: Bool = uiAngle > 0

        return ZStack {
            // 檢查的小卡會長到開關那裡，留用或重錄之前先收起來。
            if !showLook, viewModel.pendingCheck == nil, !viewModel.watchingPending {
                QuickToggles(
                    isBusy: viewModel.isBusy,
                    showsVoice: columnVoice,
                    voice: voiceState,
                    angle: uiAngle,
                    side: side,
                    onVoice: { voiceTapped() },
                    onLook: { showLook = true }
                )
                .padding(.horizontal, 6)
                .padding(.bottom, bottom)
                .frame(width: preview.width, height: preview.height,
                       alignment: onRight ? .bottomTrailing : .bottomLeading)
                .transition(.opacity)
            }

            // 重點整張看得到的話，只有分段錄影要換段時才用得到跳轉鍵。
            if settings.usesPrompter, viewModel.currentScrolls || viewModel.isSegmented {
                JumpKeys(angle: uiAngle, side: side) { forward in
                    viewModel.jump(forward: forward)
                }
                .padding(.horizontal, 8)
                .padding(.top, bandBottom + 8)
                .frame(width: preview.width, height: preview.height,
                       alignment: onRight ? .topTrailing : .topLeading)
            }
        }
        .frame(width: preview.width, height: preview.height)
    }

    // MARK: - 倒數 A 版（研究 21 改善 7、40-decisions 倒數 A）

    /// 倒數中提詞框左上角一顆「回開頭」（字不在開頭時才出，見 CountdownBackPill）。
    /// 不看自己開著時不出（40-decisions #16）。
    private var showsBackPill: Bool {
        guard case .countdown = viewModel.phase else { return false }
        return uiAngle == 0 && settings.usesPrompter && !settings.hideSelf && viewModel.currentScrolls
    }

    private func backPill(_ rect: CGRect) -> some View {
        CountdownBackPill(prompter: viewModel.prompter, rect: rect)
    }

    // MARK: - 第一次沒稿（研究 21 改善 8、40-decisions #10）

    /// 選了要看稿、手上卻沒有稿：提詞框的位置放「貼上」和「不看稿直接錄」。
    private var showsEmptyPrompt: Bool {
        uiAngle == 0 && !settings.hasScript && settings.promptAmount != PromptAmount.none
            && viewModel.phase == .idle && !viewModel.isMerging && viewModel.pending == nil
    }

    /// 貼上的字變成一篇新稿，直接成為使用中。
    private func usePasted(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let id = library.add(body: text)
        library.setActive(id)
        settings.showScriptAgain()
    }

    /// 現在可以進調整模式：有字、待機、沒有剛錄完等決定的段落。錄影中不能調。
    private var canAdjust: Bool {
        settings.usesPrompter && viewModel.phase == .idle && !viewModel.isMerging && viewModel.pending == nil
    }

    private func startAdjusting() {
        guard canAdjust, uiAngle == 0 else { return }
        showLook = false
        adjusting = true
    }

    /// 調整模式只在直放、有字的時候；轉橫、字沒了就自動離開。
    private var isAdjusting: Bool {
        adjusting && uiAngle == 0 && settings.usesPrompter
    }

    /// 直放時提詞框的位置：拖動中的草稿，或存下來的位置，沒存過是預設位置。
    private func promptRect(in preview: CGSize) -> CGRect {
        if let promptDraft { return promptDraft }
        return PromptFrame.resolve(settings.promptFrame, in: preview, listener: showsListener,
                                   avoiding: promptObstacles(in: preview))
    }

    /// 跳轉後的小膠囊放在哪個高度（直放）。要讓開提詞框和下面那排鍵。
    private func jumpNoteY(_ rect: CGRect, in preview: CGSize) -> CGFloat {
        guard settings.usesPrompter else { return preview.height * 0.40 }
        let bar: CGRect = PromptFrame.toolbarFrame(below: rect, in: preview, reserved: controlsOverlap)
        return min(max(rect.maxY, bar.maxY) + 34, preview.height * 0.72)
    }

    private func promptEditor(_ preview: CGSize, rect: CGRect) -> some View {
        PromptFrameEditor(
            size: preview,
            rect: rect,
            listener: showsListener,
            obstacles: promptObstacles(in: preview),
            onDrag: { draft in promptDraft = draft },
            onCommit: { final in
                settings.promptFrame = PromptFrame.relative(final, in: preview)
                promptDraft = nil
            }
        )
    }

    private var adjustPanel: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            PromptAdjustPanel(
                fontSize: $settings.fontSize,
                onReset: {
                    promptDraft = nil
                    settings.promptFrame = nil
                },
                onDone: {
                    promptDraft = nil
                    adjusting = false
                }
            )
        }
        .padding(.bottom, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func lookPanel(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LookPanel(
                isBusy: viewModel.isBusy,
                isRecording: viewModel.phase == .recording,
                onClose: { showLook = false }
            )
            .frame(height: height)
        }
        .transition(.move(edge: .bottom))
    }

    /// 藍牙踏板、翻頁器。有東西蓋在主畫面上的時候放掉，才不會搶走打字。
    private var remoteCatcher: some View {
        RemoteKeyCatcher(isActive: remoteActive && !noticeCovers) { key in
            guard let action = settings.remoteBindings.action(for: key) else { return }
            viewModel.perform(action)
        }
        .frame(width: 1, height: 1)
        .accessibilityHidden(true)
    }

    private var remoteActive: Bool {
        if showScript || showSettings || libraryPage != nil || showModes || showMore || showUnsaved || adjusting {
            return false
        }
        return !viewModel.hasWindow
    }

    /// 橫放：計時、收音、分段列轉 90 度，沿著使用者看到的下緣排，避開提詞那一側。
    private func sideStrip(previewHeight: CGFloat) -> some View {
        let topInset: CGFloat = previewHeight * 0.40 + 20
        let length: CGFloat = max(200, min(previewHeight - topInset - 110, 440))
        let thickness: CGFloat = viewModel.isSegmented ? 150 + cardHeight + extraHeight : 44
        let edge: Alignment = uiAngle > 0 ? .leading : .trailing
        return statusAndSegments
            .frame(width: length)
            .rotationEffect(.degrees(uiAngle))
            .frame(width: thickness, height: length)
            .padding(.top, topInset)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: edge)
    }

    /// 狀態監聽：方向、哪些視窗開著。
    private var observed: some View {
        scriptObserved
            .onChange(of: orientation.angle) { _, _ in
                viewModel.deviceAngle = deviceAngle
                // 調整模式和「更多」只在直放，轉橫就收掉；拖到一半的不存。
                if deviceAngle != 0 {
                    adjusting = false
                    showMore = false
                    promptDraft = nil
                }
            }
            .onChange(of: settings.autoLandscape) { _, _ in
                viewModel.deviceAngle = deviceAngle
            }
            .onChange(of: showScript) { _, _ in updateHardwareEnabled() }
            .onChange(of: showSettings) { _, _ in updateHardwareEnabled() }
            .onChange(of: libraryPage) { _, _ in updateHardwareEnabled() }
            .onChange(of: showModes) { _, open in
                updateHardwareEnabled()
                if !open {
                    guideDragging = nil
                    viewModel.reconsiderScript()
                }
            }
            .onChange(of: showMore) { _, _ in updateHardwareEnabled() }
            .onChange(of: showUnsaved) { _, _ in updateHardwareEnabled() }
            .onChange(of: viewModel.watchingPending) { _, watching in watchingChanged(watching) }
            .onChange(of: adjusting) { _, _ in updateHardwareEnabled() }
            .onChange(of: viewModel.phase) { old, phase in
                // 面板會蓋住停止鈕；一鍵優化跑到一半就開錄也在這裡停掉。
                guard phase != .idle else { return }
                // 倒數每秒也會進來，那時候不收，不然剛點出來的鍵一秒內就不見。
                if old == .idle || phase == .recording { promptTaps = 0 }
                // 按了錄影，提示條、提詞下面那排鍵都收起來。
                viewModel.undo = nil
                showLook = false
                camera.cancelOptimize()
                // 錄影中不能調提詞框（音量鍵在調整模式裡不算數，這裡是保險）。
                // 「更多」也收起：回開頭、大小、字框錄影中都不能用（30-prototype-spec A4 第 3 項）。
                adjusting = false
                showMore = false
                promptDraft = nil
            }
            .onChange(of: viewModel.pending != nil) { _, waiting in
                // 剛錄完一段，留用／重錄的按鈕在面板底下，把面板收起來。
                if waiting { showLook = false }
            }
    }

    /// 好好錄完、檔案存好了：震一下、聆聽者點一次頭。另外包一層，上面那串再長編譯器會算不完。
    private var stopObserved: some View {
        observed
            .onChange(of: viewModel.stopMark.saves) { _, _ in stopSaved() }
    }

    private func stopSaved() {
        guard scenePhase == .active, !reduceMotion else { return }
        let service: CameraService = camera
        companion.nodOnce()
        StopHaptics.success { service.log($0) }
    }

    /// 和稿子、提詞有關的監聽。
    private var scriptObserved: some View {
        formatObserved
            .onChange(of: settings.promptAmount) { _, _ in
                viewModel.modeChanged()
                askSpeechIfNeeded()
            }
            .onChange(of: showsListener) { _, _ in
                // 只多一個人或少一個人，段落和稿子都不動。
                updateCompanion()
            }
            .onChange(of: settings.micPreferences) { _, preferences in
                camera.setMicPreferences(preferences)
            }
            .onChange(of: settings.script) { _, _ in
                // 腳本頁開著時不跟著打字更新，不然改一個字已錄的各段就作廢，關掉那一頁再一次算。
                if !showScript { viewModel.updateScript(settings.activeScript) }
            }
            .onChange(of: settings.segmentedRecording) { _, _ in
                // 關掉時已錄的段落先收著、打開時放回來，不刪檔（設定頁已經講過）。
                viewModel.modeChanged()
            }
            .onChange(of: settings.voiceFollow) { _, _ in
                viewModel.applyVoiceFollowSetting()
            }
            .onChange(of: settings.speed) { _, speed in
                viewModel.prompter.speed = CGFloat(speed)
            }
    }

    /// 影片格式和畫面優化的監聽。
    private var formatObserved: some View {
        lifecycleObserved
            .onChange(of: settings.resolution) { _, resolution in
                // 換畫質後，幀率若不支援就退回可用的值。
                let supported = camera.availableFPS[resolution] ?? [30]
                if !supported.contains(settings.fps) {
                    settings.fps = supported.first ?? 30
                }
                startCamera()
            }
            .onChange(of: settings.fps) { _, _ in startCamera() }
            .onChange(of: settings.mirrorOutput) { _, _ in startCamera() }
            .onChange(of: settings.stabilization) { _, _ in startCamera() }
            .onChange(of: camera.availableFPS) { _, map in
                fixFormat(map)
            }
            .onChange(of: settings.look) { _, _ in applyLook() }
            .onChange(of: settings.lookEnabled) { _, _ in applyLook() }
    }

    /// 出現、消失、前後景。
    private var lifecycleObserved: some View {
        layout
            .halfSheet(isPresented: $showModes, title: L("拍攝模式"), isPeeking: guideDragging != nil) {
                ModePicker(dragging: $guideDragging)
            }
            .halfSheet(isPresented: $showMore, title: L("更多")) {
                moreTools
            }
            .onAppear(perform: appeared)
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                companion.stop()
                clipPlayer.stop()
            }
            .onChange(of: scenePhase) { _, phase in
                sceneChanged(phase)
            }
            .onChange(of: settings.takeCheck) { _, _ in
                viewModel.syncChecks()
            }
            .onChange(of: settings.spokenChoice) { _, _ in
                viewModel.spokenChoiceChanged()
            }
    }

    private func appeared() {
        viewModel.attach(camera, settings: settings)
        viewModel.updateScript(settings.activeScript)
        viewModel.prompter.speed = CGFloat(settings.speed)
        viewModel.deviceAngle = deviceAngle
        UIApplication.shared.isIdleTimerDisabled = true
        camera.setMicPreferences(settings.micPreferences)
        startCamera()
        updateCompanion()
        askSpeechIfNeeded()
    }

    private func sceneChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // 播放視窗、完成頁、校對頁自己會停相機，關掉才叫起來。
            if viewModel.review == nil && !viewModel.isCaptionEditing && viewModel.checkPlayback == nil
                && !viewModel.watchingPending {
                startCamera()
            }
            clipPlayer.resume()
            // 可能剛從系統設定打開語音辨識回來。
            viewModel.refreshSpeechPermission()
            viewModel.checker.hold(.background, false)
            viewModel.syncChecks()
        case .background:
            // 原地播的「看這段」收起來，回來是相機。
            viewModel.stopWatching()
            // 在背景辨識會被系統收走，回來再聽。
            viewModel.checker.hold(.background, true)
            viewModel.interrupt()
            camera.stop()
            // 暖身不留到下次打開。
            if warmup != nil { endWarmup() }
        default:
            break
        }
    }

    /// 第一次取得裝置能力後，修正存下來但此裝置不支援的設定。
    private func fixFormat(_ map: [VideoResolution: [Int]]) {
        if map[settings.resolution] == nil {
            settings.resolution = .hd1080
        } else if let list = map[settings.resolution], !list.contains(settings.fps) {
            settings.fps = list.first ?? 30
        }
    }

    /// 上次沒存的影片、收著的段落、最近丟掉。開 App 不再跳視窗問，素材頁最上面按「處理」才打開（研究 21 改善 2）。
    private var unsavedPresented: some View {
        stopObserved
            .sheet(isPresented: $showUnsaved, onDismiss: runAfterSheet) {
                UnsavedSheet(viewModel: viewModel,
                             onOpen: { file in afterSheet = .open(file) },
                             onResume: { afterSheet = .resume })
            }
    }

    /// 清單、素材頁或設定頁收起來之後，接著做剛才按的事。收起來之後才做，完成頁和換稿的視窗才開得出來。
    private func runAfterSheet() {
        let next = afterSheet
        afterSheet = nil
        switch next {
        case .open(let file):
            viewModel.openUnsaved(file)
        case .resume:
            viewModel.resumeShelf()
        case .unsaved:
            showUnsaved = true
        case .guide:
            showGuideAgain()
        case nil:
            viewModel.reconsiderScript()
        }
    }

    /// 設定頁的「再看一次教學」：換成練習稿、看全稿、從頭開始，完成頁的提示也重新出。
    /// 錄到一半的段落照換稿那一套先問。
    private func showGuideAgain() {
        viewModel.reconsiderScript()
        FinishTips.shared.reset()
        settings.promptAmount = .full
        library.showGuide()
        viewModel.prompter.reset()
    }

    /// 怎麼錄橫式 16:9。
    private var ratioPresented: some View {
        unsavedPresented
            .alert(ratioTitle, isPresented: $showRatioInfo) {
                if settings.autoLandscape {
                    Button("好") {}
                } else {
                    Button("打開") { settings.autoLandscape = true }
                    Button("先不要", role: .cancel) {}
                }
            } message: {
                Text(ratioMessage)
            }
    }

    private var ratioTitle: String {
        if uiAngle != 0 { return L("現在錄橫式 16:9") }
        return settings.autoLandscape ? L("想錄橫的 16:9？") : L("橫式錄影關掉了")
    }

    private var ratioMessage: String {
        if uiAngle != 0 { return L("手機直放就回到直式 9:16。") }
        if settings.autoLandscape {
            return L("把手機橫過來架好，錄出來就是 16:9，適合放 YouTube。提詞會變成貼著鏡頭的一直欄。")
        }
        return L("橫放時頭的位置偵測比較不準，現在預設只錄直的 9:16。真的要錄 16:9 可以打開，設定裡的「手機橫放時錄橫式影片」也能開關。")
    }

    /// 聽檢查出來的那一處。
    private var checkPresented: some View {
        ratioPresented
            .sheet(item: $viewModel.checkPlayback, onDismiss: {
                // 播放器收掉了才把相機叫起來，音訊才換得回去。
                startCamera()
                viewModel.playbackClosed()
            }) { playback in
                // 「看這段」拉起來的不放重錄：決定回到決定列做。
                TakePlaybackView(playback: playback, retakeTitle: playback.offersRetake ? L("重錄這段") : nil,
                                 onRetake: { viewModel.requestRetake(playback.file) })
            }
    }

    /// 彈出視窗：提示、腳本、設定、完成頁。
    private var presented: some View {
        checkPresented
        .alert("接片沒有成功", isPresented: mergeErrorShown) {
            Button("好") {}
        } message: {
            Text(viewModel.mergeError ?? "")
        }
        .alert("手機的擺法和前面不一樣", isPresented: orientationErrorShown) {
            Button("好") {}
        } message: {
            Text(viewModel.orientationError ?? "")
        }
        .alert("錄影有狀況", isPresented: recordingErrorShown) {
            Button("好") {}
        } message: {
            Text(viewModel.recordingError ?? "")
        }
        .alert(scriptChangeTitle, isPresented: scriptChangeShown) {
            Button("換稿", role: .destructive) { viewModel.acceptScriptChange() }
            Button("保留已錄的", role: .cancel) { viewModel.declineScriptChange() }
        } message: {
            // 換稿丟掉的段落收進最近丟掉，不是馬上刪。
            Text("丟掉的段落留在「最近丟掉」\(TakeStore.keepDays) 天，在設定的「沒存的和最近丟掉的影片」裡。")
        }
        .sheet(isPresented: $showScript, onDismiss: {
            // 打字是延遲併入的，先寫回去再切段，不然會漏最後幾個字。
            library.flush()
            viewModel.updateScript(settings.activeScript)
            viewModel.prompter.reset()
            askSpeechIfNeeded()
        }) {
            ScriptListView()
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            viewModel.reconsiderScript()
            // 字幕一行的字數、語音辨識的權限都可能在裡面變了。
            viewModel.refreshSpeechPermission()
            viewModel.syncChecks()
            // 在設定頁按了「上次沒存的影片」。
            runAfterSheet()
        }) {
            SettingsView(hasTakes: hasTakes, onUnsaved: { afterSheet = .unsaved },
                         onGuide: { afterSheet = .guide })
        }
        .sheet(item: $libraryPage, onDismiss: runAfterSheet) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .materials:
                        MaterialsView(checker: viewModel.checker,
                                      onCaptionEditing: { open in captionEditing(open) },
                                      notice: materialsNotice)
                    case .achievements: AchievementsView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { libraryPage = nil }
                    }
                }
            }
        }
        .fullScreenCover(item: $viewModel.review, onDismiss: {
            startCamera()
            viewModel.reviewDismissed()
            viewModel.reconsiderScript()
        }) { video in
            VideoReviewView(
                video: video,
                checker: viewModel.checker,
                hearing: { file in viewModel.hearing(of: file) },
                onHeard: { hearing, file in viewModel.adoptHearing(hearing, for: file) },
                onRetake: { file in viewModel.requestRetake(file) },
                onSaved: { viewModel.reviewSaved(video) },
                onDiscard: { viewModel.reviewDiscarded(video) },
                onDiscardAll: { viewModel.discardTakes(of: video) }
            )
        }
    }

    /// 橫放：計時、收音狀態和分段列一起轉 90 度放到側邊。直放見 bottomStack。
    private var statusAndSegments: some View {
        VStack(spacing: 10) {
            statusRow
            if viewModel.isSegmented {
                segmentBar
            }
        }
    }

    private var statusRow: some View {
        StatusRow(phase: viewModel.phase, elapsed: viewModel.elapsed, estimate: estimate,
                  idleEstimate: viewModel.isSegmented ? nil : estimate,
                  sendsVoice: viewModel.showsFollowSending,
                  canSwitchMode: !viewModel.isBusy && viewModel.pending == nil,
                  showModes: $showModes,
                  showRatioInfo: $showRatioInfo)
    }

    private var segmentBar: some View {
        SegmentBar(viewModel: viewModel, player: segmentPlayer) {
            watchTapped()
        }
    }

    /// 手機現在的擺法。關掉「橫放時錄橫式」就一律當直放。
    private var deviceAngle: Double {
        settings.autoLandscape ? orientation.angle : 0
    }

    /// 介面元件要轉幾度。開始倒數之後就固定，不跟著手機晃動。
    private var uiAngle: Double {
        viewModel.phase == .idle ? deviceAngle : viewModel.lockedAngle
    }

    private var orientationErrorShown: Binding<Bool> {
        Binding(
            get: { viewModel.orientationError != nil },
            set: { shown in
                if !shown { viewModel.orientationError = nil }
            }
        )
    }

    private var recordingErrorShown: Binding<Bool> {
        Binding(
            get: { viewModel.recordingError != nil },
            set: { shown in
                if !shown { viewModel.recordingError = nil }
            }
        )
    }

    /// 兩顆按鈕都會自己清掉，這裡不用再動。
    private var scriptChangeShown: Binding<Bool> {
        Binding(
            get: { viewModel.scriptChange != nil },
            set: { _ in }
        )
    }

    private var scriptChangeTitle: String {
        let count: Int = viewModel.scriptChange?.count ?? 0
        return L("換稿會丟掉已錄的 \(count) 段")
    }

    /// 聆聽者現在會不會畫出來。橫放又有字的時候沒有放的位置，不用一直解碼。
    private var showsListener: Bool {
        settings.hasListener && !(settings.usesPrompter && uiAngle != 0)
    }

    private func updateCompanion() {
        if showsListener {
            companion.start(meter: camera.meter)
            clipPlayer.start(model: companion)
        } else {
            companion.stop()
            clipPlayer.stop()
        }
    }

    /// 下面被鍵蓋住多少。視訊通話的自己小窗、完整取景的自己畫面、提詞下面那排鍵都要放在這之上。
    /// 橫放用不到（自己的小窗只在直放出現），保守留一條控制列的高。
    private var controlsOverlap: CGFloat {
        guard uiAngle == 0 else { return ControlBar.height }
        return overlayHeight > 0 ? overlayHeight + Self.bottomGap : 0
    }

    /// 剛錄完那一段的小卡多高。
    private var cardHeight: CGFloat {
        guard let entry = viewModel.pendingCheck else { return 0 }
        return TakeCheckCard.height([entry], maxRows: TakeCheckCard.compactRows) + 8
    }

    /// 「第 2 段有 1 處」和「聲音會送到 Apple 辨識」多佔的高度。分段列原本就留了一列按鈕的位置。
    private var extraHeight: CGFloat {
        let hasButtons: Bool = viewModel.allRecorded || viewModel.pending != nil
        // 決定列 52 高（30-prototype-spec B1），接成一支的鍵 46 高。
        var rows: CGFloat = viewModel.pending != nil ? 60 : (hasButtons ? 54 : 0)
        if !viewModel.checkFlags.isEmpty { rows += 52 }
        if viewModel.showsCheckSending { rows += 26 }
        return max(0, rows - 54)
    }

    /// 目前這段（或整篇）稿件預估要講多久；沒有稿件時不顯示。
    private var estimate: TimeInterval? {
        // 提綱是用自己的話講，照字數估不準。
        guard settings.usesPrompter, settings.promptAmount != .outline, !viewModel.currentIsPoint else { return nil }
        return ScriptSegments.estimatedSeconds(viewModel.currentText, charsPerMinute: settings.speechRate,
                                               language: viewModel.spokenLanguage)
    }

    /// 橫放時預覽底下只有控制列，狀態列在側邊。
    private func sidewaysOverlap(screenHeight: CGFloat, previewHeight: CGFloat) -> CGFloat {
        max(0, 100 - (screenHeight - previewHeight))
    }

    /// 有已經錄好、還沒接起來的段落。改分段設定會讓它們作廢。
    private var hasTakes: Bool {
        !viewModel.takes.isEmpty || viewModel.pending != nil
    }

    private var mergeErrorShown: Binding<Bool> {
        Binding(
            get: { viewModel.mergeError != nil },
            set: { shown in
                if !shown { viewModel.mergeError = nil }
            }
        )
    }

    private func updateHardwareEnabled() {
        viewModel.hardwareEnabled = !(showScript || showSettings || libraryPage != nil || showModes || showMore || showUnsaved
            || adjusting || noticeCovers)
    }

    /// 有稿子要唸、又開著語音跟隨，先把辨識權限問完，不要等按了錄影才跳出來。
    private func askSpeechIfNeeded() {
        guard settings.voiceFollow, settings.usesPrompter, SpeechFollower.isUndetermined else { return }
        SpeechFollower.requestAuthorization { granted in
            viewModel.refreshSpeechPermission()
            // 之前錄的沒有權限檢查，現在可以了。
            if granted { viewModel.syncChecks() }
        }
    }

    /// 從素材頁打開或關掉字幕校對頁。校對頁自己會停相機，關掉再叫起來。
    private func captionEditing(_ open: Bool) {
        viewModel.isCaptionEditing = open
        // 校對頁可能要辨識，檢查先讓開。
        viewModel.checker.hold(.captions, open)
        if !open { startCamera() }
    }

    /// 決定列中鍵：還沒在播就開始看；原地播著就暫停／繼續。
    private func watchTapped() {
        if viewModel.watchingPending {
            segmentPlayer.toggle()
        } else {
            viewModel.watchPending(inSheet: watchesInSheet)
        }
    }

    private func startCamera() {
        camera.start(resolution: settings.resolution, fps: settings.fps, mirrorOutput: settings.mirrorOutput,
                     stabilization: settings.stabilization)
        applyLook()
    }

    private func applyLook() {
        camera.setLook(settings.look, enabled: settings.lookEnabled)
    }
}

/// 橫放時提詞那一直欄的大小。預覽和旁邊的跳轉鍵都要知道它到哪裡。
private enum PromptBand {
    static let top: CGFloat = 8

    static func height(previewHeight: CGFloat) -> CGFloat {
        previewHeight * 0.40
    }

    static func bottom(previewHeight: CGFloat) -> CGFloat {
        top + height(previewHeight: previewHeight)
    }
}

/// 聆聽者現在用哪種擺法；沒有聆聽者、或沒有地方放是 nil。
/// 有字的時候字要貼著鏡頭，聆聽者只能墊在字的底下，所以只用滿版的兩種；橫放沒有滿版，就不顯示。
/// 沒有字、橫放時只有圓形頭像和頂部小窗對得上視線（鏡頭在側邊），其他擺法改用頂部小窗。
private enum ListenerPlace {
    static func layout(_ settings: SettingsStore, angle: Double) -> CompanionLayout? {
        guard settings.hasListener else { return nil }
        let chosen = settings.companionLayout
        if settings.usesPrompter {
            guard angle == 0 else { return nil }
            return chosen == .alignFirst ? .alignFirst : .fullCall
        }
        if angle != 0 && chosen != .circle {
            return .topCard
        }
        return chosen
    }
}

/// 主畫面看得到的範圍。直放時比排字的範圍大，要裁在螢幕邊。
private struct StageShape: Shape {
    let rect: CGRect
    let corner: CGFloat

    func path(in _: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
    }
}

// MARK: - 預覽與 Overlay

private struct PreviewStack: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    /// 捲動位置、唸到哪都不發布，這裡只會在播放、跟讀、開始了沒這幾個很少變的狀態變了才重算。
    @ObservedObject var prompter: TeleprompterModel
    let clipPlayer: CompanionClipPlayer
    let phase: RecordingViewModel.Phase
    let text: String
    /// 目前這段是提綱的重點。
    let isPoint: Bool
    let isMerging: Bool
    /// 橫放時字和圖示要轉的角度（±90）；直放是 0。
    let angle: Double
    /// 排字、排小窗的範圍。直放是安全區，橫放是整個預覽。
    let size: CGSize
    /// 看得到的整個範圍（座標照 size 的左上角）。直放會比 size 大，到螢幕邊。
    let stage: CGRect
    /// 自己的畫面滿版時在哪，一定是 9:16，鋪滿時會超出螢幕。
    let cameraArea: CGRect
    let cameraCorner: CGFloat
    /// 下面被鍵蓋住的高度，視訊通話的自己小窗放在這之上。
    let bottomInset: CGFloat
    /// 右邊那排鍵占的寬度，自己小窗往左讓開。錄影中那排收起來也照留，開錄時小窗才不會跳。
    let railInset: CGFloat
    /// 除錯層開著時給，頭像框橫放時記座標用。
    let onLog: ((String) -> Void)?
    /// 直放時提詞框的位置（可以在調整模式拖）。橫放不看這個，照舊貼著鏡頭一直欄。
    let promptRect: CGRect
    /// 提詞墊不墊黑底。直放在預設位置時靠上緣的漸層，拖走了才墊。
    let boxesPrompt: Bool
    /// 直放時跳轉小膠囊的高度，讓開提詞框和工具列。
    let noteY: CGFloat
    /// 跳轉後短暫顯示的字；nil 就不顯示。
    let jumpNote: String?
    /// 點提詞的某一行。
    let onTapOffset: (Int) -> Void
    /// 點了提詞。回 true 就不跳行。
    let onTap: () -> Bool
    /// 重點是不是放不下、要捲。
    let onPointScrolls: (Bool) -> Void
    /// 錄前暖身中：提詞、構圖線、跳轉膠囊都藏起來，只留自己（和聆聽者）。
    let warmingUp: Bool

    @StateObject private var selfView = SelfViewModel()

    private var layout: CompanionLayout? {
        ListenerPlace.layout(settings, angle: angle)
    }

    /// 已經按下錄影、倒數結束。
    private var isRolling: Bool {
        switch phase {
        case .starting, .recording, .finishing: return true
        case .idle, .checking, .countdown: return false
        }
    }

    /// 倒數中：提詞框的起點行加一圈奶油白細框（倒數 A 版）。
    private var isCountingDown: Bool {
        if case .countdown = phase { return true }
        return false
    }

    /// 正在錄，而且選了不看自己。按了停止就看得到。
    private var hidesSelf: Bool {
        phase == .recording && settings.hideSelf
    }

    /// 現在看不到自己。
    private var selfHidden: Bool {
        hidesSelf && selfView.isHidden
    }

    /// 淡掉、淡回來都慢慢來；停止錄影立刻回來。
    private var selfFade: Animation? {
        hidesSelf ? .easeInOut(duration: 0.5) : nil
    }

    /// 自己的畫面在哪。一律是完整的 9:16，頭在裡面的位置就是錄出來的位置。
    private var cameraRect: CGRect {
        let full = cameraArea
        switch layout {
        case .fullCall?:
            return selfWindowRect
        case .alignFirst?:
            return isRolling ? selfWindowRect : full
        case .fullFrame?:
            let available = size.height - bottomInset - 8
            let height = available * 0.64
            let width = height * 9 / 16
            return CGRect(x: (size.width - width) / 2, y: available - height, width: width, height: height)
        default:
            return full
        }
    }

    /// 視訊通話時，自己縮成右下角的 9:16 小窗。
    private var selfWindowRect: CGRect {
        let width = size.width * 0.28
        let height = width * 16 / 9
        return CGRect(x: size.width - 12 - railInset - width, y: size.height - bottomInset - 12 - height,
                      width: width, height: height)
    }

    /// 聆聽者放在哪裡、怎麼裁。
    private struct CompanionPlacement {
        /// 轉正之前的大小。
        var size: CGSize
        var center: CGPoint
        var radius: CGFloat
        var crop: CompanionView.Crop = .top
        /// 墊在自己的畫面底下（滿版）。
        var isBackdrop = false
    }

    private func placement(_ layout: CompanionLayout) -> CompanionPlacement {
        switch layout {
        case .circle, .topCard:
            let isCircle = layout == .circle
            let width: CGFloat = isCircle ? min(size.width * 0.34, 150) : min(size.width * 0.30, 128)
            let height: CGFloat = isCircle ? width : width * 16 / 9
            // 橫放時整個轉 90 度，佔的高度是原本的寬。
            let visualHeight = angle == 0 ? height : width
            return CompanionPlacement(size: CGSize(width: width, height: height),
                                      center: CGPoint(x: size.width / 2, y: 12 + visualHeight / 2),
                                      radius: isCircle ? width / 2 : 16,
                                      crop: isCircle ? .face : .top)
        case .eyeStrip:
            let height = size.height * Self.eyeStripHeight
            return CompanionPlacement(size: CGSize(width: size.width * 0.62, height: height),
                                      center: CGPoint(x: size.width / 2, y: 8 + height / 2),
                                      radius: 20, crop: .eyes)
        case .fullFrame:
            let cam = cameraRect
            let height = max(1, cam.minY - 16)
            return CompanionPlacement(size: CGSize(width: cam.width, height: height),
                                      center: CGPoint(x: size.width / 2, y: 8 + height / 2),
                                      radius: 14)
        case .fullCall, .alignFirst:
            return CompanionPlacement(size: stage.size, center: CGPoint(x: stage.midX, y: stage.midY),
                                      radius: 0, isBackdrop: true)
        }
    }

    /// 眼神條的高度（佔畫面高度的比例）。
    private static let eyeStripHeight: CGFloat = 0.12

    /// 構圖線只給準備錄的時候對位，真的開錄就收掉，讓人放心走動。
    private var showHeadGuide: Bool {
        settings.guideStyle == .head && !isRolling
    }

    private var showGridGuide: Bool {
        settings.guideStyle == .grid && !isRolling
    }

    /// 頭像框上方要讓開多少，佔自己畫面高度的比例。自己的畫面可能比螢幕高，要從它的上緣算。
    private var guideTopReserve: CGFloat {
        let usual: CGFloat = 0.06
        let cam: CGRect = cameraRect
        // 橫放時聆聽者在使用者看到的左側中間，離置中的頭像框還有一段，不會蓋到，不用往下讓。
        guard let layout, angle == 0, cam.height > 0 else { return usual }
        switch layout {
        case .eyeStrip, .circle, .topCard:
            let place = placement(layout)
            return max(usual, (place.center.y + place.size.height / 2 + 8 - cam.minY) / cam.height)
        case .fullCall, .fullFrame, .alignFirst:
            // 自己的畫面和聆聽者沒有上下重疊。
            return usual
        }
    }

    var body: some View {
        layers
            .onChange(of: hidesSelf) { _, on in
                if on {
                    selfView.start(faces: camera.faces)
                } else {
                    selfView.stop()
                }
            }
            .onChange(of: cameraRect.size, initial: true) { _, value in
                selfView.frame = value
            }
            .onChange(of: angle, initial: true) { _, value in
                selfView.upright = value == 0
            }
            // 看不到自己的時候，相機就不畫處理過的預覽，省 GPU。停止錄影時 hidesSelf 變 false，這裡也會叫回來。
            .task(id: selfHidden) { [hidden = selfHidden] in
                guard hidden else {
                    camera.setPreviewHidden(false)
                    return
                }
                // 等淡出跑完再停，不然淡出那半秒畫面會定住。中途又淡回來，這個 task 會被取消。
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !Task.isCancelled { camera.setPreviewHidden(true) }
            }
            .onDisappear {
                selfView.stop()
                camera.setPreviewHidden(false)
            }
    }

    private var layers: some View {
        ZStack(alignment: .top) {
            cameraLayer

            if let layout {
                companionLayer(placement(layout))
            }

            if angle == 0 {
                shadeLayer
            }

            // 暖身時藏起來，不拆掉：提詞捲到哪、跟讀狀態都留著，暖身完原樣回來。
            Group {
                guideLayers

                if settings.usesPrompter {
                    promptLayers
                }

                jumpNoteLayer
            }
            .opacity(warmingUp ? 0 : 1)
            .allowsHitTesting(!warmingUp)

            noticeLayers
        }
        .animation(.easeInOut(duration: 0.3), value: showHeadGuide)
        .animation(.easeInOut(duration: 0.3), value: showGridGuide)
        .animation(.easeOut(duration: 0.2), value: warmingUp)
    }

    /// 直放時上下緣漸暗，疊在上面的字和鍵才看得清楚。上緣多暗跟著設定的「底色深淺」，不看稿就不用。
    private var shadeLayer: some View {
        let top: Double = settings.usesPrompter && !boxesPrompt ? min(0.9, settings.promptBackground * 1.6) : 0
        let bottom: Double = phase == .idle ? 0.78 : 0.6
        return VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(top), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: stage.height * 0.34)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, .black.opacity(bottom)], startPoint: .top, endPoint: .bottom)
                .frame(height: stage.height * (phase == .idle ? 0.34 : 0.22))
        }
        .frame(width: stage.width, height: stage.height)
        .position(x: stage.midX, y: stage.midY)
        .opacity(warmingUp ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .zIndex(1.5)
    }

    private var promptBox: Double {
        boxesPrompt ? settings.promptBackground : 0
    }

    /// 構圖線，畫在自己的畫面上。
    @ViewBuilder
    private var guideLayers: some View {
        let cam = cameraRect
        if showHeadGuide {
            // 視訊通話時 cam 是右下角的小窗，頭像框和臉的位置都是小窗自己的座標，跟著小窗畫。
            FramingGuideView(faces: camera.faces, scale: CGFloat(settings.guideScale), angle: angle,
                             topReserve: guideTopReserve, strength: settings.guideOpacity,
                             corners: settings.brandCorners, alertsRed: settings.redFrameAlert,
                             onLog: onLog)
                .turned(angle, width: cam.width, height: cam.height)
                .position(x: cam.midX, y: cam.midY)
                .transition(.opacity)
                .zIndex(2)
        }
        if showGridGuide {
            GridGuideView(strength: settings.guideOpacity)
                .frame(width: cam.width, height: cam.height)
                .position(x: cam.midX, y: cam.midY)
                .transition(.opacity)
                .zIndex(2)
        }
    }

    @ViewBuilder
    private var promptLayers: some View {
        if isPoint {
            pointLayer
        } else {
            prompterLayer
        }
    }

    private var pointLayer: some View {
        placed(PromptPointView(model: prompter, text: text, fontSize: CGFloat(settings.fontSize),
                               backgroundOpacity: promptBox,
                               onTapOffset: onTapOffset, onTap: onTap, onScrolls: onPointScrolls))
            .zIndex(3)
    }

    private var prompterLayer: some View {
        placed(TeleprompterView(
            model: prompter,
            text: text,
            fontSize: CGFloat(settings.fontSize),
            backgroundOpacity: promptBox,
            onTapOffset: onTapOffset,
            onTap: onTap,
            marksStart: isCountingDown && angle == 0,
            ignoresFadeTaps: isRolling
        ))
        .zIndex(3)
    }

    /// 直放照提詞框的位置和大小放；橫放照舊轉 90 度，貼著上緣（鏡頭那一側）。
    @ViewBuilder
    private func placed<Content: View>(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if angle == 0 {
            content
                .frame(width: promptRect.width, height: promptRect.height)
                .clipShape(shape)
                .position(x: promptRect.midX, y: promptRect.midY)
        } else {
            content
                .turned(angle, width: size.width * 0.84,
                        height: PromptBand.height(previewHeight: size.height))
                .clipShape(shape)
                .padding(.top, PromptBand.top)
        }
    }

    /// 跳轉後的小膠囊，畫面中央偏上。橫放時「上」是手機的右邊（90）或左邊（-90），而且要讓開提詞那一欄。
    private var jumpNoteLayer: some View {
        let x: CGFloat = angle == 0 ? 0.5 : (angle > 0 ? 0.72 : 0.28)
        let y: CGFloat = angle == 0 ? noteY / max(size.height, 1) : 0.64
        return ZStack {
            if let jumpNote {
                Text(jumpNote)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.65), in: Capsule())
                    .transition(.opacity)
            }
        }
        .rotationEffect(.degrees(angle))
        .animation(.easeInOut(duration: 0.2), value: jumpNote)
        .position(x: size.width * x, y: size.height * y)
        .allowsHitTesting(false)
        .zIndex(5)
    }

    /// 倒數、接片中、相機中斷。
    @ViewBuilder
    private var noticeLayers: some View {
        if case .countdown(let remaining) = phase {
            if angle == 0 {
                // 倒數 A 版：數字放預覽右側，不擋臉（30-prototype-spec A3 第 5 項：x 300～392、中心約 57% 高）。
                Text("\(remaining)")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                    .position(x: size.width * 0.86, y: size.height * 0.571)
                    .allowsHitTesting(false)
                    .zIndex(6)
            } else {
                Text("\(remaining)")
                    .font(.system(size: 120, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 8)
                    .rotationEffect(.degrees(angle))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(6)
            }
        }

        if phase == .checking {
            // 錄前檢查（約 1.2 秒）：讓人知道按下去有反應，還沒開始倒數。
            Label("看一下光線和聲音", systemImage: "sparkle.magnifyingglass")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.black.opacity(0.7), in: Capsule())
                .rotationEffect(.degrees(angle))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .zIndex(6)
        }

        if isMerging {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
                Text("正在把各段接起來…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
            }
            .padding(22)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .rotationEffect(.degrees(angle))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(6)
        }

        if camera.interruptionText == nil, let note = camera.micNotice {
            Label(note, systemImage: "mic.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 40)
                .rotationEffect(.degrees(angle))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .zIndex(6)
        }

        // 相機一開始就設定失敗：畫面會是黑的，要有一句話說怎麼辦。
        if camera.interruptionText == nil, let note = setupProblem {
            Label(note, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 40)
                .rotationEffect(.degrees(angle))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .zIndex(6)
        }

        if let note = camera.interruptionText {
            Text(note)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(0.7), in: Capsule())
                .padding(.horizontal, 16)
                .rotationEffect(.degrees(angle))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(6)
        }
    }

    /// 前鏡頭預覽從頭到尾是同一個 view，換擺法只改外框。前後順序用 zIndex 調，不搬動 view。
    private var cameraLayer: some View {
        let cam = cameraRect
        let isFull = cam == cameraArea
        let shape = RoundedRectangle(cornerRadius: isFull ? cameraCorner : 14, style: .continuous)
        return CameraPreviewView(camera: camera)
            .overlay { stand }
            .frame(width: cam.width, height: cam.height)
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(isFull ? 0 : 0.3), lineWidth: 1))
            // 預覽層不拆也不藏，臉的位置要繼續算。完全透明的 view 系統會當成看不到，
            // 音量鍵和遙控器的快門就收不到，所以留一點點。
            .opacity(selfHidden ? 0.012 : 1)
            .animation(selfFade, value: selfHidden)
            .position(x: cam.midX, y: cam.midY)
            .zIndex(1)
    }

    /// 測試用：模擬器沒有鏡頭，畫一個假的人（debugFakePreview）。真機上沒有東西。
    @ViewBuilder
    private var stand: some View {
        #if targetEnvironment(simulator)
        if FakePreview.isOn {
            FakePreview()
        }
        #endif
    }

    /// 相機設定失敗要講。模擬器畫假的人時不講，截圖才乾淨。
    private var setupProblem: String? {
        #if targetEnvironment(simulator)
        if FakePreview.isOn { return nil }
        #endif
        return camera.setupProblem
    }

    private func companionLayer(_ place: CompanionPlacement) -> some View {
        let shape = RoundedRectangle(cornerRadius: place.radius, style: .circular)
        return CompanionView(player: clipPlayer, crop: place.crop)
            .frame(width: place.size.width, height: place.size.height)
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(place.isBackdrop ? 0 : 0.2), lineWidth: 1))
            .rotationEffect(.degrees(angle))
            .position(place.center)
            .allowsHitTesting(false)
            .zIndex(place.isBackdrop ? 0 : 4)
    }
}

// MARK: - 直放：收音那排、錄影中那排

/// 錄影鍵上面那排：左收音、中預估、右「9:16」。錄影中只剩「聲音送 Apple 辨識中」。
private struct HomeInfoRow: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    let isLive: Bool
    /// 整份稿照字數估要講多久。
    let estimate: TimeInterval?
    /// 錄影中跟讀走連網辨識（研究 21 改善 6、40-decisions #8）。
    let sendsVoice: Bool
    let showsWholeKey: Bool

    var body: some View {
        Group {
            if isLive {
                // 放不下就只留雲的圖示。
                ViewThatFits(in: .horizontal) {
                    sendingRow()
                    sendingRow(compact: true)
                }
            } else {
                // 放不下就先不寫外接麥的名字，再拿掉預估。
                ViewThatFits(in: .horizontal) {
                    row()
                    row(showsName: false)
                    row(showsName: false, showsEstimate: false)
                }
            }
        }
        .frame(height: 44)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func sendingRow(compact: Bool = false) -> some View {
        HStack {
            if sendsVoice {
                SendingLine(compact: compact)
            }
            Spacer(minLength: 0)
        }
    }

    private func row(showsName: Bool = true, showsEstimate: Bool = true) -> some View {
        HStack(spacing: 10) {
            MicIndicator(meter: camera.meter, route: camera.micRoute, showsName: showsName)
                .fixedSize()
                .onLongPressGesture(minimumDuration: 1.0) {
                    settings.showDebug.toggle()
                }
            Spacer(minLength: 0)
            if showsEstimate, let estimate, estimate >= 1 {
                EstimateText(seconds: estimate)
                Spacer(minLength: 0)
            }
            if showsWholeKey {
                wholeKey
            }
        }
    }

    /// 鋪滿和看完整的 9:16 換來換去，記住上次選的。影片不受影響。
    private var wholeKey: some View {
        let fills: Bool = settings.previewFills
        return Button {
            settings.previewFills.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.portrait")
                    .font(.system(size: 15, weight: .medium))
                Text("9:16")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(fills ? Color.white : CutLook.ink)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(fills ? CutLook.glass : Theme.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(fills ? "看完整的 9:16 畫面" : "讓畫面鋪滿螢幕")
        .accessibilityHint("錄出來的影片都是完整的 9:16")
    }
}

/// 錄影中錄影鍵兩邊：左時間（分段錄影時再加第幾段）、右收音。倒數時還沒有時間，只有收音。
private struct LiveRow: View {
    @EnvironmentObject private var camera: CameraService
    let isRecording: Bool
    let elapsed: TimeInterval
    /// 正在錄第幾段，從 1 開始；一鏡到底是 nil。
    let piece: Int?
    let pieceCount: Int

    var body: some View {
        // 左右各一半、中間留給停止鍵，字再大也不會壓過去。
        HStack(spacing: 88) {
            ZStack(alignment: .leading) {
                if isRecording {
                    clock
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            // 「沒有偵測到聲音」放不下就只留圖示。
            ViewThatFits(in: .horizontal) {
                MicIndicator(meter: camera.meter, route: camera.micRoute, showsName: false)
                MicIndicator(meter: camera.meter, route: camera.micRoute, showsName: false, showsWarning: false)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var clock: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Theme.record)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(time)
                .font(.body.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
            if let piece {
                Text("\(piece)／\(pieceCount)")
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let piece else { return L("錄了 \(time)") }
        return L("錄了 \(time)，第 \(piece) 段，共 \(pieceCount) 段")
    }

    private var time: String {
        let total = Int(elapsed)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 「聲音送 Apple 辨識中」：只是狀態，不是按鈕，無底小字（30-prototype-spec A4 第 8 項）。
/// 小手機放不下時只留雲的圖示，字放在旁白裡。
private struct SendingLine: View {
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "cloud")
            if !compact {
                Text("聲音送 Apple 辨識中")
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.85))
        .shadow(color: .black.opacity(0.7), radius: 2)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("聲音送 Apple 辨識中")
    }
}

/// 直放的預估「約 1:00」。
private struct EstimateText: View {
    let seconds: TimeInterval

    var body: some View {
        let total = Int(seconds.rounded())
        Text(L("約 \(ScriptSegments.formatDuration(seconds))"))
            .font(.footnote.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel("照字數估計約 \(total / 60) 分 \(total % 60) 秒")
    }
}

// MARK: - 橫放：計時與收音狀態

private struct StatusRow: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    let phase: RecordingViewModel.Phase
    let elapsed: TimeInterval
    let estimate: TimeInterval?
    /// 一鏡到底時，錄影前先顯示整份稿照字數估要講多久。分段錄影時各段的預估在分段列上，這裡是 nil。
    let idleEstimate: TimeInterval?
    /// 錄影中跟讀走連網辨識：從開錄就放一行「聲音送 Apple 辨識中」（研究 21 改善 6、40-decisions #8）。
    let sendsVoice: Bool
    /// 待機時才能切換看多少字、有沒有人聽。
    let canSwitchMode: Bool
    @Binding var showModes: Bool
    @Binding var showRatioInfo: Bool

    private var timeText: String {
        let now = Self.format(elapsed)
        guard let estimate, estimate >= 1 else { return now }
        return L("\(now) / 約 \(Self.format(estimate))")
    }

    var body: some View {
        // 每顆膠囊都不折行、不擠扁（fixedSize），放不下就換下一種排法：
        // 先把「聲音送 Apple 辨識中」縮成圖示，再拿掉預估膠囊，最後只留時間和音量。
        ViewThatFits(in: .horizontal) {
            row()
            row(compactSending: true)
            row(compactSending: true, showsEstimate: false)
            // 錄影中又接了外接麥：只留錄了多久，麥克風不寫名字。
            row(compactSending: true, showsEstimate: false, tight: true)
            // 外文再長一點：模式膠囊和收音警告也只留圖示，旁白照樣唸。
            if !AppLanguage.isChinese {
                row(compactSending: true, showsEstimate: false, tight: true, iconsOnly: true)
            }
        }
    }

    private func row(compactSending: Bool = false, showsEstimate: Bool = true, tight: Bool = false,
                     iconsOnly: Bool = false) -> some View {
        HStack(spacing: 10) {
            if phase == .recording || phase == .finishing {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.record)
                        .frame(width: 8, height: 8)
                    Text(tight ? Self.format(elapsed) : timeText)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.55), in: Capsule())
                .fixedSize()
            }

            if sendsVoice {
                SendingLine(compact: compactSending)
            }

            MicIndicator(meter: camera.meter, route: camera.micRoute, showsName: !tight, showsWarning: !iconsOnly)
                .fixedSize()
                .onLongPressGesture(minimumDuration: 1.0) {
                    settings.showDebug.toggle()
                }

            if canSwitchMode {
                Button {
                    showModes = true
                } label: {
                    modeLabel(showsText: !iconsOnly)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ModeWords.name(settings))
                .accessibilityHint("打開拍攝模式選單")

                modeIcons

                ratioChip
            }

            if showsEstimate, phase == .idle, let idleEstimate, idleEstimate >= 1 {
                estimateChip(idleEstimate)
            }
        }
    }

    /// 錄影前的預估：整份稿照字數估要講多久。只是狀態（研究 21 改善 10）。
    private func estimateChip(_ seconds: TimeInterval) -> some View {
        let total = Int(seconds.rounded())
        return HStack(spacing: 5) {
            Image(systemName: "timer")
            Text(L("約 \(ScriptSegments.formatDuration(seconds))"))
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(1)
        .modifier(StaticChip())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("照字數估計約 \(total / 60) 分 \(total % 60) 秒")
    }

    // MARK: - 比例

    /// 現在會錄成什麼比例。
    private var ratioChip: some View {
        Button {
            showRatioInfo = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle")
                Text("16:9")
                    .fontWeight(.medium)
            }
            .font(.caption)
            .foregroundStyle(.white)
            .lineLimit(1)
            .modifier(SolidChip())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("目前錄橫式 16:9")
    }

    /// 模式膠囊：能按，不透明深灰實心底加 ⌄（研究 21 改善 10、30-prototype-spec A1 第 13 項）。只在橫放出現。
    /// A 版字寫兩三個狀態「全稿・有人聽」，自己黑屏時加眼睛劃線；B 版只寫看稿方式，其他狀態放在旁邊的小圖示。
    private func modeLabel(showsText: Bool) -> some View {
        let states: Bool = settings.modeChipStyle == .states
        let text: String = ModeWords.text(settings)
        return HStack(spacing: 5) {
            Image(systemName: settings.promptAmount.symbol)
            if showsText {
                Text(states ? ModeWords.states(settings) : text)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            if states && settings.hideSelf {
                Image(systemName: "eye.slash")
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
        }
        .font(.caption)
        .foregroundStyle(Color.white)
        .modifier(SolidChip())
        .fixedSize()
    }

    /// B 版膠囊旁邊的一排小圖示：有人聽、自己黑屏、構圖線開著。只是狀態，不是按鈕，旁白已經寫在膠囊上。
    @ViewBuilder
    private var modeIcons: some View {
        if settings.modeChipStyle == .icons {
            HStack(spacing: 6) {
                if settings.hasListener {
                    Image(systemName: "person.wave.2")
                }
                if settings.hideSelf {
                    Image(systemName: "eye.slash")
                }
                if settings.guideStyle != .off {
                    Image(systemName: "square.grid.3x3")
                }
            }
            .font(.footnote)
            .foregroundStyle(Color.white.opacity(0.85))
            .shadow(color: .black.opacity(0.7), radius: 2)
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    static func format(_ time: TimeInterval) -> String {
        let total = Int(time)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// 模式的文字：橫放的模式膠囊和直放的「拍攝模式」鍵共用，旁白才會一樣。
private enum ModeWords {
    /// 照實寫：要看稿卻沒有稿就寫「沒有稿」，不寫「全稿」（研究 21 改善 8）。
    static func text(_ settings: SettingsStore) -> String {
        if settings.promptAmount != PromptAmount.none && !settings.hasScript { return L("沒有稿") }
        return settings.promptAmount.label
    }

    /// 膠囊 A 版：「全稿・有人聽」。
    static func states(_ settings: SettingsStore) -> String {
        settings.hasListener ? L("\(text(settings))・有人聽") : text(settings)
    }

    /// 旁白：「拍攝模式，全稿，有人聽」（30-prototype-spec A1 第 13 項）。自己黑屏也念出來，看得到的狀態都要念到。
    static func name(_ settings: SettingsStore) -> String {
        var parts: [String] = [L("拍攝模式"), text(settings)]
        if settings.hasListener { parts.append(L("有人聽")) }
        if settings.hideSelf { parts.append(L("自己黑屏")) }
        return JoinedText.clauses(parts)
    }
}

/// 狀態列能按的膠囊：不透明深灰實心底（研究 21 改善 10，bc.css .bc-chip）。點擊範圍外擴到 44 高。
private struct SolidChip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .contentShape(Rectangle().inset(by: -6))
    }
}

/// 狀態列只是狀態的：沒有底，小字加陰影，跟能按的膠囊分得開（bc.css .bc-chip-static）。
private struct StaticChip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 2)
            .padding(.vertical, 6)
            .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
    }
}

/// 簡單的收音狀態：音量條會動代表有收到聲音；完全沒訊號才提示。
private struct MicIndicator: View {
    @ObservedObject var meter: SpeechActivityMonitor
    /// 外接麥才在旁邊寫名字；藍牙是電話音質，用黃字提醒。
    let route: MicRoute
    /// 位置不夠時不寫外接麥的名字，旁白照樣唸。
    var showsName = true
    /// 位置不夠時「沒有偵測到聲音」只留黃色圖示，旁白照樣唸。
    var showsWarning = true

    private var accessibilityText: String {
        let source: String = route.kind.isExternal ? L("收音用\(route.name)") : L("收音用手機麥克風")
        if meter.micStatus == .noSignal { return L("\(source)，沒有偵測到聲音") }
        return route.isPhoneQuality ? L("\(source)，藍牙是電話音質") : source
    }

    private var fraction: CGFloat {
        // -60 dB…0 dB 對應到 0…1
        let clamped = min(0, max(-60, CGFloat(meter.level)))
        return (clamped + 60) / 60
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: meter.micStatus == .noSignal ? "mic.slash.fill" : (route.kind.isExternal ? "mic.badge.plus" : "mic.fill"))
                .font(.caption)
                // 藍牙的黃字錄影中不寫，靠圖示變黃提醒。
                .foregroundStyle(meter.micStatus == .noSignal || route.isPhoneQuality
                    ? Color.yellow : Color.white.opacity(0.85))
            if meter.micStatus == .noSignal {
                if showsWarning {
                    Text("沒有偵測到聲音")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
            } else {
                Capsule()
                    .fill(.white.opacity(0.25))
                    .frame(width: 44, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Theme.good)
                            .frame(width: 44 * fraction, height: 4)
                    }
                if showsName, let badge = route.badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 120)
                        .foregroundStyle(route.isPhoneQuality ? Color.yellow : Color.white)
                }
            }
        }
        .foregroundStyle(meter.micStatus == .noSignal ? Color.yellow : Color.white.opacity(0.85))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .modifier(StaticChip())
        // 長按開除錯層照留（多米真機帶回問題的管道），點的範圍不跟著底一起變小。
        .contentShape(Rectangle().inset(by: -6))
    }
}

// MARK: - 橫放的控制列

private struct ControlBar: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject var viewModel: RecordingViewModel
    @ObservedObject var prompter: TeleprompterModel
    let angle: Double
    @Binding var showScript: Bool
    @Binding var showSettings: Bool
    let onRecord: () -> Void

    /// 整條的高度：快門 68 加上下各 8。
    static let height: CGFloat = 84

    /// 有字而且會捲。重點是靜止的，播放和回開頭用不到。
    private var scrolls: Bool {
        settings.usesPrompter && !viewModel.currentIsPoint
    }

    /// 放不下的重點是用手捲的，也要能一下回到開頭。
    private var rewinds: Bool {
        settings.usesPrompter && viewModel.currentScrolls
    }

    private var dimsRecord: Bool {
        (viewModel.pending != nil || viewModel.isMerging) && !viewModel.stopMark.isShown
    }

    var body: some View {
        buttons
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 10)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            // 選「不看」時腳本鍵也留在原位，點了照樣開腳本頁（研究 21 改善 8）。
            BarButton(title: L("腳本"), systemImage: "doc.text", angle: angle) {
                showScript = true
            }
            .disabled(viewModel.isBusy)
            .opacity(viewModel.isBusy ? 0.35 : 1)

            if scrolls {
                // 「試捲」：語音跟讀壞掉時的備用自動捲動（以前叫「提詞」）。
                BarButton(title: prompter.isPlaying ? L("暫停") : L("試捲"),
                          systemImage: prompter.isPlaying ? "pause.fill" : "play.fill", angle: angle) {
                    viewModel.togglePrompter()
                }
            } else {
                BarSlot()
            }

            RecordButton(phase: viewModel.phase, isDone: viewModel.stopMark.isShown, angle: angle, action: onRecord)
            .frame(maxWidth: .infinity)
            .disabled(dimsRecord)
            .opacity(dimsRecord ? 0.35 : 1)

            if rewinds {
                // 錄影中原地停用：按到整篇跳回開頭，這條多半要重錄（研究 21 改善 7）。
                BarButton(title: L("回開頭"), systemImage: "arrow.counterclockwise", angle: angle) {
                    prompter.reset()
                }
                .disabled(viewModel.isBusy)
                .opacity(viewModel.isBusy ? 0.35 : 1)
            } else {
                BarSlot()
            }

            BarButton(title: L("設定"), systemImage: "slider.horizontal.3", angle: angle) {
                showSettings = true
            }
            .disabled(viewModel.isBusy)
            .opacity(viewModel.isBusy ? 0.35 : 1)
        }
    }
}

// MARK: - 分段列

/// 分段錄影時顯示在控制列上方：目前第幾段、切換段落、剛錄完時選留用或重錄。
private struct SegmentBar: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var viewModel: RecordingViewModel
    /// 「看這段」原地播的播放器，中鍵跟著它換「暫停」。
    @ObservedObject var player: SegmentPreviewPlayer
    /// 按了「看這段」。
    let onWatch: () -> Void

    /// 這一段預估要講多久。
    private var estimateText: String {
        let seconds = ScriptSegments.estimatedSeconds(viewModel.currentText, charsPerMinute: settings.speechRate,
                                                      language: viewModel.spokenLanguage)
        return L("約 \(ScriptSegments.formatDuration(seconds))")
    }

    /// 提綱是用自己的話講，照字數估不準。
    private var showsEstimate: Bool {
        settings.promptAmount != .outline && !viewModel.currentIsPoint
    }

    private var canStep: Bool {
        !viewModel.isBusy && viewModel.pending == nil
    }

    /// 留用這段之後是不是就全部錄完了。
    private var isLastMissing: Bool {
        let recorded = Set(viewModel.takes.keys).union([viewModel.currentIndex])
        return recorded.count == viewModel.pieces.count
    }

    private var canGoBack: Bool {
        canStep && viewModel.currentIndex > 0
    }

    private var canGoForward: Bool {
        canStep && viewModel.currentIndex < viewModel.pieces.count - 1
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Button {
                    viewModel.step(-1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 36)
                        .contentShape(Rectangle())
                }
                .disabled(!canGoBack)
                .opacity(canGoBack ? 1 : 0.3)

                positionArea

                Button {
                    viewModel.step(1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 36)
                        .contentShape(Rectangle())
                }
                .disabled(!canGoForward)
                .opacity(canGoForward ? 1 : 0.3)
            }
            .foregroundStyle(.white)

            if let entry = viewModel.pendingCheck {
                TakeCheckCard(entries: [entry], sendsAudioOut: viewModel.checker.sendsAudioOut,
                              maxRows: TakeCheckCard.compactRows) { _, time in
                    viewModel.openPendingCheck(at: time)
                }
            }

            if viewModel.showsCheckSending {
                HStack(spacing: 8) {
                    Text("檢查中")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                    CaptionNetworkLine()
                }
            }

            flags

            if viewModel.pending != nil {
                // 30-prototype-spec B1 第 7 項：左「重錄這段」、中「看這段」、右「留用，下一段」，字照舊（優點 6）。
                HStack(spacing: 10) {
                    Button {
                        viewModel.retakePending()
                    } label: {
                        Text("重錄這段")
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(Self.decisionLines)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.white)
                            .padding(.horizontal, Self.decisionInset)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            // 壓在預覽上要不透明（--bc-cell-2 #3A3A3C）。
                            .background(Self.cell2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    watchButton
                    Button {
                        viewModel.acceptPending()
                    } label: {
                        Text(isLastMissing ? "留用並接成一支" : "留用，下一段")
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(Self.decisionLines)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.black)
                            .padding(.horizontal, Self.decisionInset)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            } else if viewModel.allRecorded && !viewModel.isBusy {
                Button {
                    viewModel.mergeAll()
                } label: {
                    Text("接成一支影片")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 10)
    }

    /// 中間那塊：珠子在「第 3／5 段」上面，高度跟兩邊的箭頭一樣，有沒有珠子分段列都一樣高。
    /// 字放大到珠子放不下就只留字；輔助大字本來就比箭頭高，照字的高度長，不切字。
    @ViewBuilder
    private var positionArea: some View {
        let beads: [SegmentBeads.Bead] = self.beads
        if beads.isEmpty || typeSize.isAccessibilitySize {
            positionText
        } else {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 2) {
                    SegmentBeadsRow(beads: beads, pulse: viewModel.keptPulse)
                    positionText
                }
                positionText
            }
            .frame(height: 36)
        }
    }

    private var beads: [SegmentBeads.Bead] {
        SegmentBeads(count: viewModel.pieces.count, kept: Set(viewModel.takes.keys),
                     current: viewModel.currentIndex).beads
    }

    private var positionText: some View {
        HStack(spacing: 6) {
            Text("第 \(viewModel.currentIndex + 1)／\(viewModel.pieces.count) 段")
                .font(.subheadline.weight(.semibold))
            if showsEstimate {
                Text(estimateText)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .monospacedDigit()
            }
            if viewModel.currentHasTake && viewModel.pending == nil {
                Image(systemName: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.good)
            }
            if let note = viewModel.currentCheckNote {
                // 錄好了的勾不可以讓人以為檢查過。
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.yellow)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    /// 卡片底 --bc-cell #2C2C2E、第二層 --bc-cell-2 #3A3A3C。
    private static let cell = Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255)
    private static let cell2 = Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255)

    /// 決定列三顆鍵：中文一行；外文長，左右兩顆可以折成兩行，中鍵寬一點。
    private static let decisionLines: Int = AppLanguage.isChinese ? 1 : 2
    private static let decisionInset: CGFloat = AppLanguage.isChinese ? 0 : 6
    private static let watchWidth: CGFloat = AppLanguage.isChinese ? 82 : 90

    /// 原地播著、而且正在播。
    private var isPlayingHere: Bool {
        viewModel.watchingPending && player.isPlaying
    }

    /// 中鍵第二行：播著寫播到哪，不然寫這段多長。
    private var watchDetail: String {
        if isPlayingHere { return ScriptSegments.formatDuration(player.current) }
        if let seconds = viewModel.pendingLength { return ScriptSegments.formatDuration(seconds) }
        return " "
    }

    /// 決定列中間的「看這段」，播著時換「暫停」。
    private var watchButton: some View {
        Button(action: onWatch) {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: isPlayingHere ? "pause.fill" : "play.fill")
                        .font(.caption)
                    Text(isPlayingHere ? "暫停" : "看這段")
                        .font(.footnote.weight(.semibold))
                }
                Text(watchDetail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.72))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .frame(width: Self.watchWidth)
            .frame(minHeight: 52)
            .background(Self.cell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(watchAccessibility)
    }

    private var watchAccessibility: String {
        if isPlayingHere { return L("暫停播放") }
        guard let seconds = viewModel.pendingLength else { return L("看這段") }
        return L("看這段，長度 \(ScriptSegments.formatDuration(seconds))")
    }

    /// 留用了但檢查出東西的段落，點了跳過去聽。
    @ViewBuilder
    private var flags: some View {
        let list: [TakeCheckFlag] = viewModel.checkFlags
        if !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(list) { flag in
                        Button {
                            viewModel.openSegmentCheck(flag.index)
                        } label: {
                            flagLabel(flag)
                        }
                    }
                }
            }
            .frame(height: 44)
        }
    }

    private func flagLabel(_ flag: TakeCheckFlag) -> some View {
        Label(flag.text, systemImage: "exclamationmark.circle.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.yellow)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// 一段一顆的珠子。橫放的側邊列很窄，放不下就整列不畫。旁白念下面那行字就夠了，這裡不念。
private struct SegmentBeadsRow: View {
    let beads: [SegmentBeads.Bead]
    let pulse: KeptPulse?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                ForEach(beads) { bead in
                    SegmentBeadView(bead: bead, pulse: pulse)
                }
            }
            Color.clear
                .frame(width: 0, height: 0)
        }
        .accessibilityHidden(true)
    }
}

/// 一顆珠子：留用了是實心綠，現在這段是大一點的白圈（留用過的裡面還是綠的），其他是淡圈。
/// 剛按留用的那顆放大再回來，不擋按鈕；開著「減少動態效果」就直接變綠。
private struct SegmentBeadView: View {
    let bead: SegmentBeads.Bead
    let pulse: KeptPulse?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBig = false

    private static let size: CGFloat = 7
    private static let currentSize: CGFloat = 10

    private var ring: Color {
        if bead.isCurrent { return .white }
        return bead.isKept ? .clear : .white.opacity(0.45)
    }

    var body: some View {
        let side: CGFloat = bead.isCurrent ? Self.currentSize : Self.size
        let fillSide: CGFloat = bead.isCurrent ? Self.currentSize - 5 : Self.size
        ZStack {
            Circle()
                .fill(bead.isKept ? Theme.good : .clear)
                .frame(width: fillSide, height: fillSide)
            Circle()
                .strokeBorder(ring, lineWidth: bead.isCurrent ? 1.5 : 1)
                .frame(width: side, height: side)
        }
        .frame(width: side, height: Self.currentSize)
        .scaleEffect(isBig ? 1.7 : 1)
        .onChange(of: pulse) { _, new in
            guard !reduceMotion, let new, new.index == bead.index else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                isBig = true
            } completion: {
                withAnimation(.easeInOut(duration: 0.24)) { isBig = false }
            }
        }
    }
}

private struct BarButton: View {
    let title: String
    let systemImage: String
    var angle: Double = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .frame(height: 24)
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .rotationEffect(.degrees(angle))
            .animation(.easeInOut(duration: 0.25), value: angle)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// 主畫面怎麼擺。座標的原點都是 preview 的左上角。
private struct HomeFrame: Equatable {
    /// 字、鍵、小窗排在裡面的範圍。
    var preview: CGSize
    /// 看得到的整個範圍。
    var stage: CGRect
    /// 自己的畫面滿版時在哪，一定是 9:16。
    var camera: CGRect
    var stageCorner: CGFloat
    var cameraCorner: CGFloat
}

/// 主畫面打開的素材頁、成就頁（成就已經不在工具列，素材頁裡有入口時用得到）。
enum LibraryPage: String, Identifiable {
    case materials
    case achievements

    var id: String { rawValue }
}

/// 控制列上空出來的位置，跟 BarButton 一樣大。
private struct BarSlot: View {
    var body: some View {
        // Color 會把能拿的高度都吃掉，高度要釘死，不然整條控制列會被撐到畫面中間。
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .accessibilityHidden(true)
    }
}

private struct RecordButton: View {
    let phase: RecordingViewModel.Phase
    /// 使用者剛按停：收成綠底白勾，檔案存好再留一下（StopMark）。
    let isDone: Bool
    /// 橫放時勾跟著轉正。
    let angle: Double
    /// 直放的大一號。
    var isLarge = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isStopShape: Bool {
        switch phase {
        case .idle: return false
        default: return true
        }
    }

    /// 方塊只在錄影那一路；打勾時回到整顆圓。
    private var isSquare: Bool {
        isStopShape && !isDone
    }

    private var motion: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.18)
    }

    private var inner: CGFloat { isLarge ? 62 : 54 }
    private var square: CGFloat { isLarge ? 30 : 28 }

    /// 存好之後勾還在，但已經可以再錄，旁白照舊念「開始錄影」。
    private var label: String {
        guard isStopShape else { return L("開始錄影") }
        return isDone ? L("已停止") : L("停止")
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(.white, lineWidth: isLarge ? 4 : 5)
                    .background(Color.black.opacity(isLarge && isSquare ? 0.35 : 0), in: Circle())
                    .frame(width: isLarge ? 74 : 68, height: isLarge ? 74 : 68)
                RoundedRectangle(cornerRadius: isSquare ? 8 : inner / 2, style: .continuous)
                    .fill(isDone ? Theme.good : Theme.record)
                    .frame(width: isSquare ? square : inner, height: isSquare ? square : inner)
                Image(systemName: "checkmark")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                    .rotationEffect(.degrees(angle))
                    .scaleEffect(isDone ? 1 : 0.5)
                    .opacity(isDone ? 1 : 0)
            }
            .animation(motion, value: isSquare)
            .animation(motion, value: isDone)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
