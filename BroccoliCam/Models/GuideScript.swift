import Foundation

/// 第一次打開時放進腳本列表的那一篇：照著唸一遍，就會錄影了；整理和匯出由完成頁的提示接著帶（FinishTips）。
/// 照這篇錄的第一支是練習，匯出不算免費支數（PassLedger.practice）。
/// 要改字改這裡；`version` 加一，已經拿過舊版的人下次打開會多一篇新的（舊的那篇不動）。
/// 文字草稿和說明在 docs/預設腳本草稿.md。
enum GuideScript {
    /// 改了內文想讓舊使用者也拿到，就加一。
    static let version = 3

    /// 一種語言一篇，照畫面語言挑。整篇用當地人的講法重寫，不逐句翻；要加語言就在 byLanguage 多放一份。
    /// 日文、韓文的在 JapaneseContent.swift、KoreanContent.swift。
    struct Writing {
        let title: String
        let body: String
    }

    /// 外文那幾篇引號裡的鍵名，要跟翻譯表裡那顆鍵的譯文一樣。
    static let byLanguage: [String: Writing] = [
        AppLanguage.source: chinese, "en": english, "ja": japanese, "ko": korean
    ]
    private static let current: Writing = byLanguage[AppLanguage.code] ?? chinese

    static var title: String { current.title }
    static var body: String { current.body }

    // i18n-off: 整篇稿子，別的語言另外寫一份
    private static let chinese = Writing(title: "河馬相機怎麼用", body: """
    先按下面那顆「紅色按鈕」，等倒數完，就跟著這篇唸出來。

    你一開口，字就會跟著聲音往下走。

    你停下來，文字會等你。

    現在先停三秒。

    再繼續唸。放心，等下這三秒會被剪掉。

    如果唸錯了，也不用重錄，同一句再唸一次就好。

    唸完了嗎？再按一次「紅色按鈕」，就可以看看剛剛錄好的影片囉！
    """)

    private static let english = Writing(title: "How to use 河馬相機", body: """
    Tap the red button at the bottom. After the countdown, read this out loud.

    The words move along with your voice.

    When you stop, they wait for you.

    Let's try it. Stop for three seconds.

    Okay, keep going. Don't worry, we'll cut that pause out later.

    Did you mess up a line? You don't have to start over. Just say the same line again.

    When you're done, tap the red button again, and you can watch your video.

    Tap “Auto tidy” to cut the pauses and repeated lines. Check it one more time. Then tap “Export” to save it. That's it!
    """)
    // i18n-on

    /// 這支是不是照這篇錄的練習。只比字和數字，分段、換行、標點不同不影響；改過字就不算。
    /// 每種語言的那篇都比：換過語言的人，舊的那篇還在他的列表裡。
    static func isPractice(_ script: String) -> Bool {
        let said: String = letters(script)
        return byLanguage.values.contains { letters($0.body) == said }
    }

    private static func letters(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber })
    }
}
