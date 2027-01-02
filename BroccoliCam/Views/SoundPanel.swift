import SwiftUI

/// 聲音面板（F3）用到的顏色。照 02 設計系統的代號；Theme 只有奶油白、綠、紅，其他沿用 CutLook。
enum SoundLook {
    /// --bc-cell：波形條、開關列、「按住聽原音」的底
    static let cell = Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255)
    /// 「現在是原音」小標的底（黑 55%）
    static let badge = Color.black.opacity(0.55)
}

/// 兩行白話結果的一行（F3：「雜音　已降低」「音量　原本偏小，已拉高」）。
struct SoundResultLine: Equatable {
    let label: String
    let text: String
    /// 做到了（前面放綠勾）；沒做到的放一條橫線，不用紅。
    let isDone: Bool
}

/// 結果怎麼說。規格只有「已降低」「原本偏小，已拉高」，其他是照同樣語氣補的（回報裡有列）。
enum SoundWords {
    static func lines(_ result: SoundPolishResult, settings: SoundSettings) -> [SoundResultLine] {
        [noise(result), volume(result, settings: settings)]
    }

    static func noise(_ result: SoundPolishResult) -> SoundResultLine {
        guard result.loudnessBefore != nil else {
            return SoundResultLine(label: L("雜音"), text: L("幾乎沒有聲音，沒有處理"), isDone: false)
        }
        switch result.denoise {
        case .used:
            if (result.noiseDrop ?? 0) >= SoundPolisher.noiseDropShown {
                return SoundResultLine(label: L("雜音"), text: L("已降低"), isDone: true)
            }
            return SoundResultLine(label: L("雜音"), text: L("原本就不多"), isDone: true)
        case .off:
            return SoundResultLine(label: L("雜音"), text: L("降噪關著，沒有處理"), isDone: false)
        case .unavailable, .rejected:
            return SoundResultLine(label: L("雜音"), text: L("這次沒辦法降噪，只調了音量"), isDone: false)
        }
    }

    static func volume(_ result: SoundPolishResult, settings: SoundSettings) -> SoundResultLine {
        guard let before = result.loudnessBefore, let after = result.loudnessAfter else {
            return SoundResultLine(label: L("音量"), text: L("幾乎沒有聲音，沒有調整"), isDone: false)
        }
        let change = after - before
        let band = SoundPolisher.sameLoudness
        if settings.loudnessOffset == nil {
            if change >= band { return SoundResultLine(label: L("音量"), text: L("原本偏小，已拉高"), isDone: true) }
            if change <= -band { return SoundResultLine(label: L("音量"), text: L("原本偏大，已調小"), isDone: true) }
            return SoundResultLine(label: L("音量"), text: L("原本就剛好"), isDone: true)
        }
        if change >= band { return SoundResultLine(label: L("音量"), text: L("照細調拉高了"), isDone: true) }
        if change <= -band { return SoundResultLine(label: L("音量"), text: L("照細調調小了"), isDone: true) }
        return SoundResultLine(label: L("音量"), text: L("跟原本差不多"), isDone: true)
    }

    /// 「音量」滑桿右上角那句。
    static func volumeNow(_ offset: Double?) -> String {
        guard let offset else { return L("目前：自動") }
        return offset > 0 ? L("目前：大一點") : L("目前：小一點")
    }

    /// 音量滑桿（0–1）和細調 dB 互換。自動（nil）在 SoundPolisher.volumeRange 裡 0 dB 的位置；靠近那裡就當自動。
    static func sliderValue(offset: Double?) -> Double {
        let range = SoundPolisher.volumeRange
        return ((offset ?? 0) - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    static func offset(slider value: Double) -> Double? {
        let range = SoundPolisher.volumeRange
        let decibels: Double = range.lowerBound + min(1, max(0, value)) * (range.upperBound - range.lowerBound)
        return abs(decibels) < 0.3 ? nil : (decibels * 10).rounded() / 10
    }
}

/// 聲音面板（F3）：半頁，上面還看得到正在播的預覽。
/// 還沒優化：原音波形、「一鍵優化聲音」、兩行說明。優化了：開關、「按住聽原音」、兩行白話結果、細調（降噪、音量、歸零）。
struct SoundPanel: View {
    @ObservedObject var finish: FinishModel
    @ObservedObject var work: SoundPolishModel
    /// 存新的聲音設定（開關、降噪、強度、音量）。
    let onSet: (SoundSettings) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var tuneOpen = false
    @State private var detent: PresentationDetent = .medium
    @State private var strengthDraft: Double?
    @State private var volumeDraft: Double?
    @GestureState private var pressing = false
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = AppLanguage.isChinese ? 44 : 60

    private var settings: SoundSettings { finish.project?.sound ?? SoundSettings() }
    private var isOn: Bool { settings.isOn }

    /// 正在聽原音（按著，或模擬器的測試開關）。
    private var holding: Bool { finish.isHoldingOriginal }

    private static var debugHold: Bool {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.bool(forKey: "debugSoundHold")
        #else
        return false
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                waveBar
                if isOn {
                    switchRow
                    holdButton
                    status
                    tuneSection
                } else {
                    CaptionWideButton(title: L("一鍵優化聲音"), icon: "wand.and.stars", prominent: true) {
                        var next = settings
                        next.isOn = true
                        onSet(next)
                    }
                    .disabled(finish.isBusy)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("降低環境雜音，把音量拉到一般影片的大小。")
                        Text("在手機上處理，原片的聲音不會動。")
                    }
                    .font(.footnote)
                    .foregroundStyle(CutLook.text72)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .background(CutLook.sheet.ignoresSafeArea())
        .presentationDetents([.medium, .fraction(0.72), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .onAppear {
            if !isOn { finish.loadFreshWave() }
            if Self.debugHold { finish.holdOriginal(true) }
        }
        .onDisappear {
            finish.holdOriginal(false)
        }
        .onChange(of: pressing) { _, on in
            finish.holdOriginal(on || Self.debugHold)
        }
        .onChange(of: settings) { _, _ in
            strengthDraft = nil
            volumeDraft = nil
        }
        .onChange(of: isOn) { _, on in
            if !on { finish.loadFreshWave() }
        }
    }

    // MARK: - 標題

    private var header: some View {
        HStack {
            Text("聲音")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成")
        }
    }

    // MARK: - 波形

    /// 規格的固定高度（pt），真的音量資料拿不到時用。換成 0–1：(高度 − 2) ÷ 38。
    private static let specBefore: [Float] = [8, 6, 14, 10, 22, 8, 6, 18, 26, 12, 8, 6, 10, 20, 14, 8, 6, 6, 16, 24,
                                              10, 8, 14, 6, 6, 18, 12, 8, 22, 10, 6, 8, 16, 12, 6, 10, 8, 6].map { ($0 - 2) / 38 }
    private static let specAfter: [Float] = [2, 2, 30, 26, 38, 2, 2, 34, 40, 28, 2, 2, 24, 36, 30, 2, 2, 2, 32, 40,
                                             26, 2, 30, 2, 2, 34, 28, 2, 38, 26, 2, 2, 32, 28, 2, 26, 2, 2].map { ($0 - 2) / 38 }

    /// 現在畫哪一組：優化後（開著、處理好了、沒按著）或原音。
    private var showsAfter: Bool { isOn && work.result != nil && !holding }

    private var bars: [Float] {
        if showsAfter { return work.result?.waveAfter ?? Self.specAfter }
        if let before = work.result?.waveBefore, !before.isEmpty { return before }
        if let fresh = work.freshWave, !fresh.isEmpty { return fresh }
        return Self.specBefore
    }

    private var waveBar: some View {
        let values: [Float] = bars
        let after: Bool = showsAfter
        return HStack(spacing: 0) {
            Button {
                finish.togglePlay()
            } label: {
                Image(systemName: finish.isPlaying ? "pause.fill" : "play.fill")
                    .font(.body)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(finish.isPlaying ? "暫停" : "播放")
            Canvas { context, size in
                guard !values.isEmpty else { return }
                let count = CGFloat(values.count)
                let step: CGFloat = size.width / count
                let width: CGFloat = max(2, min(4, step * 0.5))
                let color: Color = after ? Theme.accent : CutLook.text60
                for (index, value) in values.enumerated() {
                    let height: CGFloat = 2 + CGFloat(min(1, max(0, value))) * 38
                    let rect = CGRect(x: step * CGFloat(index) + (step - width) / 2, y: (size.height - height) / 2,
                                      width: width, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(color))
                }
            }
            .frame(height: 44)
            .padding(.trailing, 12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(after ? "優化後的波形" : "原音的波形")
            .accessibilityAddTraits(.isImage)
        }
        .frame(minHeight: 56)
        .background(SoundLook.cell, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if holding && isOn {
                Text("現在是原音")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(SoundLook.badge, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(6)
            }
        }
    }

    // MARK: - 開關與按住聽原音

    private var switchRow: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { on in
            var next = settings
            next.isOn = on
            onSet(next)
        })) {
            Text("聲音優化")
                .font(.body)
                .foregroundStyle(.white)
        }
        .tint(Theme.switchOn)
        .disabled(finish.isBusy)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(SoundLook.cell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var holdButton: some View {
        let ready: Bool = work.file != nil
        return HStack(spacing: 8) {
            Image(systemName: "ear")
                .font(.body)
                .accessibilityHidden(true)
            Text(holding ? "放開回到優化後" : "按住聽原音")
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(holding ? Theme.accent : Color.white)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(holding ? Color.black : SoundLook.cell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            if holding {
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2)
            }
        }
        .opacity(ready ? 1 : 0.45)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressing) { _, state, _ in
                    state = true
                }
        )
        .allowsHitTesting(ready)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(holding ? "放開回到優化後" : "按住聽原音")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - 處理中、結果

    @ViewBuilder
    private var status: some View {
        switch work.state {
        case .idle, .working:
            let fraction: Double = {
                if case .working(let value) = work.state { return value }
                return 0
            }()
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                    .accessibilityHidden(true)
                Text("正在處理聲音 \(Int((fraction * 100).rounded()))%")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                CaptionTextButton(title: L("取消")) {
                    var next = settings
                    next.isOn = false
                    onSet(next)
                }
                .accessibilityLabel("取消聲音優化")
            }
            .frame(minHeight: 48)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text("聲音沒有處理成功：\(message)")
                    .font(.subheadline)
                    .foregroundStyle(CutLook.text72)
                    .fixedSize(horizontal: false, vertical: true)
                CaptionTextButton(title: L("再試一次")) { finish.retrySound() }
                    .padding(.leading, -16)
            }
        case .ready(let result):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SoundWords.lines(result, settings: settings), id: \.label) { line in
                    resultRow(line)
                }
            }
        }
    }

    private func resultRow(_ line: SoundResultLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: line.isDone ? "checkmark" : "minus")
                .font(.footnote.weight(.bold))
                .foregroundStyle(line.isDone ? Theme.good : CutLook.text60)
                .accessibilityHidden(true)
            Text(line.label)
                .foregroundStyle(CutLook.text72)
                .frame(minWidth: labelWidth, alignment: .leading)
                .fixedSize()
            Text(line.text)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(minHeight: 24)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 細調

    /// 降噪這次跑不動：滑桿收掉（只剩音量）。
    private var denoiseHidden: Bool {
        guard let result = work.result else { return false }
        return result.denoise == .unavailable
    }

    @ViewBuilder
    private var tuneSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { tuneOpen.toggle() }
                    if tuneOpen, detent == .medium { detent = .fraction(0.72) }
                    // 輔助大字時細調放不進 0.72 的面板（CI 截圖 sound-07、08：音量滑桿切在底下，往上滑也沒捲動），直接拉到最高。
                    if tuneOpen, dynamicTypeSize.isAccessibilitySize { detent = .large }
                } label: {
                    HStack {
                        Text("細調")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CutLook.text85)
                        Spacer()
                        if !tuneOpen {
                            Image(systemName: "chevron.down")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(CutLook.text85)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("細調")
                .accessibilityValue(tuneOpen ? "展開" : "收起")
                if tuneOpen {
                    Button {
                        var next = settings
                        next.denoise = true
                        next.denoiseStrength = SoundSettings.defaultStrength
                        next.loudnessOffset = nil
                        onSet(next)
                    } label: {
                        Text("歸零")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CutLook.text85)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("歸零")
                }
            }
            if tuneOpen {
                if !denoiseHidden {
                    denoiseControls
                }
                volumeControls
                if !denoiseHidden {
                    Text("降噪拉太強，聲音會變悶。")
                        .font(.caption)
                        .foregroundStyle(CutLook.text60)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .disabled(finish.isBusy)
    }

    private var denoiseControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { settings.denoise }, set: { on in
                var next = settings
                next.denoise = on
                onSet(next)
            })) {
                Text("降噪")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CutLook.text72)
            }
            .tint(Theme.switchOn)
            .frame(minHeight: 44)
            Slider(value: Binding(get: { strengthDraft ?? settings.denoiseStrength },
                                  set: { strengthDraft = $0 }),
                   in: 0...1,
                   onEditingChanged: { editing in
                       guard !editing, let value = strengthDraft else { return }
                       var next = settings
                       next.denoiseStrength = (value * 100).rounded() / 100
                       onSet(next)
                   })
            .tint(Theme.accent)
            .disabled(!settings.denoise)
            .opacity(settings.denoise ? 1 : 0.45)
            .accessibilityLabel("降噪強度")
            .accessibilityValue("\(Int(((strengthDraft ?? settings.denoiseStrength) * 100).rounded()))%")
            ends(L("弱"), L("強"))
        }
    }

    /// 「目前：…」照手指拉到的地方說，放開存好之後照設定說。
    private var volumeShown: Double? {
        if let volumeDraft { return SoundWords.offset(slider: volumeDraft) }
        return settings.loudnessOffset
    }

    private var volumeControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("音量")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CutLook.text72)
                Spacer()
                Text(SoundWords.volumeNow(volumeShown))
                    .font(.caption)
                    .foregroundStyle(CutLook.text60)
            }
            .frame(minHeight: 24)
            Slider(value: Binding(get: { volumeDraft ?? SoundWords.sliderValue(offset: settings.loudnessOffset) },
                                  set: { volumeDraft = $0 }),
                   in: 0...1,
                   onEditingChanged: { editing in
                       guard !editing, let value = volumeDraft else { return }
                       var next = settings
                       next.loudnessOffset = SoundWords.offset(slider: value)
                       if next == settings { volumeDraft = nil }
                       onSet(next)
                   })
            .tint(Theme.accent)
            .accessibilityLabel("音量")
            .accessibilityValue(SoundWords.volumeNow(settings.loudnessOffset))
            ends(L("小"), L("大"))
        }
    }

    private func ends(_ low: String, _ high: String) -> some View {
        HStack {
            Text(low)
            Spacer()
            Text(high)
        }
        .font(.caption)
        .foregroundStyle(CutLook.text60)
        .accessibilityHidden(true)
    }
}
