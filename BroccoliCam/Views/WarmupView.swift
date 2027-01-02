import SwiftUI

/// 錄前暖身跑到哪一步。照 Warmup.steps 一拍一拍往下走，跑完停在最後一頁（開始錄／好了）。
/// 只算時間，不碰相機和麥克風：暖身期間不錄音、不錄影、不存東西。
@MainActor
final class WarmupModel: ObservableObject {
    let steps: [Warmup.Step]
    @Published private(set) var stepIndex = 0
    @Published private(set) var beatIndex = 0
    /// 每換一拍加一，畫面拿來重新起動畫。
    @Published private(set) var beatSerial = 0
    /// 這一拍還剩幾秒（無條件進位）。
    @Published private(set) var secondsLeft = 0
    /// 四步都跑完，停在最後一頁。
    @Published private(set) var isDone = false

    private var task: Task<Void, Never>?
    private var advanceRequested = false

    init(steps: [Warmup.Step] = Warmup.steps()) {
        self.steps = steps
    }

    var step: Warmup.Step? {
        isDone || !steps.indices.contains(stepIndex) ? nil : steps[stepIndex]
    }

    var beat: Warmup.Beat? {
        guard let step, step.beats.indices.contains(beatIndex) else { return nil }
        return step.beats[beatIndex]
    }

    func start() {
        guard task == nil else { return }
        task = Task { await run() }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// 繞口令唸完了，提早往下。
    func advance() {
        guard step?.canAdvance == true else { return }
        advanceRequested = true
    }

    private func run() async {
        for (stepAt, step) in steps.enumerated() {
            for (beatAt, beat) in step.beats.enumerated() {
                stepIndex = stepAt
                beatIndex = beatAt
                beatSerial += 1
                advanceRequested = false
                let end = Date().addingTimeInterval(beat.seconds)
                while !advanceRequested {
                    let left = end.timeIntervalSinceNow
                    if left <= 0 { break }
                    let shown = Int(left.rounded(.up))
                    if shown != secondsLeft { secondsLeft = shown }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if Task.isCancelled { return }
                }
            }
        }
        isDone = true
    }
}

/// 蓋在相機預覽上的暖身。主畫面的提詞、構圖線、按鈕在暖身時都藏起來（RecordingView），上半部只淡淡壓一點，看得到自己（開著「有人聽」也看得到聆聽者）；字和按鈕在下半部的暗底上。
/// 右上角一直有「跳過」。蓋著的時候底下的鍵按不到。
struct WarmupLayer: View {
    @ObservedObject var model: WarmupModel
    let onSkip: () -> Void
    let onRecord: () -> Void
    let onClose: () -> Void
    /// 四步都做完，到「暖好了」那一頁：聆聽者點一次頭。開著「減少動態效果」就不叫。
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            // 主畫面的提詞和按鈕已經藏起來，上面只淡淡壓一點，臉看得清楚；字和按鈕在下半部的暗底上。
            LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0),
                                   .init(color: .black.opacity(0.15), location: 0.3),
                                   .init(color: .black.opacity(0.85), location: 0.55),
                                   .init(color: .black.opacity(0.92), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .accessibilityHidden(true)

            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: geo.size.height * 0.32)
                        content
                            .frame(maxWidth: 520)
                            .padding(.horizontal, 24)
                        Spacer(minLength: 24)
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            topBar
        }
        .accessibilityAddTraits(.isModal)
        .onChange(of: model.isDone) { _, done in
            if done && !reduceMotion { onDone() }
        }
    }

    private var topBar: some View {
        HStack(alignment: .center) {
            if model.step != nil {
                Text("暖身 \(model.stepIndex + 1)/\(model.steps.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(white: 0.12), in: Capsule())
            }
            Spacer(minLength: 8)
            if !model.isDone {
                Button(action: onSkip) {
                    Text("跳過")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Color(white: 0.12), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("不暖身了，回到錄影畫面")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var content: some View {
        if model.isDone {
            done
        } else if let step = model.step, let beat = model.beat {
            VStack(spacing: 18) {
                Text(step.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                switch step.kind {
                case .breathe:
                    WarmupBreath(beat: beat, serial: model.beatSerial, secondsLeft: model.secondsLeft,
                                 reduceMotion: reduceMotion)
                case .vowels:
                    vowels(beat)
                case .twister:
                    twister(beat)
                case .smile:
                    big(beat.text)
                    countdown
                }
                if !beat.hint.isEmpty {
                    Text(beat.hint)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func big(_ text: String) -> some View {
        Text(text)
            .font(.system(.largeTitle, design: .rounded).weight(.bold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var countdown: some View {
        Text("\(model.secondsLeft)")
            .font(.title2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("還有 \(model.secondsLeft) 秒")
    }

    /// 啊、咿、嗚一個一個來，唸到的那個放大，其他淡淡的排在旁邊。
    private func vowels(_ beat: Warmup.Beat) -> some View {
        VStack(spacing: 10) {
            Text(beat.text)
                .font(.system(size: 96, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .accessibilityLabel("唸「\(beat.text)」")
            HStack(spacing: 18) {
                ForEach(Warmup.vowels, id: \.self) { vowel in
                    Text(vowel)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(vowel == beat.text ? Theme.accent : .white.opacity(0.4))
                }
            }
            .accessibilityHidden(true)
            countdown
        }
    }

    private func twister(_ beat: Warmup.Beat) -> some View {
        VStack(spacing: 14) {
            Text(beat.text)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            CaptionWideButton(title: L("下一步"), prominent: true) { model.advance() }
                .frame(maxWidth: 260)
            Text("唸完按下一步，\(model.secondsLeft) 秒後也會自己往下")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var done: some View {
        VStack(spacing: 16) {
            big(L("暖好了"))
            Text("嘴巴開了、肩膀鬆了，現在錄狀態最好")
                .font(.body)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                CaptionWideButton(title: L("開始錄"), icon: "record.circle", prominent: true, action: onRecord)
                CaptionWideButton(title: L("好了"), prominent: false, action: onClose)
            }
            .frame(maxWidth: 360)
            .padding(.top, 6)
        }
    }
}

/// 呼吸圈：吸氣慢慢變大、吐氣慢慢變小。「減少動態效果」開著時圈圈不動，改成在圈裡倒數秒數。
private struct WarmupBreath: View {
    let beat: Warmup.Beat
    let serial: Int
    let secondsLeft: Int
    let reduceMotion: Bool

    @State private var scale: CGFloat = WarmupBreath.small
    @ScaledMetric(relativeTo: .largeTitle) private var diameter: CGFloat = 190

    private static let small: CGFloat = 0.55

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.28))
                .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 3))
                .frame(width: min(diameter, 260), height: min(diameter, 260))
                .scaleEffect(reduceMotion ? 0.85 : scale)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(beat.text)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(.white)
                if reduceMotion {
                    Text("\(secondsLeft)")
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityLabel("還有 \(secondsLeft) 秒")
                }
            }
        }
        .frame(height: min(diameter, 260))
        .onChange(of: serial, initial: true) { _, _ in
            guard !reduceMotion, let grows = beat.grows else { return }
            withAnimation(.easeInOut(duration: beat.seconds)) {
                scale = grows ? 1 : Self.small
            }
        }
    }
}
