import SwiftUI
import AVFoundation

/// 拍攝主畫面：9:16 前鏡頭預覽、提詞、構圖框、錄影控制。
struct RecordingView: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var library: ScriptLibrary
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    /// 點了比例小標跳出來的說明。放在這裡不放 StatusRow，更新提示才知道它開著。
    @State private var showRatioInfo = false
    @State private var showLook = false
    /// 提詞框調整模式（拖位置、改大小、字級）。錄影中不能進。
    @State private var adjusting = false
    /// 排法 A 按了「更多」，工具列底下展開第二列（回開頭、大小、字框）。
    @State private var showMore = false
    /// 排法 A 第二列按了「大小」，底下再多一條字級。
    @State private var showFontRow = false
    /// 拖提詞框時的草稿（預覽區座標），放開才存進設定。
    @State private var promptDraft: CGRect?
    /// 「上次沒存的影片」半頁清單。
    @State private var showUnsaved = false
    /// 清單（或設定頁）收起來之後要做的事：打開哪一支、接著錄收著的段落、打開清單。
    @State private var afterSheet: AfterSheet?
    /// 直放 B 版：預覽底下那條分段列實際量到多高，預覽跟著縮。
    @State private var segmentHeight: CGFloat = 0
    /// 直放 A 版：疊在預覽下緣那一疊（分段列、優化鈕、膠囊列）實際量到多高，自己的小窗要在這之上。
    @State private var overlayHeight: CGFloat = 0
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
            screen(in: geo.size)
        }
        .background {
            remoteCatcher
        }
    }

    private func screen(in screen: CGSize) -> some View {
        let frame: HomeFrame = homeFrame(in: screen)
        let preview: CGSize = frame.preview
        let rect: CGRect = promptRect(in: preview)
        let portrait: Bool = uiAngle == 0

        return ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            previewStack(preview, rect: rect, screenHeight: screen.height, corner: frame.corner)
                .padding(.top, frame.top)

            // 要在開關和控制列底下，不然會蓋住、吃掉點擊。往下放一點，跳出來的提示才看得到。
            if settings.showDebug {
                DebugOverlayView()
                    .padding(.top, frame.top + preview.height * 0.44)
            }

            if isAdjusting {
                promptEditor(preview, rect: rect)
                    .padding(.top, frame.top)
                adjustPanel
            } else {
                // 錄前暖身時主畫面的鍵全部藏起來，只留暖身自己的字和鈕（暖身只在直放出現）。
                Group {
                    sideControls(preview, rect: rect, screenHeight: screen.height)
                        .padding(.top, frame.top)
                    if portrait {
                        previewOverlay(frame)
                        portraitControls
                    } else {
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
        .animation(.easeOut(duration: 0.2), value: frame)
    }

    // MARK: - 版面（12 月改版：直放兩版，橫放照舊）

    /// 直放狀態排（B 版，在預覽和工具列中間）的高度：36 的膠囊上下各留 4。
    private static let statusRowHeight: CGFloat = 44
    /// 預覽、分段列、狀態排之間的空隙。
    private static let layoutGap: CGFloat = 6
    /// A 版預覽下緣那層漸層的高度（設計稿第一列 A：約 120pt，由透明到黑 60%）。
    private static let overlayFade: CGFloat = 120

    /// 預覽底下那一塊實心黑底多高：控制列，排法 B（工具在底部）再加快門上方那排工具。
    private var bottomBarHeight: CGFloat {
        var height: CGFloat = ControlBar.height + 6
        if usesBottomRow { height += BottomToolRow.height + 10 }
        return height
    }

    /// 預覽卡片多大、離安全區頂端多遠、圓角多大。
    /// 直放兩版預覽都貼頂，提詞才會緊靠鏡頭，上面不放任何東西（多米 2026-12-20）。
    /// B：安全區高 − 狀態排（和分段列）− 工具列；A：安全區高 − 工具列。
    /// 寬 = 高 × 9/16，太寬就以寬為準（左右各留 6），水平置中。
    /// 橫放照舊：滿寬的 9:16 貼頂，控制列壓在下緣。
    private func homeFrame(in screen: CGSize) -> HomeFrame {
        guard uiAngle == 0 else {
            let height: CGFloat = min(screen.width * 16 / 9, screen.height)
            return HomeFrame(preview: CGSize(width: height * 9 / 16, height: height), top: 0, corner: 14)
        }
        var below: CGFloat = bottomBarHeight
        if settings.cameraLayout == .separated {
            below += Self.statusRowHeight + Self.layoutGap
            if viewModel.isSegmented, segmentHeight > 0 {
                below += segmentHeight + Self.layoutGap
            }
        }
        let available: CGFloat = max(1, screen.height - below)
        var height: CGFloat = available
        var width: CGFloat = height * 9 / 16
        let widest: CGFloat = max(1, screen.width - 12)
        if width > widest {
            width = widest
            height = width * 16 / 9
        }
        return HomeFrame(preview: CGSize(width: width.rounded(.down), height: height.rounded(.down)),
                         top: 0, corner: 22)
    }

    /// 直放 B 版預覽底下那一塊：左邊麥克風音量，右邊比例、預估，再右邊是優化鈕和暖身（排法 B 的在快門上方那排，這裡就不放）。
    /// 分段錄影時分段列在這排上面、緊接著預覽，量它的高度，預覽跟著縮；狀態排自己不會移位。
    private var statusArea: some View {
        VStack(spacing: Self.layoutGap) {
            if viewModel.isSegmented {
                segmentBar
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        segmentHeight = height
                    }
            }

            HStack(spacing: 8) {
                statusRow(style: .top)
                    .frame(maxWidth: .infinity)
                if !usesBottomRow {
                    rowToggles(side: 36, fill: StatusChipStyle.topFill)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Self.statusRowHeight)
        }
    }

    /// 疊在預覽上的那一層，跟預覽卡片一樣大。
    /// A 版：下緣墊漸層，上面是（分段列）、優化鈕、膠囊列；B 版預覽上不放控制，只有暫時的提示條和「看這段」小卡。
    @ViewBuilder
    private func previewOverlay(_ frame: HomeFrame) -> some View {
        let preview: CGSize = frame.preview
        let shape = RoundedRectangle(cornerRadius: frame.corner, style: .continuous)
        if settings.cameraLayout == .overlay {
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.overlayFade)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    inlinePlayback
                    noticeLayer
                    overlayControls
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { height in
                            overlayHeight = height
                        }
                }
                .padding(.bottom, 12)
            }
            .frame(width: preview.width, height: preview.height)
            .clipShape(shape)
            .padding(.top, frame.top)
            .accessibilityHidden(showLook)
        } else {
            // 旁白的屬性只掛在真的有出現的提示上。掛在整層的話，沒提示時這塊空白也算一個元素，
            // 蓋住整個預覽，VoiceOver 摸不到底下的提詞工具列。
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                inlinePlayback
                    .accessibilityHidden(showLook)
                noticeLayer
                    .accessibilityHidden(showLook)
            }
            .padding(.bottom, 12)
            .frame(width: preview.width, height: preview.height)
            .padding(.top, frame.top)
        }
    }

    /// A 版疊在預覽下緣的一疊：分段列、優化鈕（靠左）、膠囊列。
    private var overlayControls: some View {
        VStack(spacing: 10) {
            if viewModel.isSegmented {
                segmentBar
            }
            if !usesBottomRow {
                rowToggles(side: 44, fill: StatusChipStyle.overlayFill)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            statusRow(style: .overlay)
                .padding(.horizontal, 12)
        }
    }

    /// 直放新版面的優化鈕（設定打開的話再加構圖、防抖），排成一橫排、不寫短字。
    private func rowToggles(side: CGFloat, fill: Color) -> some View {
        QuickToggles(
            isBusy: viewModel.isBusy,
            showsVoice: false,
            voice: voiceState,
            angle: 0,
            side: side,
            compact: true,
            chipFill: fill,
            onVoice: { voiceTapped() },
            onLook: { showLook = true },
            onWarmup: warmupAction
        )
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
        viewModel.primaryTapped(
            countdown: settings.countdown,
            autoPrompt: settings.autoStartPrompter && settings.usesPrompter
        )
    }

    /// 直放：預覽下方實心黑底的工具列，錄影鈕整顆在黑底裡，不壓到預覽。排法 B 的工具排在快門上面。
    /// B 版的狀態排接在最上面。高度要和 homeFrame 扣掉的對得上。
    private var portraitControls: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if settings.cameraLayout == .separated {
                statusArea
                    .background(Color.black)
            }
            VStack(spacing: 10) {
                if usesBottomRow {
                    BottomToolRow(prompter: viewModel.prompter, tools: promptTools, onLook: { showLook = true },
                                  onWarmup: warmupAction)
                        .background(Color.black)
                }
                controlBar
                    .background(Color.black)
            }
        }
        .padding(.bottom, 6)
        .accessibilityHidden(showLook)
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
            compact: uiAngle == 0,
            showScript: $showScript,
            showSettings: $showSettings,
            showModes: $showModes,
            libraryPage: $libraryPage
        )
    }

    private func previewStack(_ preview: CGSize, rect: CGRect, screenHeight: CGFloat, corner: CGFloat) -> some View {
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
            bottomInset: controlsOverlap,
            onLog: log,
            promptRect: rect,
            noteY: jumpNoteY(rect, in: preview),
            jumpNote: viewModel.jumpNote,
            onTapOffset: { offset in
                viewModel.jumpTo(utf16Offset: offset)
            },
            onPointScrolls: { value in
                viewModel.pointScrollsChanged(value)
            },
            warmingUp: warmup != nil
        )
        .frame(width: preview.width, height: preview.height)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    /// 預覽下緣的提示條：剛做完的復原條優先，其次是「上次編輯到一半・接著編輯」，再來是「上次沒存 N 支・處理」。
    /// 是暫時的提示，跟倒數、相機中斷一樣疊在預覽上，不推動預覽和其他鍵。有人聽時讓開右下的自己小窗。
    @ViewBuilder
    private var noticeLayer: some View {
        if viewModel.undo != nil {
            UndoToastHost(note: $viewModel.undo)
                .padding(.leading, 10)
                .padding(.trailing, showsListener ? 125 : 10)
        } else if let text = viewModel.resumeNotice {
            // 編輯到一半 App 被關掉：一按就回到那支的完成頁，剪過、改過的都還在。
            UndoToast(text: text, actionTitle: "接著編輯",
                      onAction: { viewModel.resumeEditing() },
                      onClose: { viewModel.closeResumeNotice() })
                .padding(.leading, 10)
                .padding(.trailing, showsListener ? 125 : 10)
                .transition(.opacity)
        } else if let text = viewModel.unsavedNotice {
            UndoToast(text: text, actionTitle: "處理",
                      onAction: { showUnsaved = true },
                      onClose: { viewModel.unsavedNoticeClosed = true })
                .padding(.leading, 10)
                .padding(.trailing, showsListener ? 125 : 10)
                .transition(.opacity)
        }
    }

    /// 「看這段」A 版：決定區上面原地播剛錄的那段（30-prototype-spec B1 第 3 項）。只在直放時出現，橫放一律拉起半頁播。
    @ViewBuilder
    private var inlinePlayback: some View {
        if viewModel.watchingPending, viewModel.pending != nil {
            SegmentInlinePlayer(player: segmentPlayer, title: "第 \(viewModel.currentIndex + 1) 段") {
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

    /// 排法 A：直放、選了工具在字下面。
    private var usesToolbar: Bool {
        uiAngle == 0 && settings.homeLayout == .underPrompt
    }

    /// 排法 B：直放、選了工具在底部。
    private var usesBottomRow: Bool {
        uiAngle == 0 && settings.homeLayout == .bottom
    }

    /// 兩種排法共用的工具：能不能按、按了做什麼。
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
            onRewind: { viewModel.prompter.reset() },
            onJump: { forward in viewModel.jump(forward: forward) },
            onPlay: { viewModel.togglePrompter() },
            onVoice: { voiceTapped() },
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

    /// 預覽兩側的快速開關和跳轉鍵，排法 A 的工具列也在這一層。
    /// 直放：12 月改版後開關不在這裡（B 版在預覽底下的狀態排、A 版在預覽下緣）。排法 A 的工具列掛在提詞框下面，跳轉鍵在裡面；
    /// 排法 B 跳轉鍵照舊在提詞右下方。
    /// 橫放：照第十三輪之前的排法，都排在使用者看到的上緣，下緣是計時和分段列。
    private func sideControls(_ preview: CGSize, rect: CGRect, screenHeight: CGFloat) -> some View {
        let sideways = uiAngle != 0
        let bandBottom: CGFloat = sideways ? PromptBand.bottom(previewHeight: preview.height, angle: uiAngle) : rect.maxY
        let bottom: CGFloat = sideways
            ? sidewaysOverlap(screenHeight: screenHeight, previewHeight: preview.height) + 10
            : controlsOverlap + 10
        let toolbar: CGRect? = usesToolbar && settings.usesPrompter
            ? PromptFrame.toolbarFrame(below: rect, in: preview, reserved: controlsOverlap) : nil
        let upper: CGFloat = max(bandBottom, toolbar?.maxY ?? 0)
        // 跳轉鍵在直放時和開關分兩邊；橫放時排在同一側的上面，要多留一列。
        let room: CGFloat = preview.height - upper - bottom - (sideways ? 60 : 0)
        // 直放時跟讀在工具列或工具排裡，側邊這條只剩優化（加構圖、防抖）。
        let columnVoice: Bool = sideways && settings.usesPrompter && !viewModel.currentIsPoint
        // 顆數和 QuickToggles 裡實際排的用同一套規則算，大小才不會估錯。
        let toggleCount: Int = QuickToggles.count(showsVoice: columnVoice,
                                                  showsAll: settings.showAllQuickToggles,
                                                  stabilizationChoices: camera.availableStabilizations.count)
        let fullHeight: CGFloat = QuickToggles.fullHeight(side: 48, count: toggleCount, sideways: sideways)
        let side: CGFloat = room >= fullHeight ? 48 : 44
        let togglesOnRight = uiAngle > 0
        let keysOnRight = uiAngle >= 0

        return ZStack {
            // 檢查的小卡會長到開關那裡，留用或重錄之前先收起來。
            // 直放的優化鈕在預覽底下的狀態排（B 版）或預覽下緣的膠囊列上方（A 版），這一條只剩橫放。
            if sideways, !showLook, viewModel.pendingCheck == nil, !viewModel.watchingPending {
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
                       alignment: togglesOnRight ? .bottomTrailing : .bottomLeading)
                .transition(.opacity)
            }

            // 重點整張看得到的話，只有分段錄影要換段時才用得到跳轉鍵。排法 A 收進工具列。
            if !usesToolbar, settings.usesPrompter, viewModel.currentScrolls || viewModel.isSegmented {
                JumpKeys(angle: uiAngle, side: side, sideBySide: showsListener) { forward in
                    viewModel.jump(forward: forward)
                }
                .padding(.horizontal, 8)
                .padding(.top, bandBottom + 8)
                .frame(width: preview.width, height: preview.height,
                       alignment: keysOnRight ? .topTrailing : .topLeading)
            }

            if let toolbar {
                toolbarLayer(toolbar, prompt: rect, in: preview)
            }

            if !sideways, settings.usesPrompter, canAdjust {
                grabber(rect)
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

    /// 排法 A 的工具列；按了「更多」底下展開第二列，第二列按了「大小」再多一條字級。
    @ViewBuilder
    private func toolbarLayer(_ frame: CGRect, prompt: CGRect, in preview: CGSize) -> some View {
        let rows: PromptFrame.ExtraRows = extraRows(frame, prompt: prompt, in: preview)
        PromptToolbar(prompter: viewModel.prompter, tools: promptTools, showsMore: showMore) {
            showMore.toggle()
            if !showMore { showFontRow = false }
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        if showMore {
            PromptMoreRow(tools: promptTools, showsFontRow: showFontRow) {
                showFontRow.toggle()
            }
            .position(x: frame.midX, y: rows.more)
            .transition(.opacity)
        }
        if showMore && showFontRow {
            FontSizeRow(fontSize: $settings.fontSize)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .frame(width: frame.width)
                .position(x: frame.midX, y: rows.font)
                .transition(.opacity)
        }
    }

    private func extraRows(_ toolbar: CGRect, prompt: CGRect, in preview: CGSize) -> PromptFrame.ExtraRows {
        PromptFrame.extraRows(toolbar: toolbar, prompt: prompt, moreHeight: PromptMoreRow.height,
                              in: preview, reserved: controlsOverlap)
    }

    /// 提詞框上緣的小把手。點一下進調整模式（設計稿 A、B 的提詞框上都有）。
    private func grabber(_ rect: CGRect) -> some View {
        // 把手畫在框的上緣，按得到的範圍 64×44；框貼著預覽頂端時範圍往下讓，不超出預覽。
        let mark: CGFloat = rect.minY + 6
        let center: CGFloat = max(22, mark)
        return Button {
            startAdjusting()
        } label: {
            Capsule()
                .fill(Color.white.opacity(0.45))
                .frame(width: 36, height: 4)
                .offset(y: mark - center)
                .frame(width: 64, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: rect.midX, y: center)
        .accessibilityLabel("調整提詞框位置和大小")
    }

    /// 現在可以進調整模式：有字、待機、沒有剛錄完等決定的段落。錄影中不能調。
    private var canAdjust: Bool {
        settings.usesPrompter && viewModel.phase == .idle && !viewModel.isMerging && viewModel.pending == nil
    }

    private func startAdjusting() {
        guard canAdjust, uiAngle == 0 else { return }
        showFontRow = false
        showMore = false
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
        return PromptFrame.resolve(settings.promptFrame, in: preview, listener: showsListener)
    }

    /// 跳轉後的小膠囊放在哪個高度（直放）。要讓開提詞框和排法 A 的工具列。
    private func jumpNoteY(_ rect: CGRect, in preview: CGSize) -> CGFloat {
        guard settings.usesPrompter else { return preview.height * 0.40 }
        var below: CGFloat = rect.maxY
        if usesToolbar {
            let toolbar: CGRect = PromptFrame.toolbarFrame(below: rect, in: preview, reserved: controlsOverlap)
            let rows: PromptFrame.ExtraRows = extraRows(toolbar, prompt: rect, in: preview)
            below = max(below, toolbar.maxY)
            if showMore { below = max(below, rows.more + PromptMoreRow.height / 2) }
            if showMore && showFontRow { below = max(below, rows.font + PromptFrame.fontRowHeight / 2) }
        }
        return min(below + 34, preview.height * 0.72)
    }

    private func promptEditor(_ preview: CGSize, rect: CGRect) -> some View {
        PromptFrameEditor(
            size: preview,
            rect: rect,
            listener: showsListener,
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
        if showScript || showSettings || libraryPage != nil || showModes || showUnsaved || adjusting { return false }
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
                // 橫過來過一次就知道了，比例小標不用再多寫提示。
                if deviceAngle != 0, !settings.landscapeHintDone { settings.landscapeHintDone = true }
                // 調整模式和字級條只在直放，轉橫就收掉；拖到一半的不存。
                if deviceAngle != 0 {
                    adjusting = false
                    showMore = false
                    showFontRow = false
                    promptDraft = nil
                }
            }
            .onChange(of: settings.autoLandscape) { _, _ in
                viewModel.deviceAngle = deviceAngle
            }
            .onChange(of: showScript) { _, _ in updateHardwareEnabled() }
            .onChange(of: showSettings) { _, _ in updateHardwareEnabled() }
            .onChange(of: libraryPage) { _, _ in updateHardwareEnabled() }
            .onChange(of: showModes) { _, _ in updateHardwareEnabled() }
            .onChange(of: showUnsaved) { _, _ in updateHardwareEnabled() }
            .onChange(of: viewModel.watchingPending) { _, watching in watchingChanged(watching) }
            .onChange(of: adjusting) { _, _ in updateHardwareEnabled() }
            .onChange(of: viewModel.phase) { _, phase in
                // 面板會蓋住停止鈕；一鍵優化跑到一半就開錄也在這裡停掉。
                guard phase != .idle else { return }
                // 按了錄影，提示條收起來（上次沒存的那條回到待機會再出現）。
                viewModel.undo = nil
                showLook = false
                camera.cancelOptimize()
                // 錄影中不能調提詞框（音量鍵在調整模式裡不算數，這裡是保險）。
                // 「更多」的第二列收起：回開頭、大小、字框錄影中都不能用（30-prototype-spec A4 第 3 項）。
                adjusting = false
                showMore = false
                showFontRow = false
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

    /// 上次沒存的影片、收著的段落、最近丟掉。開 App 不再跳視窗問，主畫面提示條按「處理」才打開（研究 21 改善 2）。
    private var unsavedPresented: some View {
        stopObserved
            .sheet(isPresented: $showUnsaved, onDismiss: runAfterSheet) {
                UnsavedSheet(viewModel: viewModel,
                             onOpen: { file in afterSheet = .open(file) },
                             onResume: { afterSheet = .resume })
            }
    }

    /// 清單或設定頁收起來之後，接著做剛才按的事。收起來之後才做，完成頁和換稿的視窗才開得出來。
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

    /// 聽檢查出來的那一處。
    private var checkPresented: some View {
        unsavedPresented
            .sheet(item: $viewModel.checkPlayback, onDismiss: {
                // 播放器收掉了才把相機叫起來，音訊才換得回去。
                startCamera()
                viewModel.playbackClosed()
            }) { playback in
                // 「看這段」拉起來的不放重錄：決定回到決定列做。
                TakePlaybackView(playback: playback, retakeTitle: playback.offersRetake ? "重錄這段" : nil,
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
            Button(scriptChangeAction, role: .destructive) { viewModel.acceptScriptChange() }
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
        .sheet(item: $libraryPage) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .materials: MaterialsView(checker: viewModel.checker, onCaptionEditing: { open in captionEditing(open) })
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
        .sheet(isPresented: $showModes, onDismiss: { viewModel.reconsiderScript() }) {
            ModeSheet()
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

    /// 橫放：計時、收音狀態和分段列一起轉 90 度放到側邊。直放各放各的（見 statusArea、overlayControls）。
    private var statusAndSegments: some View {
        VStack(spacing: 10) {
            statusRow(style: .plain)
            if viewModel.isSegmented {
                segmentBar
            }
        }
    }

    /// 計時、收音、比例、預估那一列。直放時模式在工具列，這一列不放模式膠囊；橫放照舊放。
    private func statusRow(style: StatusChipStyle) -> some View {
        StatusRow(phase: viewModel.phase, elapsed: viewModel.elapsed, estimate: estimate,
                  idleEstimate: viewModel.isSegmented ? nil : estimate,
                  sendsVoice: viewModel.showsFollowSending,
                  canSwitchMode: !viewModel.isBusy && viewModel.pending == nil,
                  sideways: uiAngle != 0,
                  showsMode: uiAngle != 0,
                  style: style,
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

    private var scriptChangeAction: String {
        viewModel.scriptChange?.action ?? "換稿"
    }

    private var scriptChangeTitle: String {
        "\(scriptChangeAction)會丟掉已錄的 \(viewModel.scriptChange?.count ?? 0) 段"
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

    /// 預覽下緣被控制蓋住多少，照實際版面算。視訊通話的自己小窗、頭像框擺法（fullFrame）的自己畫面要放在這之上。
    /// B 版：狀態排和工具列都在預覽外面，沒有蓋到。A 版：疊在下緣那一疊量到的高度加底下留的 12。
    /// 橫放用不到（自己的小窗只在直放出現），保守留一條控制列的高。
    private var controlsOverlap: CGFloat {
        guard uiAngle == 0 else { return ControlBar.height }
        switch settings.cameraLayout {
        case .separated:
            return 0
        case .overlay:
            return overlayHeight > 0 ? overlayHeight + 12 : 0
        }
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
        return ScriptSegments.estimatedSeconds(viewModel.currentText, charsPerMinute: settings.speechRate)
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
        viewModel.hardwareEnabled = !(showScript || showSettings || libraryPage != nil || showModes || showUnsaved || adjusting
            || noticeCovers)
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

/// 提詞區塊的大小。預覽和旁邊的跳轉鍵都要知道它到哪裡。
private enum PromptBand {
    static let top: CGFloat = 8

    /// 橫放時提詞變成鏡頭旁邊的一直欄，欄寬放大一點，一行才放得下夠多字。
    static func height(previewHeight: CGFloat, angle: Double) -> CGFloat {
        previewHeight * (angle == 0 ? 0.32 : 0.40)
    }

    static func bottom(previewHeight: CGFloat, angle: Double) -> CGFloat {
        top + height(previewHeight: previewHeight, angle: angle)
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
    let size: CGSize
    /// 控制列蓋進預覽區的高度，視訊通話的自己小窗放在這之上。
    let bottomInset: CGFloat
    /// 除錯層開著時給，頭像框橫放時記座標用。
    let onLog: ((String) -> Void)?
    /// 直放時提詞框的位置（可以在調整模式拖）。橫放不看這個，照舊貼著鏡頭一直欄。
    let promptRect: CGRect
    /// 直放時跳轉小膠囊的高度，讓開提詞框和工具列。
    let noteY: CGFloat
    /// 跳轉後短暫顯示的字；nil 就不顯示。
    let jumpNote: String?
    /// 點提詞的某一行。
    let onTapOffset: (Int) -> Void
    /// 重點是不是放不下、要捲。
    let onPointScrolls: (Bool) -> Void
    /// 錄前暖身中：提詞、構圖線、跳轉膠囊都藏起來，只留自己（和聆聽者）。
    let warmingUp: Bool

    @StateObject private var selfView = SelfViewModel()

    /// 聆聽者的擺法；沒有聆聽者是 nil。
    /// 有字的時候字要貼著鏡頭，聆聽者只能墊在字的底下，所以只用滿版的兩種；橫放沒有滿版，就不顯示。
    /// 沒有字、橫放時只有圓形頭像和頂部小窗對得上視線（鏡頭在側邊），其他擺法改用頂部小窗。
    private var layout: CompanionLayout? {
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

    /// 自己的畫面在預覽區裡的位置。一律是完整的 9:16，頭在裡面的位置就是錄出來的位置。
    private var cameraRect: CGRect {
        let full = CGRect(origin: .zero, size: size)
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
        return CGRect(x: size.width - 12 - width, y: size.height - bottomInset - 12 - height,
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
            return CompanionPlacement(size: size, center: CGPoint(x: size.width / 2, y: size.height / 2),
                                      radius: 0, isBackdrop: true)
        }
    }

    /// 眼神條的高度（佔畫面高度的比例）。
    private static let eyeStripHeight: CGFloat = 0.12

    /// 提詞已經開始了。
    private var prompting: Bool {
        // 重點不會捲，開錄就算開始了。
        if settings.usesPrompter && isPoint { return isRolling }
        // 不讀 offset：它每一格都在變、沒有發布，讀了也不會跟著重畫。hasStarted 只在 0 和大於 0 之間切換時發布。
        return settings.usesPrompter && (prompter.isPlaying || prompter.hasStarted)
    }

    /// 有稿件時，頭像框預設在提詞開始後留著、濃淡降一半，錄到一半也能看臉有沒有跑掉。
    /// 關掉「錄影中保留構圖線」就回到舊的樣子：只在開始提詞前顯示供對位，提詞開始後淡出。
    private var showHeadGuide: Bool {
        settings.guideStyle == .head && (settings.guideWhileRolling || !prompting)
    }

    private var showGridGuide: Bool {
        settings.guideStyle == .grid
    }

    /// 構圖線在提詞開始後濃淡降一半，免得擋到臉和字。
    /// 看不到自己的時候沒有臉可擋，回到原本的濃淡，暗掉的畫面上綠框才看得清楚。
    private var guideStrength: Double {
        prompting && !selfHidden ? settings.guideOpacity / 2 : settings.guideOpacity
    }

    /// 不看自己、畫面淡掉時，構圖線要不要跟著淡掉。
    /// 預設留著：暗掉只是不想看到自己的臉，構圖線還是要能確認臉有沒有對準。
    private var guideHidden: Bool {
        selfHidden && !settings.guideWhileRolling
    }

    /// 自己藏起來時，頭像框裡另外標出臉在哪。構圖線跟著淡掉的舊樣子就不標。
    private var marksFace: Bool {
        selfHidden && settings.guideWhileRolling
    }

    /// 頭像框上方要讓開多少（佔畫面高度的比例）。
    private var guideTopReserve: CGFloat {
        let usual: CGFloat = 0.06
        guard let layout, size.height > 0 else { return usual }
        switch layout {
        case .eyeStrip:
            return Self.eyeStripHeight + 0.02
        case .circle, .topCard:
            // 橫放時聆聽者在使用者看到的左側中間，離置中的頭像框還有一段，不會蓋到，不用往下讓。
            guard angle == 0 else { return usual }
            let place = placement(layout)
            return (place.center.y + place.size.height / 2 + 8) / size.height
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
        .animation(.easeInOut(duration: 0.3), value: guideStrength)
        .animation(.easeOut(duration: 0.2), value: warmingUp)
    }

    /// 構圖線，畫在自己的畫面上。
    @ViewBuilder
    private var guideLayers: some View {
        let cam = cameraRect
        if showHeadGuide {
            // 視訊通話時 cam 是右下角的小窗，頭像框和臉的位置都是小窗自己的座標，跟著小窗畫。
            FramingGuideView(faces: camera.faces, scale: CGFloat(settings.guideScale), angle: angle,
                             topReserve: guideTopReserve, strength: guideStrength, marksFace: marksFace,
                             corners: settings.brandCorners, alertsRed: settings.redFrameAlert,
                             onLog: onLog)
                .turned(angle, width: cam.width, height: cam.height)
                .position(x: cam.midX, y: cam.midY)
                .opacity(guideHidden ? 0 : 1)
                .animation(selfFade, value: guideHidden)
                .transition(.opacity)
                .zIndex(2)
        }
        if showGridGuide {
            GridGuideView(strength: guideStrength)
                .frame(width: cam.width, height: cam.height)
                .position(x: cam.midX, y: cam.midY)
                .opacity(guideHidden ? 0 : 1)
                .animation(selfFade, value: guideHidden)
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
                               backgroundOpacity: settings.promptBackground,
                               onTapOffset: onTapOffset, onScrolls: onPointScrolls))
            .zIndex(3)
    }

    private var prompterLayer: some View {
        placed(TeleprompterView(
            model: prompter,
            text: text,
            fontSize: CGFloat(settings.fontSize),
            backgroundOpacity: settings.promptBackground,
            onTapOffset: onTapOffset,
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
                        height: PromptBand.height(previewHeight: size.height, angle: angle))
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
        if camera.interruptionText == nil, let note = camera.setupProblem {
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
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(0.7), in: Capsule())
                .rotationEffect(.degrees(angle))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(6)
        }
    }

    /// 前鏡頭預覽從頭到尾是同一個 view，換擺法只改外框。前後順序用 zIndex 調，不搬動 view。
    private var cameraLayer: some View {
        let cam = cameraRect
        let isFull = cam.size == size
        let shape = RoundedRectangle(cornerRadius: isFull ? 0 : 14, style: .continuous)
        return CameraPreviewView(camera: camera)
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

// MARK: - 計時與收音狀態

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
    /// 手機現在橫放，會錄 16:9。
    let sideways: Bool
    /// 放不放模式膠囊和旁邊的小圖示。直放時模式在工具列，這裡不放；橫放照舊放。
    var showsMode: Bool = true
    /// 膠囊的底：橫放照舊、直放 B 版狀態排實心、直放 A 版疊在預覽上黑 50%。
    var style: StatusChipStyle = .plain
    @Binding var showModes: Bool
    @Binding var showRatioInfo: Bool

    private var timeText: String {
        let now = Self.format(elapsed)
        guard let estimate, estimate >= 1 else { return now }
        return "\(now) / 約 \(Self.format(estimate))"
    }

    var body: some View {
        // 每顆膠囊都不折行、不擠扁（fixedSize），放不下就換下一種排法：
        // 先拿掉「橫拿錄 16:9」那句提示，再把「聲音送 Apple 辨識中」縮成圖示，再拿掉預估膠囊，最後只留時間和音量。
        ViewThatFits(in: .horizontal) {
            row(hint: true)
            row(hint: false)
            row(hint: false, compactSending: true)
            row(hint: false, compactSending: true, showsEstimate: false)
            // 錄影中又接了外接麥：只留錄了多久，麥克風不寫名字。
            row(hint: false, compactSending: true, showsEstimate: false, tight: true)
        }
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

    private func row(hint: Bool, compactSending: Bool = false, showsEstimate: Bool = true,
                     tight: Bool = false) -> some View {
        HStack(spacing: style == .plain ? 10 : 8) {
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
                sendingLine(compact: compactSending)
            }

            MicIndicator(meter: camera.meter, route: camera.micRoute, style: style, showsName: !tight)
                .fixedSize()
                .onLongPressGesture(minimumDuration: 1.0) {
                    settings.showDebug.toggle()
                }

            // 直放新版面：麥克風靠左，比例、預估靠右（設計稿第一列 B、A）。
            if style != .plain {
                Spacer(minLength: 0)
            }

            if canSwitchMode {
                if showsMode {
                    Button {
                        showModes = true
                    } label: {
                        modeLabel
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ModeWords.name(settings))
                    .accessibilityHint("打開拍攝模式選單")

                    modeIcons
                }

                ratioChip(allowsHint: hint)
            }

            if showsEstimate, phase == .idle, let idleEstimate, idleEstimate >= 1 {
                estimateChip(idleEstimate)
            }
        }
    }

    /// 「聲音送 Apple 辨識中」：只是狀態，不是按鈕，無底小字（30-prototype-spec A4 第 8 項）。
    /// 小手機放不下時只留雲的圖示，字放在旁白裡。
    private func sendingLine(compact: Bool) -> some View {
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

    /// 錄影前的預估：整份稿照字數估要講多久。只是狀態（研究 21 改善 10）。
    /// 橫放照舊無底小字；直放新版面跟旁邊膠囊同底（設計稿）。
    private func estimateChip(_ seconds: TimeInterval) -> some View {
        let total = Int(seconds.rounded())
        return HStack(spacing: 5) {
            Image(systemName: "timer")
            Text("約 " + ScriptSegments.formatDuration(seconds))
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(style == .plain ? Font.caption.weight(.semibold) : Font.subheadline)
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(1)
        .modifier(StaticChip(style: style))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("照字數估計約 \(total / 60) 分 \(total % 60) 秒")
    }

    // MARK: - 比例

    /// 現在會錄成什麼比例。還不知道可以橫著拍的人，多一句「橫拿錄 16:9」。
    private func ratioChip(allowsHint: Bool) -> some View {
        let hint: Bool = allowsHint && !sideways && settings.autoLandscape && !settings.landscapeHintDone
        return Button {
            settings.landscapeHintDone = true
            showRatioInfo = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: sideways ? "rectangle" : "rectangle.portrait")
                Text(sideways ? "16:9" : "9:16")
                    .fontWeight(style == .plain ? Font.Weight.medium : Font.Weight.semibold)
                if hint {
                    Text("橫拿錄 16:9")
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .font(style == .plain ? Font.caption : Font.subheadline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .modifier(SolidChip(style: style))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sideways ? "目前錄橫式 16:9" : "目前錄直式 9:16，手機橫過來可以錄 16:9")
    }

    private var ratioTitle: String {
        if sideways { return "現在錄橫式 16:9" }
        return settings.autoLandscape ? "想錄橫的 16:9？" : "橫式錄影關掉了"
    }

    private var ratioMessage: String {
        if sideways { return "手機直放就回到直式 9:16。" }
        if settings.autoLandscape {
            return "把手機橫過來架好，錄出來就是 16:9，適合放 YouTube。提詞會變成貼著鏡頭的一直欄。"
        }
        return "橫放時頭的位置偵測比較不準，現在預設只錄直的 9:16。真的要錄 16:9 可以打開，設定裡的「手機橫放時錄橫式影片」也能開關。"
    }

    /// 模式膠囊：能按，不透明深灰實心底加 ⌄（研究 21 改善 10、30-prototype-spec A1 第 13 項）。只在橫放出現。
    /// A 版字寫兩三個狀態「全稿・有人聽」，我的畫面關掉時加眼睛劃線；B 版只寫看稿方式，其他狀態放在旁邊的小圖示。
    private var modeLabel: some View {
        let states: Bool = settings.modeChipStyle == .states
        let text: String = ModeWords.text(settings)
        return HStack(spacing: 5) {
            Image(systemName: settings.promptAmount.symbol)
            Text(states ? ModeWords.states(settings) : text)
                .fontWeight(.semibold)
                .lineLimit(1)
            if states && settings.hideSelf {
                Image(systemName: "eye.slash")
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
        }
        .font(.caption)
        .foregroundStyle(Color.white)
        .modifier(SolidChip(style: style))
        .fixedSize()
    }

    /// B 版膠囊旁邊的一排小圖示：有人聽、我的畫面關掉、構圖線開著。只是狀態，不是按鈕，旁白已經寫在膠囊上。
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

/// 模式的文字：橫放的模式膠囊和直放工具列的「模式」鍵共用，旁白才會一樣。
private enum ModeWords {
    /// 照實寫：要看稿卻沒有稿就寫「沒有稿」，不寫「全稿」（研究 21 改善 8）。
    static func text(_ settings: SettingsStore) -> String {
        if settings.promptAmount != PromptAmount.none && !settings.hasScript { return "沒有稿" }
        return settings.promptAmount.label
    }

    /// 膠囊 A 版：「全稿・有人聽」。
    static func states(_ settings: SettingsStore) -> String {
        settings.hasListener ? text(settings) + "・有人聽" : text(settings)
    }

    /// 旁白：「拍攝模式，全稿，有人聽」（30-prototype-spec A1 第 13 項）。我的畫面關掉也念出來，看得到的狀態都要念到。
    static func name(_ settings: SettingsStore) -> String {
        var parts: [String] = ["拍攝模式", text(settings)]
        if settings.hasListener { parts.append("有人聽") }
        if settings.hideSelf { parts.append("我的畫面關掉") }
        return parts.joined(separator: "，")
    }
}

/// 膠囊列的底。橫放照舊；直放 B 版狀態排是實心深灰，A 版疊在預覽上是黑 50%（設計稿第一列）。
private enum StatusChipStyle: Equatable {
    case plain
    case top
    case overlay

    /// B 版狀態排膠囊的實心底（設計稿 #1C1C1E）。
    static let topFill = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    /// A 版疊在預覽上的膠囊底：黑 50%。
    static let overlayFill = Color.black.opacity(0.5)

    /// 有底的膠囊用什麼底；plain 時能按的是深灰實心、只是狀態的沒有底。
    var fill: Color? {
        switch self {
        case .plain: return nil
        case .top: return Self.topFill
        case .overlay: return Self.overlayFill
        }
    }

    /// 膠囊高度：B 版狀態排 36、A 版 34、橫放照舊 32。
    var height: CGFloat {
        switch self {
        case .plain: return 32
        case .top: return 36
        case .overlay: return 34
        }
    }
}

/// 狀態列能按的膠囊：不透明深灰實心底（研究 21 改善 10，bc.css .bc-chip）。點擊範圍外擴到 44 高。
private struct SolidChip: ViewModifier {
    var style: StatusChipStyle = .plain

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, style == .plain ? 10 : 12)
            .frame(minHeight: style.height)
            .background(style.fill ?? Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .contentShape(Rectangle().inset(by: -6))
    }
}

/// 狀態列只是狀態的：橫放沒有底，小字加陰影，跟能按的膠囊分得開（bc.css .bc-chip-static）。
/// 直放新版面跟旁邊膠囊同底、不描邊（設計稿第一列 B、A）。
private struct StaticChip: ViewModifier {
    var style: StatusChipStyle = .plain

    @ViewBuilder
    func body(content: Content) -> some View {
        if let fill = style.fill {
            content
                .padding(.horizontal, 12)
                .frame(minHeight: style.height)
                .background(fill, in: Capsule())
        } else {
            content
                .padding(.horizontal, 2)
                .padding(.vertical, 6)
                .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
        }
    }
}

/// 簡單的收音狀態：音量條會動代表有收到聲音；完全沒訊號才提示。
private struct MicIndicator: View {
    @ObservedObject var meter: SpeechActivityMonitor
    /// 外接麥才在旁邊寫名字；藍牙是電話音質，用黃字提醒。
    let route: MicRoute
    /// 直放新版面跟旁邊膠囊同底；橫放照舊無底。
    var style: StatusChipStyle = .plain
    /// 位置不夠時不寫外接麥的名字，旁白照樣唸。
    var showsName = true

    private var accessibilityText: String {
        let source = route.kind.isExternal ? "收音用\(route.name)" : "收音用手機麥克風"
        let quality = route.isPhoneQuality ? "，藍牙是電話音質" : ""
        return meter.micStatus == .noSignal ? "\(source)，沒有偵測到聲音" : source + quality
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
            if meter.micStatus == .noSignal {
                Text("沒有偵測到聲音")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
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
        .modifier(StaticChip(style: style))
        // 長按開除錯層照留（多米真機帶回問題的管道），點的範圍不跟著底一起變小。
        .contentShape(Rectangle().inset(by: -6))
    }
}

// MARK: - 控制列

private struct ControlBar: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject var viewModel: RecordingViewModel
    @ObservedObject var prompter: TeleprompterModel
    let angle: Double
    /// 直放：腳本、素材、快門、模式、設定（12 月改版，試捲、回開頭在排法 A 的工具列或排法 B 的工具排）。
    /// 在預覽下方的實心黑底裡，不另外墊底。橫放照第十三輪之前的五格，壓在預覽下緣，墊半透明圓角底。
    let compact: Bool
    @Binding var showScript: Bool
    @Binding var showSettings: Bool
    @Binding var showModes: Bool
    @Binding var libraryPage: LibraryPage?

    /// 整條的高度：快門 68 加上下各 8。直放版面用它算預覽能有多高。
    static let height: CGFloat = 84

    /// 有字而且會捲。重點是靜止的，播放和回開頭用不到。
    private var scrolls: Bool {
        settings.usesPrompter && !viewModel.currentIsPoint
    }

    /// 放不下的重點是用手捲的，也要能一下回到開頭。
    private var rewinds: Bool {
        settings.usesPrompter && viewModel.currentScrolls
    }

    /// 待機、沒有等決定的段落才能換模式（跟以前的模式膠囊一樣）。
    private var canSwitchMode: Bool {
        !viewModel.isBusy && viewModel.pending == nil
    }

    /// 等決定留不留、接片中，錄影鍵變淡不能按。停錄的勾還在時先不變淡（.plain 一停用就會自己變暗），
    /// 這時候按了也沒事，primaryTapped 會擋。
    private var dimsRecord: Bool {
        (viewModel.pending != nil || viewModel.isMerging) && !viewModel.stopMark.isShown
    }

    var body: some View {
        if compact {
            buttons
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(height: Self.height)
        } else {
            buttons
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 10)
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            // 選「不看」時腳本鍵也留在原位，點了照樣開腳本頁（研究 21 改善 8）。
            BarButton(title: "腳本", systemImage: "doc.text", angle: angle) {
                showScript = true
            }
            .disabled(viewModel.isBusy)
            .opacity(viewModel.isBusy ? 0.35 : 1)

            if compact {
                // 直放這一格放「素材」：錄好的、做字幕的、成品都從這裡找。
                BarButton(title: "素材", systemImage: "square.stack.3d.up", angle: angle) {
                    libraryPage = .materials
                }
                .disabled(viewModel.isBusy)
                .opacity(viewModel.isBusy ? 0.35 : 1)
            } else if scrolls {
                // 「試捲」：語音跟讀壞掉時的備用自動捲動（以前叫「提詞」）。
                BarButton(title: prompter.isPlaying ? "暫停" : "試捲",
                          systemImage: prompter.isPlaying ? "pause.fill" : "play.fill", angle: angle) {
                    viewModel.togglePrompter()
                }
            } else {
                BarSlot()
            }

            RecordButton(phase: viewModel.phase, isDone: viewModel.stopMark.isShown, angle: angle) {
                viewModel.primaryTapped(
                    countdown: settings.countdown,
                    autoPrompt: settings.autoStartPrompter && settings.usesPrompter
                )
            }
            .frame(maxWidth: .infinity)
            .disabled(dimsRecord)
            .opacity(dimsRecord ? 0.35 : 1)

            if compact {
                // 「模式」：打開拍攝模式選單（原本膠囊列上的模式膠囊搬來這裡），圖示跟著現在看稿的方式換。
                // 成就從這一格拿掉，設定頁和素材頁都有入口。
                BarButton(title: "模式", systemImage: settings.promptAmount.symbol, angle: angle,
                          accessibilityText: ModeWords.name(settings), hint: "打開拍攝模式選單") {
                    showModes = true
                }
                .disabled(!canSwitchMode)
                .opacity(canSwitchMode ? 1 : 0.35)
            } else if rewinds {
                // 錄影中原地停用：按到整篇跳回開頭，這條多半要重錄（研究 21 改善 7）。
                BarButton(title: "回開頭", systemImage: "arrow.counterclockwise", angle: angle) {
                    prompter.reset()
                }
                .disabled(viewModel.isBusy)
                .opacity(viewModel.isBusy ? 0.35 : 1)
            } else {
                BarSlot()
            }

            BarButton(title: "設定", systemImage: "slider.horizontal.3", angle: angle) {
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
        let seconds = ScriptSegments.estimatedSeconds(viewModel.currentText, charsPerMinute: settings.speechRate)
        return "約 " + ScriptSegments.formatDuration(seconds)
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
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.white)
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
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.black)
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
            .frame(width: 82)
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
        if isPlayingHere { return "暫停播放" }
        guard let seconds = viewModel.pendingLength else { return "看這段" }
        return "看這段，長度 " + ScriptSegments.formatDuration(seconds)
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
    /// 旁白要念的比畫面上的字多時給（「模式」念出現在是哪個模式）。
    var accessibilityText: String?
    var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .frame(height: 24)
                Text(title)
                    .font(.caption2)
            }
            .rotationEffect(.degrees(angle))
            .animation(.easeInOut(duration: 0.25), value: angle)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText ?? title)
        .accessibilityHint(hint ?? "")
    }
}

/// 直放版面算出來的預覽卡片：多大、離安全區頂端多遠、圓角多大。
private struct HomeFrame: Equatable {
    var preview: CGSize
    var top: CGFloat
    var corner: CGFloat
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

    /// 存好之後勾還在，但已經可以再錄，旁白照舊念「開始錄影」。
    private var label: String {
        guard isStopShape else { return "開始錄影" }
        return isDone ? "已停止" : "停止"
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(.white, lineWidth: 5)
                    .frame(width: 68, height: 68)
                RoundedRectangle(cornerRadius: isSquare ? 7 : 27, style: .continuous)
                    .fill(isDone ? Theme.good : Theme.record)
                    .frame(width: isSquare ? 28 : 54, height: isSquare ? 28 : 54)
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
