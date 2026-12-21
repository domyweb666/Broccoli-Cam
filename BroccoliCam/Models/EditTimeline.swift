import Foundation

/// 一條剪法：整支影片裡要剪掉的一段。原片不動，匯出時才照剪法寫新檔。
/// 時間基準和 CaptionLine.start 一樣：接好之後、還沒剪的整支影片的秒數（下面叫「原時間」）。
struct CaptionCut: Codable, Equatable, Identifiable {
    /// 為什麼剪。
    enum Reason: String, Codable, CaseIterable {
        /// 開頭空白
        case leadingSilence
        /// 結尾空白
        case trailingSilence
        /// 中間的停頓
        case pause
        /// 重講，剪掉前面講壞的那次
        case retake
        /// 自己剪的
        case manual
    }

    var id = UUID()
    var start: Double
    var end: Double
    var reason: Reason
    /// 關掉就是「救回」：這條留著，只是不剪。
    var isEnabled = true
    /// 對到哪一句（重講、自己剪的那句）。空白和停頓是 nil。
    var lineID: UUID?

    var length: Double { max(0, end - start) }

    init(id: UUID = UUID(), start: Double, end: Double, reason: Reason,
         isEnabled: Bool = true, lineID: UUID? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.reason = reason
        self.isEnabled = isEnabled
        self.lineID = lineID
    }

    // 存檔：start、end 讀不到這條就不要了（見 CaptionProject 的讀法，壞的那條跳過）。
    // 其他欄位讀不到用預設值；之後加了新的原因，舊版讀到會當成自己剪的。

    private enum CodingKeys: String, CodingKey {
        case id, start, end, reason, isEnabled, lineID
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        start = try box.decode(Double.self, forKey: .start)
        end = try box.decode(Double.self, forKey: .end)
        id = (try? box.decode(UUID.self, forKey: .id)) ?? UUID()
        reason = (try? box.decode(Reason.self, forKey: .reason)) ?? .manual
        isEnabled = (try? box.decode(Bool.self, forKey: .isEnabled)) ?? true
        lineID = try? box.decode(UUID.self, forKey: .lineID)
    }

    /// 一串裡壞掉的跳過，其他照讀。整欄讀不懂就是空的。
    static func readList<Key: CodingKey>(from box: KeyedDecodingContainer<Key>, forKey key: Key) -> [CaptionCut] {
        guard let items = try? box.decode([Lenient].self, forKey: key) else { return [] }
        return items.compactMap(\.cut)
    }

    private struct Lenient: Decodable {
        let cut: CaptionCut?
        init(from decoder: Decoder) throws {
            cut = try? CaptionCut(from: decoder)
        }
    }
}

/// 頭尾空白留多少。接片的「裁掉每段頭尾的空白」和一鍵剪的開頭、結尾空白用同一組數字。
enum SilenceTrim {
    /// 第一個聲音之前留幾秒。
    static let lead: Double = 0.5
    /// 最後一個聲音之後留幾秒。
    static let tail: Double = 0.8
    /// 空白不到這麼長就不列成一條剪法。
    static let shortest: Double = 0.3
}

extension CaptionCut {
    /// 照錄影時量到的有聲音範圍，回「開頭空白」「結尾空白」兩條剪法。沒有空白可剪的那一條不回。
    ///
    /// - duration：整支長度（秒）。firstSound、lastSound：第一次、最後一次有聲音的時間，和 duration 同一個基準。
    /// - 沒量到聲音（任一個是 nil）、數字不合理、或剪完剩不到 EditTimeline.shortestResult 秒，都回空的；
    ///   跟接片「裁完剩太短多半是偵測不準，整段保留」同一個想法。
    static func silenceCuts(duration: Double, firstSound: Double?, lastSound: Double?,
                            lead: Double = SilenceTrim.lead, tail: Double = SilenceTrim.tail) -> [CaptionCut] {
        guard let firstSound, let lastSound, duration.isFinite, duration > 0,
              firstSound.isFinite, lastSound.isFinite, lastSound >= firstSound else { return [] }
        let keepFrom: Double = min(duration, max(0, firstSound - max(0, lead)))
        let keepTo: Double = min(duration, max(0, lastSound + max(0, tail)))
        guard keepTo - keepFrom >= EditTimeline.shortestResult else { return [] }
        var cuts: [CaptionCut] = []
        if keepFrom >= SilenceTrim.shortest {
            cuts.append(CaptionCut(start: 0, end: keepFrom, reason: .leadingSilence))
        }
        if duration - keepTo >= SilenceTrim.shortest {
            cuts.append(CaptionCut(start: keepTo, end: duration, reason: .trailingSilence))
        }
        return cuts
    }
}

/// 剪輯時間軸：整支長度加上剪法，算出實際剪掉哪些、留下哪些，以及「原時間」和「成品時間」怎麼換。
/// 只是算術，不碰影片。VideoStitcher 照 removed 去剪，剪出來的影片和這裡算的時間一致。
///
/// 規則（照順序）：
/// 1. 沒啟用的剪法不算。start、end 不是正常數字的不算。
/// 2. 剪點對齊 1/600 秒（VideoStitcher 用的時間刻度），再夾進 0...duration。夾完沒有長度的不算。
/// 3. 重疊、相連的併成一段。兩段中間留不到 shortestPiece 秒的也併掉（那一小段只會閃一下）；
///    開頭、結尾留不到 shortestPiece 秒的同樣併掉。
/// 4. 這樣剪完整支剩不到 shortestResult 秒，就整份不剪（removed 是空的），isTooShort 是 true。
struct EditTimeline: Equatable {
    /// 一段時間（秒），含 start、不含 end。
    struct Span: Equatable {
        var start: Double
        var end: Double
        var length: Double { end - start }
    }

    /// 剪點對齊的刻度：一秒 600 格。
    static let timescale: Double = 600
    /// 剪完整支至少要剩這麼長，不然整份不剪。跟接片「裁完剩不到 0.5 秒就不裁」同一個數字。
    static let shortestResult: Double = 0.5
    /// 留下來的每一小段至少要這麼長，不然併進旁邊剪掉的範圍。
    static let shortestPiece: Double = 0.1
    /// 字幕句子換到成品時間後不到這麼長就拿掉，畫面上只會閃一格。
    static let shortestLine: Double = 0.05

    /// 原片（還沒剪）的總長。
    let duration: Double
    /// 實際剪掉的範圍（原時間），照時間排、互不重疊。
    let removed: [Span]
    /// 留著的範圍（原時間），照時間排。沒剪就是整支一段。
    let kept: [Span]
    /// 剪完剩太短，所以整份沒剪。
    let isTooShort: Bool

    /// 沒有剪任何東西。這時候所有換算都是原樣回傳。
    var isIdentity: Bool { removed.isEmpty }
    /// 剪掉的總長。
    var removedDuration: Double { removed.reduce(0) { $0 + $1.length } }
    /// 成品長度。
    var outputDuration: Double { max(0, duration - removedDuration) }

    /// 不剪。
    init(duration: Double) {
        self.init(duration: duration, removing: [])
    }

    /// cuts 裡沒啟用的不算。
    init(duration: Double, cuts: [CaptionCut]) {
        self.init(duration: duration,
                  removing: cuts.filter(\.isEnabled).map { Span(start: $0.start, end: $0.end) })
    }

    init(duration rawDuration: Double, removing spans: [Span]) {
        let duration: Double = rawDuration.isFinite ? max(0, rawDuration) : 0
        self.duration = duration
        let whole: [Span] = duration > 0 ? [Span(start: 0, end: duration)] : []

        var wanted: [Span] = []
        for span in spans {
            guard span.start.isFinite, span.end.isFinite else { continue }
            let start: Double = min(duration, max(0, Self.snapped(span.start)))
            let end: Double = min(duration, max(0, Self.snapped(span.end)))
            if end > start { wanted.append(Span(start: start, end: end)) }
        }
        wanted.sort { $0.start < $1.start }

        var merged: [Span] = []
        for span in wanted {
            if let last = merged.last, span.start - last.end < Self.shortestPiece {
                merged[merged.count - 1].end = max(last.end, span.end)
            } else {
                merged.append(span)
            }
        }
        if let first = merged.first, first.start < Self.shortestPiece {
            merged[0].start = 0
        }
        if let last = merged.last, duration - last.end < Self.shortestPiece {
            merged[merged.count - 1].end = duration
        }

        var kept: [Span] = []
        var cursor: Double = 0
        for span in merged {
            if span.start > cursor { kept.append(Span(start: cursor, end: span.start)) }
            cursor = span.end
        }
        if duration > cursor { kept.append(Span(start: cursor, end: duration)) }

        let left: Double = kept.reduce(0) { $0 + $1.length }
        if !merged.isEmpty, left < Self.shortestResult {
            removed = []
            self.kept = whole
            isTooShort = true
        } else {
            removed = merged
            self.kept = kept
            isTooShort = false
        }
    }

    private static func snapped(_ seconds: Double) -> Double {
        (seconds * timescale).rounded() / timescale
    }

    // MARK: - 換算

    /// 原時間 → 成品時間。落在剪掉範圍裡的，對到那個接點。超出範圍的夾在 0...outputDuration。
    func outputTime(for source: Double) -> Double {
        guard !isIdentity else { return source }
        guard !source.isNaN else { return 0 }
        let time: Double = min(duration, max(0, source))
        var shift: Double = 0
        for span in removed {
            if time <= span.start { break }
            if time < span.end { return span.start - shift }
            shift += span.length
        }
        return time - shift
    }

    /// 成品時間 → 原時間。剛好在接點上的，對到接點後面（剪掉範圍的結尾）；
    /// 結尾被剪掉時，成品的最後一刻對到結尾空白的開頭，不會跳到片尾。
    func sourceTime(for output: Double) -> Double {
        guard !isIdentity else { return output }
        guard !output.isNaN else { return 0 }
        let time: Double = min(outputDuration, max(0, output))
        var shift: Double = 0
        for span in removed {
            let joint: Double = span.start - shift
            if time < joint || span.end >= duration { break }
            shift += span.length
        }
        return min(duration, time + shift)
    }

    /// 原時間的一段換成成品時間。中間被剪掉的部分扣掉；整段都被剪掉回 nil。
    func outputSpan(start: Double, end: Double) -> Span? {
        let from: Double = outputTime(for: start)
        let to: Double = outputTime(for: end)
        return to > from ? Span(start: from, end: to) : nil
    }

    /// 這一刻（原時間）會不會被剪掉。
    func removes(at source: Double) -> Bool {
        removed.contains { $0.start <= source && source < $0.end }
    }

    /// 這一段（原時間）是不是整段都被剪掉。沒有長度的看那一刻。
    func removes(start: Double, end: Double) -> Bool {
        guard end > start else { return removes(at: start) }
        return removed.contains { $0.start <= start && end <= $0.end }
    }

    // MARK: - 字幕

    /// 把字幕句子換成成品時間。
    /// - 整句落在剪掉範圍裡的拿掉。
    /// - 部分重疊的夾短；句子中間被剪掉一塊的，長度扣掉那一塊。夾完不到 shortestLine 秒的也拿掉。
    /// - 句子裡每個詞的時間、標出來的那個字的時間一起換；整個詞被剪掉的拿掉。
    /// - 詞被剪掉超過一半的，句子的字也跟著拿掉那幾個字（spokenText，在 FillerWords.swift）。
    /// - 原本就沒有長度的句子（例如漏講的）落在剪掉範圍裡才拿掉，其他只換時間。
    /// 沒剪的時候原樣回傳。句子的 id 不變。
    func lines(_ lines: [CaptionLine]) -> [CaptionLine] {
        guard !isIdentity else { return lines }
        return lines.compactMap { line in
            let hadLength: Bool = line.end > line.start
            if !hadLength, removes(at: line.start) { return nil }
            var result = line
            result.start = outputTime(for: line.start)
            result.end = outputTime(for: line.end)
            if hadLength, result.end - result.start < Self.shortestLine { return nil }
            result.words = line.words.compactMap { word in
                let start: Double = outputTime(for: word.start)
                let end: Double = outputTime(for: word.end)
                if word.end > word.start, end <= start { return nil }
                return CaptionWord(text: word.text, start: start, end: end)
            }
            result.doubtTime = line.doubtTime.map { outputTime(for: $0) }
            // 句子中間的詞被剪掉（口頭禪），字幕上對應的字也拿掉。整句的詞都沒了就照舊留原本的字。
            let spoken: String = spokenText(of: line)
            if !spoken.isEmpty { result.text = spoken }
            return result
        }
    }
}
