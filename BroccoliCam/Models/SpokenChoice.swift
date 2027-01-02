import Foundation

/// 設定裡的「口播語言」。存在 UserDefaults 的是 rawValue，不能改。
enum SpokenChoice: String, CaseIterable, Identifiable {
    /// 看稿子寫哪種語言。
    case auto
    case mandarin, english, japanese, korean

    var id: String { rawValue }

    /// UserDefaults 的鑰匙。
    static let key = "spokenLanguage"
    /// 現在存著的選擇，哪個執行緒都能問。畫面上用 SettingsStore.spokenChoice。
    static var stored: SpokenChoice {
        UserDefaults.standard.string(forKey: key).flatMap { SpokenChoice(rawValue: $0) } ?? .auto
    }

    /// 手動選的那種。自動是 nil。
    var language: SpokenLanguage? {
        switch self {
        case .auto: return nil
        case .mandarin: return .taiwanMandarin
        case .english: return .english
        case .japanese: return .japanese
        case .korean: return .korean
        }
    }
}

extension SpokenLanguage {
    /// 做好的語言。
    static let all: [SpokenLanguage] = [.taiwanMandarin, .english, .japanese, .korean]

    /// 存檔裡的 id 換回語言。沒記的舊檔、認不得的都當國語。
    static func named(_ id: String?) -> SpokenLanguage {
        all.first { $0.id == id } ?? .taiwanMandarin
    }

    /// 這支影片講哪種語言：手動選的優先；自動就看整篇稿子；稿子看不出來照畫面的語言（AppLanguage.code）。
    /// 一支影片一種語言，script 要給整篇，不要一段一段問。
    static func pick(script: String, choice: SpokenChoice, screen: String) -> SpokenLanguage {
        if let chosen = choice.language { return chosen }
        if let guessed = guess(script) { return guessed }
        if screen.hasPrefix("en") { return .english }
        if screen.hasPrefix("ja") { return .japanese }
        if screen.hasPrefix("ko") { return .korean }
        return .taiwanMandarin
    }

    /// 照現在的設定和畫面語言挑。
    static func pick(script: String) -> SpokenLanguage {
        pick(script: script, choice: .stored, screen: AppLanguage.code)
    }

    /// 看字猜語言。只有數字、標點、或沒有字是 nil。
    /// 中文裡夾一個「の」、幾個英文單字還是中文；漢字很多的日文，假名也至少有三成。
    static func guess(_ script: String) -> SpokenLanguage? {
        var han = 0
        var kana = 0
        var hangul = 0
        var words = 0
        var isInWord = false
        for character in script {
            guard let code = character.unicodeScalars.first?.value else { continue }
            let isLatin: Bool = character.isLetter && code < 0x0250
            if isLatin, !isInWord { words += 1 }
            // don't 是一個字。
            isInWord = isLatin || (isInWord && (character == "'" || character == "\u{2019}"))
            switch code {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: han += 1
            case 0x3041...0x3096, 0x30A1...0x30FA, 0xFF66...0xFF6F, 0xFF71...0xFF9D: kana += 1
            case 0xAC00...0xD7A3: hangul += 1
            default: break
            }
        }
        let east: Int = han + kana + hangul
        if hangul > 0, hangul * 10 >= east * 3, hangul >= words { return .korean }
        if kana >= 2, kana * 10 >= (han + kana) * 3, han + kana >= words { return .japanese }
        if han > 0, han >= words { return .taiwanMandarin }
        return words > 0 ? .english : nil
    }
}
