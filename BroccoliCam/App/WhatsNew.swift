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
// 一種語言一份，照畫面語言挑。要加語言：照 chinese 的樣子再寫一份，放進 byLanguage。

enum WhatsNew {
    static let notes: KeyValuePairs<String, [String]> = byLanguage[AppLanguage.code] ?? chinese

    private static let byLanguage: [String: KeyValuePairs<String, [String]>] = [AppLanguage.source: chinese]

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
    // i18n-on
}
