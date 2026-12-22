import Foundation

/// 一份腳本範本：現成的段落架構，照著把空格填上自己的內容。
struct ScriptTemplate: Identifiable, Equatable {
    /// 不顯示，給測試和畫面上的識別用。
    let id: String
    /// 按鈕上的名字；套用時標題空著就拿它當標題。
    let name: String
    let body: String
}

/// 編輯頁內文空著時可以選的範本。要加一份、要改字都改這裡。
/// 括號那幾行是提示，底線是要填的地方；使用者填完自己把提示刪掉。
/// 不提醒長度：短影音不限時數。
enum ScriptTemplates {
    /// 每一份的第一行。
    static let note = "（括號裡的字是提示，寫完刪掉。底線的地方換成你的內容。）"

    static let all: [ScriptTemplate] = [
        ScriptTemplate(id: "howto", name: "教一件事", body: note + "\n\n" + howto),
        ScriptTemplate(id: "review", name: "推薦一樣東西", body: note + "\n\n" + review),
        ScriptTemplate(id: "opinion", name: "講一個看法", body: note + "\n\n" + opinion),
        ScriptTemplate(id: "story", name: "講自己的一件事", body: note + "\n\n" + story)
    ]

    private static let howto = """
    （開頭：先講看完會學到什麼）
    ＿＿只要三個步驟就做得完，我做一次給你看。

    （你自己是怎麼學會的）
    我自己＿＿了＿＿，一開始也是＿＿。

    （第一步）
    先＿＿。這裡最容易卡住的是＿＿。

    （第二步）
    再來＿＿。

    （第三步）
    最後＿＿。

    （最多人做錯的地方）
    我看過最多人錯在＿＿，你只要＿＿就不會。

    （結尾：請觀眾做一件事）
    你做到哪一步卡住，留言跟我說。
    """

    private static let review = """
    （開頭：推薦什麼、用多久了）
    這個＿＿我用了＿＿，今天老實講它好不好用。

    （沒有它之前的麻煩）
    以前我＿＿的時候，最煩的就是＿＿。

    （用起來怎麼樣，講你最常用的地方）
    現在我＿＿。我最常用的是＿＿。

    （缺點也講，觀眾才會信）
    它也有我不滿意的地方，＿＿。

    （適合誰、誰不用買）
    如果你也＿＿，可以試試看。＿＿的人就不用了。

    （結尾：請觀眾做一件事）
    你有在用什麼＿＿，留言跟我說。
    """

    private static let opinion = """
    （開頭：直接講你的看法，一句話）
    我覺得＿＿。

    （你為什麼這樣想，講一件親身遇到的事）
    上個月我＿＿，那時候我才發現＿＿。

    （舉一個例子或數字）
    像是＿＿。

    （有人會怎麼反駁，你怎麼回）
    有人會說＿＿。我的想法是＿＿。

    （結尾：丟一個問題給觀眾）
    你呢？你覺得＿＿？
    """

    private static let story = """
    （開頭：從最有畫面的那一刻講起）
    那天我＿＿，結果＿＿。

    （事情是怎麼開始的）
    本來我只是想＿＿。

    （中間出了什麼狀況）
    沒想到＿＿。我當下＿＿。

    （後來怎麼收尾）
    後來我＿＿。

    （這件事之後你改了什麼）
    從那次之後，我＿＿。

    （結尾：請觀眾做一件事）
    你有沒有遇過＿＿？留言跟我說。
    """
}
