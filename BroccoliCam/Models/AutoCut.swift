import Foundation

/// 一串小窗的音量（dBFS）。算法和 AudioLevelTap 一樣：每個聲道各自算均方（RMS 的平方），
/// 取 10·log10，最小 -160；多聲道取最大聲的那一個。第 i 格是 [i·window, (i+1)·window) 秒（原時間）。
/// 錄影當下每 0.1 秒讀一次 AudioLevelTap；這裡是錄完之後從檔案離線掃（SoundLevelScanner）。
struct SoundLevels: Equatable {
    /// 一格幾秒。
    var window: Double
    var decibels: [Float]

    /// 沒聲音（AudioLevelTap 的下限）。
    static let silent: Float = -160

    /// 掃到哪裡（秒）。
    var covered: Double { window > 0 ? window * Double(decibels.count) : 0 }

    /// 大於 floor 的格子接成一段一段（原時間）。
    func loudSpans(above floor: Float = AutoCut.soundFloor) -> [EditTimeline.Span] {
        guard window > 0 else { return [] }
        var spans: [EditTimeline.Span] = []
        var from: Int?
        for (index, level) in decibels.enumerated() {
            if level > floor {
                if from == nil { from = index }
            } else if let start = from {
                spans.append(EditTimeline.Span(start: Double(start) * window, end: Double(index) * window))
                from = nil
            }
        }
        if let start = from {
            spans.append(EditTimeline.Span(start: Double(start) * window, end: covered))
        }
        return spans
    }
}

extension CaptionLine {
    /// 這句真的在講話的範圍：第一個詞的開頭到最後一個詞的結尾。
    /// 句子的 start、end 不能直接用：0.35 秒內的空隙被補平了，太短的句子也被拉長到 0.7 秒（CaptionAligner.tidy）。
    /// 沒有詞（例如改過字）才退回句子的 start、end。兩個都沒有長度回 nil。
    var speechSpan: EditTimeline.Span? {
        let timed = words.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
        if let from = timed.map(\.start).min(), let to = timed.map(\.end).max() {
            return EditTimeline.Span(start: from, end: to)
        }
        guard start.isFinite, end.isFinite, end > start else { return nil }
        return EditTimeline.Span(start: start, end: end)
    }

    /// 這句的時間算不算「有人在講話」的證據。漏講的時間是猜的；沒辨識到的只知道那段聽不出來，兩種都不算。
    var isSpoken: Bool { status != .missing && status != .unrecognized }
}

/// 一鍵剪：找出開頭空白、結尾空白、太長的停頓、重講時講壞的那次，回一串剪法。純算術，不碰影片。
///
/// 三種證據：錄影當下量到的有聲音範圍（firstSound、lastSound）、離線掃的音量（SoundLevels）、辨識到的字的時間。
/// - 開頭、結尾空白：有聲音的範圍用 firstSound、lastSound；沒有就用音量。再跟字的時間比，取比較寬的（少剪）。
/// - 停頓：音量說沒聲音、而且沒有字的地方才算（兩邊都同意才剪）。沒辨識到字的段落只看音量；
///   沒有音量時只看字，這時沒辨識到的段落一律不剪。
/// - 重講：有稿子才做。多講的句子（extra）後面緊接著同一句對上的（matched），前面那次剪掉。
/// - 不剪到字中間：剪的範圍裡不會有任何一個詞。最小單位是一句，或兩句之間的空白。
enum AutoCut {
    // MARK: - 門檻（起始值，要拿真實錄影調；設定頁不放）

    /// 停頓多長才剪（秒）。別人的預設從 0.5 到 3 秒都有，這是猜的。
    static let pauseMinimum: Double = 1.2
    /// 停頓剪完兩邊各留多少（秒）。重講、自己剪一句的邊上也留這麼多。
    static let pauseKeep: Double = 0.2
    /// 音量大於這個（dBFS）算有聲音。跟錄影時記有聲音範圍的門檻同一個（RecordingViewModel.soundFloor）。
    static let soundFloor: Float = -45
    /// 離線掃音量一格幾秒。
    static let levelWindow: Double = 0.05
    /// 重講：多講的那句有這麼多比例的字，照順序出現在後面那句裡，才算同一句。
    static let retakeSimilarity: Double = 0.6
    /// 重講：多講的那句至少要有幾個字。
    static let retakeShortest: Int = 2
    /// 一句裡面字和字之間的停頓要不要剪。先不剪：最小單位是一句或兩句之間的空白。
    /// 句子裡每個字的時間是照辨識到的詞平均分的，不夠準，自動剪容易吃到字。
    /// 口頭禪（FillerWords）會剪到句子中間，那是使用者自己聽過、勾了才剪的，不走這裡。
    static let cutsInsideLine = false
    /// 再按一次一鍵剪時，兩條剪法的頭、尾各差不到這麼多秒就算同一處（之前救回的維持救回）。
    static let samePlace: Double = 0.5
    /// 比大小時的誤差。
    static let tolerance: Double = 1e-6

    /// 偵測要的東西。時間都是原時間（還沒剪的整支影片）。
    struct Input {
        /// 整支長度。
        var duration: Double
        var lines: [CaptionLine]
        /// 有沒有稿子。沒稿子、提綱的重點沒有稿子可對，不找重講。
        var hasScript: Bool
        /// 錄影當下量到第一次、最後一次有聲音的時間。沒有是 nil。
        var firstSound: Double?
        var lastSound: Double?
        /// 離線掃的音量。沒掃是 nil。
        var levels: SoundLevels?
        /// 辨識失敗的範圍。沒有音量時，這些地方不剪。
        var failed: [ClosedRange<Double>] = []
    }

    // MARK: - 偵測

    /// 偵測一次，回一串剪法（都是啟用的、照時間排）。同一處不會出兩條：
    /// 落在重講裡的停頓不出；碰到開頭、結尾空白的停頓併進空白那一條。
    static func detect(_ input: Input, language: SpokenLanguage = .current) -> [CaptionCut] {
        let duration: Double = input.duration.isFinite ? max(0, input.duration) : 0
        guard duration > 0 else { return [] }
        var silence: [CaptionCut] = silences(input, duration: duration)
        let retakes: [CaptionCut] = retakes(input.lines, hasScript: input.hasScript, duration: duration,
                                            language: language)

        var pauses: [CaptionCut] = []
        for pause in self.pauses(input, duration: duration) {
            if retakes.contains(where: { overlaps($0, pause) }) { continue }
            if let index = silence.firstIndex(where: { touches($0, pause) }) {
                silence[index].start = min(silence[index].start, pause.start)
                silence[index].end = max(silence[index].end, pause.end)
                continue
            }
            pauses.append(pause)
        }
        return (silence + retakes + pauses).sorted { $0.start < $1.start }
    }

    /// 開頭空白、結尾空白。
    static func silences(_ input: Input, duration: Double) -> [CaptionCut] {
        var starts: [Double] = []
        var ends: [Double] = []
        if let first = input.firstSound, let last = input.lastSound, first.isFinite, last.isFinite {
            starts.append(first)
            ends.append(last)
        }
        if let loud = input.levels?.loudSpans(), let first = loud.first, let last = loud.last {
            starts.append(first.start)
            ends.append(last.end)
        }
        // 只有字、沒有聲音的證據，不剪頭尾：辨識漏掉的開場白會被當成空白。
        guard !starts.isEmpty else { return [] }
        let spoken: [EditTimeline.Span] = input.lines.filter(\.isSpoken).compactMap(\.speechSpan)
        if let first = spoken.map(\.start).min() { starts.append(first) }
        if let last = spoken.map(\.end).max() { ends.append(last) }
        guard let first = starts.min(), let last = ends.max() else { return [] }
        return CaptionCut.silenceCuts(duration: duration, firstSound: first, lastSound: last)
    }

    /// 停頓：兩段「有聲音或有字」之間空了 pauseMinimum 秒以上，剪掉中間、兩邊各留 pauseKeep 秒。
    /// 第一段之前、最後一段之後不算停頓（那是開頭、結尾空白）。
    static func pauses(_ input: Input, duration: Double) -> [CaptionCut] {
        var busy: [EditTimeline.Span] = []
        for line in input.lines where line.isSpoken {
            if cutsInsideLine, !line.words.isEmpty {
                busy += line.words.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
                    .map { EditTimeline.Span(start: $0.start, end: $0.end) }
            } else if let span = line.speechSpan {
                busy.append(span)
            }
        }
        if let levels = input.levels {
            busy += levels.loudSpans()
            // 音量沒掃到的尾巴沒有證據，不剪。
            if levels.covered < duration {
                busy.append(EditTimeline.Span(start: levels.covered, end: duration))
            }
        } else {
            // 沒有音量：沒辨識到的地方什麼都不知道，不剪。
            guard !busy.isEmpty else { return [] }
            busy += input.failed.filter { $0.lowerBound.isFinite && $0.upperBound.isFinite }
                .map { EditTimeline.Span(start: $0.lowerBound, end: $0.upperBound) }
            busy += input.lines.filter { $0.status == .unrecognized && $0.end > $0.start }
                .map { EditTimeline.Span(start: $0.start, end: $0.end) }
        }

        var cuts: [CaptionCut] = []
        let merged: [EditTimeline.Span] = union(busy)
        for (before, after) in zip(merged, merged.dropFirst()) {
            let gap: Double = after.start - before.end
            guard gap >= pauseMinimum - tolerance else { continue }
            let start: Double = max(0, before.end + pauseKeep)
            let end: Double = min(duration, after.start - pauseKeep)
            guard end > start else { continue }
            cuts.append(CaptionCut(start: start, end: end, reason: .pause))
        }
        return cuts
    }

    /// 重講：多講的句子後面緊接同一句對上的，前面那幾句多講的剪掉（一句一條，帶那一句的 id）。
    /// 範圍從講壞那次的前面（留 pauseKeep 秒，不吃到前一句）到後面那次的前面（留 pauseKeep 秒），
    /// 兩次中間的空白一起剪掉。沒稿子回空的。
    static func retakes(_ lines: [CaptionLine], hasScript: Bool, duration: Double,
                        language: SpokenLanguage = .current) -> [CaptionCut] {
        guard hasScript else { return [] }
        // 漏講的句子是藏起來塞在中間的，時間是猜的，不算「中間隔了一句」。
        let order: [CaptionLine] = lines.filter { $0.status != .missing && $0.speechSpan != nil }
            .sorted { ($0.speechSpan?.start ?? 0) < ($1.speechSpan?.start ?? 0) }
        var cuts: [CaptionCut] = []
        var index = 0
        while index < order.count {
            let good = order[index]
            guard good.status == .matched, let goodSpan = good.speechSpan else {
                index += 1
                continue
            }
            // 往前收緊接著的多講句，像的才收，碰到不像的就停。
            var first = index
            while first > 0, order[first - 1].status == .extra,
                  isRetake(order[first - 1], of: good, language: language) {
                first -= 1
            }
            guard first < index else {
                index += 1
                continue
            }
            let bad: [CaptionLine] = Array(order[first..<index])
            guard let badStart = bad.first?.speechSpan?.start, let badEnd = bad.last?.speechSpan?.end else {
                index += 1
                continue
            }
            var previousEnd: Double = 0
            for line in order[..<first] where line.isSpoken {
                if let span = line.speechSpan { previousEnd = max(previousEnd, span.end) }
            }
            let start: Double = max(0, max(badStart - pauseKeep, min(previousEnd + pauseKeep, badStart)))
            let end: Double = min(duration, goodSpan.start, max(goodSpan.start - pauseKeep, badEnd))
            // 每一句一條：第一句從 start 開始，後面幾句從自己開口那一刻開始，最後一句到 end。
            var bounds: [Double] = [start]
            for line in bad.dropFirst() {
                bounds.append(min(end, max(bounds[bounds.count - 1], line.speechSpan?.start ?? start)))
            }
            bounds.append(end)
            for (offset, line) in bad.enumerated() where bounds[offset + 1] > bounds[offset] {
                cuts.append(CaptionCut(start: bounds[offset], end: bounds[offset + 1], reason: .retake,
                                       lineID: line.id))
            }
            index += 1
        }
        return cuts
    }

    /// 多講的那句是不是後面那句講壞的一次：多講句的字有 retakeSimilarity 以上照順序出現在後面那句裡。
    /// 後面那句聽到的、稿子寫的、顯示的字各比一次，取最像的。
    /// 英文比單字，比字母的話兩句不相干的也會很像。
    static func isRetake(_ extra: CaptionLine, of good: CaptionLine, language: SpokenLanguage = .current) -> Bool {
        if language.usesWords {
            func words(_ text: String) -> [String] { SpokenKeys.followKeys(of: text, language: language).map(\.value) }
            let bad: [String] = words(extra.heardText ?? extra.text)
            guard bad.count >= retakeShortest else { return false }
            let targets: [String] = [good.heardText, good.scriptText, good.text].compactMap { $0 }
            let best: Int = targets.map { commonLength(bad, words($0)) }.max() ?? 0
            return Double(best) >= Double(bad.count) * retakeSimilarity - tolerance
        }
        let bad: [Character] = letters(extra.heardText ?? extra.text)
        guard bad.count >= retakeShortest else { return false }
        let targets: [String] = [good.heardText, good.scriptText, good.text].compactMap { $0 }
        let best: Int = targets.map { commonLength(bad, letters($0)) }.max() ?? 0
        return Double(best) >= Double(bad.count) * retakeSimilarity - tolerance
    }

    // MARK: - 一鍵剪（組裝）

    /// 按一次一鍵剪之後的整串剪法。規則：
    /// 1. 自己剪的（manual）一條都不動，啟用、救回照舊。
    /// 2. 之前一鍵剪出來的（其他原因）整批換成這次偵測的。
    /// 3. 這次偵測的某一條跟之前一鍵剪的某一條是同一處（同一種原因，而且帶同一句的 id、或頭尾各差不到
    ///    samePlace 秒），就沿用那一條的 id 和開關：之前救回過的，這次還是救回。
    /// 4. 這次偵測的某一條落在自己剪的那條裡面（或對到同一句），不出，免得同一處兩條。
    static func applied(_ fresh: [CaptionCut], to existing: [CaptionCut]) -> [CaptionCut] {
        let manual: [CaptionCut] = existing.filter { $0.reason == .manual }
        let previous: [CaptionCut] = existing.filter { $0.reason != .manual }
        var used: Set<UUID> = []
        var result: [CaptionCut] = manual
        for var cut in fresh where cut.reason != .manual {
            if manual.contains(where: { covers($0, cut) }) { continue }
            if let old = previous.first(where: { !used.contains($0.id) && isSamePlace($0, cut) }) {
                used.insert(old.id)
                cut.id = old.id
                cut.isEnabled = old.isEnabled
            }
            result.append(cut)
        }
        return result.sorted { $0.start < $1.start }
    }

    /// 偵測加組裝：給專案的東西和現有的剪法，回新的整串剪法。
    static func oneTap(_ input: Input, existing: [CaptionCut],
                       language: SpokenLanguage = .current) -> [CaptionCut] {
        applied(detect(input, language: language), to: existing)
    }

    /// 兩條是不是同一處。
    static func isSamePlace(_ a: CaptionCut, _ b: CaptionCut) -> Bool {
        guard a.reason == b.reason else { return false }
        if let line = a.lineID, line == b.lineID { return true }
        return abs(a.start - b.start) <= samePlace && abs(a.end - b.end) <= samePlace
    }

    /// 自己剪的那條已經包住（或對到同一句）。
    private static func covers(_ manual: CaptionCut, _ cut: CaptionCut) -> Bool {
        if let line = cut.lineID, line == manual.lineID { return true }
        return manual.start - samePlace <= cut.start && cut.end <= manual.end + samePlace
    }

    // MARK: - 自己剪一句

    /// 剪刀鈕：剪掉這一句。範圍從這句開口前 pauseKeep 秒（不早於前一句講完）到下一句開口前 pauseKeep 秒
    /// （不晚於下一句開口），所以這句後面的空白一起剪掉、前後句的字一個都不會吃到。
    /// 最後一句剪到講完再加 pauseKeep 秒。用的是詞的時間，不是句子的 start、end（0.35 秒的空隙被補平了）。
    /// 這句沒有長度回 nil。回來的是 reason = .manual、lineID = 這一句的剪法。
    static func manualCut(for line: CaptionLine, in lines: [CaptionLine], duration: Double) -> CaptionCut? {
        guard duration.isFinite, duration > 0, let own = line.speechSpan else { return nil }
        // 前後句：漏講的不算（時間是猜的），沒辨識到的算（那裡可能有人在講）。
        let others: [EditTimeline.Span] = lines
            .filter { $0.id != line.id && $0.status != .missing }
            .compactMap(\.speechSpan)
        var previousEnd: Double = 0
        var nextStart: Double?
        for span in others {
            if span.end <= own.start + tolerance { previousEnd = max(previousEnd, span.end) }
            if span.start >= own.end - tolerance { nextStart = min(nextStart ?? span.start, span.start) }
        }
        var start: Double = max(0, max(own.start - pauseKeep, min(previousEnd + pauseKeep, own.start)))
        var end: Double
        if let nextStart {
            end = min(nextStart, max(nextStart - pauseKeep, own.end))
        } else {
            end = own.end + pauseKeep
        }
        end = min(duration, end)
        // 跟這句重疊的別句（不該有，保險起見）：剪的範圍縮到不碰它的字。
        for span in others where span.start < end && start < span.end {
            if span.start < own.start {
                start = max(start, span.end)
            } else {
                end = min(end, span.start)
            }
        }
        guard end - start > tolerance else { return nil }
        return CaptionCut(start: start, end: end, reason: .manual, lineID: line.id)
    }

    // MARK: - 小工具

    /// 只留字母和數字（中文字也算字母），英文轉小寫。
    static func letters(_ text: String) -> [Character] {
        Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// 最長共同子序列的長度。
    static func commonLength<Item: Equatable>(_ a: [Item], _ b: [Item]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: b.count + 1)
        var current = previous
        for i in 1...a.count {
            for j in 1...b.count {
                current[j] = a[i - 1] == b[j - 1] ? previous[j - 1] + 1 : max(previous[j], current[j - 1])
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// 重疊、相連的併成一段，照時間排。
    static func union(_ spans: [EditTimeline.Span]) -> [EditTimeline.Span] {
        let sorted = spans.filter { $0.start.isFinite && $0.end.isFinite && $0.end >= $0.start }
            .sorted { $0.start < $1.start }
        var merged: [EditTimeline.Span] = []
        for span in sorted {
            if let last = merged.last, span.start <= last.end {
                merged[merged.count - 1].end = max(last.end, span.end)
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    /// 真的重疊（只碰到邊不算）。
    private static func overlaps(_ a: CaptionCut, _ b: CaptionCut) -> Bool {
        a.start < b.end - tolerance && b.start < a.end - tolerance
    }

    /// 重疊或碰到邊。
    private static func touches(_ a: CaptionCut, _ b: CaptionCut) -> Bool {
        a.start <= b.end + tolerance && b.start <= a.end + tolerance
    }
}

// MARK: - 給畫面的數字

/// 剪了之後的數字，給清單上方那行（「剪掉 6 處・1:44 → 1:26」）和完成頁用。顯示文字由畫面自己寫。
struct CutSummary: Equatable {
    /// 剪掉幾處：啟用中、而且真的剪到東西的剪法條數。剪完太短整份不剪時是 0。
    var count: Int
    /// 剪掉的總秒數（重疊的只算一次）。
    var removed: Double
    /// 原片長度。
    var original: Double
    /// 成品長度。
    var result: Double
    /// 剪完剩太短，所以整份沒剪。
    var isTooShort: Bool
}

extension EditTimeline {
    /// 這份時間軸的數字。cuts 要跟建這份時間軸的是同一串。
    func summary(of cuts: [CaptionCut]) -> CutSummary {
        let count: Int = isIdentity ? 0 : cuts.filter { cut in
            cut.isEnabled && removed.contains { $0.start < cut.end && cut.start < $0.end }
        }.count
        return CutSummary(count: count, removed: removedDuration, original: duration, result: outputDuration,
                          isTooShort: isTooShort)
    }

    /// 整句落在剪掉範圍裡的句子 id。第 4 片拿來讓這些句子不擋燒錄、不燒字。
    /// 用的是講話的範圍（詞的時間），句子被補平、拉長的那一小截不算；沒有長度的句子看開始那一刻。
    /// 剪點對齊過 1/600 秒，邊上差一格以內也算在裡面。
    func cutLineIDs(_ lines: [CaptionLine]) -> Set<UUID> {
        guard !isIdentity else { return [] }
        let slack: Double = 1 / Self.timescale
        var ids: Set<UUID> = []
        for line in lines {
            if let span = line.speechSpan {
                if removed.contains(where: { $0.start <= span.start + slack && span.end <= $0.end + slack }) {
                    ids.insert(line.id)
                }
            } else if removes(at: line.start) {
                ids.insert(line.id)
            }
        }
        return ids
    }
}

// MARK: - 專案

extension CaptionProject {
    /// 有沒有稿子可以對（提綱的重點沒有稿子）。
    var hasScript: Bool {
        script.contains { $0.isLetter || $0.isNumber }
    }

    /// 一鍵剪要的東西。levels 是 SoundLevelScanner 掃出來的音量，沒掃給 nil。
    /// firstSound、lastSound 只有一鏡到底（一段、沒裁過）的才有，那時影片檔的秒數就是原時間。
    func autoCutInput(levels: SoundLevels?) -> AutoCut.Input {
        var first: Double?
        var last: Double?
        if clips.count == 1, let clip = clips.first, clip.start == nil, clip.end == nil {
            first = clip.firstSound
            last = clip.lastSound
        }
        return AutoCut.Input(duration: duration, lines: lines, hasScript: hasScript,
                             firstSound: first, lastSound: last, levels: levels,
                             failed: recognition?.failedRanges ?? [])
    }

    /// 按一鍵剪之後的整串剪法（規則見 AutoCut.applied）。回來的要存回 cuts。
    func oneTapCuts(levels: SoundLevels?) -> [CaptionCut] {
        AutoCut.oneTap(autoCutInput(levels: levels), existing: cuts, language: spokenLanguage)
    }

    /// 剪刀鈕：剪掉這一句的那條剪法。
    func manualCut(for line: CaptionLine) -> CaptionCut? {
        AutoCut.manualCut(for: line, in: lines, duration: duration)
    }

    /// 整句被剪掉的句子 id（照現在啟用的剪法）。
    var cutLineIDs: Set<UUID> { editTimeline.cutLineIDs(lines) }

    /// 剪掉幾處、共幾秒、原長、成品長。
    var cutSummary: CutSummary { editTimeline.summary(of: cuts) }
}
