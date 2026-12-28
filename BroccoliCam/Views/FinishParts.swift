import SwiftUI
import AVFoundation

/// 完成頁（F1 B 版）的零件：預覽、加工清單。聲音面板（F3）在 SoundPanel.swift。顏色用 CutLook（設計系統代號），字級用系統字型樣式。
/// 奶油白只給主要動作（一鍵整理、復原、匯出到照片）；綠給「好了」的勾。

// MARK: - 預覽

/// 預覽：180×320（橫式照寬度放），中間 56 圓的播放鈕，底下一行時間和進度。
struct FinishPreview: View {
    @ObservedObject var model: FinishModel
    @ObservedObject var clock: CaptionClock
    let isLandscape: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func size(isLandscape: Bool) -> CGSize {
        isLandscape ? CGSize(width: 320, height: 180) : CGSize(width: 180, height: 320)
    }

    var body: some View {
        let size: CGSize = Self.size(isLandscape: isLandscape)
        ZStack(alignment: .bottom) {
            CutPlayerSurface(player: model.player)
            if !model.isPlaying {
                Image(systemName: "play.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(.black.opacity(0.45), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            timeBar
        }
        .frame(width: size.width, height: size.height)
        .background(Color(white: 0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { model.togglePlay() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.togglePlay() }
        // 一鍵整理剪掉的地方變成紙片飛走。放在裁圓角外面，才飛得出預覽；不吃點擊。
        .overlay {
            if let show = model.tidyShow, !reduceMotion {
                CutSlipsView(show: show, size: size)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var timeBar: some View {
        let length: Double = max(0.001, model.previewLength)
        let fraction: Double = min(1, max(0, clock.time / length))
        return HStack(spacing: 8) {
            Text(CutTime.position(clock.time))
                .lineLimit(1)
                .fixedSize()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(.white).frame(width: geo.size.width * fraction)
                    // 補錄插進去的那幾段用奶油白標出來。
                    ForEach(Array(model.patchMarks.enumerated()), id: \.offset) { _, mark in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.accent)
                            .frame(width: max(3, geo.size.width * (mark.upperBound - mark.lowerBound)), height: 8)
                            .offset(x: geo.size.width * mark.lowerBound)
                    }
                }
                .frame(height: 4)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 13)
            Text(CutTime.length(model.previewLength))
                .lineLimit(1)
                .fixedSize()
        }
        .font(.caption2)
        // 預覽固定 180 寬，輔助使用的大字時時間會被擠成兩行（「0:0」「8」），這一行字級最大到 xxxLarge。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .monospacedDigit()
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}

// MARK: - 加工清單

/// 一列加工的內容。
struct FinishRowValue {
    let text: String
    /// 已經做了（值前面加綠勾）。
    let isDone: Bool
}

/// 加工清單：第 0 列一鍵整理，下面剪輯、聲音、字幕、畫面四列。每列整列是一顆按鈕，點了進去改。
struct FinishProcessList: View {
    let tidy: FinishModel.Tidy
    let cut: FinishRowValue
    let sound: FinishRowValue
    /// 聲音實際處理到哪：還在算、沒成功的時候，不能照樣打勾寫「已優化」。
    @ObservedObject var soundWork: SoundPolishModel
    let captions: FinishRowValue
    /// 推近、配圖、大標題、人名條。
    let look: FinishRowValue
    /// 整份清單先不給按（正在建專案、對字幕）。
    let isLocked: Bool
    let onTidy: () -> Void
    let onCancelTidy: () -> Void
    let onUndoTidy: () -> Void
    let onCut: () -> Void
    let onSound: () -> Void
    let onCaptions: () -> Void
    let onLook: () -> Void
    /// 提示泡泡指著「一鍵整理」時，那一列加奶油白外框。
    var highlightsTidy = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 圖示欄寬跟著字級放大，大字時圖示才不會凸出去壓到「剪輯」「聲音」「字幕」「畫面」。
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 22

    var body: some View {
        VStack(spacing: 0) {
            tidyRow
            separator
            row(icon: "scissors", label: "剪輯", value: cut, action: onCut)
            separator
            row(icon: "speaker.wave.2", label: "聲音", value: soundShown, action: onSound)
            separator
            row(icon: "captions.bubble", label: "字幕", value: captions, action: onCaptions)
            separator
            row(icon: "photo.on.rectangle.angled", label: "畫面", value: look, action: onLook)
        }
        .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var soundShown: FinishRowValue {
        guard sound.isDone else { return sound }
        switch soundWork.state {
        case .working(let value):
            let percent: Int = value.isFinite ? Int((min(1, max(0, value)) * 100).rounded()) : 0
            return FinishRowValue(text: "處理中 \(percent)%", isDone: false)
        case .failed:
            return FinishRowValue(text: "沒處理成功，點進來再試", isDone: false)
        case .idle, .ready:
            return sound
        }
    }

    private var separator: some View {
        Rectangle().fill(CutLook.fill12).frame(height: 0.5).padding(.leading, 14)
    }

    @ViewBuilder
    private var tidyRow: some View {
        switch tidy {
        case .idle:
            Button(action: onTidy) {
                adaptive {
                    HStack(spacing: 10) {
                        Image(systemName: "wand.and.stars")
                            .font(.body)
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                        Text("一鍵整理")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .fixedSize()
                    }
                } trailing: {
                    Text("剪停頓和重講、優化聲音")
                        .font(.footnote)
                        .foregroundStyle(CutLook.text72)
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLocked)
            .opacity(isLocked ? 0.45 : 1)
            .overlay {
                if highlightsTidy {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .padding(3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("一鍵整理：剪掉停頓和重講、優化聲音")
        case .working(let progress):
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                    .accessibilityHidden(true)
                Text(progress.map { "正在整理・對字幕 \(Int(($0 * 100).rounded()))%" } ?? "正在整理")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                CaptionTextButton(title: "取消", action: onCancelTidy)
                    .accessibilityLabel("取消一鍵整理")
            }
            .padding(.leading, 14)
            .frame(minHeight: 48)
        case .done:
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.good)
                    .accessibilityHidden(true)
                Text("已整理")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onUndoTidy) {
                    Text("復原")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isLocked)
                .accessibilityLabel("復原")
            }
            .padding(.leading, 14)
            .padding(.trailing, 2)
            .frame(minHeight: 48)
        }
    }

    private func row(icon: String, label: String, value: FinishRowValue, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(CutLook.text72)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(CutLook.text72)
                    .frame(minWidth: 44, alignment: .leading)
                    .fixedSize()
                HStack(spacing: 6) {
                    if value.isDone {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Theme.good)
                            .accessibilityHidden(true)
                    }
                    Text(value.text)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CutLook.text60)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .opacity(isLocked ? 0.45 : 1)
        .accessibilityLabel("\(label)：\(value.text)")
    }

    /// 一般字級左右擺；輔助使用的大字時上下擺，才不會擠成一個字一行。
    @ViewBuilder
    private func adaptive<Leading: View, Trailing: View>(@ViewBuilder _ leading: () -> Leading,
                                                         @ViewBuilder trailing: () -> Trailing) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                leading()
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        } else {
            HStack(spacing: 10) {
                leading()
                Spacer(minLength: 8)
                trailing()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}
