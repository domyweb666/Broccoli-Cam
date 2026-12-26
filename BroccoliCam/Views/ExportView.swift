import SwiftUI
import AVFoundation
import UIKit

/// 匯出頁（F4）：匯出中、匯出好了、存不進照片。全畫面黑底、置中。文案照 31 規格 F4。
/// 過熱停下來問、沒有匯出成功這兩種規格沒有畫，照燒錄頁的樣子補。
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

    init(ticket: ExportModel.Ticket, onSaved: @escaping () -> Void, onOriginalSaved: @escaping () -> Void,
         onAgain: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ExportModel(ticket: ticket))
        self.onSaved = onSaved
        self.onOriginalSaved = onOriginalSaved
        self.onAgain = onAgain
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                content
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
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

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .working(let fraction):
            working(fraction)
        case .hot(let canLower):
            hot(canLower)
        case .done:
            finished(ok: true, message: nil)
        case .photoFailed(let denied, let message):
            finished(ok: false, message: denied ? nil : message)
        case .failed(let message):
            failed(message)
        }
    }

    // MARK: - 匯出中

    private func working(_ fraction: Double) -> some View {
        let percent = Int((min(1, max(0, fraction)) * 100).rounded())
        return VStack(spacing: 0) {
            ExportPoster(url: model.ticket.original, width: 180, height: 320, dimmed: true)
                .padding(.top, 72)
            // 剛買好的不用再按一次，直接在這裡接著存。
            Text(model.ticket.justBought ? PassText.boughtTitle : "正在匯出")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.top, 28)
            Text(model.ticket.justBought ? PassText.boughtBody : "剪輯、聲音、字幕一次做進去")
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
            CaptionTextButton(title: "取消") { model.cancel() }
                .padding(.top, 40)
                .disabled(model.ticket.isPlain || fraction >= 1)
        }
    }

    /// 太燙：照燒錄頁的停下來問。
    private func hot(_ canLower: Bool) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "thermometer.high")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
                .padding(.top, 120)
            Text("手機太燙，先停下來了")
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            if canLower {
                CaptionWideButton(title: "改 1080p 繼續", prominent: true) { model.continueAt1080() }
            }
            CaptionWideButton(title: "照樣匯出", prominent: !canLower) { model.keepGoing() }
            CaptionWideButton(title: "取消", prominent: false) { model.cancel() }
        }
    }

    // MARK: - 好了 / 存不進照片

    /// ok：匯出好了。不是 ok：存不進照片（message 是 nil 表示沒有權限）。
    private func finished(ok: Bool, message: String?) -> some View {
        VStack(spacing: 0) {
            Image(systemName: ok ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(ok ? Theme.good : Color.yellow)
                .accessibilityHidden(true)
                .padding(.top, 40)
            Text(ok ? "匯出好了" : "存不進照片，成品還在")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
            Text(ok ? "\(CutTime.length(model.length))・已存到照片" : (message ?? "沒有照片權限"))
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            statusCard(ok: ok)
                .padding(.top, 22)
            if case .failed(let problem) = model.original {
                Text("原片沒存成功：\(problem)")
                    .font(.footnote)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
            if let fileProblem {
                Text(fileProblem)
                    .font(.footnote)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
            if let output = model.output {
                ExportPlayerThumb(url: output)
                    .padding(.top, 20)
            }
            if ok {
                okButtons
                    .padding(.top, 28)
            } else {
                failButtons(denied: message == nil)
                    .padding(.top, 28)
            }
        }
    }

    private func statusCard(ok: Bool) -> some View {
        VStack(spacing: 0) {
            statusRow(label: "成品") {
                if ok {
                    savedMark
                } else {
                    Text("留在 App 裡").foregroundStyle(.white)
                }
            }
            Divider().overlay(CutLook.fill12)
            statusRow(label: "原片") {
                originalValue(ok: ok)
            }
        }
        .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var savedMark: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.good)
                .accessibilityHidden(true)
            Text("已存到照片").foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private func originalValue(ok: Bool) -> some View {
        switch model.original {
        case .saved:
            savedMark
        case .saving:
            HStack(spacing: 8) {
                Text("留在 App 裡").foregroundStyle(.white)
                Spacer(minLength: 4)
                ProgressView().tint(.white)
                    .frame(minWidth: 44, minHeight: 44)
            }
        case .idle, .failed:
            HStack(spacing: 8) {
                Text("留在 App 裡").foregroundStyle(.white)
                Spacer(minLength: 4)
                // 存不進照片時（沒權限）存原片一樣會失敗，規格上這時候不放這顆。
                if ok {
                    Button {
                        model.saveOriginal()
                    } label: {
                        Text("存原片")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(CutLook.fill16, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("存原片到照片")
                }
            }
        }
    }

    private func statusRow<Value: View>(label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .foregroundStyle(CutLook.text72)
                .frame(minWidth: 56, alignment: .leading)
                .fixedSize()
            value()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 44)
    }

    private var okButtons: some View {
        VStack(spacing: 10) {
            CaptionWideButton(title: "分享", icon: "square.and.arrow.up", prominent: true, action: share)
            // 做封面：從成品挑三格、加標題，存一張圖到照片。
            CaptionWideButton(title: "做封面", icon: "photo.on.rectangle", prominent: false) {
                makingCover = true
            }
            CaptionWideButton(title: model.ticket.isFromMaterials ? "回素材頁" : "再錄一支", prominent: false) {
                onAgain()
                dismiss()
            }
            HStack(spacing: 0) {
                smallButton("存到「檔案」", action: saveToFiles)
                smallButton("回去再改") { dismiss() }
            }
        }
    }

    private func failButtons(denied: Bool) -> some View {
        VStack(spacing: 10) {
            if denied {
                CaptionWideButton(title: "前往設定", prominent: true, action: openSettings)
            } else {
                CaptionWideButton(title: "再存一次", prominent: true) { model.retrySave() }
            }
            CaptionWideButton(title: "存到「檔案」", icon: "folder", prominent: false, action: saveToFiles)
            Button(action: share) {
                Label("分享", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CutLook.text85)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            CaptionTextButton(title: "回去再改") { dismiss() }
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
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

    // MARK: - 沒有匯出成功

    private func failed(_ message: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
                .padding(.top, 100)
            Text("沒有匯出成功")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(CutLook.text72)
                .multilineTextAlignment(.center)
            CaptionWideButton(title: "再匯出一次", prominent: true) { model.retry() }
            CaptionWideButton(title: "回去再改", prominent: false) { dismiss() }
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
        model.countPass()
        shared = ExportFile(url: output)
    }

    private func saveToFiles() {
        guard let output = model.output, fileTarget == nil else { return }
        fileProblem = nil
        let label: String? = model.ticket.isPlain ? nil : "成品"
        Task { @MainActor in
            do {
                let prepared = try await FileExport.prepare(output, label: label)
                filePrepared = prepared
                fileTarget = ExportFile(url: prepared)
            } catch {
                fileProblem = "沒辦法存到檔案：\(error.localizedDescription)"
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

/// 影片的第一格當封面。
struct ExportPoster: View {
    let url: URL
    let width: CGFloat
    let height: CGFloat
    var dimmed = false
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.07)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            if dimmed { Color.black.opacity(0.45) }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            image = await Self.poster(url)
        }
    }

    static func poster(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 540, height: 540)
        guard let made = try? await generator.image(at: CMTime(value: 1, timescale: 10)) else { return nil }
        return UIImage(cgImage: made.image)
    }
}

/// 成品的小預覽：135×240，中間一顆播放鈕，點了就地播。
private struct ExportPlayerThumb: View {
    let url: URL
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    var body: some View {
        ZStack {
            if let player {
                CutPlayerSurface(player: player)
            } else {
                ExportPoster(url: url, width: 135, height: 240)
            }
            if !isPlaying {
                Image(systemName: "play.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.45), in: Circle())
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 135, height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isPlaying ? "暫停" : "播放")
        .accessibilityAddTraits(.isButton)
        .onDisappear { player?.pause() }
    }

    private func toggle() {
        if player == nil {
            let made = AVPlayer(url: url)
            made.actionAtItemEnd = .pause
            player = made
        }
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
            isPlaying = true
        }
    }
}
