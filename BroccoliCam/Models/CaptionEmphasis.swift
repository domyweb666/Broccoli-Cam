import Foundation
import NaturalLanguage

/// 重點字放大：每句字幕挑一個詞，畫的時候放大、換顏色。這裡只管挑哪個詞，畫在 CaptionRenderer。
///
/// 每句最多一個，照這個順序挑：
/// 1. 數字與數量詞：「3 個」「50%」「第一」「兩個小時」「百分之三十」「八成」。
///    單獨一個「一」加量詞（一個、一次、一點）太常見，不算；只有「一個小時」「一個禮拜」「一個月」「一年」這種時間長度才算。
/// 2. 重複出現的詞：稿子裡出現兩次以上，或整份字幕裡出現兩次以上。斷詞用系統的 NLTokenizer，
///    兩個字以上、全是文字（沒有數字標點）、不是虛詞代名詞口頭禪（stopWords）。系統認得出詞性時，只留名詞。
///    一句裡有好幾個，挑出現最多次的，一樣多挑長的，再一樣挑前面的。
/// 3. 都沒有就不放大。挑到的詞就是整句（例如整句只有「時間」）也不放大，放大整句沒意義。
///
/// 數字怎麼認、哪些詞不放大，看講哪種語言（SpokenLanguage）。上面寫的是台灣國語的規則。
/// 除了斷詞和詞性用系統的，其他都是純函式。單元測試在 BroccoliCamTests/CaptionEmphasisTests.swift。
enum CaptionEmphasis {
    /// 放大的字是一般字的幾倍高。
    static let scale: Double = 1.3

    // MARK: - 數字

    /// 這句裡的數字與數量詞，照出現的順序。怎麼認看講哪種語言。
    static func numberWords(in text: String, language: SpokenLanguage = .current) -> [String] {
        language.numberWords(text)
    }

    /// 第一個數字或數量詞。沒有是 nil。
    static func numberWord(in text: String, language: SpokenLanguage = .current) -> String? {
        numberWords(in: text, language: language).first
    }

    // MARK: - 台灣國語的數字

    // i18n-off: 找中文數字用的規則，不是畫面上的字

    /// 時間長度，「一」也可以接。
    private static let spanUnits = "(?:個)?(?:小時|鐘頭|禮拜|星期|月)|年"
    /// 其他時間單位和量詞。
    private static let otherUnits = "分鐘|秒鐘|秒|天|週|周|倍|成|個|次|歲|塊|元|萬|千|百|億|人|件|本|步|招|種|點|名|位|條|張|支|句|頁|篇|集|公斤|公里|%|％"
    private static let chineseDigits = "零一二兩三四五六七八九十百千萬億幾"

    private static let patterns: [NSRegularExpression] = {
        let units = "(?:\(spanUnits)|\(otherUnits))"
        let sources: [String] = [
            // 阿拉伯數字：3、3.5、2024，可以接單位，中間可以空一格（「3 個」）。
            "[0-9０-９]+(?:[.．][0-9０-９]+)?(?:\\s?\(units))?",
            // 第一、第 3 名。
            "第\\s?(?:[0-9０-９]+\\s?|[\(chineseDigits)]+)(?:\(units))?",
            // 百分之三十。
            "百分之[\(chineseDigits)]+",
            // 中文數字一定要接單位，不然「一些」「萬一」「十分」都會被抓。
            "[\(chineseDigits)]+\(units)"
        ]
        return sources.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    private static let spanOnly: NSRegularExpression? = try? NSRegularExpression(pattern: "^一(?:\(spanUnits))$")

    /// 同一個位置有好幾種寫法時留最長的。
    static func mandarinNumberWords(in text: String) -> [String] {
        let string = text as NSString
        let whole = NSRange(location: 0, length: string.length)
        var found: [NSRange] = []
        for pattern in patterns {
            for match in pattern.matches(in: text, range: whole) where match.range.length > 0 {
                found.append(match.range)
            }
        }
        found.sort { $0.location != $1.location ? $0.location < $1.location : $0.length > $1.length }
        var words: [String] = []
        var end = 0
        for range in found where range.location >= end {
            let word: String = string.substring(with: range).trimmingCharacters(in: .whitespaces)
            guard isCountedNumber(word) else { continue }
            words.append(word)
            end = NSMaxRange(range)
        }
        return words
    }

    /// 「一個」「一次」「幾個」這種太常見的不算；「一個小時」「一年」算。
    private static func isCountedNumber(_ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        if word.first == "第" || word.hasPrefix("百分之") { return true }
        if word.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) { return true }
        let numeral = String(word.prefix { chineseDigits.contains($0) })
        if numeral.allSatisfy({ $0 == "幾" }) { return false }
        if numeral == "一" {
            let whole = NSRange(location: 0, length: (word as NSString).length)
            return spanOnly?.firstMatch(in: word, range: whole) != nil
        }
        return true
    }

    // i18n-on

    // MARK: - 斷詞

    /// 這個詞可以拿來放大嗎（不管有沒有重複）。純函式。
    static func isContentWord(_ word: String, language: SpokenLanguage = .current) -> Bool {
        guard word.count >= 2 else { return false }
        guard word.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) else { return false }
        if word.unicodeScalars.allSatisfy(\.isASCII) {
            return word.count >= 3 && !language.stopWords.contains(word.lowercased())
        }
        if language.stopWords.contains(word) { return false }
        if let first = word.first, language.skippedStarts.contains(first) { return false }
        if word.count == 2, let last = word.last, language.skippedEnds.contains(last) { return false }
        // 數字已經在第一優先處理過，這裡不重複算（「兩個」「八成」）。
        if numberWord(in: word, language: language) == word { return false }
        return true
    }

    /// 斷詞器和詞性標記器各建一次重複用。不能同時給兩條執行緒用，用鎖輪流。
    private static let tokenizer = NLTokenizer(unit: .word)
    private static let tagger = NLTagger(tagSchemes: [.lexicalClass])
    private static let toolLock = NSLock()
    /// 系統認得出這種語言的詞性才用；認不出就只靠 stopWords。每種語言查一次，只在 toolLock 裡碰。
    private static var knownClasses: [NLLanguage: Bool] = [:]
    private static func knowsClasses(_ language: NLLanguage) -> Bool {
        if let known = knownClasses[language] { return known }
        let isKnown: Bool = NLTagger.availableTagSchemes(for: .word, language: language).contains(.lexicalClass)
        knownClasses[language] = isKnown
        return isKnown
    }
    /// 系統說是這些詞性的不放大。
    private static let skippedClasses: Set<NLTag> = [
        .verb, .adverb, .pronoun, .determiner, .particle, .preposition, .conjunction, .interjection,
        .classifier, .number, .adjective, .idiom
    ]

    /// 一句裡可以放大的詞，照出現的順序，會重複。
    static func words(in text: String, language: SpokenLanguage = .current) -> [String] {
        guard language.picksEmphasis else { return [] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return toolLock.withLock {
            let code: NLLanguage = language.tokenizerLanguage
            tokenizer.string = trimmed
            tokenizer.setLanguage(code)
            var ranges: [Range<String.Index>] = []
            tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
                ranges.append(range)
                return true
            }
            var skipped: Set<Int> = []
            if knowsClasses(code) {
                tagger.string = trimmed
                tagger.setLanguage(code, range: trimmed.startIndex..<trimmed.endIndex)
                for (index, range) in ranges.enumerated() {
                    let (tag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass)
                    if let tag, skippedClasses.contains(tag) { skipped.insert(index) }
                }
            }
            return ranges.enumerated().compactMap { index, range in
                guard !skipped.contains(index) else { return nil }
                let word = String(trimmed[range]).trimmingCharacters(in: .whitespaces)
                return isContentWord(word, language: language) ? word : nil
            }
        }
    }

    // MARK: - 重複的詞

    /// 算次數用的寫法：英文句首大寫的和小寫的是同一個字。
    private static func counted(_ word: String, _ language: SpokenLanguage) -> String {
        language.usesWords ? word.lowercased() : word
    }

    /// 句子裡這個詞在哪。英文要整個單字，art 不能對到 start；其他語言照字找。
    static func range(of pick: String, in text: String, language: SpokenLanguage = .current) -> Range<String.Index>? {
        guard language.usesWords else { return text.range(of: pick) }
        guard let first = pick.first, let last = pick.last else { return nil }
        var from: String.Index = text.startIndex
        while let found = text.range(of: pick, range: from..<text.endIndex) {
            let touchesLeft: Bool = found.lowerBound > text.startIndex && SpokenKeys.isSpoken(first)
                && SpokenKeys.isSpoken(text[text.index(before: found.lowerBound)])
            let touchesRight: Bool = found.upperBound < text.endIndex && SpokenKeys.isSpoken(last)
                && SpokenKeys.isSpoken(text[found.upperBound])
            if !touchesLeft, !touchesRight { return found }
            from = found.upperBound
        }
        return nil
    }

    /// 重複出現的詞和次數：稿子裡兩次以上、或字幕裡兩次以上（取多的那邊）。
    /// 稿子和字幕分開數：字幕多半就是照稿子唸的，合在一起數每個詞都會變成重複。
    static func keywords(script: String, captions: [String], language: SpokenLanguage = .current) -> [String: Int] {
        let key: String = language.id + "\u{0}" + script + "\u{1}" + captions.joined(separator: "\u{2}")
        if let kept = cacheLock.withLock({ cached?.key == key ? cached?.value : nil }) { return kept }
        var fromScript: [String: Int] = [:]
        for line in script.components(separatedBy: .newlines) {
            for word in words(in: line, language: language) { fromScript[counted(word, language), default: 0] += 1 }
        }
        var fromCaptions: [String: Int] = [:]
        for caption in captions {
            for word in words(in: caption, language: language) { fromCaptions[counted(word, language), default: 0] += 1 }
        }
        var result: [String: Int] = [:]
        for (word, count) in fromScript where count >= 2 { result[word] = count }
        for (word, count) in fromCaptions where count >= 2 { result[word] = max(result[word] ?? 0, count) }
        cacheLock.withLock { cached = (key, result) }
        return result
    }

    /// 同一份稿子和字幕，校對頁每改一下就會再問一次，留最近一份。
    private static var cached: (key: String, value: [String: Int])?
    private static let cacheLock = NSLock()

    // MARK: - 每一句

    /// 自動挑：數字優先，再來是重複的詞，都沒有回 nil。
    static func autoPick(in text: String, keywords: [String: Int],
                         language: SpokenLanguage = .current) -> String? {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !whole.isEmpty else { return nil }
        if let number = numberWord(in: whole, language: language), number != whole { return number }
        var best: (word: String, count: Int, order: Int)?
        for (order, word) in words(in: whole, language: language).enumerated() {
            guard let count = keywords[counted(word, language)], word != whole else { continue }
            if let current = best {
                let better: Bool = count > current.count
                    || (count == current.count && word.count > current.word.count)
                if !better { continue }
            }
            best = (word, count, order)
        }
        return best?.word
    }

    /// 這句真的要放大哪個詞。pick 是使用者選的：nil 自動挑、空字串不放大；選的詞已經不在句子裡（改過字）就回到自動挑。
    static func resolve(text: String, pick: String?, keywords: [String: Int],
                        language: SpokenLanguage = .current) -> String? {
        if let pick {
            if pick.isEmpty { return nil }
            let isThere: Bool = language.usesWords
                ? range(of: pick, in: text, language: language) != nil : text.contains(pick)
            if isThere { return pick }
        }
        return autoPick(in: text, keywords: keywords, language: language)
    }

    /// 校對頁給人選的詞：數字在前，再來是句子裡可以放大的詞，不重複，最多 8 個。
    static func choices(in text: String, language: SpokenLanguage = .current) -> [String] {
        var list: [String] = []
        for word in numberWords(in: text, language: language) + words(in: text, language: language)
        where !list.contains(word) {
            list.append(word)
            if list.count == 8 { break }
        }
        return list
    }
}

extension CaptionProject {
    /// 整個專案重複出現的詞。用全部沒藏起來的句子和稿子算，不管是哪一條路要畫，挑出來的都一樣。
    var emphasisKeywords: [String: Int] { emphasisKeywords(spokenLanguage) }

    private func emphasisKeywords(_ language: SpokenLanguage) -> [String: Int] {
        CaptionEmphasis.keywords(script: script, captions: lines.filter { !$0.isHidden }.map(\.text), language: language)
    }

    /// 這句要放大的詞。樣式關掉、或這句沒有可以放大的，回 nil。
    func emphasisWord(of line: CaptionLine, keywords: [String: Int]? = nil) -> String? {
        emphasisWord(of: line, keywords: keywords, language: spokenLanguage)
    }

    private func emphasisWord(of line: CaptionLine, keywords: [String: Int]?, language: SpokenLanguage) -> String? {
        guard style.emphasize else { return nil }
        return CaptionEmphasis.resolve(text: line.text, pick: line.emphasis,
                                       keywords: keywords ?? emphasisKeywords(language), language: language)
    }

    /// 要交給畫字幕那條路的句子：每句的 emphasis 換成真的要放大的詞（沒有就是空字串）。
    /// 校對頁的預覽、完成頁的預覽、匯出都從這裡拿，三邊放大的字才一樣。
    func withEmphasis(_ lines: [CaptionLine]) -> [CaptionLine] {
        let language: SpokenLanguage = spokenLanguage
        let keywords: [String: Int] = style.emphasize ? emphasisKeywords(language) : [:]
        return lines.map { line in
            var stamped = line
            stamped.emphasis = emphasisWord(of: line, keywords: keywords, language: language) ?? ""
            return stamped
        }
    }
}
