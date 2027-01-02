import SwiftUI
import AVFoundation
import Combine

// MARK: - 分段等決定的「看這段」
//
// 研究 21 改善 1、30-prototype-spec B1：分段錄完一段，決定列中間多一顆「看這段」，播完回到同一個決定，不換頁。
// 樣子兩版（設定「看這段的樣子」）：A 原地播（決定區上面一張小卡，這個檔），B 拉起半頁播（共用 TakePlaybackView）。
// 開始播之前先停相機、音訊切到播放，聲音才會從喇叭出來；收起來由主畫面把相機叫回來。

/// 原地播一支影片用的播放器，匯出頁看成品也用。看剛錄那段時主畫面持有，決定列的中鍵和小卡一起看它的狀態。
@MainActor
final class SegmentPreviewPlayer: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var isPlaying = false
    /// 播到第幾秒。
    @Published private(set) var current: Double = 0
    /// 整段多長，影片準備好才知道。
    @Published private(set) var duration: Double = 0
    @Published private(set) var isBroken = false
    /// 播到最後。主畫面拿來把小卡收起來。
    var onEnd: (() -> Void)?

    private var watches = Set<AnyCancellable>()
    private var timeObserver: Any?

    /// 從頭播。
    func open(_ url: URL) {
        close()
        isBroken = false
        current = 0
        duration = 0
        let item = AVPlayerItem(url: url)
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.statusChanged(status, item: item)
                }
            }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.ended()
                }
            }
            .store(in: &watches)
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
                if time.seconds.isFinite { self.current = time.seconds }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func toggle() {
        if isPlaying {
            player.pause()
        } else {
            // 播完停在最後的話，從頭再播。
            if duration > 0, current >= duration - 0.05 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func close() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        watches.removeAll()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
    }

    private func statusChanged(_ status: AVPlayerItem.Status, item: AVPlayerItem) {
        switch status {
        case .readyToPlay:
            let seconds: Double = item.duration.seconds
            if seconds.isFinite { duration = seconds }
        case .failed:
            isBroken = true
        default:
            break
        }
    }

    private func ended() {
        current = duration
        onEnd?()
    }
}

/// 決定區上面原地播的小卡（A 版）：左邊影片，右邊「第 1 段・0:12」、進度、播放／暫停。
struct SegmentInlinePlayer: View {
    @ObservedObject var player: SegmentPreviewPlayer
    /// 「第 1 段」。
    let title: String
    let onClose: () -> Void

    static let height: CGFloat = 208

    private var total: Double {
        player.duration
    }

    private var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, player.current / total))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            video
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    Text(total > 0 ? L("\(title)・\(ScriptSegments.formatDuration(total))") : title)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 10)
                    Spacer(minLength: 0)
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.72))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("關掉")
                }
                Spacer(minLength: 8)
                progress
                Spacer(minLength: 8)
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.body)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.18), in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel(player.isPlaying ? "暫停" : "播放")
            }
        }
        .buttonStyle(.plain)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .background(UndoToast.background.opacity(0.96), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private var video: some View {
        ZStack {
            Color.black
            if player.isBroken {
                Text("影片播不出來")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(4)
            } else {
                SegmentPlayerSurface(player: player.player)
            }
        }
        .frame(width: 106, height: 188)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    private var progress: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width: CGFloat = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.24))
                        .frame(height: 4)
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: width * fraction, height: 4)
                    Circle()
                        .fill(.white)
                        .frame(width: 14, height: 14)
                        .offset(x: max(0, width * fraction - 7))
                }
                .frame(height: 14)
            }
            .frame(height: 14)
            HStack {
                Text(ScriptSegments.formatDuration(player.current))
                Spacer()
                Text(ScriptSegments.formatDuration(total))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.72))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放進度")
        .accessibilityValue("\(ScriptSegments.formatDuration(player.current))／\(ScriptSegments.formatDuration(total))")
    }
}

/// 只有畫面，沒有系統的播放控制。
private struct SegmentPlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> SegmentPlayerUIView {
        let view = SegmentPlayerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: SegmentPlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: SegmentPlayerUIView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

private final class SegmentPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass 指定了 AVPlayerLayer，一定轉得過去。
        guard let layer = layer as? AVPlayerLayer else { return AVPlayerLayer() }
        return layer
    }
}
