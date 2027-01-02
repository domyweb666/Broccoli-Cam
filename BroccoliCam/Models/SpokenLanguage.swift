import Foundation
import NaturalLanguage

/// 口播講哪種語言。換一種語言就得換的規則都在這裡：辨識、比對用的音、斷句、口頭禪、重點字、數字、字型。
/// 跟畫面用哪種語言（AppLanguage）是兩回事。
///
/// 加一種語言：照下面的欄位填一套 `static let`，再讓 current 挑得到它。有預設值的可以先不填，那一項功能就是關著。
/// 對位、切句的主演算法不在這裡，它們只從這裡拿規則。
struct SpokenLanguage: Sendable {
    /// 快取用它分開不同語言，每一套都要不一樣。
    var id: String

    // MARK: - 辨識

    var locale: Locale
    /// 系統的新引擎會給「差不多的語言」，這裡判斷給的對不對。
    var matchesRecognizer: @Sendable (Locale) -> Bool
    /// 還沒量到這個人講多快之前先用的語速（一分鐘幾個音）。
    var charsPerMinute: Double

    // MARK: - 字和字型

    /// CoreText 的語言標籤：缺字要借別的字型時，借哪一種字形。
    var textLanguage: String
    /// 系統斷詞、認詞性用的語言。
    var tokenizerLanguage: NLLanguage
    /// 字幕可以選的字型，照畫面上的順序。
    var captionFonts: [CaptionFont]
    /// 沒選過字型時用的，也是別的字型還沒下載好時先頂著的。要挑手機裡本來就有的。
    var defaultFont: CaptionFont

    // MARK: - 比對用的音（SpokenKeys、CaptionAligner）

    /// 阿拉伯數字的音，寫數字和寫字才對得上。沒列的照原樣。
    var digitSounds: [Character: String] = [:]
    /// 一個字變成比對用的音。只會拿英文以外的文字來問；英文字母一律轉小寫。
    var sound: @Sendable (Character) -> String = { String($0).lowercased() }
    /// 常分不清的音換成同一個。
    var looseSound: @Sendable (String) -> String = { $0 }
    /// 對字幕時不算字數的字。
    var weightlessLetters: Set<Character> = []

    // MARK: - 斷句（CaptionBreaker、SpeechLead）

    /// 一定斷句的標點。
    var sentenceMarks: Set<Character>
    /// 跟讀時畫面先走一步，走到這些標點就停。換行一定停，不用列。
    var speechStops: Set<Character>
    /// 句子中間的停頓。
    var pauseMarks: Set<Character>
    /// 太短的兩句併成一行時夾在中間的，要含一個 pauseMarks。
    var sentenceJoiner: String
    /// 黏著前一個字、黏著後一個字的符號。
    var closers: Set<Character> = []
    var openers: Set<Character> = []
    /// 不放在句首的語助詞。
    var particles: Set<Character> = []
    /// 盡量不放在行尾的字。
    var clinging: Set<Character> = []

    // MARK: - 口頭禪（FillerWords）。英文字母用小寫

    /// 語助詞，連著的算一處。
    var fillerSounds: [[Character]] = []
    /// 句子外面單獨出現才算的語助詞。
    var looseSounds: [[Character]] = []
    /// 常常是正常用詞的，長的排前面。
    var fillerPhrases: [[Character]] = []

    // MARK: - 重點字（CaptionEmphasis）

    /// 一句裡的數字與數量詞，照出現的順序。
    var numberWords: @Sendable (String) -> [String] = { _ in [] }
    /// 重複也不放大的詞。英文的用小寫。
    var stopWords: Set<String> = []
    /// 開頭是這些字的詞、兩個字而且結尾是這些字的詞，不放大。英文詞不看這兩個。
    var skippedStarts: Set<Character> = []
    var skippedEnds: Set<Character> = []

    // MARK: - 講的和稿子不一樣（CaptionDoubtFinder）。留空就不查那一項

    /// 一段話裡的數字。
    var numbers: @Sendable (String) -> [SpokenNumber] = { _ in [] }
    /// 只留數字和單位的字，寫法統一，拿來比兩段話是不是同一串數字。
    var numberSpelling: @Sendable (ArraySlice<Character>) -> String = { _ in "" }
    /// 相反的字。
    var opposites: [Character: Set<Character>] = [:]
    /// 否定的字。
    var negations: Set<Character> = []
    /// 第幾個字真的在否定（「不過」的「不」不算）。
    var isNegation: @Sendable ([Character], Int) -> Bool = { _, _ in false }
}

extension SpokenLanguage {
    /// 現在用的。只有一套，之後要給人選語言就改這裡。
    static var current: SpokenLanguage { taiwanMandarin }

    /// 台灣國語。
    static let taiwanMandarin = SpokenLanguage(
        id: "zh-TW",
        locale: Locale(identifier: "zh-TW"),
        matchesRecognizer: { CaptionEngines.isTaiwanMandarin($0) },
        charsPerMinute: 220,
        textLanguage: "zh-Hant",
        tokenizerLanguage: .traditionalChinese,
        captionFonts: CaptionFont.allCases,
        defaultFont: .pingfang,
        digitSounds: mandarinDigitSounds,
        sound: { SpokenKeys.pinyin($0) },
        looseSound: { CaptionAligner.loose($0) },
        weightlessLetters: mandarinWeightless,
        sentenceMarks: mandarinSentenceMarks,
        speechStops: mandarinSpeechStops,
        pauseMarks: mandarinPauseMarks,
        sentenceJoiner: "，",
        closers: mandarinClosers,
        openers: mandarinOpeners,
        particles: mandarinParticles,
        clinging: mandarinClinging,
        fillerSounds: mandarinFillerSounds,
        looseSounds: mandarinLooseSounds,
        fillerPhrases: mandarinFillerPhrases,
        numberWords: { CaptionEmphasis.mandarinNumberWords(in: $0) },
        stopWords: mandarinStopWords.union(latinStopWords),
        skippedStarts: mandarinSkippedStarts,
        skippedEnds: mandarinSkippedEnds,
        numbers: { SpokenNumbers.values(in: $0) },
        numberSpelling: { SpokenNumbers.spelling($0) },
        opposites: CaptionDoubtFinder.opposites,
        negations: CaptionDoubtFinder.negations,
        isNegation: { CaptionDoubtFinder.isNegation($0, $1) }
    )
}

// MARK: - 台灣國語的詞表

// i18n-off: 拿來比對的中文詞，不是畫面上的字
extension SpokenLanguage {
    /// 稿子寫 3、聽到三（或反過來）是同一個音。
    private static let mandarinDigitSounds: [Character: String] = [
        "0": "ling", "1": "yi", "2": "er", "3": "san", "4": "si",
        "5": "wu", "6": "liu", "7": "qi", "8": "ba", "9": "jiu"
    ]

    private static let mandarinSentenceMarks: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "…", "⋯", "\n"]
    private static let mandarinPauseMarks: Set<Character> = ["，", "、", "：", "—", "─", ",", ":"]
    private static let mandarinClosers: Set<Character> = [
        "」", "』", "）", "》", "〉", "】", ")", "]", "}", "\u{201D}", "\u{2019}",
        "%", "％", "℃", "°", "～"
    ]
    private static let mandarinOpeners: Set<Character> = [
        "「", "『", "（", "《", "〈", "【", "(", "[", "{", "\u{201C}", "\u{2018}",
        "$", "＄"
    ]
    /// 不放在句首的語助詞。
    private static let mandarinParticles: Set<Character> = ["的", "了", "嗎", "呢", "吧", "啊", "啦", "嘛", "喔", "呀", "耶"]

    /// 後面還有話的字，盡量不放在行尾（「都很忙卻｜覺得」）。
    private static let mandarinClinging: Set<Character> = [
        "我", "你", "他", "她", "它", "這", "那", "每", "一", "卻", "但", "和", "跟", "與", "就", "也", "都", "很",
        "在", "是", "把", "被", "讓", "給", "從", "對", "不", "沒", "要", "會"
    ]

    /// 句號、問號、驚嘆號、分號、刪節號；換行另外算。逗號不算，可以走過去。
    private static let mandarinSpeechStops: Set<Character> = ["。", "．", ".", "？", "?", "！", "!", "；", ";", "…"]

    /// 句子裡的語助詞。連著的算一處。
    private static let mandarinFillerSounds: [[Character]] = [["嗯"], ["呃"], ["ㄜ"]]
    /// 句子外面單獨出現才算的：「好啊」「對喔」的啊、喔是正常講話。跟對字幕時不算字數的那幾個一樣（CaptionAligner）。
    private static let mandarinLooseSounds: [[Character]] = [
        ["嗯"], ["呃"], ["ㄜ"], ["啊"], ["欸"], ["ㄟ"], ["喔"], ["哦"], ["唉"]
    ]
    /// 常常是正常用詞的。長的排前面，「就是說」才不會被拆成「就是」。
    private static let mandarinFillerPhrases: [[Character]] = ["就是說", "那個", "然後", "就是"].map { Array($0) }
    /// 對字幕時不算字數的。
    private static let mandarinWeightless: Set<Character> = ["嗯", "啊", "呃", "欸", "喔", "哦", "唉", "ㄜ", "ㄟ"]

    /// 虛詞、代名詞、連接詞、口頭禪，還有太泛的詞。這些就算重複也不放大。
    private static let mandarinStopWords: Set<String> = [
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
    private static let latinStopWords: Set<String> = [
        "the", "and", "but", "for", "you", "your", "are", "was", "this", "that", "with", "have", "not",
        "can", "just", "like", "okay", "yeah"
    ]

    /// 兩個字的詞最後一個字是這些，多半是語助詞（「好了」「對啊」）。
    private static let mandarinSkippedEnds: Set<Character> = ["了", "嗎", "呢", "吧", "啊", "呀", "喔", "哦", "嘛", "啦", "囉"]
    /// 開頭是指示代名詞的（「這本」「那邊」「哪次」）。
    private static let mandarinSkippedStarts: Set<Character> = ["這", "那", "哪", "我", "你", "妳", "他", "她", "它"]
}
// i18n-on
