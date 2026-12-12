import AVFoundation
import SwiftUI

/// 補錄畫面：上面是要講的那句，中間是前鏡頭，下面紅色鈕錄、再按停。錄好可以重錄或用這段。
struct PatchRecorderView: View {
    let sentence: String
    let onUse: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = PatchRecorder()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PatchPreview(session: recorder.session)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                topBar
                Text(sentence)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 16)
                Spacer()
                status
                controls
                    .padding(.bottom, 24)
            }
        }
        .statusBarHidden(true)
        .onAppear { recorder.start() }
        .onDisappear { recorder.stop() }
    }

    private var topBar: some View {
        HStack {
            Button("取消") {
                recorder.finish()
                dismiss()
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            Spacer()
            Text("補錄")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            Color.clear.frame(width: 72, height: 44)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch recorder.phase {
        case .preparing:
            ProgressView().tint(.white)
        case .ready:
            hint("講上面那句，講完按停。會插在它原本該在的地方。")
        case .recording:
            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                let seconds: Double = recorder.startedAt.map { context.date.timeIntervalSince($0) } ?? 0
                Text(String(format: "● %.1f 秒", max(0, seconds)))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.6), in: Capsule())
            }
        case .done:
            hint("錄好了。不滿意可以重錄。")
        case .failed(let message):
            hint(message)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var controls: some View {
        switch recorder.phase {
        case .done(let url):
            HStack(spacing: 16) {
                CaptionWideButton(title: "重錄", icon: "arrow.counterclockwise", prominent: false) {
                    recorder.retake()
                }
                CaptionWideButton(title: "用這段", icon: "checkmark", prominent: true) {
                    onUse(url)
                    dismiss()
                }
            }
            .padding(.horizontal, 16)
        case .ready, .recording:
            let recording: Bool = recorder.phase == .recording
            Button {
                if recording { recorder.finish() } else { recorder.record() }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .frame(width: 78, height: 78)
                    RoundedRectangle(cornerRadius: recording ? 6 : 31)
                        .fill(Color.red)
                        .frame(width: recording ? 30 : 62, height: recording ? 30 : 62)
                }
                .frame(width: 88, height: 88)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recording ? "停" : "開始補錄")
        case .preparing, .failed:
            Color.clear.frame(height: 88)
        }
    }
}

/// 前鏡頭預覽。
private struct PatchPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PatchPreviewView {
        let view = PatchPreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = session
        return view
    }

    func updateUIView(_ view: PatchPreviewView, context: Context) {}
}

final class PatchPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // layerClass 已經指定，一定是它。
        layer as! AVCaptureVideoPreviewLayer
    }
}
