import SwiftUI
import AVFoundation
import UIKit

/// 剪一剪頁用到的顏色。Theme 只有奶油白、綠、紅三色，其他照設計系統的代號（02-design-system.md）取名，
/// 數值和校對頁用的一樣。奶油白只給主要動作（一鍵剪）、點選的和正在播的那句。
enum CutLook {
    /// --bc-text-85
    static let text85 = Color.white.opacity(0.85)
    /// --bc-text-72（原型的次要字）
    static let text72 = Color.white.opacity(0.72)
    /// --bc-text-60：時間碼、說明小字、被剪掉的原句
    static let text60 = Color.white.opacity(0.6)
    /// --bc-text-30：剪掉列的虛線、進度軌上剪掉的那段
    static let text30 = Color.white.opacity(0.3)
    /// 校對頁沒在播的句子色條（--bc-fill-18）
    static let doneMark = Color.white.opacity(0.18)
    /// --bc-fill-24：沒剪時的整條進度軌
    static let fill24 = Color.white.opacity(0.24)
    /// --bc-fill-16：「救回」小鈕的底
    static let fill16 = Color.white.opacity(0.16)
    /// --bc-fill-12：清單分隔線
    static let fill12 = Color.white.opacity(0.12)
    /// --bc-sheet：摘要列
    static let sheet = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    /// --bc-editor-bar：底列（和校對頁的底列同一個色）
    static let editorBar = Color(white: 0.08)
}

/// 時間的寫法。
enum CutTime {
    /// 清單的時間碼「00:05」，捨去到秒。
    static func code(_ seconds: Double) -> String {
        let whole = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    /// 播到哪裡「0:12」，捨去到秒。
    static func position(_ seconds: Double) -> String {
        let whole = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// 長度「1:44」，四捨五入到秒（剪點對齊 1/600 秒，算出來可能是 85.999）。
    static func length(_ seconds: Double) -> String {
        let whole = seconds.isFinite ? max(0, Int(seconds.rounded())) : 0
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// 剪掉的秒數「1.8」。
    static func seconds(_ value: Double) -> String {
        String(format: "%.1f", value.isFinite ? max(0, value) : 0)
    }

    /// 剪掉列的標籤。文案照 31 規格；「結尾空白」「自己剪的」是照同一種語氣補的。
    static func label(_ cut: CaptionCut) -> String {
        switch cut.reason {
        case .leadingSilence: return L("開頭空白 \(seconds(cut.length)) 秒")
        case .trailingSilence: return L("結尾空白 \(seconds(cut.length)) 秒")
        case .pause: return L("停頓 \(seconds(cut.length)) 秒")
        case .retake: return L("重講・留後面那次")
        case .manual: return L("自己剪的")
        }
    }
}

/// 剪一剪：上面是剪好的樣子，下面像讀文章，一句一列，剪掉的變灰夾在中間，漏講的用黃框插回原位。
/// 沒有「完成」，按返回就存好離開。當 fullScreenCover 的內容。
struct CutEditorView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model: CutEditorModel

    @State private var askLeave = false
    @State private var sendsAudioOut = false
    /// 正在補錄的那一處或幾處。
    @State private var patching: PatchJob?
    /// 口頭禪清單開著。
    @State private var showsFillers = false

    init(projectID: UUID) {
        _model = StateObject(wrappedValue: CutEditorModel(id: projectID))
    }

    /// 補錄：照錄影設定（鏡像、畫面優化、防抖）和原片的畫質準備好，再打開補錄畫面。
    private func openPatch(_ groups: [[CaptionLine]]) {
        guard patching == nil, !model.isPreparingPatch else { return }
        let look = PatchFlow.Look(mirrored: settings.mirrorOutput, look: settings.look,
                                  lookEnabled: settings.lookEnabled, stabilization: settings.stabilization)
        Task { @MainActor in
            let targets = await model.patchTargets(for: groups, look: look)
            if targets.isEmpty {
                model.show(L("補錄畫面打不開，再試一次"))
            } else {
                patching = PatchJob(targets: targets)
            }
        }
    }

    /// 補錄畫面關掉了。
    private func patchClosed() {
        model.returnToForeground()
        model.patchClosed()
    }

    var body: some View {
        lifecycle
            .alert("剪法還沒存成功", isPresented: $askLeave) {
                Button("再存一次") { leave() }
                Button("不存離開", role: .destructive) { dismiss() }
                Button("取消", role: .cancel) {}
            } message: {
                Text(model.saveError ?? "")
            }
            .fullScreenCover(item: $patching, onDismiss: patchClosed) { job in
                PatchRecorderView(targets: job.targets) { takes in
                    model.addPatches(takes)
                }
            }
            .tint(Theme.accent)
            .statusBarHidden(true)
    }

    private var lifecycle: some View {
        screen
            .halfSheet(isPresented: $showsFillers, title: L("口頭禪")) {
                FillerListView(model: model) { showsFillers = false }
            }
            // 放在半頁外面，半頁開著也看得到。
            .overlay { noteBubble }
            .onAppear(perform: appeared)
            .onDisappear {
                model.teardown()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.returnToForeground()
                } else {
                    model.leaveForeground(toBackground: phase == .background)
                }
            }
            .onChange(of: model.phase) { _, phase in
                // 專案讀進來了才知道講哪種語言。
                if phase == .recognizing {
                    sendsAudioOut = CaptionBridge.sendsAudioOut(language: model.project.languageToHear())
                }
            }
    }

    private func appeared() {
        // 鏡頭和麥克風先放掉，音訊才切得到播放。
        camera.stop()
        let camera = self.camera
        model.start(
            limits: CutEditorModel.Limits(portrait: Int(settings.captionCharsPortrait),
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
        }
    }

    // MARK: - 還沒準備好

    private var waiting: some View {
        VStack(spacing: 24) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            CaptionTextButton(title: L("取消")) { dismiss() }
        }
    }

    /// 還沒有字幕，先對。跟校對頁第一次打開時同一個畫面。
    private var recognizing: some View {
        VStack(spacing: 22) {
            CaptionProgressRing(fraction: model.progress)
            Text("正在對字幕")
                .font(.headline)
                .foregroundStyle(.white)
            if sendsAudioOut {
                CaptionNetworkLine()
            }
            CaptionWideButton(title: L("取消"), prominent: false) { dismiss() }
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
            CaptionWideButton(title: L("再試一次"), prominent: true) { model.retry() }
            CaptionWideButton(title: L("關閉"), prominent: false) { dismiss() }
        }
        .padding(24)
    }

    // MARK: - 剪

    private var editor: some View {
        let fillers: [FillerWords.Candidate] = model.fillers
        return GeometryReader { geo in
            VStack(spacing: 0) {
                videoArea(in: geo, fillers)
                if let message = model.saveError {
                    ScriptErrorBanner(message: message) {
                        model.saveError = nil
                    }
                }
                CutList(model: model, fillers: fillers, onPatch: openPatch)
                if !model.hasCuts || model.canStillOneTap {
                    oneTapKey
                }
            }
        }
    }

    /// 影片鋪滿上面那一塊，連狀態列後面也有；返回、口頭禪、復原和播放列疊在上面。
    private func videoArea(in geo: GeometryProxy, _ fillers: [FillerWords.Candidate]) -> some View {
        let top: CGFloat = geo.safeAreaInsets.top
        let screenHeight: CGFloat = geo.size.height + top + geo.safeAreaInsets.bottom
        // 字很大時影片矮一點，句子才有地方放。
        let share: CGFloat = dynamicTypeSize.isAccessibilitySize ? 0.34 : 0.41
        let height: CGFloat = max(top + 120, (screenHeight * share).rounded())
        return VStack(spacing: 0) {
            VideoTopRow(backLabel: L("回上一頁，剪法會自己存好"), onBack: leave) {
                if model.project.lines.contains(where: { $0.status != .missing }) {
                    fillerKey(fillers)
                }
                undoKey
            }
            Spacer(minLength: 0)
            CutTransport(model: model, clock: model.clock)
                .padding(.bottom, 8)
        }
        .frame(height: height - top)
        .background(alignment: .bottom) {
            picture(width: geo.size.width, height: height)
        }
    }

    /// 直式影片照寬度放滿、貼齊上緣，頭和臉多半在上半部；橫式整個放得下，放中間。
    private func picture(width: CGFloat, height: CGFloat) -> some View {
        let isLandscape: Bool = model.project.isLandscape
        let full: CGFloat = isLandscape ? width * 9 / 16 : width * 16 / 9
        return CutPlayerSurface(player: model.player)
            .frame(width: width, height: full)
            .frame(width: width, height: height, alignment: isLandscape ? .center : .top)
            .background(Color.black)
            .overlay { playerProblem }
            .overlay { VideoShade(top: 130, bottom: 114) }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { model.togglePlay() }
            // 播放鍵在下面那排，這裡念這一頁是什麼、剪了多少。
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("剪一剪")
            .accessibilityValue(model.playerProblem ?? summaryText)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var playerProblem: some View {
        if let message = model.playerProblem {
            ZStack {
                Color.black
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
        }
    }

    /// 「嗯、那個 7」：找到哪幾個字、還有幾處沒剪。一處都沒有也能打開，裡面有說明。
    private func fillerKey(_ fillers: [FillerWords.Candidate]) -> some View {
        let groups: [FillerGroup] = FillerGroup.make(fillers)
        let count: Int = model.keptFillers(fillers).count
        let title: String = groups.isEmpty
            ? L("口頭禪") : groups.prefix(2).map(\.word).joined(separator: L("、"))
        return PillKey(title, count: count, label: count > 0 ? L("找口頭禪，有 \(count) 個") : L("找口頭禪"),
                       action: openFillers)
            .disabled(model.isScanning || model.isSwapping)
    }

    /// 按一下復原一步，按住打開選單，裡面是「全部救回」。
    private var undoKey: some View {
        Menu {
            Button {
                model.restoreAll()
            } label: {
                Label("全部救回", systemImage: "arrow.uturn.backward.circle")
            }
            .disabled(!model.hasCuts)
        } label: {
            // 沒有上一步、但有剪掉的（重開這支）：按住還有用，所以只變淡、不停用。
            IconKeyFace(icon: "arrow.uturn.backward",
                        tint: model.canUndo || !model.hasCuts ? .white : .white.opacity(0.35))
        } primaryAction: {
            if model.canUndo {
                model.undo()
            } else {
                model.show(L("按住這顆，可以全部救回"))
            }
        }
        .disabled((!model.canUndo && !model.hasCuts) || model.isScanning || model.isSwapping)
        .accessibilityLabel("復原")
        .accessibilityActions {
            if model.hasCuts {
                Button("全部救回") { model.restoreAll() }
            }
        }
    }

    private var summaryText: String {
        let summary = model.summary
        let original = CutTime.length(summary.original)
        guard model.hasCuts else { return L("還沒剪・全長 \(original)") }
        if summary.isTooShort { return L("剪完太短，整支沒剪") }
        guard summary.count > 0 else { return L("還沒剪・全長 \(original)") }
        return L("剪掉 \(summary.count) 處・\(original) → \(CutTime.length(summary.result))")
    }

    /// 還沒用過一鍵剪才有。先自己剪了一句也還在，自己剪的會留著。
    private var oneTapKey: some View {
        let isScanning: Bool = model.isScanning
        return WideKey(isScanning ? L("取消") : L("一鍵剪掉空白和重講"), icon: isScanning ? nil : "wand.and.stars",
                       isPrimary: !model.hasCuts) {
            if isScanning {
                model.cancelOneTap()
            } else {
                model.oneTap()
            }
        }
        .accessibilityLabel(isScanning ? "取消一鍵剪" : "一鍵剪")
        .accessibilityHint(isScanning ? "" : "剪掉開頭結尾空白、太長的停頓、重講的句子")
        .overlay(alignment: .leading) {
            if isScanning {
                ProgressView()
                    .tint(model.hasCuts ? Color.white : CutLook.ink)
                    .padding(.leading, 20)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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

    /// 打開口頭禪清單。正在播的先停，試聽才不會跟它搶。
    private func openFillers() {
        model.pause()
        showsFillers = true
    }

    /// 剪法改了就存；離開前再寫一次，沒寫成功先問。
    private func leave() {
        model.finish { saved in
            if saved {
                dismiss()
            } else {
                askLeave = true
            }
        }
    }
}

// MARK: - 影片

/// 只有畫面，沒有系統的播放控制。
struct CutPlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> CutPlayerUIView {
        let view = CutPlayerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: CutPlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: CutPlayerUIView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

final class CutPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass 已經指定，一定是它。
        layer as! AVPlayerLayer
    }
}

// MARK: - 播放列

/// 播放列。位置照原片排，剪掉的地方是缺口；右邊是剪好多長。只有這一條跟著時間重畫。
private struct CutTransport: View {
    @ObservedObject var model: CutEditorModel
    @ObservedObject var clock: CaptionClock

    var body: some View {
        let timeline: EditTimeline = model.timeline
        PlayerBar(time: clock.time, length: timeline.duration, isPlaying: model.isPlaying,
                  cuts: timeline.removed.map { $0.start...$0.end },
                  timeText: CutTime.length(timeline.outputDuration),
                  onPlay: { model.togglePlay() },
                  onScrub: { model.scrub(to: $0) },
                  onScrubBegan: { model.pause() })
    }
}

// MARK: - 清單

private struct CutList: View {
    @ObservedObject var model: CutEditorModel
    /// 剪掉的那幾列要認出哪些是口頭禪勾出來的。
    let fillers: [FillerWords.Candidate]
    /// 要補錄的幾處，一處是連著漏掉的幾句。
    let onPatch: ([[CaptionLine]]) -> Void

    /// 點選的那一句，旁邊有改字的鉛筆。
    @State private var selectedID: UUID?
    @State private var editing: CaptionLine?
    @State private var draft = ""

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: model.fresh) { _, fresh in
                    show(fresh, proxy)
                }
        }
        .frame(maxHeight: .infinity)
        .alert("改字", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("這句字幕", text: $draft)
            Button("好") {
                if let line = editing { model.rename(line.id, to: draft) }
                editing = nil
            }
            Button("取消", role: .cancel) { editing = nil }
        } message: {
            Text("改的是字幕上的字，影片不會變。")
        }
    }

    /// 剛補錄的那句捲到中間：收著的時候先捲好，展開時再跟著捲一次（補錄畫面還蓋著時捲的可能不算數）。
    private func show(_ fresh: FreshPatch?, _ proxy: ScrollViewProxy) {
        guard let fresh, let first = model.rows.first(where: { fresh.ids.contains($0.id) }) else { return }
        withAnimation(fresh.stage == .lit ? .easeOut(duration: 0.35) : nil) {
            proxy.scrollTo(first.id, anchor: .center)
        }
    }

    private var list: some View {
        let rows: [CutRow] = model.rows
        let missing: [[CaptionLine]] = model.project.missingGroups
        return ScrollView {
            LazyVStack(spacing: 0) {
                if model.summary.isTooShort {
                    notice("剪完太短，整支沒剪")
                }
                if missing.count > 1 {
                    PatchAllButton(count: missing.count) { onPatch(missing) }
                        .padding(.vertical, 6)
                }
                if let reason = model.noLinesReason {
                    notice(L("\(reason)\n所以這裡沒有句子，一鍵剪只會剪沒有聲音的地方。"))
                } else if rows.isEmpty {
                    Text("沒有聽到可以做字幕的話")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                }
                ForEach(rows) { row in
                    listed(row)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(CutLook.text60)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
    }

    /// 剛補錄的還收著時高度是 0，展開時把後面的往下推。
    private func listed(_ row: CutRow) -> some View {
        let isFolded: Bool = model.fresh?.isFolded(row.id) ?? false
        return rowView(row)
            .frame(height: isFolded ? 0 : nil, alignment: .top)
            .clipped()
            .opacity(isFolded ? 0 : 1)
            .allowsHitTesting(!isFolded)
            .accessibilityHidden(isFolded)
            .id(row.id)
    }

    @ViewBuilder
    private func rowView(_ row: CutRow) -> some View {
        switch row.kind {
        case .line(let line):
            CutLineRow(line: line, isSelected: selectedID == line.id, isPlaying: model.playingID == line.id,
                       isFresh: model.fresh?.isLit(line.id) ?? false,
                       onPlay: {
                           selectedID = line.id
                           model.play(from: line.start)
                       },
                       onRename: { rename(line) },
                       onCut: { model.cut(line) })
        case .cut(let cut, let lines):
            cutRow(cut, lines)
        case .gone(let line):
            CutRemovedRow(reason: L("剪掉了"), tag: nil, gone: line.text, silence: "",
                          onRestore: { model.restore(line) },
                          onListen: { model.audition(start: line.start, end: line.end) })
        case .missing(let group):
            CutMissingRow(group: group, language: model.project.spokenLanguage) { onPatch([group]) }
        }
    }

    /// 口頭禪勾出來的那條沒有對到句子，原因和剪掉的字從口頭禪那邊拿。
    private func cutRow(_ cut: CaptionCut, _ lines: [CaptionLine]) -> some View {
        let filler: FillerWords.Candidate? = lines.isEmpty ? fillers.first(where: { $0.isCut(by: cut) }) : nil
        let tag: String?
        if filler != nil {
            tag = L("口頭禪")
        } else {
            tag = cut.reason == .retake ? L("重講") : nil
        }
        let isSilence: Bool = cut.reason != .manual && cut.reason != .retake
        return CutRemovedRow(reason: filler == nil ? CutTime.label(cut) : L("口頭禪"), tag: tag,
                             gone: filler?.text ?? lines.map(\.text).joined(separator: " "),
                             silence: isSilence ? L("\(CutTime.seconds(cut.length)) 秒") : CutTime.label(cut),
                             onRestore: { model.restore(cut) },
                             onListen: { model.audition(start: cut.start, end: cut.end) })
    }

    private func rename(_ line: CaptionLine) {
        model.pause()
        draft = line.text
        editing = line
    }
}

/// 列和列中間的細線。
private struct CutRowLine: View {
    var body: some View {
        Rectangle()
            .fill(CutLook.key)
            .frame(height: 1)
    }
}

/// 留著的句子：句子｜（選中時）鉛筆｜剪刀。點句子從那裡播，正在播的是奶油白。
/// 剛補錄進來的綠底、上面小字「剛補錄」。
private struct CutLineRow: View {
    let line: CaptionLine
    let isSelected: Bool
    let isPlaying: Bool
    let isFresh: Bool
    let onPlay: () -> Void
    let onRename: () -> Void
    let onCut: () -> Void

    private var isBright: Bool { isSelected || isPlaying }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            words
            if isSelected {
                key("pencil", label: L("改字"), color: Theme.accent, action: onRename)
            }
            key("scissors", label: L("剪掉這句"), color: .white, action: onCut)
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 58)
        .background { backdrop }
        .overlay(alignment: .bottom) {
            if !isSelected { CutRowLine() }
        }
        .contextMenu {
            Button(action: onRename) {
                Label("改字", systemImage: "pencil")
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isFresh {
                Text("剛補錄")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.good)
            }
            Text(line.text)
                .font(.title3.weight(isBright ? .bold : .medium))
                .foregroundStyle(isBright ? Theme.accent : Color.white)
                .multilineTextAlignment(.leading)
                .accessibilityValue(CutTime.code(line.start))
                .accessibilityHint("從這裡播")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default, onPlay)
                .accessibilityAction(named: "改字", onRename)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
    }

    private func key(_ symbol: String, label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(line.text)
    }

    private var backdrop: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(isSelected ? CutLook.key : Color.clear)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.good.opacity(isFresh ? 0.22 : 0))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.good.opacity(isFresh ? 0.8 : 0), lineWidth: 1)
            }
    }
}

/// 剪掉的一段：有字的變灰加刪除線，沒有字的（停頓、空白）是虛線中間寫幾秒。點一下就救回。
/// 剪掉的原因旁白會念，按住的選單上面也有；按住還能聽剪掉的那一段。
private struct CutRemovedRow: View {
    /// 原因（CutTime.label）。口頭禪勾出來的寫「口頭禪」。
    let reason: String
    /// 看字看不出為什麼剪的，寫在右邊。
    let tag: String?
    /// 這段剪掉的句子（口頭禪是那幾個字），沒有是空字串。
    let gone: String
    /// 沒有字的時候，虛線中間寫的。
    let silence: String
    let onRestore: () -> Void
    let onListen: () -> Void

    var body: some View {
        Button(action: onRestore) {
            HStack(alignment: .center, spacing: 10) {
                content
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 48)
            }
            .foregroundStyle(CutLook.todoRing)
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity, minHeight: gone.isEmpty ? 44 : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { CutRowLine() }
        .contextMenu {
            Section(reason) {
                Button(action: onListen) {
                    Label("聽剪掉的這段", systemImage: "play")
                }
                Button(action: onRestore) {
                    Label("救回", systemImage: "arrow.uturn.backward")
                }
            }
        }
        .accessibilityLabel(gone.isEmpty ? "救回\(reason)" : "救回：\(gone)")
        .accessibilityValue(gone.isEmpty ? "" : reason)
        .accessibilityAction(named: "聽剪掉的這段", onListen)
    }

    @ViewBuilder
    private var content: some View {
        if gone.isEmpty {
            CutDash()
            Text(silence)
                .font(.subheadline)
                .monospacedDigit()
                .fixedSize()
            CutDash()
        } else {
            Text(gone)
                .font(.body)
                .strikethrough(true)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let tag {
                Text(tag)
                    .font(.caption)
                    .fixedSize()
            }
        }
    }
}

/// 停頓那一列左右的虛線。
private struct CutDash: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: geo.size.width, y: 1))
            }
            .stroke(CutLook.text30, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

// MARK: - 漏講

/// 稿子有、錄的時候沒講到的一處（連著漏掉的併在一起），放在它原本的位置。按紅點補錄，補好的那段會插在這裡。
private struct CutMissingRow: View {
    let group: [CaptionLine]
    let language: SpokenLanguage
    let onPatch: () -> Void

    private var words: String {
        language.join(group.map { $0.scriptText ?? $0.text })
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(words)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(CutLook.warn)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .accessibilityLabel("漏講：\(words)")
                if group.count > 1 {
                    Text("連著 \(group.count) 句")
                        .font(.caption)
                        .foregroundStyle(CutLook.text60)
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onPatch) {
                Image(systemName: "record.circle")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Theme.record)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("補錄")
            .accessibilityHint(words)
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 58)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CutLook.warn, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .allowsHitTesting(false)
        }
        .padding(.vertical, 5)
    }
}
