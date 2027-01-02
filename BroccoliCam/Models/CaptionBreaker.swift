import Foundation
import NaturalLanguage

/// 把一句話斷成一行一行的字幕。稿子和聽到的字用同一套。
/// 順序：句號問號一定斷，其餘在「停頓 → 逗號頓號 → 詞界」裡挑代價最小的切法。
/// 哪些是句號、逗號、語助詞，看講哪種語言（SpokenLanguage）。
enum CaptionBreaker {
    /// 停這麼久（秒），一行放得下也切開。
    static let longPause = 0.8
    /// 停這麼久，要切的話優先切這裡。
    static let shortPause = 0.25
    /// 沒有稿子時，停超過這麼久就當成一句話講完。
    static let sentencePause = 0.5
    /// 一行至少這麼寬，不然太零碎。
    private static let tinyWidth = 4.0
    /// 這個代價以下是停頓、逗號、中文間的空白；以上是詞界。
    private static let softCost = 3.0
    private static let wordCost = 5.0

    /// 一個字，以及它是第幾個會唸出來的音。標點、空白、符號沒有音。
    struct Glyph {
        let character: Character
        let key: Int?
    }

    struct Span {
        var start: Double
        var end: Double
    }

    struct Line {
        let text: String
        let glyphs: [Glyph]

        /// 這一行蓋到的音。一定連續，因為一行是連續的字。
        var keys: Range<Int>? {
            let all = glyphs.compactMap { $0.key }
            guard let first = all.first, let last = all.last else { return nil }
            return first..<(last + 1)
        }
    }

    // MARK: - 切句

    static func glyphs(of text: String, language: SpokenLanguage = .current) -> [Glyph] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if let cut = language.words {
            // 一個單字一個音，掛在單字的第一個字上，其他字母沒有音。
            let characters: [Character] = Array(normalized)
            var glyphs: [Glyph] = characters.map { Glyph(character: $0, key: nil) }
            for (key, word) in cut(characters).enumerated() {
                let place: Int = word.range.lowerBound
                glyphs[place] = Glyph(character: characters[place], key: key)
            }
            return glyphs
        }
        var result: [Glyph] = []
        var count = 0
        for character in normalized {
            if SpokenKeys.isSpoken(character) {
                result.append(Glyph(character: character, key: count))
                count += 1
            } else {
                result.append(Glyph(character: character, key: nil))
            }
        }
        return result
    }

    /// 照句號、問號、換行切。沒有字可以唸的（單獨一個符號）丟掉。
    static func sentences(_ glyphs: [Glyph], language: SpokenLanguage = .current) -> [[Glyph]] {
        if let ends = language.sentenceEnd { return sentences(glyphs, closers: language.closers, ends: ends) }
        let strongMarks: Set<Character> = language.sentenceMarks
        let closers: Set<Character> = language.closers
        var result: [[Glyph]] = []
        var current: [Glyph] = []
        func flush() {
            if current.contains(where: { $0.key != nil }) {
                result.append(current)
            }
            current = []
        }
        for (index, glyph) in glyphs.enumerated() {
            let character = glyph.character
            let previous: Character? = index > 0 ? glyphs[index - 1].character : nil
            let next: Character? = index + 1 < glyphs.count ? glyphs[index + 1].character : nil
            if strongMarks.contains(character) || isFullStop(character, previous: previous, next: next) {
                flush()
            } else if current.isEmpty, closers.contains(character), !result.isEmpty {
                // 「他說『好。』」的後引號跟著前一句走，不能跑到下一句開頭。
                result[result.count - 1].append(glyph)
            } else {
                current.append(glyph)
            }
        }
        flush()
        return result
    }

    /// 有空格的語言：句尾的標點留在句子裡，字幕要寫出來。
    private static func sentences(_ glyphs: [Glyph], closers: Set<Character>,
                                  ends: ([Character], Int) -> Bool) -> [[Glyph]] {
        let characters: [Character] = glyphs.map { $0.character }
        var result: [[Glyph]] = []
        var current: [Glyph] = []
        func flush() {
            if current.contains(where: { $0.key != nil }) { result.append(current) }
            current = []
        }
        for (index, glyph) in glyphs.enumerated() {
            if glyph.character.isNewline {
                flush()
            } else if ends(characters, index) {
                current.append(glyph)
                flush()
            } else if current.isEmpty {
                if glyph.character.isWhitespace { continue }
                // 「"Go."」的後引號跟著前一句走。前面是空白的是下一句的開引號。
                if closers.contains(glyph.character), index > 0, !characters[index - 1].isWhitespace, !result.isEmpty {
                    result[result.count - 1].append(glyph)
                } else {
                    current.append(glyph)
                }
            } else {
                current.append(glyph)
            }
        }
        flush()
        return result
    }

    /// 句子裡再照逗號頓號切成小段，回傳每一小段蓋到的音。對時用，不影響斷行。
    static func clauses(_ sentence: [Glyph], language: SpokenLanguage = .current) -> [Range<Int>] {
        let weakMarks: Set<Character> = language.pauseMarks
        var result: [Range<Int>] = []
        var first: Int?
        var last = 0
        for (index, glyph) in sentence.enumerated() {
            if let key = glyph.key {
                if first == nil { first = key }
                last = key
                continue
            }
            let previous: Character? = index > 0 ? sentence[index - 1].character : nil
            let next: Character? = index + 1 < sentence.count ? sentence[index + 1].character : nil
            if isWeak(glyph.character, previous: previous, next: next, marks: weakMarks), let lower = first {
                result.append(lower..<(last + 1))
                first = nil
            }
        }
        if let lower = first {
            result.append(lower..<(last + 1))
        }
        return result
    }

    /// 英文句點：前面是英文字母、後面不是接著的英數，才算一句話結束（3.5、domy.org 不算）。
    private static func isFullStop(_ character: Character, previous: Character?, next: Character?) -> Bool {
        guard character == ".", let previous, previous.isASCII, previous.isLetter else { return false }
        guard let next else { return true }
        return next.isWhitespace || !next.isASCII
    }

    /// 半形逗號冒號夾在英數中間（1,000、10:30、https:）不算停頓。
    private static func isWeak(_ character: Character, previous: Character?, next: Character?,
                               marks: Set<Character>) -> Bool {
        guard marks.contains(character) else { return false }
        guard character.isASCII, let previous, let next else { return true }
        let inside = previous.isASCII && !previous.isWhitespace && next.isASCII && !next.isWhitespace
        return !inside
    }

    // MARK: - 斷行

    private enum Joint {
        case none, space, weak
    }

    /// 不可以切開的一塊：一個詞、一個英文單字、一串數字，連同黏在旁邊的引號和語助詞。
    private struct Atom {
        var glyphs: [Glyph]
        var width: Double
        var after: Joint = .none

        var firstKey: Int? { glyphs.first(where: { $0.key != nil })?.key }
        var lastKey: Int? { glyphs.last(where: { $0.key != nil })?.key }
    }

    /// times 是每個音的時間，不知道的是 nil。forced 裡的音前面一定要換行。
    static func lines(_ sentence: [Glyph], maxChars: Int, times: [Span?], forced: Set<Int>,
                      language: SpokenLanguage = .current, boundaries: (String) -> Set<Int>) -> [Line] {
        let limit = Double(max(4, maxChars))
        let clinging: Set<Character> = language.clinging
        let atoms: [Atom] = language.spacesWords
            ? spacedAtoms(sentence, language: language)
            : self.atoms(sentence, limit: limit, language: language, boundaries: boundaries)
        guard !atoms.isEmpty else { return [] }
        let count = atoms.count

        var mustBreak = [Bool](repeating: false, count: count + 1)
        for (index, atom) in atoms.enumerated() where index > 0 {
            if let first = atom.firstKey, let last = atom.lastKey,
               forced.contains(where: { $0 >= first && $0 <= last }) {
                mustBreak[index] = true
            }
        }

        // 每個切點的代價。停頓最便宜，詞界最貴。
        var jointCost = [Double](repeating: 0, count: count + 1)
        if count > 1 {
            for index in 1..<count {
                jointCost[index] = mustBreak[index]
                    ? 0 : cost(between: atoms[index - 1], and: atoms[index], times: times, clinging: clinging,
                                    words: language.spacesWords ? language.clingingWords : nil)
            }
        }

        var best = [Double](repeating: .infinity, count: count + 1)
        var origin = [Int](repeating: 0, count: count + 1)
        best[0] = 0
        for end in 1...count {
            var width = 0.0
            var start = end - 1
            // 這一行裡面有沒有跨過停頓或逗號。
            var crosses = false
            while start >= 0 {
                let joined = start < end - 1
                if joined && mustBreak[start + 1] { break }
                if joined && jointCost[start + 1] <= softCost { crosses = true }
                width += atoms[start].width
                if joined && atoms[start].after != .none { width += 0.5 }
                if joined && width > limit { break }

                let slack = max(0, (limit - width) / limit)
                var total = best[start] + 10 + 4 * slack * slack + jointCost[end]
                let isWhole = start == 0 && end == count
                if !isWhole {
                    if width < tinyWidth { total += 8 }
                    // 跨過逗號又斷在詞中間（「答案很簡單 因為你｜沒有先決定」），寧可在逗號那裡就換行。
                    let cutsEnd = end < count && jointCost[end] >= wordCost
                    let cutsStart = start > 0 && jointCost[start] >= wordCost
                    if crosses && (cutsEnd || cutsStart) { total += 14 }
                    if let first = atoms[start].firstKey, let last = atoms[end - 1].lastKey,
                       let from = times[first], let to = times[last],
                       to.end - from.start < CaptionAligner.minimumDuration {
                        total += 8
                    }
                }
                if total < best[end] {
                    best[end] = total
                    origin[end] = start
                }
                start -= 1
            }
        }

        var cuts: [Range<Int>] = []
        var end = count
        while end > 0 {
            cuts.append(origin[end]..<end)
            end = origin[end]
        }
        return cuts.reversed().map { line(from: Array(atoms[$0])) }
    }

    private static func cost(between left: Atom, and right: Atom, times: [Span?],
                             clinging: Set<Character>, words: Set<String>?) -> Double {
        var gap = 0.0
        if let last = left.lastKey, let first = right.firstKey, let from = times[last], let to = times[first] {
            gap = to.start - from.end
        }
        if gap >= longPause { return -14 }
        if gap >= shortPause { return 0 }
        switch left.after {
        case .weak:
            return 2
        case .space:
            if let words { return words.contains(lastWord(of: left)) ? 9 : wordCost }
            let leftASCII = left.glyphs.last?.character.isASCII ?? false
            let rightASCII = right.glyphs.first?.character.isASCII ?? false
            return leftASCII && rightASCII ? wordCost : softCost
        case .none:
            guard let last = left.glyphs.last?.character else { return 6 }
            return clinging.contains(last) ? 9 : 6
        }
    }

    /// 最後一個單字，小寫、不含標點。
    private static func lastWord(of atom: Atom) -> String {
        let word: [Character] = atom.glyphs.map { $0.character }.reversed().prefix { !$0.isWhitespace }.reversed()
        let plain: String = String(word).lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return plain.trimmingCharacters(in: .punctuationCharacters)
    }

    /// 有空格的語言照空格切，標點黏著前一個單字。一個音蓋到兩個單字的（fifty percent）不切開。
    private static func spacedAtoms(_ sentence: [Glyph], language: SpokenLanguage) -> [Atom] {
        let characters: [Character] = sentence.map { $0.character }
        var result: [Atom] = []
        var index = 0
        while index < sentence.count {
            if characters[index].isWhitespace {
                index += 1
                continue
            }
            let start: Int = index
            while index < sentence.count, !characters[index].isWhitespace { index += 1 }
            let token: [Glyph] = Array(sentence[start..<index])
            let width: Double = token.reduce(0) { $0 + (EnglishSpeech.isWide($1.character) ? 1 : 0.5) }
            // 後面的引號不算，看它前面是不是逗號、句尾。
            var last: Int = index - 1
            while last > start, language.closers.contains(characters[last]) { last -= 1 }
            let pauses: Bool = language.pauseMarks.contains(characters[last])
                || (language.sentenceEnd?(characters, last) ?? false)
            let after: Joint = pauses ? .weak : .space
            let spoken: Glyph? = token.first { $0.key != nil || SpokenKeys.isSpoken($0.character) }
            let isLoose: Bool = spoken?.key == nil
            // 開頭只有符號的，和後面的字一塊。
            let isLeading: Bool = result.count == 1 && result[0].firstKey == nil
            if !result.isEmpty, isLoose || isLeading {
                result[result.count - 1].glyphs.append(Glyph(character: " ", key: nil))
                result[result.count - 1].glyphs.append(contentsOf: token)
                result[result.count - 1].width += width + 0.5
                result[result.count - 1].after = after
            } else {
                result.append(Atom(glyphs: token, width: width, after: after))
            }
        }
        return result
    }

    private static func line(from atoms: [Atom]) -> Line {
        var glyphs: [Glyph] = []
        for (index, atom) in atoms.enumerated() {
            glyphs.append(contentsOf: atom.glyphs)
            if index + 1 < atoms.count, atom.after != .none {
                glyphs.append(Glyph(character: " ", key: nil))
            }
        }
        return Line(text: text(of: glyphs), glyphs: glyphs)
    }

    private static func text(of glyphs: [Glyph]) -> String {
        String(glyphs.map { $0.character })
    }

    private static func atoms(_ sentence: [Glyph], limit: Double, language: SpokenLanguage,
                              boundaries: (String) -> Set<Int>) -> [Atom] {
        let weakMarks: Set<Character> = language.pauseMarks
        let closers: Set<Character> = language.closers
        let openers: Set<Character> = language.openers
        let particles: Set<Character> = language.particles
        let cuts = boundaries(text(of: sentence))
        var result: [Atom] = []
        for (index, glyph) in sentence.enumerated() {
            let character = glyph.character
            let previous: Character? = index > 0 ? sentence[index - 1].character : nil
            let next: Character? = index + 1 < sentence.count ? sentence[index + 1].character : nil
            let tail = result.count - 1
            if character.isWhitespace {
                if tail >= 0, result[tail].after == .none { result[tail].after = .space }
                continue
            }
            if isWeak(character, previous: previous, next: next, marks: weakMarks) {
                if tail >= 0 { result[tail].after = .weak }
                continue
            }
            let width = SubtitleLines.width(of: String(character))
            guard tail >= 0 else {
                result.append(Atom(glyphs: [glyph], width: width))
                continue
            }
            let isCloser = closers.contains(character)
            if result[tail].after == .space, particles.contains(character), cuts.contains(index + 1) {
                // 「ChatGPT 的」中間有空白，語助詞還是跟著前面走。
                result[tail].glyphs.append(Glyph(character: " ", key: nil))
                result[tail].glyphs.append(glyph)
                result[tail].width += width + 0.5
                result[tail].after = .none
                continue
            }
            if result[tail].after != .none, !isCloser {
                result.append(Atom(glyphs: [glyph], width: width))
                continue
            }
            let glued = isCloser || isGlued(character, after: previous, at: index, cuts: cuts,
                                            openers: openers, particles: particles)
            let bothASCII = character.isASCII && (previous?.isASCII ?? false)
            // 詞界給得太長（斷詞失靈），超過一行就硬切；英數不切。
            let overflow = result[tail].width + width > limit && !bothASCII && !isCloser
            if overflow || (cuts.contains(index) && !glued) {
                result.append(Atom(glyphs: [glyph], width: width))
            } else {
                result[tail].glyphs.append(glyph)
                result[tail].width += width
            }
        }
        return result
    }

    /// 這個字要黏著前一個字，不可以當一行的開頭。
    private static func isGlued(_ character: Character, after previous: Character?, at index: Int,
                                cuts: Set<Int>, openers: Set<Character>, particles: Set<Character>) -> Bool {
        guard let previous else { return false }
        if previous.isASCII && character.isASCII { return true }
        if openers.contains(previous) { return true }
        // 「100 元」「3 天」的數字跟著單位走。
        if previous.isASCII && previous.isNumber && character.isLetter { return true }
        // 「了解」「的確」開頭也是這些字，要整個詞就是那一個字才算語助詞。
        return particles.contains(character) && cuts.contains(index + 1)
    }

    static func isParticle(_ character: Character, language: SpokenLanguage = .current) -> Bool {
        language.particles.contains(character)
    }

    // MARK: - 詞界

    /// 斷詞器建一次重複用。它不能同時給兩條執行緒用，用鎖輪流。
    private static let tokenizer = NLTokenizer(unit: .word)
    private static let tokenizerLock = NSLock()

    /// 系統斷詞。回傳可以切的位置（第幾個字之前），頭尾也算。
    static func wordBoundaries(_ text: String) -> Set<Int> {
        wordBoundaries(text, language: .current)
    }

    static func wordBoundaries(_ text: String, language: SpokenLanguage) -> Set<Int> {
        tokenizerLock.withLock {
            cutPoints(of: text, using: tokenizer, language: language.tokenizerLanguage)
        }
    }

    /// 每次都先換字再設語言，和每次新建一個的設定順序一樣。
    private static func cutPoints(of text: String, using tokenizer: NLTokenizer, language: NLLanguage) -> Set<Int> {
        tokenizer.string = text
        tokenizer.setLanguage(language)
        var cuts: Set<Int> = [0, text.count]
        var cursor = text.startIndex
        var offset = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            offset += text.distance(from: cursor, to: range.lowerBound)
            cuts.insert(offset)
            offset += text.distance(from: range.lowerBound, to: range.upperBound)
            cuts.insert(offset)
            cursor = range.upperBound
            return true
        }
        return cuts
    }
}
