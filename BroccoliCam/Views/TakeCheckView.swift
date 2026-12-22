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
    /// 完成頁才有：漏講那列旁邊的「補錄」。nil 不顯示（主畫面沒有）。
    var onPatch: ((TakeCheckSummary.Row) -> Void)? = nil
    /// 「一次補錄 N 處」：還沒補的漏講有兩處以上才出。
    var onPatchAll: (([TakeCheckSummary.Row]) -> Void)? = nil
    /// 補好的那一處：漏講那列換成綠勾「補好了」。
    var patched: (TakeIssue) -> FinishModel.PatchInfo? = { _ in nil }
    /// 復原最後一次補錄。
    var onUndoPatch: (() -> Void)? = nil
    /// 完成頁才有：右上角的叉叉，現在不想處理就先收起來。nil 不顯示。
    var onClose: (() -> Void)? = nil
    /// 正在做別的事，補錄、復原先不給按。
    var patchLocked = false
    /// 完成頁按了「還有 N 處」：全部列出來，每一處漏講都有自己的補錄鍵。
    @State private var showsAll = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        let total: Int = summary.rows.count
        let few: Int = Self.listed(total, maxRows: maxRows)
        let shown: Int = showsAll ? total : few
        return VStack(alignment: .leading, spacing: 0) {
            if let onClose { closeRow(onClose) }
            ForEach(Array(summary.rows.prefix(shown))) { row in
                issueRow(row)
            }
            if total > shown {
                moreRow(summary.rows[shown], count: total - shown)
            } else if showsAll, total > few {
                foldRow
            }
            if let onPatchAll {
                let waiting: [TakeCheckSummary.Row] = summary.rows.filter {
                    $0.issue.kind == .missing && patched($0.issue) == nil
                }
                if waiting.count > 1 {
                    PatchAllButton(count: waiting.count) { onPatchAll(waiting) }
                        .disabled(patchLocked)
                        .opacity(patchLocked ? 0.45 : 1)
                        .padding(.vertical, 4)
                }
            }
            if onPatch != nil, summary.rows.contains(where: { $0.issue.kind == .missing }) {
                Text("補錄的那段會插在前後兩句中間，剪輯、聲音、字幕都會一起算進去。")
                    .font(.caption)
                    .foregroundStyle(CutLook.text60)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
            }
            status(summary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .buttonStyle(.plain)
    }

    private func closeRow(_ action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text("錄完檢查")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CutLook.text72)
            Spacer(minLength: 4)
            Button(action: action) {
                HStack(spacing: 4) {
                    Text("先不處理")
                    Image(systemName: "xmark")
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CutLook.text85)
                .frame(minHeight: Self.rowHeight)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("先不處理")
            .accessibilityHint("收起檢查結果，之後可以再打開")
        }
    }

    @ViewBuilder
    private func issueRow(_ row: TakeCheckSummary.Row) -> some View {
        if row.issue.kind == .missing, let onPatch {
            if let info = patched(row.issue) {
                patchedRow(row, info)
            } else {
                HStack(spacing: 8) {
                    playButton(row)
                    Button {
                        onPatch(row)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.record)
                                .frame(width: 8, height: 8)
                            Text("補錄")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .foregroundStyle(Color(red: 0.16, green: 0.10, blue: 0.13))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Theme.accent, in: Capsule())
                        .frame(minHeight: Self.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .disabled(patchLocked)
                    .opacity(patchLocked ? 0.45 : 1)
                    .accessibilityLabel("補錄")
                    .accessibilityHint(row.issue.script)
                }
            }
        } else {
            playButton(row)
        }
    }

    private func playButton(_ row: TakeCheckSummary.Row) -> some View {
        Button {
            onOpen(row.entry, row.issue.time)
        } label: {
            TakeIssueLabel(text: row.text, kind: row.issue.kind)
                .frame(minHeight: Self.rowHeight)
        }
    }

    /// 補好的一處：綠勾「補好了「…」」，下面小字插在哪、多長，右邊「復原」（只有最後一次補的能復原）。
    /// 剛補好的底色亮一下再淡掉；開了「減少動態效果」就不亮。
    private func patchedRow(_ row: TakeCheckSummary.Row, _ info: FinishModel.PatchInfo) -> some View {
        let title: String = (row.entry.title.map { $0 + " " } ?? "") + "補好了「\(row.issue.script)」"
        let detail: String = "插在 \(CutTime.position(info.at))，長 \(String(format: "%.1f", info.length)) 秒"
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(Theme.good)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(detail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CutLook.text60)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if info.canUndo, let onUndoPatch {
                Button(action: onUndoPatch) {
                    Text("復原")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(CutLook.fill16, in: Capsule())
                        .frame(minHeight: Self.rowHeight)
                        .contentShape(Rectangle())
                }
                .disabled(patchLocked)
                .opacity(patchLocked ? 0.45 : 1)
                .accessibilityLabel("復原這次補錄")
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: Self.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.good.opacity(info.isFresh && !reduceMotion ? 0.24 : 0))
                .padding(.horizontal, -6)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: info.isFresh)
        }
    }

    /// 「還有 N 處」。完成頁（能補錄）點了就地展開；主畫面位置不夠，點了打開播放視窗看全部。
    @ViewBuilder
    private func moreRow(_ row: TakeCheckSummary.Row, count: Int) -> some View {
        if onPatch != nil {
            foldButton("還有 \(count) 處", symbol: "chevron.down") { showsAll = true }
        } else {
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
    }

    private var foldRow: some View {
        foldButton("收起", symbol: "chevron.up") { showsAll = false }
    }

    private func foldButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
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

/// 檢查小卡收起來之後留的一列：還有幾處，點了再打開。
struct TakeCheckFolded: View {
    let entries: [TakeCheckEntry]
    let action: () -> Void

    private var text: String {
        let summary = TakeCheckSummary(entries)
        if summary.isChecking { return "錄完檢查：檢查中" }
        let count: Int = summary.rows.count + summary.unclear
        return count > 0 ? "錄完檢查：\(count) 處先不處理" : "錄完檢查"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(text)
                    .foregroundStyle(CutLook.text72)
                Spacer(minLength: 4)
                Text("打開")
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                Image(systemName: "chevron.down")
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 「一次補錄 N 處」：按一次錄影照順序唸完，App 自己切開、各自插回原本的位置。完成頁和剪一剪頁都用。
struct PatchAllButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Theme.record)
                    .frame(width: 10, height: 10)
                Text("一次補錄 \(count) 處")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(CutLook.fill16, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("一次補錄 \(count) 處")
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
