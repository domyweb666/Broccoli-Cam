import AVFoundation
import QuartzCore
import SwiftUI

/// 補錄畫面：上面是前一句、要講的那句、後一句，中間是前鏡頭，下面重錄、紅色錄影鈕、用這段。
/// 錄的時候照原片的寬高、幀率、鏡像、畫面優化（PatchRecorder）。有原片那一格畫面時，淡淡疊在預覽上給人對位置；
/// 那一格找得到臉就畫框線，人坐回差不多的位置框線變綠。
struct PatchRecorderView: View {
    let target: PatchTarget
    let onUse: (URL) -> Void

    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder: PatchRecorder

    init(target: PatchTarget, onUse: @escaping (URL) -> Void) {
        self.target = target
        self.onUse = onUse
        _recorder = StateObject(wrappedValue: PatchRecorder(match: target.match))
    }

    /// 原片那一格的臉，換成預覽上的位置。預覽是鏡像的，原片沒鏡像的話要翻過來。
    private var guideFace: CGRect? {
        guard let face = target.referenceFace else { return nil }
        guard !target.match.mirrored else { return face }
        return CGRect(x: 1 - face.minX - face.width, y: face.minY, width: face.width, height: face.height)
    }

    /// 人坐回差不多的位置了：臉的中心差不到畫面寬的 8%，大小差不到兩成五。
    private var isInPlace: Bool {
        guard let guide = guideFace, let face = recorder.face, guide.width > 0, face.width > 0 else { return false }
        let dx: CGFloat = face.midX - guide.midX
        let dy: CGFloat = face.midY - guide.midY
        let ratio: CGFloat = face.width / guide.width
        return (dx * dx + dy * dy).squareRoot() < 0.08 && ratio > 0.8 && ratio < 1.25
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 8) {
                topBar
                previewArea
                    .padding(.horizontal, 18)
                    .frame(maxHeight: .infinity)
                controls
                    .padding(.bottom, 12)
            }
        }
        .statusBarHidden(true)
        .onAppear {
            let logger = camera
            recorder.log = { [weak logger] message in logger?.log(message) }
            recorder.start()
        }
        .onDisappear { recorder.stop() }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                recorder.finish()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(CutLook.sheet, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消補錄")
            Spacer()
            Text("補錄一句")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 預覽

    private var previewArea: some View {
        ZStack {
            PatchPreview(recorder: recorder)
            if recorder.phase == .ready, let reference = target.reference {
                Color.clear
                    .overlay {
                        Image(uiImage: reference)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(x: target.match.mirrored ? 1 : -1, y: 1)
                    }
                    .clipped()
                    .opacity(0.3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if recorder.phase == .ready, let guide = guideFace {
                GeometryReader { geo in
                    let box = CGRect(x: guide.minX * geo.size.width, y: guide.minY * geo.size.height,
                                     width: guide.width * geo.size.width, height: guide.height * geo.size.height)
                        .insetBy(dx: -guide.width * geo.size.width * 0.25, dy: -guide.height * geo.size.height * 0.25)
                    PatchCorners()
                        .stroke(isInPlace ? Theme.good : Color.white.opacity(0.7),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        // 字疊在量好的預覽上面，不參與排版：漏講整篇時字再多，也不會把預覽撐高、把錄影鈕擠出螢幕。
        .overlay {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    sentenceCard(maxHeight: geo.size.height * Self.cardShare)
                        .padding(12)
                    Spacer(minLength: 0)
                    timer
                    hintCard
                        .padding(12)
                }
            }
        }
        .background(Color(white: 0.07))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 要講的那張卡片最多佔預覽多高，底下留給臉和框線。
    private static let cardShare: CGFloat = 0.45
    /// 超過這麼多字就用小一點的字，一次看得到多一點。
    private static let longText = 40

    /// 放得下就照內容高；放不下（連著漏講好幾句）就固定高度、裡面自己捲。
    private func sentenceCard(maxHeight: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            sentenceText
            ScrollView {
                sentenceText
            }
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
        }
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxHeight: maxHeight, alignment: .top)
    }

    private var sentenceText: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let before = target.before {
                Text("前一句：\(before)")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(2)
            }
            Text(target.sentence)
                .font((target.sentence.count > Self.longText ? Font.title3 : Font.title2).weight(.bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if let after = target.after {
                Text("後一句：\(after)")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var timer: some View {
        if recorder.phase == .recording {
            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                let seconds: Double = recorder.startedAt.map { context.date.timeIntervalSince($0) } ?? 0
                HStack(spacing: 6) {
                    Circle().fill(Theme.record).frame(width: 8, height: 8)
                    Text(String(format: "%.1f 秒", max(0, seconds)))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.black.opacity(0.6), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var hintCard: some View {
        if let text = hintText {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if recorder.phase == .preparing {
            ProgressView().tint(.white)
                .padding(12)
        }
    }

    /// 只寫做得到的事：有框線才說框線，有原片畫面才說對照。
    private var hintText: String? {
        if let notice = recorder.notice { return notice }
        switch recorder.phase {
        case .preparing, .recording:
            return nil
        case .done:
            return "錄好了。不滿意可以重錄，可以就按「用這段」。"
        case .failed(let message):
            return message
        case .ready:
            if target.match.isLandscape { return "原片是橫的，手機橫拿再錄。講完按停。" }
            if guideFace != nil { return "坐回原本的位置，框線變綠就可以開始。" }
            if target.reference != nil { return "對照淡淡的原片畫面，坐回原本的位置再開始。" }
            return "講上面那句，講完按停。"
        }
    }

    // MARK: - 底下三顆

    private var controls: some View {
        let done: URL? = {
            if case .done(let url) = recorder.phase { return url }
            return nil
        }()
        // 還不能按的時候換成灰底淺灰字，不用整顆調淡：深色字配粉底一調淡就看不清楚。
        return HStack {
            Button {
                recorder.retake()
            } label: {
                Text("重錄")
                    .font(.subheadline)
                    .foregroundStyle(done == nil ? CutLook.text60 : Color.white)
                    .frame(width: 96, height: 44)
                    .background(CutLook.sheet, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(done == nil)
            Spacer()
            recordButton
            Spacer()
            Button {
                guard let done else { return }
                onUse(done)
                dismiss()
            } label: {
                Text("用這段")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(done == nil ? CutLook.text60 : Color(red: 0.16, green: 0.10, blue: 0.13))
                    .frame(width: 96, height: 44)
                    .background(done == nil ? CutLook.sheet : Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(done == nil)
        }
        .padding(.horizontal, 24)
    }

    private var recordButton: some View {
        let recording: Bool = recorder.phase == .recording
        let usable: Bool = recorder.phase == .ready || recording
        return Button {
            if recording { recorder.finish() } else { recorder.record() }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white, lineWidth: 5)
                    .frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: recording ? 6 : 29)
                    .fill(Theme.record)
                    .frame(width: recording ? 28 : 58, height: recording ? 28 : 58)
            }
            .frame(width: 88, height: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(usable ? 1 : 0.4)
        .accessibilityLabel(recording ? "停" : "開始補錄")
    }
}

/// 框線的四個角。
private struct PatchCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm: CGFloat = min(rect.width, rect.height) * 0.18
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return path
    }
}

/// 前鏡頭預覽。底下是原生預覽；有畫面優化或防抖時上面疊一張畫處理過影格的 Metal 圖層（和主畫面一樣），錄出來的樣子才看得到。
private struct PatchPreview: UIViewRepresentable {
    let recorder: PatchRecorder

    func makeUIView(context: Context) -> PatchPreviewView {
        let view = PatchPreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = recorder.session
        recorder.attach(view.previewLayer)
        view.onLayout = { [weak recorder] in recorder?.applyRotation() }
        if recorder.wantsProcessedPreview {
            view.addMetal(renderer: recorder.pipeline.renderer)
        }
        return view
    }

    func updateUIView(_ view: PatchPreviewView, context: Context) {}

    static func dismantleUIView(_ view: PatchPreviewView, coordinator: ()) {
        view.tearDown()
    }
}

final class PatchPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // layerClass 已經指定，一定是它。
        layer as! AVCaptureVideoPreviewLayer
    }

    var onLayout: (() -> Void)?
    private var metalLayer: CAMetalLayer?
    private weak var renderer: MetalPreviewRenderer?

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutMetal()
        onLayout?()
    }

    func addMetal(renderer: MetalPreviewRenderer) {
        guard metalLayer == nil, let device = CameraGPU.device else { return }
        let metal = CAMetalLayer()
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        // Core Image 用 compute 寫進去，不能只當 framebuffer。
        metal.framebufferOnly = false
        metal.colorspace = CameraGPU.colorSpace
        metal.isOpaque = false
        metal.contentsGravity = .resizeAspectFill
        layer.addSublayer(metal)
        metalLayer = metal
        self.renderer = renderer
        layoutMetal()
        renderer.setLayer(metal, size: metal.drawableSize)
    }

    func tearDown() {
        onLayout = nil
        if let metal = metalLayer {
            renderer?.detach(metal)
            metal.removeFromSuperlayer()
        }
        metalLayer = nil
    }

    private func layoutMetal() {
        guard let metal = metalLayer else { return }
        let displayScale: CGFloat = traitCollection.displayScale
        let scale: CGFloat = displayScale > 0 ? displayScale : 3
        let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.contentsScale = scale
        metal.frame = bounds
        if metal.drawableSize != pixels { metal.drawableSize = pixels }
        CATransaction.commit()
        renderer?.noteSize(pixels)
    }
}
