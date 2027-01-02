import Foundation

/// 設定裡的「口播語言」。存在 UserDefaults 的是 rawValue，不能改。
enum SpokenChoice: String, CaseIterable, Identifiable {
    /// 看稿子寫哪種語言。
    case auto
    case mandarin, english, japanese, korean

    var id: String { rawValue }

    /// 設定裡選單上的字。
    var label: String { language?.name ?? L("自動") }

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
    /// outline 是沒有稿子、看著提綱講的時候，提綱寫的是哪種語言（outlineLanguage）。畫面是中文的不看它，一律國語。
    static func pick(script: String, choice: SpokenChoice, screen: String, outline: String? = nil) -> SpokenLanguage {
        if let chosen = choice.language { return chosen }
        if let guessed = guess(script) { return guessed }
        if let outline, !screen.hasPrefix("zh") { return .named(outline) }
        if screen.hasPrefix("en") { return .english }
        if screen.hasPrefix("ja") { return .japanese }
        if screen.hasPrefix("ko") { return .korean }
        return .taiwanMandarin
    }

    /// 只看畫面語言猜他會講哪種。還沒有稿子、也還沒設定的地方用（付費頁）。
    static let ofScreen: SpokenLanguage = pick(script: "", choice: .auto, screen: AppLanguage.code)

    /// 照現在的設定和畫面語言挑。
    static func pick(script: String, outline: String? = nil) -> SpokenLanguage {
        pick(script: script, choice: .stored, screen: AppLanguage.code, outline: outline)
    }

    /// 正要錄的各段：有照著唸的稿子就看稿子，只有重點的看重點。
    static func pick(pieces: [ScriptPiece], choice: SpokenChoice, screen: String = AppLanguage.code) -> SpokenLanguage {
        let script: String = pieces.map(\.captionScript).filter { !$0.isEmpty }.joined(separator: "\n")
        return pick(script: script, choice: choice, screen: screen, outline: outlineLanguage(of: pieces))
    }

    /// 提綱寫的是哪種語言（id），跟著影片存進專案。看不出來是 nil。
    static func outlineLanguage(of pieces: [ScriptPiece]) -> String? {
        guard pieces.contains(where: \.isPoint) else { return nil }
        return guess(pieces.map(\.text).joined(separator: "\n"))?.id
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

// MARK: - 畫面上怎麼稱呼、用什麼單位

extension SpokenLanguage {
    /// 給人看的名字。
    var name: String {
        switch id {
        case Self.english.id: return L("英文")
        case Self.japanese.id: return L("日文")
        case Self.korean.id: return L("韓文")
        default: return L("中文")
        }
    }

    /// 「186 字」，英文是「186 個單字」。
    func countText(_ count: Int) -> String {
        usesWords ? L("\(count) 個單字") : L("\(count) 字")
    }

    /// 設定的語速。存的是中文一分鐘幾個字，這裡換成這種語言的，國語原樣。
    func rateText(setting: Double) -> String {
        let rate: Int = Int(readingRate(setting: setting).rounded())
        return usesWords ? L("\(rate) 個單字／分") : L("\(rate) 字／分")
    }

    /// 設定的一行幾個字。英文講幾個字母：一個中文字的寬放得下兩個。
    func lineText(setting: Double) -> String {
        let width: Int = lineWidth(setting: Int(setting))
        return usesWords ? L("\(width * 2) 個字母") : L("\(width) 字")
    }
}
