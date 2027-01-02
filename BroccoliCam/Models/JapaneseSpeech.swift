import Foundation

/// 日文口播的規則。SpokenLanguage.japanese 從這裡拿。
///
/// 字幕和檢查一個字一個音：片假名當平假名、小字當大字、數字當漢數字。漢字不轉讀音，所以門檻放寬。
/// 跟讀另外走 followKeys：同一個詞辨識有時寫漢字、有時寫假名，要轉成讀音才對得上。
// i18n-off: 拿來比對的日文字和羅馬字，不是畫面上的字
enum JapaneseSpeech {
    /// 字幕比對用的值。全形、半形先統一。
    static func sound(_ character: Character) -> String {
        let text: String = String(character).precomposedStringWithCompatibilityMapping
        var result = ""
        for scalar in text.lowercased().unicodeScalars {
            var code: UInt32 = scalar.value
            // 片假名換平假名。
            if (0x30A1...0x30F6).contains(code) { code -= 0x60 }
            let plain: String = UnicodeScalar(code).map { String($0) } ?? String(scalar)
            result += bigLetters[plain] ?? digits[Character(plain)] ?? plain
        }
        return result.isEmpty ? String(character) : result
    }

    /// 數字當漢數字。
    static let digits: [Character: String] = [
        "0": "零", "1": "一", "2": "二", "3": "三", "4": "四", "5": "五", "6": "六", "7": "七", "8": "八", "9": "九",
        "〇": "零"
    ]

    private static let bigLetters: [String: String] = [
        "ぁ": "あ", "ぃ": "い", "ぅ": "う", "ぇ": "え", "ぉ": "お", "っ": "つ", "ゃ": "や", "ゅ": "ゆ", "ょ": "よ", "ゎ": "わ",
        "ゕ": "か", "ゖ": "け"
    ]

    // MARK: - 跟讀

    /// 跟讀用：整段斷詞、轉成讀音，再切成一拍一拍。一個詞有幾拍，就平均對到那幾個字上，位置只會往後。
    /// 連著的英文字母算一拍，數字一個一個唸。讀不出來的字照原樣。
    static func followKeys(of text: String) -> [SpokenKeys.Key] {
        let string = text as NSString
        guard string.length > 0 else { return [] }
        let locale = NSLocale(localeIdentifier: "ja") as CFLocale
        guard let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, string as CFString,
                                                      CFRangeMake(0, string.length),
                                                      CFOptionFlags(kCFStringTokenizerUnitWordBoundary), locale) else {
            return keys(ofWord: text, latin: nil, at: 0)
        }
        var result: [SpokenKeys.Key] = []
        var cursor: Int = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer).rawValue != 0 {
            let range: CFRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard range.location >= cursor, range.length > 0 else { continue }
            if range.location > cursor {
                let skipped: String = string.substring(with: NSRange(location: cursor, length: range.location - cursor))
                result += keys(ofWord: skipped, latin: nil, at: cursor)
            }
            let word: String = string.substring(with: NSRange(location: range.location, length: range.length))
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, CFOptionFlags(kCFStringTokenizerAttributeLatinTranscription)) as? String
            result += keys(ofWord: word, latin: latin, at: range.location)
            cursor = range.location + range.length
        }
        if cursor < string.length {
            result += keys(ofWord: string.substring(from: cursor), latin: nil, at: cursor)
        }
        return result
    }

    private enum Script {
        case latin, digit, kana, other, silent
    }

    /// 一個詞切成的拍。latin 是系統給的讀音，詞裡混著數字、英文的不能整個拿來用。
    static func keys(ofWord word: String, latin: String?, at start: Int) -> [SpokenKeys.Key] {
        var runs: [(script: Script, text: [Character], offsets: [Int])] = []
        var offset: Int = start
        for character in word {
            let kind: Script = script(of: character)
            if let last = runs.last, last.script == kind {
                runs[runs.count - 1].text.append(character)
                runs[runs.count - 1].offsets.append(offset)
            } else {
                runs.append((kind, [character], [offset]))
            }
            offset += character.utf16.count
        }
        let spoken = runs.filter { $0.script != .silent }
        // 漢字和假名混著的詞（食べる）整個用系統的讀音。
        if let latin, !spoken.isEmpty, spoken.allSatisfy({ $0.script == .kana || $0.script == .other }) {
            let beats: [String] = moras(latin)
            if !beats.isEmpty { return spread(beats, over: spoken.flatMap { $0.offsets }) }
        }
        var result: [SpokenKeys.Key] = []
        for run in spoken {
            switch run.script {
            case .latin:
                result.append(SpokenKeys.Key(value: String(run.text).lowercased(), utf16Offset: run.offsets[0]))
            case .digit:
                for (index, digit) in run.text.enumerated() {
                    let value: Int = digit.wholeNumberValue ?? 0
                    result += spread(digitBeats[value % 10], over: [run.offsets[index]])
                }
            case .kana:
                let beats: [String] = moras(latinized(String(run.text)))
                result += spread(beats.isEmpty ? run.text.map { sound($0) } : beats, over: run.offsets)
            case .other, .silent:
                for (index, character) in run.text.enumerated() {
                    result.append(SpokenKeys.Key(value: sound(character), utf16Offset: run.offsets[index]))
                }
            }
        }
        return result
    }

    private static func script(of character: Character) -> Script {
        guard SpokenKeys.isSpoken(character), let code = character.unicodeScalars.first?.value else { return .silent }
        if character.isASCII { return character.isNumber ? .digit : .latin }
        // 全形數字。
        if (0xFF10...0xFF19).contains(code) { return .digit }
        if (0x3041...0x309F).contains(code) || (0x30A1...0x30FF).contains(code) || (0xFF66...0xFF9F).contains(code) {
            return .kana
        }
        return .other
    }

    /// 第 i 拍對到第 i × 字數 ÷ 拍數 個字。
    private static func spread(_ beats: [String], over offsets: [Int]) -> [SpokenKeys.Key] {
        guard !offsets.isEmpty else { return [] }
        return beats.enumerated().map { index, beat in
            SpokenKeys.Key(value: beat, utf16Offset: offsets[index * offsets.count / beats.count])
        }
    }

    private static func latinized(_ kana: String) -> String {
        let wide: String = kana.precomposedStringWithCompatibilityMapping
        let plain: String = wide.applyingTransform(.hiraganaToKatakana, reverse: false) ?? wide
        return plain.applyingTransform(.latinToKatakana, reverse: true) ?? plain
    }

    /// 羅馬字切成拍：tōkyō 是 to、kyo。長音、促音、空白都收掉，兩邊的寫法才會一樣。
    /// 有不是羅馬字的就回空的。
    static func moras(_ latin: String) -> [String] {
        let plain: String = (latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin).lowercased()
        var letters: [Character] = []
        for character in plain {
            if character.isWhitespace || character == "-" || character == "~" { continue }
            // shin'yō 的 ' 前面那個 n 自己一拍。
            guard character.isASCII, character.isLetter || character == "'" else { return [] }
            if let last = letters.last {
                let isLong: Bool = (character == last && character != "n")
                    || (last == "o" && character == "u") || (last == "e" && character == "i")
                if isLong { continue }
                // matchi 的 t 也是促音。
                if last == "t", character == "c" { letters.removeLast() }
            }
            letters.append(character)
        }
        let vowels: Set<Character> = ["a", "i", "u", "e", "o"]
        var result: [String] = []
        var beat = ""
        for character in letters {
            if character == "'" {
                if !beat.isEmpty { result.append(beat) }
                beat = ""
                continue
            }
            // n 後面不是母音也不是 y，就是「ん」。
            if beat == "n", !vowels.contains(character), character != "y" {
                result.append(beat)
                beat = ""
            }
            beat.append(character)
            if vowels.contains(character) {
                result.append(beat)
                beat = ""
            }
        }
        if !beat.isEmpty { result.append(beat) }
        return result
    }

    /// 0 到 9 怎麼唸。
    private static let digitBeats: [[String]] = [
        ["ze", "ro"], ["i", "chi"], ["ni"], ["sa", "n"], ["yo", "n"], ["go"], ["ro", "ku"], ["na", "na"], ["ha", "chi"],
        ["kyu"]
    ]

    // MARK: - 詞表

    static let closers: Set<Character> = [
        "」", "』", "）", "》", "〉", "】", ")", "]", "}", "\u{201D}", "\u{2019}", "%", "％", "℃", "°", "～"
    ]
    static let openers: Set<Character> = [
        "「", "『", "（", "《", "〈", "【", "(", "[", "{", "\u{201C}", "\u{2018}", "$", "＄", "¥", "￥"
    ]
    /// 不放在行首的助詞。
    static let particles: Set<Character> = ["は", "が", "を", "に", "で", "と", "も", "の", "よ", "ね"]
}
// i18n-on
