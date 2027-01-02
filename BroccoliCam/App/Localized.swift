import Foundation

/// 給人看的字，型別是 String 的都用這個包：`L("已錄 \(count) 段")`。
/// Text("…")、Button("…")、.accessibilityLabel("…") 這類 SwiftUI 直接寫字的會自己查表，不用包。
///
/// 中文原句就是查表的鑰匙：表裡沒有就照原句顯示，所以中文版不用另外填。規則見 docs/多語施工規則.md。
///
/// 括號裡塞的值只用 Int 和 String。小數先自己排成字（String(format:)），不然會變成 1.500000。
func L(_ text: String.LocalizationValue) -> String {
    String(localized: text, locale: AppLanguage.formatLocale)
}

/// 中文一樣、外文要分開講的才用這個，另外給一把鑰匙：字級的「中」是 Medium，位置的「中」是 Middle。
func L(_ key: StaticString, _ text: String.LocalizationValue) -> String {
    String(localized: key, defaultValue: text, locale: AppLanguage.formatLocale)
}

/// 畫面用哪種語言。跟「口播講哪種語言」（SpokenLanguage）是兩回事：日本人可以用英文介面講日文。
enum AppLanguage {
    /// App 現在實際用的語言，照手機設定從有做的語言裡挑。
    static let code: String = Bundle.main.preferredLocalizations.first ?? source

    /// 原文的語言。
    static let source = "zh-Hant"

    /// 畫面是中文。外文字長、版面要給不一樣的值時才問它，中文那邊一律用原本的值。
    /// 日文、韓文也走外文那邊：日文一個字跟中文一樣寬，但句子比較長；韓文介於日文和英文中間。
    /// 短標籤兩種都量過，英文的寬度放得下，不用再分。
    static let isChinese: Bool = isChinese(code)

    /// 排數字用的。中文版一直是不加千分位逗號（「1200 字」），照舊；其他語言照當地習慣，單複數也靠它。
    static let formatLocale: Locale = formatLocale(of: code)

    /// 排日期、時間、「5 分鐘前」用的。中文版固定照台灣的寫法，其他語言照各自的習慣。
    static let dateLocale: Locale = dateLocale(of: code)

    // 上面三個的規則，給哪種語言就算哪種（單元測試都在中文版跑，靠這裡對其他語言）。
    static func isChinese(_ code: String) -> Bool { code.hasPrefix("zh") }

    static func formatLocale(of code: String) -> Locale {
        Locale(identifier: isChinese(code) ? "en_US_POSIX" : code)
    }

    static func dateLocale(of code: String) -> Locale {
        Locale(identifier: isChinese(code) ? "zh_Hant_TW" : code)
    }
}

/// 幾段字接成一句。標點跟著語言走，不要自己寫 joined(separator: "，")；列東西的頓號用 L("、")。
enum JoinedText {
    /// 「甲，乙，丙」
    static func clauses(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        return parts.dropFirst().reduce(first) { done, next in L("\(done)，\(next)") }
    }

    /// 「甲。乙。丙」，最後不加句號。
    static func sentences(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        return parts.dropFirst().reduce(first) { done, next in L("\(done)。\(next)") }
    }
}

/// 日期照語言排：「Dec 14」「Dec 14, 2026」，日文「12月14日」，韓文「12월 14일」。中文各畫面有自己的寫法，照舊，只有其他語言走這裡。
enum ForeignDay {
    /// wide 是給旁白唸的，月份不縮寫。
    static func text(_ date: Date, year: Bool, wide: Bool = false, calendar: Calendar,
                     locale: Locale = AppLanguage.formatLocale) -> String {
        let base = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let style: Date.FormatStyle = base.month(wide ? .wide : .abbreviated).day()
        return date.formatted(year ? style.year() : style)
    }
}

/// 長句只留頭或尾一小截給人認。count 是中文的字數；畫面是中文就照字數截。
/// 其他語言一個中文字抵兩個半字母，而且盡量不切斷單字。日文、韓文的字算全形，一個抵一個中文字。
enum Snippet {
    static func head(_ text: String, _ count: Int, chinese: Bool = AppLanguage.isChinese) -> String {
        guard !chinese else { return String(text.prefix(count)) }
        return String(fit(Array(text), count))
    }

    static func tail(_ text: String, _ count: Int, chinese: Bool = AppLanguage.isChinese) -> String {
        guard !chinese else { return String(text.suffix(count)) }
        return String(fit(Array(text.reversed()), count).reversed())
    }

    /// 從頭留到放不下為止。切在單字中間就退回前一個空白，退掉超過一半就不退了。
    /// 漢字和假名中間本來就能斷，不用退；韓文的詞有空格，跟英文一樣退。
    private static func fit(_ text: [Character], _ count: Int) -> [Character] {
        var used: Int = 0
        var end: Int = 0
        while end < text.count {
            used += isWide(text[end]) ? 5 : 2
            if used > count * 5 { break }
            end += 1
        }
        guard end < text.count else { return text }
        if isInsideWord(text, end), let space = text[..<end].lastIndex(where: { $0.isWhitespace }), space * 2 >= end {
            end = space
        }
        while end > 0, text[end - 1].isWhitespace { end -= 1 }
        return Array(text[..<end])
    }

    /// 切在這裡會不會把單字切成兩半。兩邊有一個是漢字、假名、全形標點就不會。
    private static func isInsideWord(_ text: [Character], _ end: Int) -> Bool {
        guard end > 0, !text[end].isWhitespace, !text[end - 1].isWhitespace else { return false }
        return !breaksAnywhere(text[end - 1]) && !breaksAnywhere(text[end])
    }

    private static func breaksAnywhere(_ character: Character) -> Bool {
        isWide(character) && !isHangul(character)
    }

    /// 中日韓的字和全形標點，一個就佔兩個半字母寬。半形假名（ｱｲｳ）只有一半寬，不算。
    private static func isWide(_ character: Character) -> Bool {
        let code: UInt32 = character.unicodeScalars.first?.value ?? 0
        return (code >= 0x2E80 && !(0xFF61...0xFFDC).contains(code)) || isHangul(character)
    }

    /// 諺文。第二段是拆成字母存的（從檔案名字來的會這樣），一個音節還是一個字。
    private static func isHangul(_ character: Character) -> Bool {
        let code: UInt32 = character.unicodeScalars.first?.value ?? 0
        return (0xAC00...0xD7A3).contains(code) || (0x1100...0x11FF).contains(code)
    }
}
