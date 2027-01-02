import Foundation

/// 英文口播的規則：怎麼切成一個一個唸出來的單字、哪裡算一句講完、哪些字聽起來一樣。SpokenLanguage.english 從這裡拿。
///
/// 比對的單位是單字，不是字母：字母只有 26 種，亂對上的機會太高。
/// 寫法不同、唸起來一樣的併成同一個單位，兩邊才對得上：
/// - 數字片語寫成阿拉伯數字：fifty percent 是 50%、twenty twenty-six 是 2026、first 是 1st、twenty dollars 是 $20。
/// - 兩個字的縮寫：do not 是 don't、it is 是 it's、cannot 是 can't。
// i18n-off: 拿來比對的英文詞，不是畫面上的字
enum EnglishSpeech {
    /// 這一段話裡的單字，照出現的順序，不會重疊。標點、空白不在裡面。
    static func words(in text: [Character]) -> [SpokenWord] {
        let tokens: [Token] = split(text)
        var result: [SpokenWord] = []
        var index: Int = 0
        while index < tokens.count {
            let start: Int = tokens[index].range.lowerBound
            if let number = readNumber(tokens, from: index) {
                let last: Int = number.end - 1
                result.append(SpokenWord(range: start..<tokens[last].range.upperBound, value: number.value,
                                         isNumber: standsAlone(tokens, index, last)))
                index = number.end
                continue
            }
            let word: String = tokens[index].text
            if index + 1 < tokens.count,
               let pair = contraction(word, tokens[index + 1].text, link: tokens[index + 1].link) {
                result.append(SpokenWord(range: start..<tokens[index + 1].range.upperBound, value: pair,
                                         isNumber: false))
                index += 2
                continue
            }
            result.append(SpokenWord(range: tokens[index].range, value: sameWords[word] ?? word, isNumber: false))
            index += 1
        }
        return result
    }

    // MARK: - 先切成小塊

    /// 和前一塊之間隔著什麼。
    private enum Link {
        /// 標點、換行，或是第一塊。
        case apart
        case space
        case hyphen
        /// 緊連著（3D、10am）。
        case glued
    }

    private struct Token {
        let range: Range<Int>
        /// 小寫、沒有重音符號，彎引號換成直的。
        let text: String
        let link: Link
        /// 用阿拉伯數字寫的才有。
        var figure: Figure?

        /// 一個數字片語裡的下一個字：中間只能是空白或連字號。
        var isNext: Bool { link == .space || link == .hyphen }
    }

    private struct Figure {
        var value: Decimal
        var money: String?
        var isPercent = false
        var isOrdinal = false
        /// 10:30。
        var isTime = false
    }

    private static func split(_ text: [Character]) -> [Token] {
        var result: [Token] = []
        var end: Int = 0
        var index: Int = 0
        while index < text.count {
            let character: Character = text[index]
            let next: Character? = index + 1 < text.count ? text[index + 1] : nil
            let leads: Bool = (moneyMarks.contains(character) || character == "#") && (next.map(isDigit) ?? false)
            guard leads || SpokenKeys.isSpoken(character) else {
                index += 1
                continue
            }
            let link: Link = result.isEmpty ? .apart : gapLink(text[end..<index])
            if leads || isDigit(character) {
                let read = readFigure(text, from: index)
                let digits: String = String(text[index..<read.end]).lowercased()
                result.append(Token(range: index..<read.end, text: digits, link: link, figure: read.figure))
                end = read.end
            } else {
                end = letters(text, from: index)
                result.append(Token(range: index..<end, text: plain(text[index..<end]), link: link))
            }
            index = end
        }
        return result
    }

    private static func gapLink(_ gap: ArraySlice<Character>) -> Link {
        if gap.isEmpty { return .glued }
        if gap.count == 1, let only = gap.first, hyphens.contains(only) { return .hyphen }
        return gap.allSatisfy({ $0.isWhitespace && !$0.isNewline }) ? .space : .apart
    }

    /// 從 start 開始的一個單字到哪裡。a.m.、U.S. 這種一個字母一個點的算一個；中日韓的字一個字一個。
    private static func letters(_ text: [Character], from start: Int) -> Int {
        func isLetter(_ index: Int) -> Bool {
            index < text.count && !isDigit(text[index]) && !isWide(text[index]) && SpokenKeys.isSpoken(text[index])
        }
        guard isLetter(start) else { return start + 1 }
        var end: Int = start + 1
        while isLetter(end) || (end < text.count && apostrophes.contains(text[end]) && isLetter(end + 1)) { end += 1 }
        if end == start + 1 {
            while end < text.count, text[end] == ".", isLetter(end + 1), !isLetter(end + 2) { end += 2 }
        }
        return end
    }

    private static func plain(_ word: ArraySlice<Character>) -> String {
        var result = ""
        for character in word where character != "." {
            result.append(apostrophes.contains(character) ? "'" : character)
        }
        return result.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    /// 用阿拉伯數字寫的：1,000、3.5、10:30、$20、50%、1st、5k。
    private static func readFigure(_ text: [Character], from start: Int) -> (figure: Figure, end: Int) {
        func digits(from index: Int) -> Int {
            var count: Int = 0
            while index + count < text.count, isDigit(text[index + count]) { count += 1 }
            return count
        }
        func isLetter(_ index: Int) -> Bool { index < text.count && text[index].isLetter }
        var end: Int = start
        var money: String?
        if !isDigit(text[start]) {
            if text[start] != "#" { money = String(text[start]) }
            end += 1
        }
        var whole = ""
        var fraction = ""
        var figure = Figure(value: 0, money: money)
        let size: Int = digits(from: end)
        whole += String(text[end..<(end + size)])
        end += size
        while end < text.count, text[end] == ",", digits(from: end + 1) == 3 {
            whole += String(text[(end + 1)..<(end + 4)])
            end += 4
        }
        if end < text.count, text[end] == ".", digits(from: end + 1) > 0 {
            let count: Int = digits(from: end + 1)
            fraction = String(text[(end + 1)..<(end + 1 + count)])
            end += 1 + count
        } else if end < text.count, text[end] == ":", whole.count <= 2, digits(from: end + 1) == 2 {
            // 10:00 唸 ten，10:30 唸 ten thirty。
            let minutes: String = String(text[(end + 1)..<(end + 3)])
            if minutes != "00" { whole += minutes }
            figure.isTime = true
            end += 3
        }
        figure.value = Decimal(string: fraction.isEmpty ? whole : whole + "." + fraction) ?? 0
        guard !figure.isTime, end < text.count else { return (figure, end) }
        if text[end] == "%" {
            figure.isPercent = true
            return (figure, end + 1)
        }
        if end + 1 < text.count, !isLetter(end + 2),
           ["st", "nd", "rd", "th"].contains(String(text[end..<(end + 2)]).lowercased()) {
            figure.isOrdinal = true
            return (figure, end + 2)
        }
        if !isLetter(end + 1), let scale = shortScale(text[end], isMoney: money != nil) {
            figure.value *= scale
            return (figure, end + 1)
        }
        return (figure, end)
    }

    /// 5k、$2M。小寫的 m 可能是公尺、分鐘，前面有錢的符號才算百萬。
    private static func shortScale(_ character: Character, isMoney: Bool) -> Decimal? {
        switch character {
        case "k", "K": return 1_000
        case "M": return 1_000_000
        case "m": return isMoney ? 1_000_000 : nil
        case "B": return 1_000_000_000
        case "b": return isMoney ? 1_000_000_000 : nil
        default: return nil
        }
    }

    // MARK: - 數字片語

    private enum Step {
        case none, unit, teen, ten, hundred, scale, figures
    }

    private struct Amount {
        var value: Decimal
        var end: Int
        var isOrdinal = false
        /// 只有一組兩位以內的字（twenty、five），後面可以再接一組：twenty twenty-six。
        var isShort = false
    }

    /// 從第 start 塊開始的數字片語。end 是用到第幾塊的前面。不是數字回 nil。
    private static func readNumber(_ tokens: [Token], from start: Int) -> (value: String, end: Int)? {
        let figure: Figure? = tokens[start].figure
        guard var amount = readAmount(tokens, from: start) else { return nil }
        if amount.isShort { amount = doubled(tokens, amount) }
        if !amount.isOrdinal { amount = decimal(tokens, amount) }

        var money: String? = figure?.money
        var isPercent: Bool = figure?.isPercent ?? false
        func next(_ offset: Int = 0) -> String? {
            let index: Int = amount.end + offset
            return index < tokens.count && tokens[index].isNext && tokens[index].figure == nil ? tokens[index].text : nil
        }
        if !amount.isOrdinal, !isPercent, let word = next() {
            if word == "percent" {
                isPercent = true
                amount.end += 1
            } else if word == "per", next(1) == "cent" {
                isPercent = true
                amount.end += 2
            } else if let mark = moneyWords[word] {
                money = mark
                amount.end += 1
                // three dollars and ninety-nine cents
                let from: Int = next() == "and" ? amount.end + 1 : amount.end
                if from < tokens.count, tokens[from].isNext, let cents = readAmount(tokens, from: from),
                   !cents.isOrdinal, cents.value < 100, cents.end < tokens.count, tokens[cents.end].isNext,
                   tokens[cents.end].text == "cents" || tokens[cents.end].text == "cent" {
                    amount.value += cents.value / 100
                    amount.end = cents.end + 1
                }
            }
        }
        var written: String = amount.value.description
        // $3.5 寫成 $3.50，跟 three fifty 才對得起來。
        if money != nil, let dot = written.firstIndex(of: "."),
           written.distance(from: dot, to: written.endIndex) == 2 { written += "0" }
        if amount.isOrdinal { written += ordinalEnding(amount.value) }
        return ((money ?? "") + written + (isPercent ? "%" : ""), amount.end)
    }

    /// 整數部分：twenty-six、one thousand two hundred、a hundred and five、5 hundred、first。
    private static func readAmount(_ tokens: [Token], from start: Int) -> Amount? {
        var total: Decimal = 0
        var current: Decimal = 0
        var last: Step = .none
        var smallest: Decimal?
        var index: Int = start
        var end: Int = start
        if let figure = tokens[start].figure {
            guard !figure.isPercent, !figure.isOrdinal, !figure.isTime else {
                return Amount(value: figure.value, end: start + 1, isOrdinal: figure.isOrdinal)
            }
            current = figure.value
            last = .figures
            index += 1
            end = index
        } else if tokens[start].text == "a" {
            // a hundred、a million 是數字，a book 不是。
            guard start + 1 < tokens.count, tokens[start + 1].isNext,
                  tokens[start + 1].text == "hundred" || scales[tokens[start + 1].text] != nil else { return nil }
            current = 1
            last = .unit
            index += 1
        }
        scan: while index < tokens.count, index == start || tokens[index].isNext, tokens[index].figure == nil {
            let word: String = tokens[index].text
            /// 前面是 hundred、thousand 或什麼都沒有，可以接任何兩位以內的；前面是 twenty 只能接個位數。
            func fits(_ step: Step) -> Bool {
                switch last {
                case .none, .hundred, .scale: return true
                case .ten: return step == .unit
                case .unit, .teen, .figures: return false
                }
            }
            if word == "and" {
                guard last == .hundred || last == .scale, index + 1 < tokens.count, tokens[index + 1].isNext,
                      small[tokens[index + 1].text] != nil else { break scan }
                index += 1
                continue scan
            } else if let value = small[word] {
                let size: Step = step(value)
                guard fits(size), value > 0 || last == .none else { break scan }
                current += Decimal(value)
                last = size
            } else if word == "hundred" {
                guard last == .unit || last == .teen || last == .ten || last == .figures,
                      current >= 1, current < 100 else { break scan }
                current *= 100
                last = .hundred
            } else if let scale = scales[word] {
                guard last != .none, last != .scale, current > 0, smallest.map({ scale < $0 }) ?? true else { break scan }
                total += current * scale
                current = 0
                smallest = scale
                last = .scale
            } else if let value = ordinals[word] {
                // thirty second 多半是三十秒，不是第三十二。
                guard fits(step(value)), word != "second" || last == .none else { break scan }
                return Amount(value: total + current + Decimal(value), end: index + 1, isOrdinal: true)
            } else {
                break scan
            }
            index += 1
            end = index
        }
        guard end > start else { return nil }
        let isShort: Bool = tokens[start].figure == nil && smallest == nil && last != .hundred
            && current >= 1 && current < 100
        return Amount(value: total + current, end: end, isShort: isShort)
    }

    /// 年份、時間、價錢是兩位兩位唸的：twenty twenty-six、ten thirty、nineteen oh five。
    private static func doubled(_ tokens: [Token], _ first: Amount) -> Amount {
        guard first.end < tokens.count, tokens[first.end].isNext else { return first }
        var value: Int
        var end: Int
        if zeros.contains(tokens[first.end].text), first.end + 1 < tokens.count, tokens[first.end + 1].isNext,
           let digit = small[tokens[first.end + 1].text], digit >= 1, digit <= 9 {
            value = digit
            end = first.end + 2
        } else if let pair = readPair(tokens, from: first.end), pair.value >= 10 {
            value = pair.value
            end = pair.end
        } else {
            return first
        }
        // five ten thousand 不是一個數字。
        if end < tokens.count, tokens[end].isNext,
           tokens[end].text == "hundred" || scales[tokens[end].text] != nil { return first }
        return Amount(value: first.value * 100 + Decimal(value), end: end)
    }

    /// 兩位以內的一組：twenty-six、ten、five。
    private static func readPair(_ tokens: [Token], from start: Int) -> (value: Int, end: Int)? {
        guard start < tokens.count, let first = small[tokens[start].text] else { return nil }
        if step(first) == .ten, start + 1 < tokens.count, tokens[start + 1].isNext,
           let second = small[tokens[start + 1].text], second >= 1, second <= 9 {
            return (first + second, start + 2)
        }
        return (first, start + 1)
    }

    /// 小數和後面的大單位：three point five、one point two five million、1.5 million（1.5 已經讀好了）。
    private static func decimal(_ tokens: [Token], _ whole: Amount) -> Amount {
        var result: Amount = whole
        guard whole.end + 1 < tokens.count, tokens[whole.end].isNext, tokens[whole.end].text == "point",
              whole.value.description.allSatisfy(isDigit) else { return result }
        var fraction = ""
        var index: Int = whole.end + 1
        while index < tokens.count, tokens[index].isNext {
            if tokens[index].figure != nil {
                guard fraction.isEmpty, tokens[index].text.allSatisfy(isDigit) else { break }
                fraction = tokens[index].text
                index += 1
                break
            }
            if zeros.contains(tokens[index].text) {
                fraction += "0"
                index += 1
            } else if let pair = readPair(tokens, from: index), pair.value < 10 || fraction.isEmpty {
                fraction += String(pair.value)
                index = pair.end
            } else {
                break
            }
        }
        guard !fraction.isEmpty, let value = Decimal(string: whole.value.description + "." + fraction) else { return result }
        result = Amount(value: value, end: index)
        if index < tokens.count, tokens[index].isNext, let scale = scales[tokens[index].text] {
            result.value *= scale
            result.end += 1
        }
        return result
    }

    private static func step(_ value: Int) -> Step {
        if value < 10 { return .unit }
        return value < 20 ? .teen : .ten
    }

    private static func ordinalEnding(_ value: Decimal) -> String {
        let digits: String = value.description
        if ["11", "12", "13"].contains(String(digits.suffix(2))) { return "th" }
        switch digits.last {
        case "1": return "st"
        case "2": return "nd"
        case "3": return "rd"
        default: return "th"
        }
    }

    /// F16、B2B、3D 的數字和字母黏在一起，辨識的寫法太多，不拿來比對錯。10am、5kg 的可以。
    private static func standsAlone(_ tokens: [Token], _ first: Int, _ last: Int) -> Bool {
        if tokens[first].link == .glued { return false }
        guard last + 1 < tokens.count, tokens[last + 1].link == .glued else { return true }
        return units.contains(tokens[last + 1].text)
    }

    // MARK: - 縮寫

    /// 兩個字常常唸成一個的，換成縮寫的那個寫法。
    private static func contraction(_ first: String, _ second: String, link: Link) -> String? {
        if link == .hyphen { return first == "e" && second == "mail" ? "email" : nil }
        guard link == .space else { return nil }
        if let word = pairs[first + " " + second] { return word }
        if second == "not", negatable.contains(first) { return first + "n't" }
        guard let ending = endings[second], ending.subjects.contains(first) else { return nil }
        return first + ending.text
    }

    // MARK: - 聽起來一樣

    /// 常分不清的換成同一個：to、two、too 都是 2。數字的 %、$、st 也拿掉，少聽到一個符號不算不同。
    static func loose(_ value: String) -> String {
        guard let first = value.first else { return value }
        let isMoney: Bool = moneyMarks.contains(first)
        if isMoney || isDigit(first) {
            // three ninety-nine 是 399，寫的是 $3.99。
            return value.filter { isDigit($0) || (!isMoney && $0 == ".") }
        }
        let word: String = value.replacingOccurrences(of: "'", with: "")
        return homophones[word] ?? word
    }

    /// 否定的字。no 後面接數字（No. 5）和 or not 由 WordDoubtFinder 另外看。
    static func isNegation(_ value: String) -> Bool {
        negations.contains(value) || value.hasSuffix("n't")
    }

    /// 一句裡可以放大的數字。一個、第一這種太常見的不算。
    static func numberWords(in text: String) -> [String] {
        let characters: [Character] = Array(text)
        return words(in: characters).compactMap { word in
            guard word.isNumber else { return nil }
            let written: String = String(characters[word.range])
            let isSpelled: Bool = !written.contains(where: isDigit)
            if isSpelled, plainNumbers.contains(word.value) { return nil }
            return written
        }
    }

    // MARK: - 一句講完了沒

    /// 第 index 個字是不是一句的結尾。Mr.、e.g.、3.5 的點不是；「in 2026. Next」的是。「?!」連著的算最後那個。
    static func endsSentence(_ text: [Character], _ index: Int) -> Bool {
        let mark: Character = text[index]
        if mark.isNewline { return true }
        guard SentenceMarks.all.contains(mark) else { return false }
        let next: Character? = index + 1 < text.count ? text[index + 1] : nil
        if let next {
            if SentenceMarks.all.contains(next) { return false }
            // 網址、小數、檔名：後面緊接著英數。
            if next.isASCII, SpokenKeys.isSpoken(next) { return false }
        }
        let following: Character? = text[(index + 1)...].first { character in
            character.isNewline || !(character.isWhitespace || quotes.contains(character))
        }
        /// 後面沒話了，或是大寫開頭：真的是新的一句。
        let startsNew: Bool = following.map { $0.isNewline || $0.isUppercase || isDigit($0) || isWide($0) } ?? true
        /// 整段結束，或換行了。
        let isLast: Bool = following?.isNewline ?? true
        let trails: Bool = mark == "…" || mark == "⋯" || (mark == "." && index > 0 && text[index - 1] == ".")
        if trails { return startsNew }
        guard mark == "." else { return true }

        var start: Int = index
        while start > 0, !text[start - 1].isWhitespace, !quotes.contains(text[start - 1]) { start -= 1 }
        let original: String = String(text[start..<index])
        let word: String = original.lowercased()
        guard let first = original.first else { return true }
        if word.allSatisfy(isDigit) {
            // 行首的 1. 是列點。
            return text[..<start].reversed().prefix(while: { !$0.isNewline }).contains { !$0.isWhitespace }
        }
        if word == "no" { return !(following.map(isDigit) ?? false) }
        if original == "St" || titles.contains(word) { return false }
        if softEnds.contains(word) { return isLast || (following?.isUppercase ?? false) }
        // U.S.、J. K. Rowling。
        if original.contains("."), original.allSatisfy({ $0 == "." || $0.isUppercase }) { return isLast }
        if original.count == 1, first.isUppercase, first != "I" { return isLast }
        return true
    }

    // MARK: - 小工具

    static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    /// 中日韓的字。一個字一個單位，寬度也是一整個。
    static func isWide(_ character: Character) -> Bool {
        guard let code = character.unicodeScalars.first?.value else { return false }
        return code >= 0x1100 && !(0x1E00...0x2E7F).contains(code)
    }

    // MARK: - 詞表

    private static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{02BC}"]
    private static let hyphens: Set<Character> = ["-", "\u{2010}", "\u{2011}"]
    private static let quotes: Set<Character> = [
        "\"", "'", "\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}", "(", ")", "[", "]"
    ]
    private static let moneyMarks: Set<Character> = ["$", "€", "£"]
    private static let moneyWords: [String: String] = [
        "dollars": "$", "dollar": "$", "bucks": "$", "euros": "€", "euro": "€"
    ]

    private static let small: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90
    ]
    private static let scales: [String: Decimal] = [
        "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000, "trillion": 1_000_000_000_000
    ]
    private static let ordinals: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15,
        "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30,
        "fortieth": 40, "fiftieth": 50, "sixtieth": 60, "seventieth": 70, "eightieth": 80, "ninetieth": 90
    ]
    /// 0 唸成 oh。
    private static let zeros: Set<String> = ["oh", "o", "zero"]
    /// 黏在數字後面、還是在講那個數字的。
    private static let units: Set<String> = [
        "am", "pm", "s", "x", "m", "km", "cm", "mm", "kg", "g", "lb", "lbs", "oz", "ml", "l", "ft", "in", "min", "mins",
        "sec", "secs", "h", "hr", "hrs", "gb", "mb", "tb", "fps", "p", "px"
    ]
    /// 用字寫的時候太常見，不放大。
    private static let plainNumbers: Set<String> = ["0", "1", "1st", "2nd", "3rd"]

    /// 寫法不同、是同一個字。
    private static let sameWords: [String: String] = [
        "ok": "okay", "cannot": "can't", "mister": "mr", "doctor": "dr", "versus": "vs", "alot": "lot"
    ]
    private static let pairs: [String: String] = [
        "can not": "can't", "will not": "won't", "shall not": "shan't", "let us": "let's", "going to": "gonna",
        "want to": "wanna", "got to": "gotta", "all right": "alright"
    ]
    private static let negatable: Set<String> = [
        "do", "does", "did", "is", "are", "was", "were", "has", "have", "had", "would", "could", "should", "might",
        "must", "need"
    ]
    private static let endings: [String: (text: String, subjects: Set<String>)] = [
        "am": ("'m", ["i"]),
        "is": ("'s", ["it", "he", "she", "that", "there", "here", "what", "who", "where", "how"]),
        "has": ("'s", ["it", "he", "she", "that", "there", "who"]),
        "are": ("'re", ["you", "we", "they"]),
        "will": ("'ll", ["i", "you", "he", "she", "it", "we", "they", "that"]),
        "would": ("'d", ["i", "you", "he", "she", "it", "we", "they"]),
        "had": ("'d", ["i", "you", "he", "she", "it", "we", "they"]),
        "have": ("'ve", ["i", "you", "we", "they", "would", "could", "should", "might", "must"])
    ]

    /// 比的是拿掉 ' 之後的字。
    private static let homophones: [String: String] = [
        "to": "2", "too": "2", "for": "4", "fore": "4", "won": "1", "ate": "8",
        "their": "there", "theyre": "there", "youre": "your", "than": "then", "hear": "here", "know": "no",
        "knew": "new", "write": "right", "by": "buy", "bye": "buy", "see": "sea", "weak": "week", "hour": "our",
        "threw": "through", "whole": "hole", "wear": "where", "which": "witch", "whos": "whose", "wood": "would",
        "meat": "meet", "peace": "piece", "affect": "effect", "lets": "let"
    ]

    private static let negations: Set<String> = [
        "not", "never", "no", "none", "nothing", "nobody", "nowhere", "neither", "nor", "without"
    ]

    /// 後面一定還有話的縮寫。
    private static let titles: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "vs", "e.g", "i.e", "eg", "ie", "gen", "sen", "rep", "gov", "mt", "ft",
        "approx", "fig", "dept", "est"
    ]
    /// 可能是句尾的縮寫，要看後面是不是大寫開頭。
    private static let softEnds: Set<String> = ["etc", "a.m", "p.m", "inc", "ltd", "co", "corp", "jr", "sr", "ph.d"]

    /// 對字幕時不算字數，口頭禪也是這幾個。
    static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "ah", "hmm", "mm"]
    /// 常常是正常用詞的口頭禪，長的排前面。
    static let fillerPhrases: [[String]] = [
        ["you", "know"], ["i", "mean"], ["like"], ["basically"], ["actually"], ["literally"]
    ]
    /// 到處都有，對上了也看不出在哪。
    static let faint: Set<String> = ["the", "a", "an", "to", "of", "and", "in", "is", "it", "i"]
    /// 後面還有話的字，盡量不放在行尾。
    static let clinging: Set<String> = [
        "the", "a", "an", "of", "to", "and", "or", "but", "in", "on", "at", "for", "with", "from", "by", "as", "is",
        "are", "was", "were", "be", "my", "your", "his", "her", "its", "our", "their", "this", "that", "these", "those",
        "i", "you", "he", "she", "we", "they", "if", "so", "because", "when", "not", "can", "will", "would", "don't",
        "i'm", "it's", "very", "mr", "mrs", "ms", "dr"
    ]

    /// 意思相反、辨識又常常只差這一個字的。
    static let opposites: [String: Set<String>] = {
        let pairs: [(String, String)] = [
            ("buy", "sell"), ("more", "less"), ("more", "fewer"), ("up", "down"), ("left", "right"),
            ("before", "after"), ("open", "close"), ("start", "stop"), ("high", "low"), ("higher", "lower"),
            ("increase", "decrease"), ("on", "off"), ("in", "out"), ("big", "small"), ("good", "bad"), ("win", "lose"),
            ("better", "worse"), ("best", "worst"), ("fast", "slow"), ("faster", "slower"), ("hot", "cold"),
            ("early", "late"), ("earlier", "later"), ("easy", "hard"), ("same", "different"), ("over", "under"),
            ("above", "below"), ("add", "remove"), ("most", "least"), ("true", "false"), ("front", "back"),
            ("inside", "outside"), ("with", "without"), ("always", "never"), ("yes", "no")
        ]
        var result: [String: Set<String>] = [:]
        for (first, second) in pairs {
            result[first, default: []].insert(second)
            result[second, default: []].insert(first)
        }
        return result
    }()

    /// 虛詞和太泛的字，重複也不放大。三個字母以上才要列，更短的本來就不算。
    static let stopWords: Set<String> = [
        "the", "and", "but", "for", "nor", "yet", "you", "your", "yours", "our", "ours", "his", "her", "hers", "its",
        "they", "them", "their", "theirs", "she", "him", "who", "whom", "whose", "what", "which", "when", "where", "why",
        "how", "this", "that", "these", "those", "there", "here", "are", "was", "were", "been", "being", "have", "has",
        "had", "having", "does", "did", "doing", "done", "can", "could", "will", "would", "shall", "should", "may",
        "might", "must", "not", "with", "without", "from", "into", "onto", "over", "under", "about", "after", "before",
        "between", "through", "during", "until", "while", "because", "since", "than", "then", "though", "although",
        "also", "just", "only", "even", "still", "very", "really", "too", "more", "most", "much", "many", "some", "any",
        "all", "every", "each", "both", "either", "neither", "other", "another", "such", "same", "own", "now", "again",
        "once", "ever", "never", "always", "maybe", "well", "okay", "yeah", "yes", "like", "know", "mean", "want",
        "need", "get", "gets", "getting", "got", "give", "make", "makes", "making", "made", "let", "see", "say", "said",
        "says", "tell", "come", "came", "going", "gonna", "wanna", "gotta", "goes", "went", "take", "took", "think",
        "thought", "look", "looks", "thing", "things", "something", "anything", "everything", "nothing", "someone",
        "everyone", "anyone", "people", "way", "lot", "lots", "kind", "sort", "bit", "one", "two", "first", "back", "out",
        "off", "down", "actually", "basically", "literally", "right", "good", "little"
    ]
}

/// 有空格的語言共用的句尾標點。英文和韓文的規則不同，符號一樣。
enum SentenceMarks {
    static let all: Set<Character> = [".", "?", "!", "。", "？", "！", "…", "⋯"]
}
// i18n-on
