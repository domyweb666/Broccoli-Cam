import SwiftUI
import UIKit

/// App 內除錯資訊層：把真機上的格式、FPS、音訊路由與錯誤帶回來。
/// 開發環境沒有 Mac，這是回報問題的主要依據。
struct DebugOverlayView: View {
    /// 左右各讓這麼寬，不蓋到兩側的快速開關和跳轉鍵。
    private static let sideRoom: CGFloat = 60

    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @StateObject private var probe = CaptionProbeLog()
    @State private var copied = false

    var body: some View {
        overlay
            .onAppear {
                probe.run()
            }
    }

    /// 畫面上看到的和「複製」帶走的是同一份。
    private func report() -> String {
        guard !probe.lines.isEmpty else { return camera.debugSnapshot() }
        let captions = (["— 字幕辨識 —"] + probe.lines).joined(separator: "\n")
        return camera.debugSnapshot() + "\n" + captions
    }

    private var overlay: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let text = report()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("除錯資訊")
                        .font(.caption.weight(.bold))
                    Spacer()
                    Button(copied ? "已複製" : "複製") {
                        UIPasteboard.general.string = report()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copied = false
                        }
                    }
                    .font(.caption.weight(.semibold))
                    Button("關閉") {
                        settings.showDebug = false
                    }
                    .font(.caption.weight(.semibold))
                }
                ScrollView {
                    Text(text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .foregroundStyle(.white)
            .padding(10)
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, Self.sideRoom)
        }
    }
}

/// 字幕辨識引擎的檢測結果。一次開 App 只測一次，不和紀錄擠在一起（紀錄只留最近幾行）。
@MainActor
final class CaptionProbeLog: ObservableObject {
    @Published private(set) var lines: [String] = []
    private static var kept: [String] = []
    private static var started = false

    func run() {
        lines = Self.kept
        guard !Self.started else { return }
        Self.started = true
        // 除錯層關掉也讓它測完，下次打開就有。
        CaptionBridge.probe { [weak self] line in
            Task { @MainActor [weak self] in
                Self.kept.append(line)
                self?.lines = Self.kept
            }
        }
    }
}

#if targetEnvironment(simulator)
/// 測試用（只在模擬器版）：模擬器沒有鏡頭、預覽是黑的。-debugFakePreview YES 就在預覽上畫一個假的人，
/// 看字和鍵疊在畫面上清不清楚。跟相機畫面同一個 9:16 的框，鋪滿時一樣會被切掉左右。
struct FakePreview: View {
    static let isOn: Bool = UserDefaults.standard.bool(forKey: "debugFakePreview")

    var body: some View {
        GeometryReader { geo in
            person(geo.size.width, geo.size.height)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func person(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Color(red: 0.67, green: 0.58, blue: 0.60)
            RoundedRectangle(cornerRadius: w * 0.3, style: .continuous)
                .fill(Color(red: 0.13, green: 0.17, blue: 0.25))
                .frame(width: w * 0.96, height: h * 0.5)
                .position(x: w / 2, y: h * 0.92)
            Rectangle()
                .fill(Color(red: 0.72, green: 0.50, blue: 0.38))
                .frame(width: w * 0.28, height: h * 0.16)
                .position(x: w / 2, y: h * 0.65)
            Ellipse()
                .fill(Color(red: 0.13, green: 0.11, blue: 0.11))
                .frame(width: w * 0.53, height: h * 0.34)
                .position(x: w / 2, y: h * 0.44)
            Ellipse()
                .fill(Color(red: 0.83, green: 0.62, blue: 0.49))
                .frame(width: w * 0.45, height: h * 0.34)
                .position(x: w / 2, y: h * 0.49)
        }
    }
}
#endif
