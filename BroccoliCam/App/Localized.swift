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

    /// 排數字用的。中文版一直是不加千分位逗號（「1200 字」），照舊；其他語言照當地習慣，單複數也靠它。
    static let formatLocale: Locale = code.hasPrefix("zh") ? Locale(identifier: "en_US_POSIX") : Locale(identifier: code)
}
