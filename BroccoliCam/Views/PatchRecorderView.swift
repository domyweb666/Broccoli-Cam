import AVFoundation
import QuartzCore
import SwiftUI

/// 補錄畫面：上面是要唸的那段（標點、換行照稿子，字跟著聲音走）和它接在哪兩句中間，中間是前鏡頭，下面重錄、紅色錄影鈕、用這段。
/// 錄的時候照原片的寬高、幀率、鏡像、畫面優化（PatchRecorder）。有原片那一格畫面時，淡淡疊在預覽上給人對位置；
/// 那一格找得到臉就畫框線，人坐回差不多的位置框線變綠。
/// 一次補好幾處時只錄一支：全部句子列在上面，照順序一口氣唸完，停了自動分段（PatchOneTake），每一處插回自己的位置。
/// 分不了段（沒權限、不能辨識、辨識失敗）才退回一處一處錄：錄完按「留用」就到下一處，跟分段錄影一樣。
struct PatchRecorderView: View {
    let targets: [PatchTarget]
    /// 錄好的幾處，照影片的先後。
    let onUse: ([PatchTake]) -> Void

    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder: PatchRecorder
    @StateObject private var take = PatchOneTake()
    /// 一處一處錄（或只補一處）時的提詞，字跟著聲音走。
    @StateObject private var prompt = PatchPrompt()
    @State private var progress: PatchProgress
    /// 分段沒成功，自己選了一處一處錄。
    @State private var choseSteps = false
    @State private var askLeave = false
    /// 問要不要丟掉的當下，有幾處可以補進去。
    @State private var leaveCount = 0
    /// 已經交出去了，收著的檔不能刪。
    @State private var handedOver = false

    /// targets 至少要有一處。畫質都照原片，每一處一樣。
    init(targets: [PatchTarget], onUse: @escaping ([PatchTake]) -> Void) {
        self.targets = targets
        self.onUse = onUse
        _recorder = StateObject(wrappedValue: PatchRecorder(match: targets[0].match))
        _progress = State(initialValue: PatchProgress(count: targets.count))
    }

    /// 現在要錄的這一處。
    private var target: PatchTarget { targets[progress.index] }
    private var isMany: Bool { targets.count > 1 }
    /// 每一處都是同一支影片，講同一種語言。
    private var language: SpokenLanguage { .named(target.languageID) }
    /// 一支錄完再自動分段。
    private var usesOneTake: Bool { isMany && !choseSteps && take.support != .unusable }

    /// 分好之後，聽到的那幾處。還沒分好是空的。
    private var heardTakes: [PatchTake] {
        guard case .done(let url) = recorder.phase, case .done(let ranges) = take.split else { return [] }
        return zip(targets, ranges).compactMap { target, range in
            range.map { PatchTake(target: target, url: url, range: $0) }
        }
    }

    /// 原片那一格的臉，換成預覽上的位置。預覽是鏡像的，原片沒鏡像的話要翻過來。
    private var guideFace: CGRect? {
        guard let face = target.referenceFace else { return nil }
        guard !target.match.mirrored else { return face }
        return CGRect(x: 1 - face.minX - face.width, y: face.minY, width: face.width, height: face.height)
    }

    /// 人坐回差不多的位置了：臉的中心差不到畫面寬的 8%，大小差不到兩成五。
    private var isInPlace: Bool {
        guard let guide = guideFace, let face = recorder.face, guide.width > 0, face.width > 0 else { return false }
        let dx: CGFloat = face.midX - guide.midX
        let dy: CGFloat = face.midY - guide.midY
        let ratio: CGFloat = face.width / guide.width
        return (dx * dx + dy * dy).squareRoot() < 0.08 && ratio > 0.8 && ratio < 1.25
    }

    var body: some View {
        screen
            .statusBarHidden(true)
            .task { if isMany { await take.check(language: language) } }
            .onAppear(perform: appeared)
            .onChange(of: recorder.phase) { _, phase in phaseChanged(phase) }
            .onChange(of: progress.index) { _, _ in prompt.load(target.promptText, language: language) }
            .onDisappear(perform: disappeared)
            .alert(leaveCount > 0 ? "錄好的 \(leaveCount) 處還沒補進影片" : "這支還沒補進影片", isPresented: $askLeave) {
                if leaveCount > 0 {
                    Button("補進去") { handOver() }
                }
                Button("丟掉", role: .destructive) { dismiss() }
                Button(leaveCount > 0 ? "繼續錄" : "留下來", role: .cancel) {}
            }
    }

    private var screen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 8) {
                topBar
                previewArea
                    .padding(.horizontal, 18)
                    .frame(maxHeight: .infinity)
                controls
                    .padding(.bottom, 12)
            }
        }
    }

    private func appeared() {
        let logger = camera
        let follower = take.follower
        recorder.log = { [weak logger] message in logger?.log(message) }
        let single = prompt.follower
        let level = prompt.level
        // 沒在跟的那一個收到什麼都不做。
        recorder.onAudio = { buffer in
            follower.append(buffer)
            single.append(buffer)
            level.consume(buffer)
        }
        prompt.load(target.promptText, language: language)
        recorder.start()
    }

    private func disappeared() {
        recorder.stop()
        take.reset()
        prompt.stop()
        if !handedOver {
            for url in progress.kept.values { try? FileManager.default.removeItem(at: url) }
        }
        // 一處一處錄交出去的是收著的那幾個檔，手上這個沒有人要。
        if !handedOver || !progress.kept.isEmpty { recorder.discard() }
    }

    /// 一支錄完好幾處：開始錄就跟著聽唸到哪，停了就分段。
    private func phaseChanged(_ phase: PatchRecorder.Phase) {
        guard usesOneTake else {
            if phase == .recording {
                let logger = camera
                prompt.start(voiceFollow: settings.voiceFollow, charsPerMinute: settings.speechRate,
                             log: { [weak logger] message in logger?.log(message) })
            } else {
                prompt.stop()
            }
            return
        }
        switch phase {
        case .recording:
            take.follow(targets.map(\.script), language: language)
        case .done(let url):
            divide(url)
        case .preparing, .ready, .failed:
            take.stopFollowing()
        }
    }

    private func divide(_ url: URL) {
        let logger = camera
        let limit: Double = target.match.isLandscape ? settings.captionCharsLandscape : settings.captionCharsPortrait
        take.start(url, scripts: targets.map(\.script), maxChars: Int(limit), language: language,
                   log: { [weak logger] message in logger?.log(message) })
    }

    /// 整支重錄。
    private func retakeAll() {
        take.reset()
        recorder.retake()
    }

    private func switchToSteps() {
        retakeAll()
        choseSteps = true
    }

    /// 按了叉叉。已經錄好、還沒補進影片的先問。
    private func leave() {
        let isRecording: Bool = recorder.phase == .recording
        recorder.finish()
        if usesOneTake {
            var hasTake: Bool = isRecording
            if case .done = recorder.phase { hasTake = true }
            leaveCount = heardTakes.count
            if hasTake { askLeave = true } else { dismiss() }
            return
        }
        leaveCount = progress.kept.count
        if progress.kept.isEmpty { dismiss() } else { askLeave = true }
    }

    /// 留用剛錄好的這一處。只補一處就直接交出去；最後一處也留用了就全部交出去。
    private func keepCurrent(_ url: URL) {
        guard isMany else {
            handedOver = true
            onUse([PatchTake(target: target, url: url)])
            dismiss()
            return
        }
        guard let kept = recorder.keep() else { return }
        if let old = progress.keep(kept) { try? FileManager.default.removeItem(at: old) }
        if progress.isAllKept { handOver() }
    }

    private func handOver() {
        let takes: [PatchTake] = usesOneTake ? heardTakes : progress.kept.sorted { $0.key < $1.key }
            .map { PatchTake(target: targets[$0.key], url: $0.value) }
        guard !takes.isEmpty else { return }
        handedOver = true
        onUse(takes)
        dismiss()
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                leave()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(CutLook.sheet, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消補錄")
            Spacer()
            if usesOneTake {
                Text("一次補錄 \(targets.count) 處")
                    .font(.headline)
                    .foregroundStyle(.white)
            } else if isMany {
                stepper
            } else {
                Text(target.lines.count > 1 ? "補錄漏講的這一段" : "補錄漏講的這一句")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
    }

    /// 「‹ 第 2／3 處 ✓ ›」，跟分段錄影的分段列一樣。錄的時候、剛錄好還沒決定時不能換。
    private var stepper: some View {
        HStack(spacing: 6) {
            stepButton(-1, symbol: "chevron.left", label: L("上一處"), enabled: progress.index > 0)
            HStack(spacing: 6) {
                Text("第 \(progress.index + 1)／\(progress.count) 處")
                    .font(.headline)
                    .monospacedDigit()
                if progress.hasCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.good)
                        .accessibilityLabel("錄好了")
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            stepButton(1, symbol: "chevron.right", label: L("下一處"), enabled: progress.index < progress.count - 1)
        }
        .foregroundStyle(.white)
    }

    private func stepButton(_ offset: Int, symbol: String, label: String, enabled: Bool) -> some View {
        let usable: Bool = enabled && recorder.phase == .ready
        return Button {
            progress.step(offset)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(usable ? 1 : 0.3)
        .accessibilityLabel(label)
    }

    // MARK: - 預覽

    private var previewArea: some View {
        ZStack {
            PatchPreview(recorder: recorder)
            if recorder.phase == .ready, let reference = target.reference {
                Color.clear
                    .overlay {
                        Image(uiImage: reference)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(x: target.match.mirrored ? 1 : -1, y: 1)
                    }
                    .clipped()
                    .opacity(0.3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if recorder.phase == .ready, let guide = guideFace {
                GeometryReader { geo in
                    let box = CGRect(x: guide.minX * geo.size.width, y: guide.minY * geo.size.height,
                                     width: guide.width * geo.size.width, height: guide.height * geo.size.height)
                        .insetBy(dx: -guide.width * geo.size.width * 0.25, dy: -guide.height * geo.size.height * 0.25)
                    PatchCorners()
                        .stroke(isInPlace ? Theme.good : Color.white.opacity(0.7),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        // 字疊在量好的預覽上面，不參與排版：漏講整篇時字再多，也不會把預覽撐高、把錄影鈕擠出螢幕。
        .overlay {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    card(width: geo.size.width - 24, maxHeight: geo.size.height * Self.cardShare)
                        // 換一處就重來，上一處捲到一半的位置不留著。
                        .id(progress.index)
                        .padding(12)
                    Spacer(minLength: 0)
                    timer
                    hintCard
                        .padding(12)
                }
            }
        }
        .background(Color(white: 0.07))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 要講的那張卡片最多佔預覽多高，底下留給臉和框線。
    private static let cardShare: CGFloat = 0.45
    /// 主畫面的字調很大時，這張卡片窄，最多用到這麼大。
    private static let largestFont: Double = 30

    @ViewBuilder
    private func card(width: CGFloat, maxHeight: CGFloat) -> some View {
        if usesOneTake {
            listCard(maxHeight: maxHeight)
        } else {
            promptCard(width: width, maxHeight: maxHeight)
        }
    }

    /// 放得下就照內容高；放不下（連著漏講好幾句）就固定高度、裡面自己捲。
    private func listCard(maxHeight: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            cardText
            ScrollViewReader { proxy in
                ScrollView {
                    cardText
                }
                .scrollIndicators(.visible)
                .scrollIndicatorsFlash(onAppear: true)
                // 有跟著唸到哪的時候，捲到正在唸的那一處。
                .onChange(of: take.reading) { _, place in
                    guard let place, place < targets.count else { return }
                    withAnimation { proxy.scrollTo(place, anchor: .center) }
                }
            }
        }
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxHeight: maxHeight, alignment: .top)
    }

    private var cardText: some View {
        PatchTakeList(rows: takeRows, isFollowing: take.reading != nil)
    }

    private var takeRows: [PatchTakeList.Row] {
        targets.indices.map { index in
            PatchTakeList.Row(text: targets[index].promptText, mark: mark(index))
        }
    }

    private func mark(_ index: Int) -> PatchTakeList.Row.Mark {
        if case .done(let ranges) = take.split, index < ranges.count {
            guard let range = ranges[index] else { return .lost }
            return .heard(range.upperBound - range.lowerBound)
        }
        guard let reading = take.reading else { return .waiting }
        if index == reading { return .current }
        return index < reading ? .read : .waiting
    }

    /// 一處的卡片：先寫「照著唸這段」和多長，再來是會跟著聲音走的稿子，最後寫接在哪兩句中間（那兩句不用唸）。
    /// 稿子短就照內容高，長的固定高度、自己捲。
    private func promptCard(width: CGFloat, maxHeight: CGFloat) -> some View {
        let text: String = target.promptText
        let size = CGFloat(min(settings.fontSize, Self.largestFont))
        // 提詞框下面兩成多會漸淡，短句要多留那一截，最後一行才不會被淡掉。
        let layout: PromptLayout? = prompt.prompter.layout(for: text, width: max(0, width - 28), fontSize: size)
        let wanted: CGFloat = ((layout?.height ?? 40) + TeleprompterModel.topPadding) / 0.76
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(target.lines.count > 1 ? "照著唸這段" : "照著唸這句")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                Spacer(minLength: 4)
                Text(lengthText(text))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(CutLook.text72)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 14)
            TeleprompterView(model: prompt.prompter, text: text, fontSize: size, backgroundOpacity: 0,
                             onTapOffset: { prompt.jump(to: $0) })
                .frame(minHeight: 44, maxHeight: wanted)
            if let place = placeText {
                Text(place)
                    .font(.footnote)
                    .foregroundStyle(CutLook.text72)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxHeight: maxHeight, alignment: .top)
    }

    /// 「186 字，大約 50 秒」。
    private func lengthText(_ text: String) -> String {
        let spoken: SpokenLanguage = language
        guard spoken.id == SpokenLanguage.taiwanMandarin.id else {
            let length: Double = ScriptSegments.estimatedSeconds(text, charsPerMinute: settings.speechRate, language: spoken)
            let number: Int = ScriptSegments.spokenCount(text, language: spoken)
            let about: Int = max(1, Int(length.rounded()))
            return spoken.usesWords ? L("\(number) 個單字，大約 \(about) 秒") : L("\(number) 字，大約 \(about) 秒")
        }
        let count: Int = text.filter { $0.isLetter || $0.isNumber }.count
        let seconds: Int = max(1, Int((Double(count) / max(1, settings.speechRate / 60)).rounded()))
        return L("\(count) 字，大約 \(seconds) 秒")
    }

    /// 補錄會插在哪。只留靠近接點的那幾個字，長句才不會佔掉稿子的位置。
    private var placeText: String? {
        let before: String? = target.before.map { (text: String) -> String in
            let end: String = Snippet.tail(text, 10)
            return end.count < text.count ? "…\(end)" : text
        }
        let after: String? = target.after.map { (text: String) -> String in
            let start: String = Snippet.head(text, 10)
            return start.count < text.count ? "\(start)…" : text
        }
        switch (before, after) {
        case let (before?, after?): return L("會接在「\(before)」和「\(after)」中間，這兩句不用唸")
        case let (before?, nil): return L("會接在「\(before)」後面，那句不用唸")
        case let (nil, after?): return L("會接在「\(after)」前面，那句不用唸")
        case (nil, nil): return nil
        }
    }

    @ViewBuilder
    private var timer: some View {
        if recorder.phase == .recording {
            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                let seconds: Double = recorder.startedAt.map { context.date.timeIntervalSince($0) } ?? 0
                HStack(spacing: 6) {
                    Circle().fill(Theme.record).frame(width: 8, height: 8)
                    Text(L("\(String(format: "%.1f", max(0, seconds))) 秒"))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.black.opacity(0.6), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var hintCard: some View {
        if let text = hintText {
            VStack(alignment: .leading, spacing: 8) {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if usesOneTake, needsWayOut { wayOut }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if recorder.phase == .preparing {
            ProgressView().tint(.white)
                .padding(12)
        }
    }

    /// 一處都沒分出來：除了重錄，還要有別條路可以走。
    private var needsWayOut: Bool {
        switch take.split {
        case .failed: return true
        case .done(let ranges): return ranges.allSatisfy { $0 == nil }
        case .none, .working: return false
        }
    }

    private var wayOut: some View {
        HStack(spacing: 8) {
            if case .failed(_, canRetry: true) = take.split, case .done(let url) = recorder.phase {
                wayOutButton(L("再分一次")) { divide(url) }
            }
            wayOutButton(L("改成一處一處錄")) { switchToSteps() }
        }
    }

    private func wayOutButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(CutLook.fill24, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 一支錄完好幾處時的說明。
    private var oneTakeHint: String? {
        switch recorder.phase {
        case .preparing:
            return nil
        case .failed(let message):
            return message
        case .ready:
            return target.match.isLandscape
                ? L("原片是橫的，手機橫拿再錄。按一次紅色鍵，照順序一口氣唸完。每句中間停一下。")
                : L("按一次紅色鍵，照順序一口氣唸完。每句中間停一下。")
        case .recording:
            return take.reading == targets.count ? L("唸完了，按停。") : nil
        case .done:
            return splitHint
        }
    }

    private var splitHint: String {
        switch take.split {
        case .none, .working:
            return L("正在分成 \(targets.count) 處")
        case .failed(let message, canRetry: _):
            return L("\(message)可以重錄，或改成一處一處錄。")
        case .done(let ranges):
            let lost: [String] = ranges.indices.filter { ranges[$0] == nil }.map { "\($0 + 1)" }
            if lost.isEmpty { return L("分好了，每一處都會插回自己的位置。") }
            if lost.count == ranges.count { return L("一句都沒聽到。可以重錄，或改成一處一處錄。") }
            let places: String = lost.joined(separator: L("、"))
            let rest: Int = ranges.count - lost.count
            return lost.count > 1
                ? L("第 \(places) 句沒聽到。可以重錄，或先補另外 \(rest) 處，這幾句會留在漏講清單裡。")
                : L("第 \(places) 句沒聽到。可以重錄，或先補另外 \(rest) 處，這句會留在漏講清單裡。")
        }
    }

    /// 只寫做得到的事：有框線才說框線，有原片畫面才說對照。
    private var hintText: String? {
        if let notice = recorder.notice { return notice }
        if usesOneTake { return oneTakeHint }
        switch recorder.phase {
        case .preparing:
            return nil
        case .recording:
            return prompt.isFinished ? L("唸完了，按停。") : nil
        case .done:
            return isMany
                ? L("錄好了。不滿意可以重錄，可以就按「留用」。")
                : L("錄好了。不滿意可以重錄，可以就按「用這段」。")
        case .failed(let message):
            return message
        case .ready:
            if progress.hasCurrent { return L("這一處錄好了。想換掉就再錄一次。") }
            if isMany, !choseSteps, progress.kept.isEmpty {
                return L("現在不能用語音辨識，沒辦法自動分段，先一處一處錄。講上面那句，講完按停。")
            }
            if target.match.isLandscape { return L("原片是橫的，手機橫拿再錄。講完按停。") }
            if guideFace != nil { return L("淡淡疊著的是剛剛那支影片。坐回一樣的位置，框線變綠就可以開始。") }
            if target.reference != nil { return L("淡淡疊著的是剛剛那支影片。坐回一樣的位置再開始。") }
            return L("講上面那句，講完按停。")
        }
    }

    // MARK: - 底下三顆

    @ViewBuilder
    private var controls: some View {
        if usesOneTake {
            oneTakeControls
        } else {
            stepControls
        }
    }

    private var oneTakeControls: some View {
        let count: Int = heardTakes.count
        // 正在分段時先不給重錄：一下子就好，按太快會把剛錄好的丟掉。
        var canRetake = false
        if case .done = recorder.phase, take.split != .working { canRetake = true }
        return controlBar(canRetake: canRetake, retake: retakeAll,
                          title: count > 0 ? L("補這 \(count) 處") : L("補進去"), usable: count > 0, accept: handOver)
    }

    private var stepControls: some View {
        let done: URL? = {
            if case .done(let url) = recorder.phase { return url }
            return nil
        }()
        // 右邊那顆：剛錄好是「留用」（只補一處寫「用這段」）；沒在錄、前面已經留用幾處，就能先把那幾處補進去。
        let canHandOver: Bool = done == nil && recorder.phase != .recording && !progress.kept.isEmpty
        let title: String = canHandOver ? L("補這 \(progress.kept.count) 處") : (isMany ? L("留用") : L("用這段"))
        return controlBar(canRetake: done != nil, retake: { recorder.retake() },
                          title: title, usable: done != nil || canHandOver) {
            if let done { keepCurrent(done) } else { handOver() }
        }
    }

    /// 左右兩顆一樣寬，紅色鍵才在正中間。
    private static let sideKeyWidth: CGFloat = AppLanguage.isChinese ? 96 : 108
    private static let sideKeyInset: CGFloat = AppLanguage.isChinese ? 0 : 8

    /// 重錄、紅色鍵、補進去。還不能按的時候換成灰底淺灰字，不用整顆調淡：深色字配粉底一調淡就看不清楚。
    private func controlBar(canRetake: Bool, retake: @escaping () -> Void, title: String, usable: Bool,
                            accept: @escaping () -> Void) -> some View {
        HStack {
            Button(action: retake) {
                Text("重錄")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .font(.subheadline)
                    .foregroundStyle(canRetake ? Color.white : CutLook.text60)
                    .padding(.horizontal, Self.sideKeyInset)
                    .frame(width: Self.sideKeyWidth, height: 44)
                    .background(CutLook.sheet, in: Capsule())
            }
            .buttonStyle(SteadyButtonStyle())
            .disabled(!canRetake)
            Spacer()
            recordButton
            Spacer()
            Button(action: accept) {
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(usable ? Color(red: 0.16, green: 0.10, blue: 0.13) : CutLook.text60)
                    .padding(.horizontal, Self.sideKeyInset)
                    .frame(width: Self.sideKeyWidth, height: 44)
                    .background(usable ? Theme.accent : CutLook.sheet, in: Capsule())
            }
            .buttonStyle(SteadyButtonStyle())
            .disabled(!usable)
        }
        .padding(.horizontal, 24)
    }

    private var recordButton: some View {
        let recording: Bool = recorder.phase == .recording
        // 還在看能不能自動分段時先不給錄，錄完才知道要走哪條路就來不及了。
        let isDeciding: Bool = usesOneTake && take.support == .checking
        let usable: Bool = (recorder.phase == .ready && !isDeciding) || recording
        return Button {
            if recording { recorder.finish() } else { recorder.record() }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white, lineWidth: 5)
                    .frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: recording ? 6 : 29)
                    .fill(Theme.record)
                    .frame(width: recording ? 28 : 58, height: recording ? 28 : 58)
            }
            .frame(width: 88, height: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(usable ? 1 : 0.4)
        .accessibilityLabel(recording ? "停" : "開始補錄")
    }
}

/// 停用時照自己設的顏色畫。.plain 會把停用的整顆再調淡一半，淺灰字配深灰底就看不清楚（實測對比只剩 2.7）。
private struct SteadyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 框線的四個角。
private struct PatchCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm: CGFloat = min(rect.width, rect.height) * 0.18
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return path
    }
}

/// 前鏡頭預覽。底下是原生預覽；有畫面優化或防抖時上面疊一張畫處理過影格的 Metal 圖層（和主畫面一樣），錄出來的樣子才看得到。
private struct PatchPreview: UIViewRepresentable {
    let recorder: PatchRecorder

    func makeUIView(context: Context) -> PatchPreviewView {
        let view = PatchPreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = recorder.session
        recorder.attach(view.previewLayer)
        view.onLayout = { [weak recorder] in recorder?.applyRotation() }
        if recorder.wantsProcessedPreview {
            view.addMetal(renderer: recorder.pipeline.renderer)
        }
        return view
    }

    func updateUIView(_ view: PatchPreviewView, context: Context) {}

    static func dismantleUIView(_ view: PatchPreviewView, coordinator: ()) {
        view.tearDown()
    }
}

final class PatchPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // layerClass 已經指定，一定是它。
        layer as! AVCaptureVideoPreviewLayer
    }

    var onLayout: (() -> Void)?
    private var metalLayer: CAMetalLayer?
    private weak var renderer: MetalPreviewRenderer?

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutMetal()
        onLayout?()
    }

    func addMetal(renderer: MetalPreviewRenderer) {
        guard metalLayer == nil, let device = CameraGPU.device else { return }
        let metal = CAMetalLayer()
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        // Core Image 用 compute 寫進去，不能只當 framebuffer。
        metal.framebufferOnly = false
        metal.colorspace = CameraGPU.colorSpace
        metal.isOpaque = false
        metal.contentsGravity = .resizeAspectFill
        layer.addSublayer(metal)
        metalLayer = metal
        self.renderer = renderer
        layoutMetal()
        renderer.setLayer(metal, size: metal.drawableSize)
    }

    func tearDown() {
        onLayout = nil
        if let metal = metalLayer {
            renderer?.detach(metal)
            metal.removeFromSuperlayer()
        }
        metalLayer = nil
    }

    private func layoutMetal() {
        guard let metal = metalLayer else { return }
        let displayScale: CGFloat = traitCollection.displayScale
        let scale: CGFloat = displayScale > 0 ? displayScale : 3
        let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.contentsScale = scale
        metal.frame = bounds
        if metal.drawableSize != pixels { metal.drawableSize = pixels }
        CATransaction.commit()
        renderer?.noteSize(pixels)
    }
}
