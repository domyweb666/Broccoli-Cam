import SwiftUI
import AVFoundation

/// 完成頁的零件：鋪滿的影片、播放列、漏講提醒鍵、下面的面板、一鍵整理的說明半頁。
/// 聲音面板（F3）在 SoundPanel.swift。顏色用 CutLook。

// MARK: - 影片

/// 鋪滿整頁的影片，匯出頁也用。直式照螢幕寬貼齊上緣：螢幕比 9:16 長，底下露出來的那一截剛好被面板或漸暗蓋住，
/// 左右才不會切掉字幕和標題。橫式完整顯示，上下留黑。放的時候要 `.ignoresSafeArea()`。
struct FullVideo<Picture: View>: View {
    let isLandscape: Bool
    /// 直式影片的下緣漸暗到全黑，跟底下那截接起來看不出邊。下面有面板蓋住的不用。
    var fadesOut = false
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        GeometryReader { geo in
            let width: CGFloat = geo.size.width
            let height: CGFloat = isLandscape ? width * 9 / 16 : width * 16 / 9
            picture()
                .frame(width: width, height: height)
                .overlay(alignment: .bottom) {
                    if fadesOut, !isLandscape {
                        fade
                    }
                }
                .offset(y: isLandscape ? max(0, geo.size.height * 0.38 - height / 2) : 0)
        }
        .background(Color.black)
    }

    private var fade: some View {
        LinearGradient(stops: [
            Gradient.Stop(color: .black.opacity(0), location: 0),
            Gradient.Stop(color: .black.opacity(0.35), location: 0.4),
            Gradient.Stop(color: .black.opacity(0.8), location: 0.75),
            Gradient.Stop(color: .black, location: 1)
        ], startPoint: .top, endPoint: .bottom)
            .frame(height: 240)
            .allowsHitTesting(false)
    }
}

// MARK: - 播放列

/// 完成頁的播放列。只有這一條跟著時間重畫。
struct FinishTransport: View {
    @ObservedObject var model: FinishModel
    @ObservedObject var clock: CaptionClock
    let cuts: [ClosedRange<Double>]
    let patches: [ClosedRange<Double>]
    let dots: [PlayerDot]
    let onDot: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlayerBar(time: clock.time, length: model.previewLength, isPlaying: model.isPlaying,
                  cuts: cuts, patches: patches, dots: dots,
                  onPlay: { model.togglePlay() },
                  onScrub: { model.scrub(to: $0) },
                  onScrubBegan: { model.pause() },
                  onDot: { _ in onDot() })
            // 一鍵整理剪掉的地方變成紙片飛走。不吃點擊。
            .overlay {
                if let show = model.tidyShow, !reduceMotion {
                    GeometryReader { geo in
                        CutSlipsView(show: show, size: geo.size)
                    }
                }
            }
    }
}

// MARK: - 漏講提醒

/// 影片右邊那顆：還有幾處要看。查完沒問題也留著，點開看得到結果。
struct FinishCheckKey: View {
    let summary: TakeCheckSummary
    /// 還沒補的。
    let left: [TakeCheckSummary.Row]
    let action: () -> Void

    private var count: Int { left.count + summary.unclear }
    private var isOnlyMissing: Bool { summary.unclear == 0 && left.allSatisfy { $0.issue.kind == .missing } }

    var body: some View {
        if count > 0 {
            IconKey(icon: "exclamationmark.bubble",
                    label: isOnlyMissing ? L("有 \(count) 句漏講，打開看") : L("有 \(count) 處要看，打開看"),
                    name: isOnlyMissing ? L("漏講") : L("檢查"), count: count, tint: CutLook.warn, action: action)
        } else if summary.isChecking {
            HoldNameButton(name: L("檢查中"), label: L("錄完檢查：檢查中"), action: action) {
                ProgressView()
                    .tint(.white)
                    .frame(width: 48, height: 48)
                    .background(CutLook.glass, in: Circle())
                    .contentShape(Circle())
            }
        } else if let note = summary.note {
            IconKey(icon: "exclamationmark.bubble", label: L("錄完檢查：\(note)"), name: L("檢查"), tint: CutLook.warn,
                    action: action)
        } else {
            let result: String = summary.skipped ?? L("沒問題")
            IconKey(icon: "checkmark.bubble", label: L("錄完檢查：\(result)"), name: L("檢查"),
                    tint: Theme.good, action: action)
        }
    }
}

// MARK: - 面板

/// 一顆工具鍵：旁白念的狀態和右上角的記號。
struct FinishToolValue {
    let text: String
    let mark: ToolMark
}

/// 影片下面的面板：要說的事（沒有就不占位置）、一鍵整理、四顆工具鍵。
struct FinishPanel<Notes: View>: View {
    let tidy: FinishModel.Tidy
    /// 整理前後的長度。沒剪到東西是 nil。
    let lengths: (before: Double, after: Double)?
    /// 剛整理完那一下，長度從原本的往下跳。
    let show: TidyShow?
    let cut: FinishToolValue
    let sound: FinishToolValue
    /// 聲音實際處理到哪：還在算、沒成功的時候，不能照樣打勾寫「已優化」。
    @ObservedObject var soundWork: SoundPolishModel
    let captions: FinishToolValue
    let look: FinishToolValue
    /// 正在建專案、對字幕，先不給按。
    let isLocked: Bool
    let sendsAudioOut: Bool
    let hasNotes: Bool
    let onTidy: () -> Void
    let onCancelTidy: () -> Void
    let onUndoTidy: () -> Void
    let onSummary: () -> Void
    let onCut: () -> Void
    let onSound: () -> Void
    let onCaptions: () -> Void
    let onLook: () -> Void
    @ViewBuilder let notes: () -> Notes

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            if hasNotes {
                HugOrScroll(most: UIScreen.main.bounds.height * 0.36) {
                    ScrollView {
                        VStack(spacing: 8) {
                            notes()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            tidyRow
            tools
            if sendsAudioOut {
                CaptionNetworkLine()
            }
        }
        .padding(.top, 18)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
                .fill(CutLook.panel)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var tools: some View {
        HStack(spacing: 10) {
            tool(L("剪輯"), icon: "scissors", value: cut, action: onCut)
            tool(L("聲音"), icon: "speaker.wave.2", value: soundShown, action: onSound)
            tool(L("字幕"), icon: .word(L("字")), value: captions, action: onCaptions)
            tool(L("畫面"), icon: "plus.viewfinder", value: look, action: onLook)
        }
        .disabled(isLocked)
    }

    private func tool(_ name: String, icon: PartIcon, value: FinishToolValue,
                      action: @escaping () -> Void) -> some View {
        ToolKey(name: name, icon: icon, mark: value.mark, label: L("\(name)：\(value.text)"), action: action)
    }

    private var soundShown: FinishToolValue {
        guard sound.mark == .done else { return sound }
        switch soundWork.state {
        case .working(let value):
            let percent: Int = value.isFinite ? Int((min(1, max(0, value)) * 100).rounded()) : 0
            return FinishToolValue(text: L("處理中 \(percent)%"), mark: .working)
        case .failed:
            return FinishToolValue(text: L("沒處理成功，點進來再試"), mark: .problem)
        case .idle, .ready:
            return sound
        }
    }

    // MARK: 一鍵整理

    @ViewBuilder
    private var tidyRow: some View {
        switch tidy {
        case .idle:
            WideKey(L("一鍵整理"), icon: "wand.and.stars", action: onTidy)
                .disabled(isLocked)
                .accessibilityLabel("一鍵整理：剪掉停頓和重講、優化聲音")
        case .working(let progress):
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                    .accessibilityHidden(true)
                Text(progress.map { L("正在整理・對字幕 \(Int(($0 * 100).rounded()))%") } ?? L("正在整理"))
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                CaptionTextButton(title: L("取消"), action: onCancelTidy)
                    .accessibilityLabel("取消一鍵整理")
            }
            .padding(.leading, 18)
            .rowBox()
        case .done:
            HStack(spacing: 0) {
                Button(action: onSummary) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.good)
                        doneText
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CutLook.text60)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 18)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lengths.map { L("已整理，\(Self.words($0.before, $0.after))") } ?? L("已整理"))
                .accessibilityHint("打開看這次做了什麼")
                HoldNameButton(name: L("退回整理之前"), label: L("復原"), action: onUndoTidy) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white)
                        .opacity(isLocked ? 0.35 : 1)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .disabled(isLocked)
                .padding(.trailing, 4)
            }
            .rowBox()
        }
    }

    @ViewBuilder
    private var doneText: some View {
        if let lengths {
            if let show, !reduceMotion {
                TimelineView(.animation) { context in
                    let gone: Double = (lengths.before - lengths.after) * show.progress(at: context.date)
                    Text(Self.words(lengths.before, lengths.before - gone))
                }
            } else {
                Text(Self.words(lengths.before, lengths.after))
            }
        } else {
            Text("已整理")
        }
    }

    private static func words(_ before: Double, _ after: Double) -> String {
        "\(CutTime.length(before)) → \(CutTime.length(after))"
    }
}

private extension View {
    /// 跟「一鍵整理」一樣大的深灰底。
    func rowBox() -> some View {
        frame(maxWidth: .infinity, minHeight: 56)
            .background(CutLook.key, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - 一鍵整理的說明

/// 按「一鍵整理」先說會做什麼，再按「開始整理」。
struct FinishTidySheet: View {
    let sendsAudioOut: Bool
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            row("scissors", L("剪掉停頓和重講"))
            row("speaker.wave.2", L("優化聲音"))
            if sendsAudioOut {
                CaptionNetworkLine()
            }
            WideKey(L("開始整理"), icon: "wand.and.stars", action: onStart)
                .padding(.top, 18)
        }
    }

    private func row(_ icon: PartIcon, _ words: String) -> some View {
        HStack(spacing: 16) {
            PartIconView(icon, size: 27)
                .foregroundStyle(Theme.accent)
                .frame(width: 52, height: 52)
                .background(CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(words)
                .font(.body.weight(.medium))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
