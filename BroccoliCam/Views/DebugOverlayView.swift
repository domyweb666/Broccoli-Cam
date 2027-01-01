import CoreImage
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
/// 測試用（只在模擬器版）：模擬器沒有鏡頭、預覽是黑的。-debugFakePreview YES 就在預覽上放示範影片裡的那個人
/// （DemoProject.creator 的定格圖），看字和鍵疊在畫面上清不清楚，商店截圖也用它。
/// 跟相機畫面同一個 9:16 的框，鋪滿時一樣會被切掉左右。
struct FakePreview: View {
    static let isOn: Bool = UserDefaults.standard.bool(forKey: "debugFakePreview")

    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @State private var shown: UIImage?

    var body: some View {
        ZStack {
            Color(uiColor: Self.wall)
            if let shown {
                Image(uiImage: shown)
                    .resizable()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: wantedLook, initial: true) { _, look in
            shown = Self.picture(look)
        }
        .onAppear {
            // 沒有鏡頭就不會開始量音量。有給假的音量（debugFakeLevel）才自己開，收音那條才有綠色。
            if UserDefaults.standard.string(forKey: "debugFakeLevel") != nil { camera.meter.start() }
        }
    }

    /// 畫面優化關著是 nil。
    private var wantedLook: LookParams? {
        settings.lookEnabled ? settings.look : nil
    }

    private static let size = CGSize(width: 720, height: 1280)
    /// 定格圖後面那面牆的顏色。
    private static let wall = UIColor(red: 169 / 255, green: 147 / 255, blue: 150 / 255, alpha: 1)
    /// 定格圖的頭頂貼著上緣，往下移這麼多（佔高度的比例），頭才會落在頭像框裡、眼睛不被提詞蓋住。
    private static let drop: CGFloat = 0.21
    /// 補上去的牆和定格圖的接縫淡出幾點。再多會吃到頭髮。
    private static let seam: CGFloat = 12

    private static let person: UIImage? = {
        guard let url = Bundle.main.url(forResource: "companion_\(DemoProject.creator)_still", withExtension: "jpg"),
              let still = UIImage(contentsOfFile: url.path) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let size: CGSize = Self.size
        let wall: UIColor = Self.wall
        let top: CGFloat = (size.height * Self.drop).rounded()
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            wall.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            still.draw(in: CGRect(x: 0, y: top, width: size.width, height: size.height))
            let colors: [CGColor] = [wall.cgColor, wall.withAlphaComponent(0).cgColor]
            if let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                     locations: [0, 1]) {
                context.cgContext.drawLinearGradient(fade, start: CGPoint(x: 0, y: top),
                                                     end: CGPoint(x: 0, y: top + Self.seam), options: [])
            }
        }
    }()

    /// 開著畫面優化時，用跟相機畫面同一個 LookFilter 處理過再放。曝光是相機調的，這張圖當成已經調好的樣子。
    private static func picture(_ look: LookParams?) -> UIImage? {
        guard let look, let original = person?.cgImage else { return person }
        let source = CIImage(cgImage: original)
        let made: CIImage = LookFilter().apply(look, to: source, face: nil, scale: size.width / 1080,
                                               skipHeavy: false, forPreview: true)
        // 跟相機那條一樣直接算數值，不轉色彩空間。
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        guard let result = context.createCGImage(made, from: source.extent) else { return person }
        return UIImage(cgImage: result)
    }
}
#endif
