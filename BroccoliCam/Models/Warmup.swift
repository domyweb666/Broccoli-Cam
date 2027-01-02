import Foundation

/// 錄前暖身：對著鏡頭會緊張的人，開錄前花半分鐘呼吸、開嗓、唸一句繞口令、笑一下。
/// 這裡只放步驟、每一拍的字和秒數，純資料。畫面在 Views/WarmupView.swift，單元測試在 BroccoliCamTests/WarmupTests.swift。
/// 只有使用者按「暖身」才開始；暖身期間不錄音、不錄影、不存東西。說明見 docs/錄前暖身.md。
enum Warmup {
    /// 一拍：畫面上的大字、跟著做的小字、多久。
    struct Beat: Equatable {
        /// 大字（吸氣、啊、繞口令那句）。
        let text: String
        /// 底下的小字，沒有是空字串。
        let hint: String
        let seconds: Double
        /// 呼吸圈這一拍要變大（吸氣）還是變小（吐氣）；不是呼吸是 nil。
        var grows: Bool?
    }

    enum Kind: String, CaseIterable {
        case breathe
        case vowels
        case twister
        case smile
    }

    /// 一步：上面那行標題，和照順序跑的幾拍。
    struct Step: Equatable {
        let kind: Kind
        let title: String
        let beats: [Beat]
        /// 這一步可以按「下一步」提早往下（繞口令唸完了）。
        var canAdvance: Bool = false

        var seconds: Double { beats.reduce(0) { $0 + $1.seconds } }
    }

    static let inhale: Double = 3
    static let exhale: Double = 4
    static let breaths = 2
    static let vowelSeconds: Double = 2
    /// 繞口令最多等多久，沒按「下一步」就自己往下。
    static let twisterSeconds: Double = 10
    static let smileSeconds: Double = 3

    /// 開口唸的字，一種語言一份。現在先照畫面語言挑；要加語言就在 byLanguage 多放一份。
    /// 日文、韓文的在 JapaneseContent.swift、KoreanContent.swift。
    struct Writing {
        /// 拉長音唸的三個母音，照這個順序。
        let vowels: [String]
        /// 繞口令：民間流傳的短句，沒有作者、沒有出處。單元測試會擋重複和太長的。
        let twisters: [String]
    }

    static let byLanguage: [String: Writing] = [
        AppLanguage.source: chinese, "en": english, "ja": japanese, "ko": korean
    ]
    private static let current: Writing = byLanguage[AppLanguage.code] ?? chinese

    static var vowels: [String] { current.vowels }
    static var twisters: [String] { current.twisters }

    // i18n-off: 開口唸的字，別的語言另外寫一份
    private static let chinese = Writing(vowels: ["啊", "咿", "嗚"], twisters: [
        "四是四，十是十，十四是十四，四十是四十",
        "吃葡萄不吐葡萄皮，不吃葡萄倒吐葡萄皮",
        "紅鳳凰，粉鳳凰，紅粉鳳凰花鳳凰",
        "黑化肥發灰，灰化肥發黑",
        "八百標兵奔北坡，炮兵並排北邊跑",
        "牛郎年年戀劉娘，劉娘連連念牛郎",
        "扁擔長，板凳寬，扁擔綁在板凳上"
    ])

    private static let english = Writing(vowels: ["Ah", "Ee", "Oo"], twisters: [
        "Red leather, yellow leather, red leather, yellow leather",
        "Unique New York, unique New York, you know you need unique New York",
        "She sells seashells by the seashore",
        "Peter Piper picked a peck of pickled peppers",
        "The lips, the teeth, the tip of the tongue",
        "How much wood would a woodchuck chuck if a woodchuck could chuck wood?",
        "Toy boat, toy boat, toy boat"
    ])
    // i18n-on

    /// 整套暖身。twister 是這次要唸的那句（預設隨機挑）。
    static func steps(twister: String = twisters.randomElement() ?? twisters[0]) -> [Step] {
        var breathing: [Beat] = []
        for _ in 0..<breaths {
            breathing.append(Beat(text: L("吸氣"), hint: L("用鼻子慢慢吸"), seconds: inhale, grows: true))
            breathing.append(Beat(text: L("吐氣"), hint: L("嘴巴慢慢吐"), seconds: exhale, grows: false))
        }
        return [
            Step(kind: .breathe, title: L("先呼吸兩次"), beats: breathing),
            Step(kind: .vowels, title: L("拉長音，唸出聲"),
                 beats: vowels.map { Beat(text: $0, hint: L("嘴巴張大，拉長一點"), seconds: vowelSeconds) }),
            Step(kind: .twister, title: L("唸一句繞口令"),
                 beats: [Beat(text: twister, hint: L("慢慢唸，咬字清楚就好"), seconds: twisterSeconds)],
                 canAdvance: true),
            Step(kind: .smile, title: L("對鏡頭笑一下"),
                 beats: [Beat(text: L("笑一下"), hint: L("看著鏡頭，像看著朋友"), seconds: smileSeconds)])
        ]
    }

    /// 整套最長多久（繞口令照最長算）。
    static var totalSeconds: Double {
        steps(twister: twisters[0]).reduce(0) { $0 + $1.seconds }
    }
}
