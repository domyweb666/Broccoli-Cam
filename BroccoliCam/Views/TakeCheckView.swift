import SwiftUI
import AVKit
import AVFoundation
import Combine

/// 檢查的小卡：最多三條，點一條去聽。
struct TakeCheckCard: View {
    let entries: [TakeCheckEntry]
    /// 正在聽的要把聲音送出去。
    let sendsAudioOut: Bool
    /// entries 以外、沒有稿子的段數。
    var unscripted: Int = 0
    /// 連「還有 N 處」最多幾列。
    var maxRows: Int = 4
    /// 點了一處：哪一段、從第幾秒（影片檔的秒數）開始聽。
    let onOpen: (TakeCheckEntry, Double) -> Void

    /// 主畫面上少一列，才不會往上蓋到提詞。
    static let compactRows = 3
    private static let most = 3
    private static let rowHeight: CGFloat = 44
    private static let statusHeight: CGFloat = 36

    /// 列幾條，其餘收成一列「還有 N 處」。
    private static func listed(_ count: Int, maxRows: Int) -> Int {
        count <= min(most, maxRows) ? count : min(most, maxRows - 1)
    }

    /// 大概多高，橫放時要先留位置。
    static func height(_ entries: [TakeCheckEntry], maxRows: Int) -> CGFloat {
        let summary = TakeCheckSummary(entries)
        let shown: Int = listed(summary.rows.count, maxRows: maxRows)
        var result: CGFloat = CGFloat(shown) * rowHeight
        if summary.rows.count > shown { result += rowHeight }
        let unclearRow: Bool = !summary.isChecking && summary.unclear > 0
        if unclearRow { result += rowHeight }
        if summary.isChecking || summary.note != nil || (summary.rows.isEmpty && !unclearRow) {
            result += statusHeight
        }
        return result
    }

    var body: some View {
        let summary = TakeCheckSummary(entries, unscripted: unscripted)
        let shown: Int = Self.listed(summary.rows.count, maxRows: maxRows)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(summary.rows.prefix(shown))) { row in
                issueRow(row)
            }
            if summary.rows.count > shown {
                moreRow(summary.rows[shown], count: summary.rows.count - shown)
            }
            status(summary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .buttonStyle(.plain)
    }

    private func issueRow(_ row: TakeCheckSummary.Row) -> some View {
        Button {
            onOpen(row.entry, row.issue.time)
        } label: {
            TakeIssueLabel(text: row.text, kind: row.issue.kind)
                .frame(minHeight: Self.rowHeight)
        }
    }

    private func moreRow(_ row: TakeCheckSummary.Row, count: Int) -> some View {
        Button {
            onOpen(row.entry, row.issue.time)
        } label: {
            Text("還有 \(count) 處")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private func status(_ summary: TakeCheckSummary) -> some View {
        if summary.isChecking {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(.white)
                Text("檢查中")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                if sendsAudioOut {
                    CaptionNetworkLine()
                }
            }
            .frame(minHeight: Self.statusHeight)
        } else {
            if let note = summary.note {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.yellow)
                    .frame(minHeight: Self.statusHeight)
            }
            if summary.unclear > 0 {
                unclearRow(summary)
            }
            if let skipped = summary.skipped {
                // 只檢查了幾段，不打綠勾，免得看成整支都沒問題。
                Label(skipped, systemImage: "minus.circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(minHeight: Self.statusHeight)
            } else if summary.isClean {
                Label("沒問題", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.good)
                    .frame(minHeight: Self.statusHeight)
            }
        }
    }
}

extension TakeCheckCard {
    /// 「1 句辨識沒把握 ▶」：整列能點，從那句前 0.5 秒播（研究 21 改善 1）。
    /// 寫明是辨識沒把握，不一定是講錯，免得為了一句沒問題的話重錄。
    @ViewBuilder
    fileprivate func unclearRow(_ summary: TakeCheckSummary) -> some View {
        let text: String = "\(summary.unclear) 句辨識沒把握"
        let which: String = summary.unclear == 1 ? "那句" : "第一句"
        let spoken: String = text + "，點了從" + which + "前 0.5 秒播"
        if let first = summary.firstUnclear {
            Button {
                onOpen(first.entry, first.time)
            } label: {
                unclearLabel(text, playable: true)
            }
            .accessibilityLabel(spoken)
        } else {
            unclearLabel(text, playable: false)
        }
    }

    private func unclearLabel(_ text: String, playable: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .frame(width: 22)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if playable {
                Image(systemName: "play.fill")
                    .font(.caption)
            }
        }
        .foregroundStyle(.yellow)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// 一處：哪一種、稿子和聽到的、可以播。
private struct TakeIssueLabel: View {
    let text: String
    let kind: TakeIssue.Kind

    private var icon: String {
        switch kind {
        case .number: return "number"
        case .missing: return "text.badge.minus"
        case .word: return "arrow.left.arrow.right"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.yellow)
                .frame(width: 22)
            Text(text)
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: "play.circle.fill")
                .foregroundStyle(Theme.accent)
        }
        .font(.subheadline)
        .contentShape(Rectangle())
    }
}

/// 從那一處前面一點開始播的小視窗。開著的時候相機先停，關掉由外面再叫起來。
struct TakePlaybackView: View {
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    let playback: TakePlayback
    /// 按鈕上的字。nil 是不能重錄。
    let retakeTitle: String?
    /// 記下要重錄。視窗自己會關，真的動手要等關掉之後，檔案還在播。
    let onRetake: () -> Void

    @StateObject private var player = TakePlayer()

    var body: some View {
        VStack(spacing: 12) {
            header
            video
            list
            if let retakeTitle {
                retakeButton(retakeTitle)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .onAppear(perform: appeared)
        .onDisappear {
            player.close()
        }
    }

    private var header: some View {
        HStack {
            Text(playback.title ?? "")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("關閉")
        }
    }

    @ViewBuilder
    private var video: some View {
        if player.isBroken {
            Text("影片播不出來")
                .font(.body)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VideoPlayer(player: player.player)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxHeight: .infinity)
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(playback.issues) { issue in
                    Button {
                        player.play(at: issue.time)
                    } label: {
                        TakeIssueLabel(text: issue.text, kind: issue.kind)
                            .frame(minHeight: 48)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        // 超過三條半就捲，影片才看得清楚。
        .frame(height: min(168, CGFloat(playback.issues.count) * 48))
    }

    private func retakeButton(_ title: String) -> some View {
        Button {
            onRetake()
            dismiss()
        } label: {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func appeared() {
        // 和完成頁一樣：先停相機，再把音訊切到播放，聲音才會從喇叭出來。
        camera.stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            camera.log("檢查播放的音訊設定失敗：\(error.localizedDescription)")
        }
        player.open(playback.url, at: playback.time)
    }
}

/// 從某一秒開始播。影片還沒準備好就先記著，準備好再跳。
@MainActor
final class TakePlayer: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var isBroken = false

    /// 提前多久開始播（秒）。
    private let lead = 0.5
    private var target: Double?
    private var watch: AnyCancellable?

    func open(_ url: URL, at time: Double) {
        guard watch == nil else { return }
        target = time
        let item = AVPlayerItem(url: url)
        watch = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                MainActor.assumeIsolated {
                    self.itemMoved(status)
                }
            }
        player.replaceCurrentItem(with: item)
    }

    func play(at time: Double) {
        target = time
        guard player.currentItem?.status == .readyToPlay else { return }
        jump()
    }

    func close() {
        player.pause()
        watch = nil
        target = nil
        player.replaceCurrentItem(with: nil)
    }

    private func itemMoved(_ status: AVPlayerItem.Status) {
        switch status {
        case .readyToPlay: jump()
        case .failed: isBroken = true
        default: break
        }
    }

    private func jump() {
        guard let time = target, time.isFinite else { return }
        target = nil
        player.seek(to: CMTime(seconds: max(0, time - lead), preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }
}
