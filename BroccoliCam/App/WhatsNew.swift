// 「新功能」頁的文字。更新完第一次打開 App 會顯示一次。
//
// 怎麼加新版本：
// 1. 在最下面的 [ ] 裡加一段，左邊寫版本號，右邊寫幾條短句。新的放最上面。
// 2. 版本號要跟 project.yml 的 MARKETING_VERSION 一樣。
// 3. 那一版沒什麼好說的就不要寫，App 不會顯示新功能頁。
//
// 第一次加的時候，把最下面的 [:] 換成這個格式：
//
//     private static let chinese: KeyValuePairs<String, [String]> = [
//         "1.2": [
//             "第一條短句。",
//             "第二條短句。"
//         ],
//         "1.1": [
//             "第一條短句。"
//         ]
//     ]
//
// 1.0 是第一版，沒有舊版可以更新上來，不用寫。
//
// 一種語言一份，照畫面語言挑。加新版本時每一份都要加，條數一樣（EnglishContentTests、JapaneseKoreanContentTests 會對）。
// 中文、英文在這個檔；日文、韓文在 Models/JapaneseContent.swift、KoreanContent.swift。
// 要加語言：照 chinese 的樣子再寫一份，放進 byLanguage。

enum WhatsNew {
    static let notes: KeyValuePairs<String, [String]> = byLanguage[AppLanguage.code] ?? chinese

    static let byLanguage: [String: KeyValuePairs<String, [String]>] = [
        AppLanguage.source: chinese, "en": english, "ja": japanese, "ko": korean
    ]

    // i18n-off: 整份內容，別的語言另外寫一份
    private static let chinese: KeyValuePairs<String, [String]> = [
        "1.2": [
            "拍的時候，畫面鋪滿整個螢幕，字和按鍵變少了。",
            "頭像框要自己打開：按錄影鍵右邊的「拍攝模式」。",
            "分段錄影時，時間旁邊看得到錄到第幾段。",
            "字幕清單點開一句，再點一下字就能改，也能原地拆成兩句。",
            "要存影片，按右上角的「匯出」，再按「存到照片」。"
        ],
        "1.1": [
            "花椰菜相機改名叫河馬相機，你的稿子和影片都還在。",
            "不知道怎麼開頭？新增腳本時按「全部範本」，有 13 份可以挑。",
            "影片可以自動推近，也可以在句子上配圖。",
            "字幕多了三款樣式，字型也能換。",
            "到設定的「我的風格」選好，之後的影片都會自動套用。",
            "稿子和範本可以在設定匯出成一個檔案，換手機再匯入。"
        ]
    ]

    private static let english: KeyValuePairs<String, [String]> = [
        "1.2": [
            "The camera fills the whole screen now, with fewer words and buttons.",
            "The face guide is off until you turn it on. Tap “Recording mode” to the right of the record button.",
            "When you record in parts, the part you're on shows next to the time.",
            "Tap a line in the captions list, then tap the words to edit them. You can split a line in two right there.",
            "To save a video, tap “Export” at the top right, then tap “Save to Photos”."
        ],
        "1.1": [
            "The app has a new name: 河馬相機. Your scripts and videos are all still here.",
            "Not sure how to start? Tap “All templates” in a new script. There are 13 to pick from.",
            "Your videos can zoom in on their own, and you can add a picture to a line.",
            "Captions have three new styles, and you can change the font.",
            "Set up “My style” in Settings, and every new video will use it.",
            "You can export your scripts and templates as one file in Settings, then import it on your new phone."
        ]
    ]
    // i18n-on
}
