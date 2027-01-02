import Foundation

/// 口頭禪：從字幕每個詞的時間找出「嗯」「呃」「那個」「然後」「就是」，列出來給人挑要不要剪。純算術，不碰影片。
/// 詞表在 SpokenLanguage。
///
/// - 只列不剪：「那個人」「然後我們」是正常講話，機器分不出來，所以每一處都要使用者自己勾。
/// - 勾了就是一條自己剪的剪法（reason = .manual、沒有 lineID），跟剪一句走同一套：救回、復原、匯出都不用另外做。
///   不帶 lineID 是因為帶了會被當成「整句剪掉」。哪一條是哪一處勾出來的，看頭尾時間對不對得上。
/// - 要有每個詞的時間才找得到：口頭禪要剛好落在詞的邊上（可以跨好幾個詞）。夾在一個大詞裡面的不知道是第幾秒，跳過；
///   沒有詞、詞沒有時間的句子也跳過。
/// - 句子外面單獨的一聲「嗯」對字幕時不會排成一句（CaptionAligner），句子裡找不到；
///   有整支聽到的字（Input.heard）才找得到。
enum FillerWords {
    // MARK: - 門檻

    /// 前後文各帶幾個字。
    static let context: Int = 6
    /// 用單字算的語言帶幾個單字。
    static let wordContext: Int = 3
    /// 貼著前後的字時，剪的範圍往裡縮這麼多（秒），不吃到旁邊的字。有空白的那一邊照 AutoCut.pauseKeep 留。
    static let edge: Double = 0.03
    /// 剪的範圍不到這麼長（秒）就不列。
    static let shortest: Double = 0.06
    /// 聽到的字跟句子裡的詞重疊超過這麼多秒，算同一個字。
    static let sameWord: Double = 0.01
    /// 剪法的頭、尾各差不到這麼多秒，算是這一處勾出來的。
    static let sameCut: Double = 0.01

    /// 哪一種。
    enum Kind: String, Equatable {
        /// 嗯、呃這類語助詞。
        case sound
        /// 那個、然後、就是：常常是正常用詞。
        case phrase
    }

    /// 清單上一處現在的樣子。
    enum State: Equatable {
        /// 沒勾，留著。
        case kept
        /// 勾了，會剪掉。
        case cut
        /// 被別的剪法整段剪掉了（例如那一句被剪了）。
        case gone
    }

    /// 找到的一處。時間都是原時間（還沒剪的整支影片）。
    struct Candidate: Identifiable, Equatable {
        let id: String
        let kind: Kind
        /// 口頭禪的字。
        let text: String
        /// 哪一句。句子外面單獨的一聲是 nil。
        let lineID: UUID?
        /// 那一句的 words 裡第幾個到第幾個。句子外面的是空的。
        let words: Range<Int>
        /// 這幾個字講的時間。
        let start: Double
        let end: Double
        /// 勾了要剪掉的範圍。
        let cut: EditTimeline.Span
        /// 前後文（只有字，沒有標點）。
        let before: String
        let after: String

        /// 這條剪法是不是這一處勾出來的：自己剪的、沒對到句子、頭尾一樣。
        func isCut(by cut: CaptionCut) -> Bool {
            cut.reason == .manual && cut.lineID == nil
                && abs(cut.start - self.cut.start) <= FillerWords.sameCut
                && abs(cut.end - self.cut.end) <= FillerWords.sameCut
        }
    }

    /// 偵測要的東西。
    struct Input {
        /// 整支長度。
        var duration: Double
        var lines: [CaptionLine]
        /// 整支聽到的字（原時間）。有給的話，句子外面單獨的「嗯」「啊」也找。沒有給空的。
        var heard: [CaptionWord] = []
    }

    // MARK: - 偵測

    /// 找一次，回每一處（照時間排）。漏講的、沒辨識到的句子不找。
    static func detect(_ input: Input, language: SpokenLanguage = .current) -> [Candidate] {
        let duration: Double = input.duration.isFinite ? max(0, input.duration) : 0
        guard duration > 0 else { return [] }
        // 有人在講話的範圍，剪的時候不能碰。漏講的不算（時間是猜的），沒辨識到的算（那裡可能有人在講）。
        var speech: [EditTimeline.Span] = []
        for line in input.lines where line.status != .missing {
            let timed: [CaptionWord] = line.words.filter { isTimed($0) }
            if timed.isEmpty {
                if let span = line.speechSpan { speech.append(span) }
            } else {
                speech += timed.map { EditTimeline.Span(start: $0.start, end: $0.end) }
            }
        }
        // 聽到了、但沒排進任何一句的字。
        let inLines: [EditTimeline.Span] = speech
        let outside: [CaptionWord] = input.heard.filter { word in
            isTimed(word) && !inLines.contains { overlap($0, word) > sameWord }
        }
        speech += outside.map { EditTimeline.Span(start: $0.start, end: $0.end) }

        var found: [Candidate] = []
        for line in input.lines where line.isSpoken {
            let list: [Hit] = language.usesWords
                ? wordHits(in: line, language: language) : hits(in: line, language: language)
            for hit in list {
                let own: EditTimeline.Span = EditTimeline.Span(start: line.words[hit.words.lowerBound].start,
                                                               end: line.words[hit.words.upperBound - 1].end)
                guard let cut = cutSpan(for: own, among: speech, duration: duration) else { continue }
                found.append(Candidate(id: "\(line.id.uuidString)-\(hit.letters.lowerBound)", kind: hit.kind,
                                       text: hit.text, lineID: line.id, words: hit.words,
                                       start: own.start, end: own.end, cut: cut,
                                       before: hit.before, after: hit.after))
            }
        }
        for word in outside {
            if language.usesWords, !isLooseSound(word.text, language: language) { continue }
            let letters: [Character] = AutoCut.letters(word.text)
            guard !letters.isEmpty,
                  language.usesWords || end(of: language.looseSounds, in: letters, from: 0) == letters.count else { continue }
            let own: EditTimeline.Span = EditTimeline.Span(start: word.start, end: word.end)
            guard let cut = cutSpan(for: own, among: speech, duration: duration) else { continue }
            found.append(Candidate(id: "loose-\(Int((word.start * 1000).rounded()))", kind: .sound,
                                   text: String(letters), lineID: nil, words: 0..<0,
                                   start: own.start, end: own.end, cut: cut, before: "", after: ""))
        }
        return found.sorted { $0.start < $1.start }
    }

    /// 一句裡對到的一處，還沒算時間。
    private struct Hit {
        let kind: Kind
        /// 這句的字（只算文字和數字）裡第幾個到第幾個。
        let letters: Range<Int>
        let words: Range<Int>
        let text: String
        let before: String
        let after: String
    }

    /// 一句裡的口頭禪。每個詞都要有時間、照時間排，不然整句跳過。
    private static func hits(in line: CaptionLine, language: SpokenLanguage) -> [Hit] {
        let words: [CaptionWord] = line.words
        guard !words.isEmpty, words.allSatisfy({ isTimed($0) }),
              zip(words, words.dropFirst()).allSatisfy({ pair in pair.0.start <= pair.1.start + AutoCut.tolerance })
        else { return [] }
        // 標點黏在詞上（「書，」），只看文字和數字。owner 是每個字屬於第幾個詞。
        var letters: [Character] = []
        var owner: [Int] = []
        for (index, word) in words.enumerated() {
            for character in AutoCut.letters(word.text) {
                letters.append(character)
                owner.append(index)
            }
        }
        var result: [Hit] = []
        var index: Int = 0
        while index < letters.count {
            var stop: Int = end(of: language.fillerSounds, in: letters, from: index)
            var kind: Kind = .sound
            if stop == index {
                kind = .phrase
                for phrase in language.fillerPhrases where stop == index {
                    let end: Int = index + phrase.count
                    if end <= letters.count, Array(letters[index..<end]) == phrase { stop = end }
                }
            }
            guard stop > index else {
                index += 1
                continue
            }
            // 要剛好落在詞的邊上才知道時間。
            let startsWord: Bool = index == 0 || owner[index - 1] != owner[index]
            let endsWord: Bool = stop == letters.count || owner[stop] != owner[stop - 1]
            if startsWord, endsWord {
                result.append(Hit(kind: kind, letters: index..<stop, words: owner[index]..<(owner[stop - 1] + 1),
                                  text: String(letters[index..<stop]),
                                  before: String(letters[max(0, index - context)..<index]),
                                  after: String(letters[stop..<min(letters.count, stop + context)])))
            }
            index = stop
        }
        return result
    }

    /// 一個詞裡的單字，頭尾的標點拿掉。well-known 算兩個。
    private static func plainWords(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\u{2019}", with: "'")
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-")))
            .map { $0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
    }

    private static func isLooseSound(_ text: String, language: SpokenLanguage) -> Bool {
        let words: [String] = plainWords(text)
        return !words.isEmpty && words.allSatisfy { language.weightlessWords.contains($0.lowercased()) }
    }

    /// 用單字比對的語言：整個單字一樣才算，umbrella 不是 um。before 尾端、after 開頭自己帶空格。
    private static func wordHits(in line: CaptionLine, language: SpokenLanguage) -> [Hit] {
        guard !line.words.isEmpty, line.words.allSatisfy({ isTimed($0) }),
              zip(line.words, line.words.dropFirst())
                .allSatisfy({ pair in pair.0.start <= pair.1.start + AutoCut.tolerance }) else { return [] }
        var words: [String] = []
        var owner: [Int] = []
        for (index, word) in line.words.enumerated() {
            for plain in plainWords(word.text) {
                words.append(plain)
                owner.append(index)
            }
        }
        let lowered: [String] = words.map { $0.lowercased() }
        var result: [Hit] = []
        var index: Int = 0
        while index < words.count {
            var stop: Int = index
            while stop < words.count, language.weightlessWords.contains(lowered[stop]) { stop += 1 }
            var kind: Kind = .sound
            if stop == index {
                kind = .phrase
                let rest: ArraySlice<String> = lowered[index...]
                if let phrase = language.fillerWordPhrases.first(where: { !$0.isEmpty && rest.starts(with: $0) }) {
                    stop = index + phrase.count
                }
            }
            guard stop > index else {
                index += 1
                continue
            }
            // 要剛好落在詞的邊上才知道時間。
            let startsWord: Bool = index == 0 || owner[index - 1] != owner[index]
            let endsWord: Bool = stop == words.count || owner[stop] != owner[stop - 1]
            if startsWord, endsWord {
                let before: String = words[max(0, index - wordContext)..<index].map { $0 + " " }.joined()
                let after: String = words[stop..<min(words.count, stop + wordContext)].map { " " + $0 }.joined()
                result.append(Hit(kind: kind, letters: index..<stop, words: owner[index]..<(owner[stop - 1] + 1),
                                  text: lowered[index..<stop].joined(separator: " "), before: before, after: after))
            }
            index = stop
        }
        return result
    }

    /// 從 start 開始連著的語助詞到哪裡為止。一個都沒有就是 start。
    private static func end(of sounds: [[Character]], in letters: [Character], from start: Int) -> Int {
        var stop: Int = start
        while let sound = sounds.first(where: { begins($0, in: letters, at: stop) }) { stop += sound.count }
        return stop
    }

    private static func begins(_ sound: [Character], in letters: [Character], at index: Int) -> Bool {
        let end: Int = index + sound.count
        return !sound.isEmpty && end <= letters.count && letters[index..<end].elementsEqual(sound)
    }

    /// 勾了要剪掉的範圍。算法照 AutoCut.manualCut：前面有空白就從開口前 pauseKeep 秒剪起（不早於前一個字講完再加
    /// pauseKeep 秒），後面的空白一起剪到下一個字開口前 pauseKeep 秒。貼著前後的字（中間沒有空白）時再往裡縮 edge 秒。
    /// speech 是所有有人在講話的範圍，自己那幾個字也在裡面沒關係。剪不到 shortest 秒回 nil。
    static func cutSpan(for own: EditTimeline.Span, among speech: [EditTimeline.Span],
                        duration: Double) -> EditTimeline.Span? {
        guard duration.isFinite, duration > 0, own.end > own.start else { return nil }
        var previousEnd: Double?
        var nextStart: Double?
        for span in speech {
            if span.end <= own.start + AutoCut.tolerance {
                previousEnd = max(previousEnd ?? span.end, span.end)
            } else if span.start >= own.end - AutoCut.tolerance {
                nextStart = min(nextStart ?? span.start, span.start)
            }
        }
        var start: Double = max(0, max(own.start - AutoCut.pauseKeep,
                                       min((previousEnd ?? 0) + AutoCut.pauseKeep, own.start)))
        var end: Double
        if let nextStart {
            end = min(nextStart, max(nextStart - AutoCut.pauseKeep, own.end))
        } else {
            end = own.end + AutoCut.pauseKeep
        }
        end = min(duration, end)
        if let previousEnd { start = max(start, previousEnd + edge) }
        if let nextStart { end = min(end, nextStart - edge) }
        // 跟這幾個字重疊的別的字（不該有，保險起見）：剪的範圍縮到不碰它。
        for span in speech where span.start < end && start < span.end {
            let isOwn: Bool = span.start >= own.start - AutoCut.tolerance && span.end <= own.end + AutoCut.tolerance
            if isOwn { continue }
            if span.start < own.start {
                start = max(start, span.end)
            } else {
                end = min(end, span.start)
            }
        }
        guard end - start >= shortest else { return nil }
        return EditTimeline.Span(start: start, end: end)
    }

    // MARK: - 勾和不勾

    /// 勾（on）或不勾一處之後的整串剪法。這一處之前勾出來的那條先拿掉（救回過的也是），勾的話再加一條新的。
    static func toggled(_ candidate: Candidate, on: Bool, in cuts: [CaptionCut]) -> [CaptionCut] {
        var next: [CaptionCut] = cuts.filter { !candidate.isCut(by: $0) }
        if on {
            next.append(CaptionCut(start: candidate.cut.start, end: candidate.cut.end, reason: .manual))
        }
        return next.sorted { $0.start < $1.start }
    }

    /// 勾這一處安不安全。兩種情形不安全：剪完整支太短；或時間軸把夾在兩刀中間不到 0.1 秒的一小段併掉
    /// （EditTimeline.shortestPiece），多剪的那一小段可能有字。看的是剪掉的總長多了多少。
    static func isSafe(_ candidate: Candidate, in cuts: [CaptionCut], duration: Double) -> Bool {
        let before: EditTimeline = EditTimeline(duration: duration, cuts: cuts)
        let after: EditTimeline = EditTimeline(duration: duration, cuts: toggled(candidate, on: true, in: cuts))
        guard !after.isTooShort else { return false }
        let grown: Double = after.removedDuration - before.removedDuration
        return grown <= candidate.cut.length + 2 / EditTimeline.timescale + AutoCut.tolerance
    }

    /// 這一處現在是勾著、沒勾、還是被別的剪法剪掉了。timeline 要是用同一串 cuts 建的。
    static func state(of candidate: Candidate, cuts: [CaptionCut], timeline: EditTimeline) -> State {
        if cuts.contains(where: { $0.isEnabled && candidate.isCut(by: $0) }) { return .cut }
        if timeline.removes(start: candidate.start, end: candidate.end) { return .gone }
        return .kept
    }

    // MARK: - 小工具

    /// 有時間、有長度。
    static func isTimed(_ word: CaptionWord) -> Bool {
        word.start.isFinite && word.end.isFinite && word.end > word.start
    }

    /// 重疊幾秒。沒重疊是負的。
    static func overlap(_ span: EditTimeline.Span, _ word: CaptionWord) -> Double {
        min(span.end, word.end) - max(span.start, word.start)
    }

    /// 文字或數字（不是標點、空白）。
    static func isLetter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}

// MARK: - 字幕上的字

extension EditTimeline {
    /// 這一段（原時間）裡被剪掉幾秒。
    func removedLength(start: Double, end: Double) -> Double {
        var total: Double = 0
        for span in removed {
            let shared: Double = min(end, span.end) - max(start, span.start)
            if shared > 0 { total += shared }
        }
        return total
    }

    /// 這一句剪完之後字幕上該剩的字：詞被剪掉的（超過一半的長度落在剪掉的範圍裡），對應的字也拿掉，
    /// 影片剪了「嗯」字幕才不會還留著「嗯」。旁邊落單的標點一起收掉（「嗯，我覺得」→「我覺得」）。
    /// 沒剪、沒有詞、或字幕上的字跟詞對不起來（改過字）就原樣回傳。整句的詞都被剪掉回空字串。
    /// EditTimeline.lines 換時間的時候用它換掉 text，匯出和預覽都走那裡。
    func spokenText(of line: CaptionLine) -> String {
        guard !isIdentity, !line.words.isEmpty else { return line.text }
        var letters: [Character] = []
        var isGone: [Bool] = []
        for word in line.words {
            let length: Double = word.end - word.start
            let gone: Bool = length.isFinite && length > 0
                && removedLength(start: word.start, end: word.end) > length / 2
            for character in AutoCut.letters(word.text) {
                letters.append(character)
                isGone.append(gone)
            }
        }
        guard isGone.contains(true) else { return line.text }
        let characters: [Character] = Array(line.text)
        let places: [Int] = characters.indices.filter { FillerWords.isLetter(characters[$0]) }
        guard places.count == letters.count, AutoCut.letters(line.text) == letters else { return line.text }
        var drop: [Bool] = [Bool](repeating: false, count: characters.count)
        for (place, gone) in zip(places, isGone) where gone {
            drop[place] = true
        }
        var result: [Character] = []
        var index: Int = 0
        while index < characters.count {
            guard drop[index] else {
                result.append(characters[index])
                index += 1
                continue
            }
            while index < characters.count, drop[index] { index += 1 }
            if result.isEmpty {
                // 句首的字拿掉了，後面黏著的標點、空白一起拿掉。
                while index < characters.count, !drop[index], !FillerWords.isLetter(characters[index]) { index += 1 }
            } else if index >= characters.count || !FillerWords.isLetter(characters[index]) {
                // 前後都是標點（或後面沒有字了），留後面那個就好。
                while let last = result.last, !FillerWords.isLetter(last) { result.removeLast() }
            }
        }
        return String(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 專案

extension CaptionProject {
    /// 找口頭禪要的東西。整支聽到的字只有一鏡到底（一段、沒裁過）的才給，那時影片檔的秒數就是原時間
    /// （跟 autoCutInput 拿 firstSound 同一個條件）；分段接的、補錄過的只找句子裡的。
    var fillerInput: FillerWords.Input {
        var heard: [CaptionWord] = []
        if clips.count == 1, let clip = clips.first, clip.start == nil, clip.end == nil, let hearing = clip.hearing {
            heard = hearing.words
        }
        return FillerWords.Input(duration: duration, lines: lines, heard: heard)
    }

    /// 這個專案裡找到的口頭禪。
    var fillers: [FillerWords.Candidate] { FillerWords.detect(fillerInput, language: spokenLanguage) }
}
