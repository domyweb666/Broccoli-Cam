import Foundation

/// 韓文口播的規則：一個音節一個單位。SpokenLanguage.korean 從這裡拿。
// i18n-off: 拿來比對的韓文字，不是畫面上的字
enum KoreanSpeech {
    /// 現在唸起來一樣的母音併成一個：ㅔ是ㅐ、ㅖ是ㅒ、ㅚㅞ是ㅙ。不是韓文音節的照原樣。
    static func sound(_ character: Character) -> String {
        let text: String = String(character).precomposedStringWithCompatibilityMapping.lowercased()
        guard text.unicodeScalars.count == 1, let code = text.unicodeScalars.first?.value,
              (0xAC00...0xD7A3).contains(code) else { return text }
        // 音節 = 初聲 × 588 + 母音 × 28 + 收尾。
        let index: UInt32 = code - 0xAC00
        let vowel: UInt32 = index / 28 % 21
        guard let same = sameVowels[vowel],
              let scalar = UnicodeScalar(code - vowel * 28 + same * 28) else { return text }
        return String(scalar)
    }

    private static let sameVowels: [UInt32: UInt32] = [5: 1, 7: 3, 11: 10, 15: 10]

    /// 數字用漢字音唸（삼）。固有詞的唸法（세）對不上沒關係，後面對上就會跳過去。
    static let digits: [Character: String] = [
        "0": "영", "1": "일", "2": "이", "3": "삼", "4": "사", "5": "오", "6": "육", "7": "칠", "8": "팔", "9": "구"
    ]

    /// 第 index 個字是不是一句的結尾。小數、網址、行首的 1. 不是；刪節號後面換行或沒話了才是。
    static func endsSentence(_ text: [Character], _ index: Int) -> Bool {
        let mark: Character = text[index]
        if mark.isNewline { return true }
        guard SentenceMarks.all.contains(mark) else { return false }
        let rest: ArraySlice<Character> = text[(index + 1)...]
        if let next = rest.first {
            if SentenceMarks.all.contains(next) { return false }
            if next.isASCII, SpokenKeys.isSpoken(next) { return false }
        }
        if mark == "…" || mark == "⋯" || (mark == "." && index > 0 && text[index - 1] == ".") {
            return rest.first(where: { $0.isNewline || !$0.isWhitespace })?.isNewline ?? true
        }
        guard mark == "." else { return true }
        let word = text[..<index].reversed().prefix(while: { !$0.isWhitespace })
        guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isNumber }) else { return true }
        return text[..<(index - word.count)].reversed().prefix(while: { !$0.isNewline }).contains { !$0.isWhitespace }
    }
}
// i18n-on
