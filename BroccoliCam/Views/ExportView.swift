import SwiftUI
import AVFoundation
import UIKit

/// 匯出頁：匯出中、已存到照片、存不進照片、太燙停下來問、沒有匯出成功。
/// 影片鋪滿整頁，字和按鍵都在下面；存好了點影片或右上角就播成品。
struct ExportView: View {
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: ExportModel

    /// 成品存進照片了。
    let onSaved: () -> Void
    /// 原片存進照片了。
    let onOriginalSaved: () -> Void
    /// 「再錄一支」：這一頁關掉之後，完成頁也要關。
    let onAgain: () -> Void

    @State private var shared: ExportFile?
    @State private var fileTarget: ExportFile?
    @State private var filePrepared: URL?
    @State private var fileProblem: String?
    /// 按了「前往設定」，回來時再存一次。
    @State private var wentToSettings = false
    /// 做封面那一頁開著。
    @State private var makingCover = false
    @StateObject private var playback = SegmentPreviewPlayer()
    /// 按過播放。還沒按之前放第一格，不先開播放器。
    @State private var hasPlayed = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(ticket: ExportModel.Ticket, onSaved: @escaping () -> Void, onOriginalSaved: @escaping () -> Void,
         onAgain: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ExportModel(ticket: ticket))
        self.onSaved = onSaved
        self.onOriginalSaved = onOriginalSaved
        self.onAgain = onAgain
    }

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 0) {
                if canPlay { topRow }
                Spacer(minLength: 24)
                // 先讓字和按鍵拿高度，放不下才捲。
                HugOrScroll() {
                    ScrollView {
                        content
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .layoutPriority(1)
            }
        }
        .sheet(item: $shared) { file in
            ShareSheet(items: [file.url])
        }
        .sheet(isPresented: $makingCover) {
            let camera = self.camera
            CoverView(request: coverRequest) { [weak camera] message in camera?.log(message) }
        }
        .sheet(item: $fileTarget, onDismiss: fileClosed) { file in
            FileExportPicker(url: file.url) { done in
                if done {
                    model.countPass()
                    camera.log("成品已存到檔案")
                }
            }
            .ignoresSafeArea()
        }
        .onAppear(perform: appeared)
        .onDisappear { playback.close() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, wentToSettings else { return }
            wentToSettings = false
            model.retrySave()
        }
        .statusBarHidden(true)
        .tint(Theme.accent)
    }

    private func appeared() {
        let camera = self.camera
        model.log = { [weak camera] message in camera?.log(message) }
        model.onSaved = onSaved
        model.onOriginalSaved = onOriginalSaved
        model.onCancelled = { dismiss() }
        model.start()
    }

    // MARK: - 影片

    /// 成品有了、也算完了，才有得播。
    private var canPlay: Bool {
        guard model.output != nil else { return false }
        switch model.phase {
        case .done, .photoFailed: return true
        case .working, .hot, .failed: return false
        }
    }

    private var backdrop: some View {
        ZStack {
            FullVideo(isLandscape: model.ticket.isLandscape, fadesOut: true) {
                ZStack {
                    ExportPoster(url: (canPlay ? model.output : nil) ?? model.ticket.original)
                    if hasPlayed {
                        CutPlayerSurface(player: playback.player)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: togglePlay)
            // 大字會疊到影片上半，整片壓暗一點才看得清楚。
            Color.black.opacity(canPlay && !dynamicTypeSize.isAccessibilitySize ? 0.18 : 0.5)
                .allowsHitTesting(false)
            VideoShade(bottom: 444)
        }
        .ignoresSafeArea()
        // 旁白用右上角那顆。
        .accessibilityHidden(true)
    }

    private var topRow: some View {
        VideoTopRow(backLabel: L("回去再改"), onBack: { dismiss() }) {
            IconKey(icon: playback.isPlaying ? "pause.fill" : "play.fill",
                    label: playback.isPlaying ? L("暫停") : L("播放"), action: togglePlay)
        }
    }

    private func togglePlay() {
        guard canPlay, let output = model.output else { return }
        if hasPlayed {
            playback.toggle()
        } else {
            hasPlayed = true
            playback.open(output)
        }
    }

    /// 要開別的視窗了，影片先停。
    private func pausePlayback() {
        if playback.isPlaying { playback.toggle() }
    }

    // MARK: - 字和按鍵

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .working(let fraction):
            working(fraction)
        case .hot(let canLower):
            hot(canLower)
        case .done:
            saved
        case .photoFailed(let denied, let message):
            notSaved(denied ? nil : message)
        case .failed(let message):
            failed(message)
        }
    }

    // MARK: - 匯出中

    private func working(_ fraction: Double) -> some View {
        let percent = Int((min(1, max(0, fraction)) * 100).rounded())
        return VStack(spacing: 0) {
            // 剛買好的不用再按一次，直接在這裡接著存。
            Text(model.ticket.justBought ? PassText.boughtTitle : L("正在匯出"))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(model.ticket.justBought ? PassText.boughtBody : L("剪輯、聲音、字幕一次做進去"))
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            ExportProgressBar(fraction: fraction)
                .padding(.top, 20)
            Text("\(percent)%")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(CutLook.text72)
                .padding(.top, 8)
                .accessibilityHidden(true)
            Text("在手機上處理，請先留在這一頁")
                .font(.footnote)
                .foregroundStyle(CutLook.text60)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
            CaptionTextButton(title: L("取消")) { model.cancel() }
                .padding(.top, 20)
                .disabled(model.ticket.isPlain || fraction >= 1)
        }
    }

    /// 太燙：照燒錄頁的停下來問。
    private func hot(_ canLower: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "thermometer.high")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text("手機太燙，先停下來了")
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
            if canLower {
                WideKey(L("改 1080p 繼續")) { model.continueAt1080() }
            }
            WideKey(L("照樣匯出"), isPrimary: !canLower) { model.keepGoing() }
            WideKey(L("取消"), isPrimary: false) { model.cancel() }
        }
    }

    // MARK: - 已存到照片

    private var saved: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(CutLook.goodInk)
                    .frame(width: 52, height: 52)
                    .background(Theme.good, in: Circle())
                Text("已存到照片")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(CutTime.length(model.length))・已存到照片")
            .accessibilityAddTraits([.isHeader, .isStaticText])
            .padding(.bottom, 24)
            problems
            WideKey(L("分享"), icon: "square.and.arrow.up", action: share)
            TileRow {
                // 做封面：從成品挑三格、加標題，存一張圖到照片。
                TileKey(L("做封面"), icon: "photo.on.rectangle") {
                    pausePlayback()
                    makingCover = true
                }
                TileKey(model.ticket.isFromMaterials ? L("回素材頁") : L("再錄一支"),
                        icon: model.ticket.isFromMaterials ? "square.stack.3d.up" : "video") {
                    onAgain()
                    dismiss()
                }
            }
            TileRow {
                originalKey
                smallKey(L("存到「檔案」"), action: saveToFiles)
            }
        }
    }

    /// 原片、存到「檔案」沒成功的說明。
    @ViewBuilder
    private var problems: some View {
        if case .failed(let problem) = model.original {
            problemText(L("原片沒存成功：\(problem)"))
        }
        if let fileProblem {
            problemText(fileProblem)
        }
    }

    private func problemText(_ words: String) -> some View {
        Text(words)
            .font(.footnote)
            .foregroundStyle(.yellow)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var originalKey: some View {
        switch model.original {
        case .saving:
            ProgressView()
                .tint(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("正在存原片")
        case .saved:
            Label(PassText.originalSaved, systemImage: "checkmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.good)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(PassText.originalSaved)
                .accessibilityAddTraits(.isStaticText)
        case .idle, .failed:
            smallKey(L("存原片")) { model.saveOriginal() }
                .accessibilityLabel("存原片到照片")
        }
    }

    private func smallKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CutLook.text85)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 存不進照片

    /// message 是 nil 表示沒有權限。這時候存原片一樣會失敗，不放「存原片」。
    private func notSaved(_ message: String?) -> some View {
        VStack(spacing: 12) {
            warningSign
            Text("存不進照片，成品還在")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(message ?? L("沒有照片權限"))
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
            statusCard
                .padding(.vertical, 10)
            problems
            if message == nil {
                WideKey(L("前往設定"), action: openSettings)
            } else {
                WideKey(L("再存一次")) { model.retrySave() }
            }
            WideKey(L("存到「檔案」"), icon: "folder", isPrimary: false, action: saveToFiles)
            WideKey(L("分享"), icon: "square.and.arrow.up", isPrimary: false, action: share)
        }
    }

    private var warningSign: some View {
        Image(systemName: "exclamationmark.triangle")
            .font(.system(size: 44, weight: .light))
            .foregroundStyle(.yellow)
            .accessibilityHidden(true)
    }

    private var statusCard: some View {
        VStack(spacing: 0) {
            statusRow(L("成品"), L("留在 App 裡"))
            Divider().overlay(CutLook.fill12)
            statusRow(L("原片"), model.original == .saved ? L("已存到照片") : L("留在 App 裡"))
        }
        .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .foregroundStyle(CutLook.text72)
                .frame(minWidth: AppLanguage.isChinese ? 56 : 100, alignment: .leading)
                .fixedSize()
            Text(value)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
    }

    // MARK: - 沒有匯出成功

    private func failed(_ message: String) -> some View {
        VStack(spacing: 12) {
            warningSign
            Text("沒有匯出成功")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
            WideKey(L("再匯出一次")) { model.retry() }
            WideKey(L("回去再改"), isPrimary: false) { dismiss() }
        }
    }

    // MARK: - 動作

    private var coverRequest: CoverModel.Request {
        CoverModel.Request(projectID: model.ticket.isPlain ? nil : model.ticket.projectID,
                           original: model.ticket.original, output: model.output, script: model.ticket.script,
                           passProject: model.passProject)
    }

    private func share() {
        guard let output = model.output else { return }
        pausePlayback()
        model.countPass()
        shared = ExportFile(url: output)
    }

    private func saveToFiles() {
        guard let output = model.output, fileTarget == nil else { return }
        pausePlayback()
        fileProblem = nil
        let label: String? = model.ticket.isPlain ? nil : "成品" // i18n: 檔名的一部分
        Task { @MainActor in
            do {
                let prepared = try await FileExport.prepare(output, label: label)
                filePrepared = prepared
                fileTarget = ExportFile(url: prepared)
            } catch {
                fileProblem = L("沒辦法存到檔案：\(error.localizedDescription)")
            }
        }
    }

    private func fileClosed() {
        if let filePrepared { FileExport.cleanUp(filePrepared) }
        filePrepared = nil
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        wentToSettings = true
        UIApplication.shared.open(url)
    }
}

// MARK: - 零件

/// 匯出進度條：寬 300、高 6，已完成的奶油白。
private struct ExportProgressBar: View {
    let fraction: Double

    var body: some View {
        let value: Double = min(1, max(0, fraction))
        ZStack(alignment: .leading) {
            Capsule().fill(CutLook.fill24)
            GeometryReader { geo in
                Capsule().fill(Theme.accent)
                    .frame(width: geo.size.width * value)
            }
        }
        .frame(maxWidth: 300)
        .frame(height: 6)
        .animation(.linear(duration: 0.2), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("匯出進度")
        .accessibilityValue("\(Int((value * 100).rounded()))%")
    }
}

/// 影片的第一格，鋪滿給它的框。
private struct ExportPoster: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
        }
        .task(id: url) {
            // 換成成品那格之前先留著原本的，中間才不會黑一下。
            if let next = await Self.poster(url) { image = next }
        }
    }

    private static func poster(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        guard let made = try? await generator.image(at: CMTime(value: 1, timescale: 10)) else { return nil }
        return UIImage(cgImage: made.image)
    }
}
