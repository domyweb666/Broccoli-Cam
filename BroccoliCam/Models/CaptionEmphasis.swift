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
/// 除了斷詞和詞性用系統的，其他都是純函式。單元測試在 BroccoliCamTests/CaptionEmphasisTests.swift。
enum CaptionEmphasis {
    /// 放大的字是一般字的幾倍高。
    static let scale: Double = 1.3

    // MARK: - 數字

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

    /// 這句裡的數字與數量詞，照出現的順序。同一個位置有好幾種寫法時留最長的。
    static func numberWords(in text: String) -> [String] {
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

    /// 第一個數字或數量詞。沒有是 nil。
    static func numberWord(in text: String) -> String? {
        numberWords(in: text).first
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

    // MARK: - 斷詞

    /// 虛詞、代名詞、連接詞、口頭禪，還有太泛的詞。這些就算重複也不放大。
    static let stopWords: Set<String> = [
        // 代名詞
        "我們", "你們", "他們", "她們", "它們", "咱們", "大家", "自己", "別人", "人家", "您好",
        "什麼", "怎麼", "為什麼", "怎樣", "如何", "哪裡", "哪個", "哪些", "誰的",
        "這個", "那個", "這些", "那些", "這樣", "那樣", "這裡", "那裡", "這邊", "那邊", "這麼", "那麼",
        "這種", "那種", "這次", "那次", "這時", "那時", "此外",
        // 連接詞、副詞
        "然後", "所以", "因為", "但是", "可是", "不過", "而且", "或是", "或者", "還是", "如果", "雖然", "即使",
        "不管", "只要", "只有", "就是", "只是", "還有", "其實", "真的", "當然", "應該", "可能", "可以", "能夠",
        "需要", "一定", "已經", "一直", "一下", "一點", "一些", "一樣", "一起", "一般", "非常", "比較", "特別",
        "有點", "超級", "根本", "完全", "其他", "另外", "所有", "每個", "每次", "有些", "有的", "也是", "都是",
        "就會", "就要", "還要", "還會", "才會", "不會", "不是", "不要", "不能", "不用", "沒有", "有沒有",
        "是不是", "對不對", "好不好", "要不要", "會不會", "然而", "於是", "接著", "首先", "最後", "終於",
        "剛剛", "剛才", "馬上", "立刻", "常常", "總是", "通常", "其中", "之後", "之前", "以後", "以前", "後來",
        "時候", "現在", "今天", "昨天", "明天", "今年", "最近",
        // 常見動詞
        "覺得", "知道", "認為", "發現", "看到", "想要", "喜歡", "開始", "變成", "變得", "告訴", "希望", "記得",
        "讓我", "跟你", "給你", "幫你", "我想", "想說", "來說", "來看", "一起來",
        // 口頭禪
        "就是說", "然後呢", "你知道", "老實說", "基本上", "反正", "總之", "結果", "說真的", "講真的", "怎麼說",
        "對啊", "好的", "好啦", "謝謝", "大家好", "哈囉", "欸欸", "嗯嗯", "那個那個", "怎麼講",
        // 太泛的名詞
        "東西", "事情", "部分", "方面", "情況", "樣子", "地方", "感覺", "意思", "問題"
    ]

    /// 英文的虛詞。英文詞要三個字母以上才算，這裡只列三個字母以上的。
    private static let englishStopWords: Set<String> = [
        "the", "and", "but", "for", "you", "your", "are", "was", "this", "that", "with", "have", "not",
        "can", "just", "like", "okay", "yeah"
    ]

    /// 兩個字的詞最後一個字是這些，多半是語助詞（「好了」「對啊」）。
    private static let particleEnds: Set<Character> = ["了", "嗎", "呢", "吧", "啊", "呀", "喔", "哦", "嘛", "啦", "囉"]
    /// 開頭是指示代名詞的（「這本」「那邊」「哪次」）。
    private static let pointerStarts: Set<Character> = ["這", "那", "哪", "我", "你", "妳", "他", "她", "它"]

    /// 這個詞可以拿來放大嗎（不管有沒有重複）。純函式。
    static func isContentWord(_ word: String) -> Bool {
        guard word.count >= 2 else { return false }
        guard word.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) else { return false }
        if word.unicodeScalars.allSatisfy(\.isASCII) {
            return word.count >= 3 && !englishStopWords.contains(word.lowercased())
        }
        if stopWords.contains(word) { return false }
        if let first = word.first, pointerStarts.contains(first) { return false }
        if word.count == 2, let last = word.last, particleEnds.contains(last) { return false }
        // 數字已經在第一優先處理過，這裡不重複算（「兩個」「八成」）。
        if numberWord(in: word) == word { return false }
        return true
    }

    /// 斷詞器和詞性標記器各建一次重複用。不能同時給兩條執行緒用，用鎖輪流。
    private static let tokenizer = NLTokenizer(unit: .word)
    private static let tagger = NLTagger(tagSchemes: [.lexicalClass])
    private static let toolLock = NSLock()
    /// 系統認得出中文詞性才用；認不出就只靠 stopWords。
    private static let knowsChineseClasses: Bool =
        NLTagger.availableTagSchemes(for: .word, language: .traditionalChinese).contains(.lexicalClass)
    /// 系統說是這些詞性的不放大。
    private static let skippedClasses: Set<NLTag> = [
        .verb, .adverb, .pronoun, .determiner, .particle, .preposition, .conjunction, .interjection,
        .classifier, .number, .adjective, .idiom
    ]

    /// 一句裡可以放大的詞，照出現的順序，會重複。
    static func words(in text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return toolLock.withLock {
            tokenizer.string = trimmed
            tokenizer.setLanguage(.traditionalChinese)
            var ranges: [Range<String.Index>] = []
            tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
                ranges.append(range)
                return true
            }
            var skipped: Set<Int> = []
            if knowsChineseClasses {
                tagger.string = trimmed
                tagger.setLanguage(.traditionalChinese, range: trimmed.startIndex..<trimmed.endIndex)
                for (index, range) in ranges.enumerated() {
                    let (tag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass)
                    if let tag, skippedClasses.contains(tag) { skipped.insert(index) }
                }
            }
            return ranges.enumerated().compactMap { index, range in
                guard !skipped.contains(index) else { return nil }
                let word = String(trimmed[range]).trimmingCharacters(in: .whitespaces)
                return isContentWord(word) ? word : nil
            }
        }
    }

    // MARK: - 重複的詞

    /// 重複出現的詞和次數：稿子裡兩次以上、或字幕裡兩次以上（取多的那邊）。
    /// 稿子和字幕分開數：字幕多半就是照稿子唸的，合在一起數每個詞都會變成重複。
    static func keywords(script: String, captions: [String]) -> [String: Int] {
        let key: String = script + "\u{1}" + captions.joined(separator: "\u{2}")
        if let kept = cacheLock.withLock({ cached?.key == key ? cached?.value : nil }) { return kept }
        var fromScript: [String: Int] = [:]
        for line in script.components(separatedBy: .newlines) {
            for word in words(in: line) { fromScript[word, default: 0] += 1 }
        }
        var fromCaptions: [String: Int] = [:]
        for caption in captions {
            for word in words(in: caption) { fromCaptions[word, default: 0] += 1 }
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
    static func autoPick(in text: String, keywords: [String: Int]) -> String? {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !whole.isEmpty else { return nil }
        if let number = numberWord(in: whole), number != whole { return number }
        var best: (word: String, count: Int, order: Int)?
        for (order, word) in words(in: whole).enumerated() {
            guard let count = keywords[word], word != whole else { continue }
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
    static func resolve(text: String, pick: String?, keywords: [String: Int]) -> String? {
        if let pick {
            if pick.isEmpty { return nil }
            if text.contains(pick) { return pick }
        }
        return autoPick(in: text, keywords: keywords)
    }

    /// 校對頁給人選的詞：數字在前，再來是句子裡可以放大的詞，不重複，最多 8 個。
    static func choices(in text: String) -> [String] {
        var list: [String] = []
        for word in numberWords(in: text) + words(in: text) where !list.contains(word) {
            list.append(word)
            if list.count == 8 { break }
        }
        return list
    }
}

extension CaptionProject {
    /// 整個專案重複出現的詞。用全部沒藏起來的句子和稿子算，不管是哪一條路要畫，挑出來的都一樣。
    var emphasisKeywords: [String: Int] {
        CaptionEmphasis.keywords(script: script, captions: lines.filter { !$0.isHidden }.map(\.text))
    }

    /// 這句要放大的詞。樣式關掉、或這句沒有可以放大的，回 nil。
    func emphasisWord(of line: CaptionLine, keywords: [String: Int]? = nil) -> String? {
        guard style.emphasize else { return nil }
        return CaptionEmphasis.resolve(text: line.text, pick: line.emphasis, keywords: keywords ?? emphasisKeywords)
    }

    /// 要交給畫字幕那條路的句子：每句的 emphasis 換成真的要放大的詞（沒有就是空字串）。
    /// 校對頁的預覽、完成頁的預覽、匯出都從這裡拿，三邊放大的字才一樣。
    func withEmphasis(_ lines: [CaptionLine]) -> [CaptionLine] {
        let keywords: [String: Int] = style.emphasize ? emphasisKeywords : [:]
        return lines.map { line in
            var stamped = line
            stamped.emphasis = emphasisWord(of: line, keywords: keywords) ?? ""
            return stamped
        }
    }
}
