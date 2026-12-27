import Foundation

/// 第一次打開時放進腳本列表的那一篇：照著唸一遍，就會錄影了；整理和匯出由完成頁的提示接著帶（FinishTips）。
/// 照這篇錄的第一支是練習，匯出不算免費支數（PassLedger.practice）。
/// 要改字改這裡；`version` 加一，已經拿過舊版的人下次打開會多一篇新的（舊的那篇不動）。
/// 文字草稿和說明在 docs/預設腳本草稿.md。
enum GuideScript {
    /// 改了內文想讓舊使用者也拿到，就加一。
    static let version = 2

    static let title = "Expertake 怎麼用"

    static let body = """
    先按下面那顆紅色的鍵，倒數完照著這篇唸出來。

    你一開口，字就跟著你的聲音往下走。你停下來，字會等你。

    現在停三秒，再往下唸。等一下這三秒會被剪掉。

    唸錯了也不用重來，同一句再唸一次就好。

    唸到這裡就可以了。再按一次紅色的鍵，看看你剛剛錄的影片。
    """

    /// 這支是不是照這篇錄的練習。只比字和數字，分段、換行、標點不同不影響；改過字就不算。
    static func isPractice(_ script: String) -> Bool {
        letters(script) == letters(body)
    }

    private static func letters(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber })
    }
}
