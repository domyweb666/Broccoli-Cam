import SwiftUI
import AVFoundation
import Combine
import UIKit

/// 剪一剪頁用到的顏色。Theme 只有奶油白、綠、紅三色，其他照設計系統的代號（02-design-system.md）取名，
/// 數值和校對頁用的一樣。奶油白只給主要動作（一鍵剪、完成、全部救回）和正在播的那句。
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
        case .leadingSilence: return "開頭空白 \(seconds(cut.length)) 秒"
        case .trailingSilence: return "結尾空白 \(seconds(cut.length)) 秒"
        case .pause: return "停頓 \(seconds(cut.length)) 秒"
        case .retake: return "重講・留後面那次"
        case .manual: return "自己剪的"
        }
    }
}

/// 剪一剪（F2 的 A 版，照句子剪）。上面是原片，下面一句一列，剪掉的段落夾在中間。當 fullScreenCover 的內容。
struct CutEditorView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model: CutEditorModel

    @State private var askLeave = false
    @State private var previewing = false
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
                model.show("補錄畫面打不開，再試一次")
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
            .fullScreenCover(isPresented: $previewing) {
                CutPreviewView(project: model.project)
            }
            .fullScreenCover(item: $patching, onDismiss: patchClosed) { job in
                PatchRecorderView(targets: job.targets) { takes in
                    model.addPatches(takes)
                }
            }
            .sheet(isPresented: $showsFillers) {
                FillerListView(model: model)
            }
            .tint(Theme.accent)
            .statusBarHidden(true)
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
                } else {
                    model.leaveForeground(toBackground: phase == .background)
                }
            }
    }

    private func appeared() {
        // 鏡頭和麥克風先放掉，音訊才切得到播放。
        camera.stop()
        sendsAudioOut = CaptionBridge.sendsAudioOut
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
            CaptionTextButton(title: "取消") { dismiss() }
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
            CaptionWideButton(title: "取消", prominent: false) { dismiss() }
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
            CaptionWideButton(title: "再試一次", prominent: true) { model.retry() }
            CaptionWideButton(title: "關閉", prominent: false) { dismiss() }
        }
        .padding(24)
    }

    // MARK: - 剪

    private var editor: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topBar
                videoArea(in: geo.size)
                CutTransport(model: model, clock: model.clock)
                summaryBar
                if let message = model.saveError {
                    ScriptErrorBanner(message: message) {
                        model.saveError = nil
                    }
                }
                CutList(model: model, onPatch: openPatch, onFillers: openFillers)
                bottomBar
            }
        }
        .overlay(alignment: .center) {
            noteBubble
        }
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            CaptionIconButton(icon: "xmark", label: "關掉", action: leave)
            Spacer(minLength: 4)
            Text("剪一剪")
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            CaptionIconButton(icon: "arrow.uturn.backward", label: "復原") { model.undo() }
                .disabled(!model.canUndo || model.isScanning || model.isSwapping)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    /// 原型是 402×874 裡 135×240 的直式小窗（約畫面高的 27%），這裡照比例，橫式影片改成照寬度放。
    private func videoArea(in size: CGSize) -> some View {
        let ratio: CGFloat = model.project.isLandscape ? 9.0 / 16.0 : 16.0 / 9.0
        let maxHeight: CGFloat = max(80, size.height * 0.27)
        let maxWidth: CGFloat = max(80, size.width - 32)
        let height: CGFloat = min(maxHeight, maxWidth * ratio)
        let width: CGFloat = height / ratio
        return CutPlayerSurface(player: model.player)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { playerProblem }
            .contentShape(Rectangle())
            .onTapGesture { model.togglePlay() }
            .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
            .accessibilityAddTraits(.isButton)
            .frame(maxWidth: .infinity)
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

    private var summaryBar: some View {
        HStack(spacing: 8) {
            Text(summaryText)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(CutLook.text85)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.hasCuts {
                CaptionTextButton(title: "全部救回") { model.restoreAll() }
                    .padding(.trailing, -8)
                    .disabled(model.isScanning)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .background(CutLook.sheet)
    }

    private var summaryText: String {
        let summary = model.summary
        let original = CutTime.length(summary.original)
        guard model.hasCuts else { return "還沒剪・全長 \(original)" }
        if summary.isTooShort { return "剪完太短，整支沒剪" }
        guard summary.count > 0 else { return "還沒剪・全長 \(original)" }
        return "剪掉 \(summary.count) 處・\(original) → \(CutTime.length(summary.result))"
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            if model.hasCuts {
                HStack(spacing: 10) {
                    CaptionWideButton(title: "看成品", icon: "play.fill", prominent: false) {
                        model.pause()
                        previewing = true
                    }
                    // 輔助使用的大字時 120 寬放不下「看成品」，改成兩顆平分。
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 120)
                    CaptionWideButton(title: "完成", prominent: true, action: leave)
                }
                if model.canStillOneTap {
                    // 先自己剪了一句，一鍵剪還是找得到。自己剪的會留著。
                    CaptionTextButton(title: model.isScanning ? "取消一鍵剪" : "一鍵剪掉空白和重講") {
                        if model.isScanning {
                            model.cancelOneTap()
                        } else {
                            model.oneTap()
                        }
                    }
                }
                note("原片不會動，隨時能救回")
            } else {
                CaptionWideButton(title: model.isScanning ? "取消" : "一鍵剪", icon: "wand.and.stars",
                                  prominent: true, busy: model.isScanning) {
                    if model.isScanning {
                        model.cancelOneTap()
                    } else {
                        model.oneTap()
                    }
                }
                .accessibilityLabel(model.isScanning ? "取消一鍵剪" : "一鍵剪")
                note("剪開頭結尾空白、太長的停頓、重講的句子")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(CutLook.editorBar.ignoresSafeArea(edges: .bottom))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(CutLook.text60)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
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

/// 播放鍵、分段的進度軌、時間「目前 / 成品長度」。只有這一條跟著時間重畫。
private struct CutTransport: View {
    @ObservedObject var model: CutEditorModel
    @ObservedObject var clock: CaptionClock

    var body: some View {
        let timeline = model.timeline
        HStack(spacing: 8) {
            CaptionIconButton(icon: model.isPlaying ? "pause.fill" : "play.fill",
                              label: model.isPlaying ? "暫停" : "播放") {
                model.togglePlay()
            }
            CutTrack(timeline: timeline, time: clock.time,
                     onBegin: { model.pause() },
                     onScrub: { model.scrub(to: $0) })
            Text("\(CutTime.position(timeline.outputTime(for: clock.time))) / \(CutTime.length(timeline.outputDuration))")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(CutLook.text72)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(minHeight: 48)
    }
}

/// 進度軌。沒剪是一整條；剪過分段畫：留著的實心，剪掉的只畫虛線外框、裡面空的。位置照原片的時間。
private struct CutTrack: View {
    let timeline: EditTimeline
    /// 原片播到哪裡。
    let time: Double
    let onBegin: () -> Void
    let onScrub: (Double) -> Void

    @State private var dragging = false

    private var total: Double { max(0.1, timeline.duration) }

    var body: some View {
        GeometryReader { geo in
            let width: CGFloat = geo.size.width
            ZStack(alignment: .leading) {
                // 先放一層整條寬的，ZStack 才是整條軌的寬；不然它只有最寬那段那麼寬，被置中之後每段都位移。
                Color.clear
                    .frame(width: width, height: 1)
                if timeline.isIdentity {
                    Capsule()
                        .fill(CutLook.fill24)
                        .frame(width: width, height: 4)
                } else {
                    ForEach(Array(timeline.kept.enumerated()), id: \.offset) { _, span in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(CutLook.text60)
                            .frame(width: max(1, place(span.length, width)), height: 4)
                            .offset(x: place(span.start, width))
                    }
                    ForEach(Array(timeline.removed.enumerated()), id: \.offset) { _, span in
                        RoundedRectangle(cornerRadius: 1)
                            .strokeBorder(CutLook.text30, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                            .frame(width: max(3, place(span.length, width)), height: 8)
                            .offset(x: place(span.start, width))
                    }
                }
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white)
                    .frame(width: 2, height: 14)
                    .offset(x: min(max(0, place(time, width) - 1), max(0, width - 2)))
            }
            .frame(width: width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !dragging {
                            dragging = true
                            onBegin()
                        }
                        let fraction = min(1, max(0, value.location.x / max(1, width)))
                        onScrub(Double(fraction) * total)
                    }
                    .onEnded { _ in dragging = false }
            )
        }
        .frame(minWidth: 60, maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        .accessibilityElement()
        .accessibilityLabel("播放位置")
        .accessibilityValue(CutTime.position(time))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onScrub(min(total, time + 5))
            case .decrement: onScrub(max(0, time - 5))
            @unknown default: break
            }
        }
    }

    private func place(_ seconds: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(min(1, max(0, seconds / total))) * width
    }
}

// MARK: - 清單

private struct CutList: View {
    @ObservedObject var model: CutEditorModel
    /// 要補錄的幾處，一處是連著漏掉的幾句。
    let onPatch: ([[CaptionLine]]) -> Void
    /// 打開口頭禪清單。
    let onFillers: () -> Void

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
        // 剪掉的那幾列要認出哪些是口頭禪勾出來的，這裡找一次、每一列共用。
        let fillers: [FillerWords.Candidate] = model.fillers
        return ScrollView {
            LazyVStack(spacing: 0) {
                if !missing.isEmpty {
                    CutMissingSection(groups: missing, onPatch: onPatch)
                }
                if !rows.isEmpty {
                    HStack(alignment: .center, spacing: 8) {
                        Text("長按句子可以改字")
                            .font(.caption)
                            .foregroundStyle(CutLook.text60)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        CaptionTextButton(title: "找口頭禪", action: onFillers)
                            .padding(.trailing, -8)
                            .disabled(model.isScanning)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                if let reason = model.noLinesReason {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reason)
                        Text("所以這裡沒有句子，一鍵剪只會剪沒有聲音的地方。")
                    }
                    .font(.footnote)
                    .foregroundStyle(CutLook.text60)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                } else if rows.isEmpty {
                    Text("沒有聽到可以做字幕的話")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                }
                ForEach(rows) { row in
                    listed(row, fillers)
                }
            }
        }
    }

    /// 一列加底下的分隔線。剛補錄的還收著時高度是 0，展開時把後面的往下推。
    private func listed(_ row: CutRow, _ fillers: [FillerWords.Candidate]) -> some View {
        let isFolded: Bool = model.fresh?.isFolded(row.id) ?? false
        return VStack(spacing: 0) {
            rowView(row, fillers)
            Rectangle()
                .fill(CutLook.fill12)
                .frame(height: 0.5)
                .padding(.leading, 12)
        }
        .frame(height: isFolded ? 0 : nil, alignment: .top)
        .clipped()
        .opacity(isFolded ? 0 : 1)
        .allowsHitTesting(!isFolded)
        .accessibilityHidden(isFolded)
        .id(row.id)
    }

    @ViewBuilder
    private func rowView(_ row: CutRow, _ fillers: [FillerWords.Candidate]) -> some View {
        switch row.kind {
        case .line(let line):
            CutLineRow(line: line, isPlaying: model.playingID == line.id,
                       isFresh: model.fresh?.isLit(line.id) ?? false,
                       onPlay: { model.play(from: line.start) },
                       onCut: { model.cut(line) })
                .contextMenu {
                    Button {
                        draft = line.text
                        editing = line
                    } label: {
                        Label("改字", systemImage: "pencil")
                    }
                }
        case .cut(let cut, let lines):
            // 口頭禪勾出來的那條沒有對到句子，標籤和剪掉的字從口頭禪那邊拿。
            let filler: FillerWords.Candidate? = lines.isEmpty ? fillers.first(where: { $0.isCut(by: cut) }) : nil
            CutRemovedRow(cut: cut, time: row.time, label: filler == nil ? CutTime.label(cut) : "口頭禪",
                          gone: filler?.text ?? lines.map(\.text).joined(separator: " "),
                          onPlay: { model.play(from: row.time) },
                          onRestore: { model.restore(cut) })
        case .gone(let line):
            CutGoneRow(line: line, onPlay: { model.play(from: line.start) })
        }
    }
}

/// 留著的句子：色條（正在播是奶油白）｜時間碼｜句子｜剪刀。剛補錄進來的綠底、上面小字「剛補錄」。
private struct CutLineRow: View {
    let line: CaptionLine
    let isPlaying: Bool
    let isFresh: Bool
    let onPlay: () -> Void
    let onCut: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isPlaying ? Theme.accent : CutLook.doneMark)
                .frame(width: 4)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(CutTime.code(line.start))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CutLook.text60)
                VStack(alignment: .leading, spacing: 2) {
                    if isFresh {
                        Text("剛補錄")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.good)
                    }
                    Text(line.text)
                        .font(.body.weight(isPlaying ? .semibold : .regular))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)
            .accessibilityAddTraits(.isButton)
            Button(action: onCut) {
                Image(systemName: "scissors")
                    .font(.body)
                    .foregroundStyle(CutLook.text72)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("剪掉這句")
            .accessibilityHint(line.text)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .frame(minHeight: 60)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.good.opacity(isFresh ? 0.22 : 0))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.good.opacity(isFresh ? 0.8 : 0), lineWidth: 1)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
    }
}

/// 剪掉的一段：虛線色條｜時間碼｜原因（有對到句子再加原句，變淡加刪除線）｜救回。不加底色、不用紅。
private struct CutRemovedRow: View {
    let cut: CaptionCut
    let time: Double
    /// 原因（CutTime.label）。口頭禪勾出來的寫「口頭禪」。
    let label: String
    /// 這段剪掉的句子（口頭禪是那幾個字），沒有是空字串。
    let gone: String
    let onPlay: () -> Void
    let onRestore: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            CutDashedMark()
                .frame(width: 4)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(CutTime.code(time))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CutLook.text60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CutLook.text72)
                    if !gone.isEmpty {
                        Text(gone)
                            .font(.subheadline)
                            .foregroundStyle(CutLook.text60)
                            .strikethrough(true, color: CutLook.text60)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)
            .accessibilityAddTraits(.isButton)
            Button(action: onRestore) {
                Text("救回")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 32)
                    .background(CutLook.fill16, in: Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("救回")
            .accessibilityHint(gone.isEmpty ? label : "\(label)，\(gone)")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
    }
}

/// 整句被剪掉、但不屬於哪一條剪法（例如落在兩條相連的剪法中間）。只顯示，救回要按旁邊那條。
private struct CutGoneRow: View {
    let line: CaptionLine
    let onPlay: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            CutDashedMark()
                .frame(width: 4)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(CutTime.code(line.start))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CutLook.text60)
                Text(line.text)
                    .font(.subheadline)
                    .foregroundStyle(CutLook.text60)
                    .strikethrough(true, color: CutLook.text60)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
    }
}

/// 剪掉列左邊的虛線色條。
private struct CutDashedMark: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                path.move(to: CGPoint(x: geo.size.width / 2, y: 0))
                path.addLine(to: CGPoint(x: geo.size.width / 2, y: geo.size.height))
            }
            .stroke(CutLook.text30, style: StrokeStyle(lineWidth: geo.size.width, dash: [4, 4]))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 看成品

/// 播剪完的樣子（第 1 片的 makeEditedVideo，不畫字幕）。
struct CutPreviewView: View {
    let project: CaptionProject
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CutPreviewModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    CaptionIconButton(icon: "xmark", label: "關掉") { dismiss() }
                    Spacer(minLength: 4)
                    Text("成品")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer(minLength: 4)
                    Color.clear.frame(width: 48, height: 48)
                }
                .padding(.horizontal, 8)
                .frame(height: 52)
                ZStack {
                    CutPlayerSurface(player: model.player)
                    if model.isLoading {
                        ProgressView().tint(.white)
                    } else if let problem = model.problem {
                        Text(problem)
                            .font(.subheadline)
                            .foregroundStyle(.yellow)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { model.togglePlay() }
                .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
                .accessibilityAddTraits(.isButton)
                CutPreviewTransport(model: model, clock: model.clock)
            }
        }
        .statusBarHidden(true)
        .onAppear { model.start(project) }
        .onDisappear { model.stop() }
    }
}

private struct CutPreviewTransport: View {
    @ObservedObject var model: CutPreviewModel
    @ObservedObject var clock: CaptionClock

    private var duration: Double { max(0.1, model.duration) }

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
            Text("\(CutTime.position(clock.time)) / \(CutTime.length(model.duration))")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(CutLook.text72)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 48)
        .disabled(model.isLoading || model.problem != nil)
    }

    private var position: Binding<Double> {
        Binding<Double>(
            get: { min(max(0, clock.time), duration) },
            set: { model.scrub(to: $0) }
        )
    }
}

@MainActor
final class CutPreviewModel: ObservableObject {
    @Published private(set) var player = AVPlayer()
    let clock = CaptionClock()
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = true
    @Published private(set) var problem: String?
    @Published private(set) var duration: Double = 0

    private var video: CaptionVideo?
    private var task: Task<Void, Never>?
    private var timeObserver: Any?
    private var watches = Set<AnyCancellable>()
    private var seeking = false
    private var scrubTarget: Double?

    func start(_ project: CaptionProject) {
        guard task == nil else { return }
        task = Task {
            do {
                let video = CaptionBridge.makeEditedVideo(project)
                try await video.prepare()
                let item = try await video.playerItem()
                try Task.checkCancellation()
                self.video = video
                duration = video.duration
                player.replaceCurrentItem(with: item)
                player.actionAtItemEnd = .pause
                watch()
                isLoading = false
                player.play()
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                problem = "影片播不出來"
            }
        }
    }

    func stop() {
        task?.cancel()
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        watches.removeAll()
        player.replaceCurrentItem(with: nil)
        video = nil
    }

    func togglePlay() {
        guard !isLoading, problem == nil else { return }
        if isPlaying {
            player.pause()
            return
        }
        if clock.time >= duration - 0.1 { scrub(to: 0) }
        player.play()
    }

    func pause() {
        player.pause()
    }

    func scrub(to time: Double) {
        let target = min(max(0, time), max(0, duration - 0.05))
        clock.time = target
        scrubTarget = target
        pumpSeek()
    }

    private func pumpSeek() {
        guard !seeking, let target = scrubTarget, player.currentItem?.status == .readyToPlay else { return }
        scrubTarget = nil
        seeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.seeking = false
                self?.pumpSeek()
            }
        }
    }

    private func watch() {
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
                guard time.seconds.isFinite, !self.seeking, self.scrubTarget == nil else { return }
                self.clock.time = time.seconds
            }
        }
    }
}


// MARK: - 漏講

/// 稿子有、錄的時候沒講到的句子。連著漏掉的併成一處，每一處可以補錄，補好的那段會插進它該在的地方。
/// 兩處以上可以一次錄完。
private struct CutMissingSection: View {
    let groups: [[CaptionLine]]
    let onPatch: ([[CaptionLine]]) -> Void

    private func words(_ group: [CaptionLine]) -> String {
        group.map { $0.scriptText ?? $0.text }.joined()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("漏講 \(groups.count) 處，可以補錄")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.yellow)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 4)
            if groups.count > 1 {
                PatchAllButton(count: groups.count) { onPatch(groups) }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
            ForEach(groups, id: \.first?.id) { group in
                row(group)
            }
            Rectangle()
                .fill(CutLook.fill12)
                .frame(height: 0.5)
        }
        .background(Color.yellow.opacity(0.06))
    }

    private func row(_ group: [CaptionLine]) -> some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.yellow.opacity(0.8))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(words(group))
                    .font(.body)
                    .foregroundStyle(CutLook.text85)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                if group.count > 1 {
                    Text("連著 \(group.count) 句")
                        .font(.caption)
                        .foregroundStyle(CutLook.text60)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                onPatch([group])
            } label: {
                Label("補錄", systemImage: "record.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(Theme.accent, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(words(group))
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .frame(minHeight: 56)
    }
}
