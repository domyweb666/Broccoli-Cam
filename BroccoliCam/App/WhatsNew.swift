// 「新功能」頁的文字。更新完第一次打開 App 會顯示一次。
//
// 怎麼加新版本：
// 1. 在最下面的 [ ] 裡加一段，左邊寫版本號，右邊寫幾條短句。新的放最上面。
// 2. 版本號要跟 project.yml 的 MARKETING_VERSION 一樣。
// 3. 那一版沒什麼好說的就不要寫，App 不會顯示新功能頁。
//
// 第一次加的時候，把最下面的 [:] 換成這個格式：
//
//     static let notes: KeyValuePairs<String, [String]> = [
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

enum WhatsNew {
    static let notes: KeyValuePairs<String, [String]> = [:]
}
