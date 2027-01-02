import Foundation

/// 範本頁分的四類，照這個順序排。
enum TemplateCategory: String, CaseIterable, Identifiable {
    case teach
    case recommend
    case talk
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .teach: return L("教學")
        case .recommend: return L("推薦")
        case .talk: return L("聊天")
        case .about: return L("介紹")
        }
    }
}

/// 一份內建的腳本範本：現成的段落架構，照著把空格填上自己的內容。
struct ScriptTemplate: Identifiable, Equatable {
    /// 不顯示。使用者改過的內容用這個 id 對回來（TemplateLibrary），上架之後不能改、不能換給別份用。
    let id: String
    /// 按鈕上的名字；套用時標題空著就拿它當標題。
    let name: String
    let category: TemplateCategory
    /// 範本頁名字下面那行小字。
    let subtitle: String
    let body: String
}

/// 內建的範本。要加一份、要改字都改這裡；名字和順序可以改，id 不行。
/// 括號那幾行是提示，底線是要填的地方；使用者填完自己把提示刪掉。
/// 不提醒長度：短影音不限時數。
enum ScriptTemplates {
    /// 一種語言一套內文，照畫面語言挑。整篇用當地人的講法重寫，不逐句翻；要加語言就在 byLanguage 多放一套。
    /// 日文、韓文的在 JapaneseContent.swift、KoreanContent.swift。
    /// 提示行一樣用全形（），要填的地方一樣用＿，範本頁靠這兩個認（TemplateLine）。
    struct Writing {
        let note: String
        /// 鑰匙是範本的 id。
        let bodies: [String: String]
    }

    static let byLanguage: [String: Writing] = [
        AppLanguage.source: chinese, "en": english, "ja": japanese, "ko": korean
    ]
    private static let current: Writing = byLanguage[AppLanguage.code] ?? chinese

    /// 每一份的第一行。
    static var note: String { current.note }

    static let all: [ScriptTemplate] = [
        make(id: "howto", name: L("教一件事"), category: .teach, subtitle: L("分三步，邊做邊講")),
        make(id: "review", name: L("推薦一樣東西"), category: .recommend, subtitle: L("講好用的地方，也講缺點")),
        make(id: "opinion", name: L("講一個看法"), category: .talk, subtitle: L("先講你怎麼想，再講為什麼")),
        make(id: "story", name: L("講自己的一件事"), category: .talk, subtitle: L("講一件你遇過的事")),
        make(id: "three", name: L("整理三個重點"), category: .teach, subtitle: L("一次講三個方法")),
        make(id: "mistake", name: L("大家常做錯的事"), category: .teach, subtitle: L("講一個常見的錯，再講怎麼改")),
        make(id: "answer", name: L("回答觀眾的問題"), category: .teach, subtitle: L("把留言或私訊拿出來回")),
        make(id: "compare", name: L("兩個選一個"), category: .recommend, subtitle: L("比較兩樣東西，講你選哪個")),
        make(id: "book", name: L("說一本書"), category: .recommend, subtitle: L("講書裡的一件事，不用講完整本")),
        make(id: "trial", name: L("我試了幾天"), category: .recommend, subtitle: L("自己試一件事，講試完的結果")),
        make(id: "news", name: L("聊一則新聞"), category: .talk, subtitle: L("講發生什麼事，再講你怎麼看")),
        make(id: "intro", name: L("自我介紹"), category: .about, subtitle: L("新帳號第一支，或放在置頂")),
        make(id: "event", name: L("宣傳活動或課程"), category: .about, subtitle: L("講時間、內容、怎麼報名"))
    ]

    /// 第一行補上說明。分開寫成一個函式，13 份串在同一個陣列裡編譯器才算得完。
    private static func make(id: String, name: String, category: TemplateCategory,
                             subtitle: String) -> ScriptTemplate {
        // 那種語言漏寫了哪一份，就先用中文的。
        let text: String = current.bodies[id] ?? chinese.bodies[id] ?? ""
        return ScriptTemplate(id: id, name: name, category: category, subtitle: subtitle, body: "\(note)\n\n\(text)")
    }

    // i18n-off: 整篇範本，別的語言另外寫一套
    private static let chinese = Writing(
        note: "（括號裡的字是提示，寫完刪掉。底線的地方換成你的內容。）",
        bodies: [
            "howto": howto,
            "review": review,
            "opinion": opinion,
            "story": story,
            "three": three,
            "mistake": mistake,
            "answer": answer,
            "compare": compare,
            "book": book,
            "trial": trial,
            "news": news,
            "intro": intro,
            "event": event
        ]
    )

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

    private static let three = """
    （開頭：你做這件事多久了）
    我＿＿了＿＿年，今天講三個我現在還在用的方法。

    （第一個，放最好用的）
    第一個，＿＿。我自己是＿＿的時候用。

    （第二個）
    第二個，＿＿。

    （第三個）
    第三個，＿＿。這個比較少人講。

    （幫觀眾挑一個先做）
    先挑一個就好。我會選＿＿，因為＿＿。

    （結尾：請觀眾做一件事）
    你要先試哪一個，留言跟我說。
    """

    private static let mistake = """
    （開頭：直接講哪裡做錯）
    ＿＿的時候先不要＿＿。我以前就是這樣，結果＿＿。

    （你看到的樣子）
    我最常看到有人＿＿，後來就＿＿。

    （怎麼改，給一個馬上能做的動作）
    你可以改成＿＿。

    （做一次給觀眾看）
    像我現在這樣，＿＿。

    （結尾：請觀眾做一件事）
    你也這樣做過嗎？留言跟我說。
    """

    private static let answer = """
    （開頭：把問題唸出來）
    有人問我，＿＿？

    （先給答案，一句話）
    我的答案是＿＿。

    （你為什麼這樣回答）
    我自己＿＿的時候，＿＿。

    （什麼人要用別的做法）
    如果你是＿＿，那就＿＿。

    （結尾：請觀眾做一件事）
    還有什麼想問的，寫在留言，我下一支回你。
    """

    private static let compare = """
    （開頭：先講你選哪一個）
    ＿＿跟＿＿我都用過，我會選＿＿。

    （第一個哪裡好、哪裡不好）
    ＿＿好在＿＿，不過＿＿。

    （第二個哪裡好、哪裡不好）
    ＿＿好在＿＿，不過＿＿。

    （差多少，講數字）
    兩個差＿＿。

    （誰適合哪一個）
    你如果＿＿，就選＿＿。

    （結尾：請觀眾做一件事）
    你現在用哪一個，留言跟我說。
    """

    private static let book = """
    （開頭：書裡你最想講的那件事）
    我最近看了＿＿，裡面有一件事我一直記著，＿＿。

    （作者是誰，一句就好）
    作者＿＿以前是＿＿。

    （書裡的例子，用你自己的話講）
    他在書裡講到＿＿。

    （你自己的生活裡哪裡用得到）
    我看到這段就想到我自己，＿＿。後來我改成＿＿。

    （誰適合看）
    你如果最近也在＿＿，可以找來看。

    （結尾：請觀眾做一件事）
    你最近在看哪一本，留言跟我說。
    """

    private static let trial = """
    （開頭：試了什麼、幾天、結果怎樣）
    我連續＿＿天＿＿，結果＿＿。

    （為什麼想試）
    我會想試，是因為＿＿。

    （前幾天的樣子）
    前＿＿天我＿＿，最難的是＿＿。

    （後來變怎樣，有數字就講數字）
    到了第＿＿天，＿＿。

    （你會不會繼續）
    我之後會＿＿。

    （結尾：請觀眾做一件事）
    你想看我試什麼，留言給我。
    """

    private static let news = """
    （開頭：發生什麼事，一句話講完）
    這幾天很多人在講＿＿。

    （經過，講之前先查過）
    事情是這樣，＿＿。

    （跟觀眾有什麼關係）
    跟你有關的地方是＿＿。

    （你怎麼看）
    我覺得＿＿。

    （結尾：丟一個問題給觀眾）
    換成是你，你會＿＿嗎？
    """

    private static let intro = """
    （開頭：名字和你在做什麼）
    我是＿＿，我在做＿＿。

    （講一件你做過的事，觀眾才記得住你）
    我做過最＿＿的一件事是＿＿。

    （怎麼開始的）
    我會開始做這個，是因為＿＿。

    （這個帳號會講什麼）
    之後我會在這裡講＿＿。

    （結尾：請觀眾做一件事）
    你想先聽哪一個，留言跟我說。
    """

    private static let event = """
    （開頭：誰會需要）
    你如果最近也在＿＿，這支是拍給你的。

    （是什麼、什麼時候）
    我辦了一個＿＿，時間是＿＿。

    （會做什麼，講細節）
    那天我會帶你＿＿，結束的時候你會有＿＿。

    （誰不用來）
    已經會＿＿的人就不用來了。

    （多少錢、到什麼時候、去哪報名）
    費用是＿＿，報名到＿＿，連結在＿＿。

    （結尾：請觀眾做一件事）
    有問題留言問我。
    """

    private static let english = Writing(
        note: "（The lines in parentheses are tips. Delete them when you're done. Fill in the blanks with your own words.）",
        bodies: [
            "howto": englishHowto,
            "review": englishReview,
            "opinion": englishOpinion,
            "story": englishStory,
            "three": englishThree,
            "mistake": englishMistake,
            "answer": englishAnswer,
            "compare": englishCompare,
            "book": englishBook,
            "trial": englishTrial,
            "news": englishNews,
            "intro": englishIntro,
            "event": englishEvent
        ]
    )

    private static let englishHowto = """
    （Opening: say what people will learn）
    You can ＿＿ in just three steps. Watch me do it.

    （How you learned it yourself）
    I've been ＿＿ for ＿＿. When I started, I ＿＿ too.

    （Step one）
    First, ＿＿. The part where most people get stuck is ＿＿.

    （Step two）
    Next, ＿＿.

    （Step three）
    Last, ＿＿.

    （The mistake most people make）
    The mistake I see the most is ＿＿. Just ＿＿, and you'll be fine.

    （Ending: ask viewers to do one thing）
    Which step are you stuck on? Tell me in the comments.
    """

    private static let englishReview = """
    （Opening: what it is, and how long you've used it）
    I've been using this ＿＿ for ＿＿. Here's my honest review.

    （What bugged you before you had it）
    Before this, every time I ＿＿, the worst part was ＿＿.

    （What it's like to use. Talk about the part you use most）
    Now I ＿＿. The part I use the most is ＿＿.

    （Say what's bad too, so people trust you）
    It's not perfect, though. ＿＿.

    （Who it's for, and who can skip it）
    If you ＿＿ too, give it a try. If you ＿＿, you can skip it.

    （Ending: ask viewers to do one thing）
    What ＿＿ do you use? Tell me in the comments.
    """

    private static let englishOpinion = """
    （Opening: say what you think, in one sentence）
    I'm just going to say it. I think ＿＿.

    （Why you think so. Share something that happened to you）
    Last month, I ＿＿. That's when I realized ＿＿.

    （Give an example or a number）
    For example, ＿＿.

    （What people might say back, and your answer）
    Some people will say ＿＿. Here's how I see it: ＿＿.

    （Ending: ask viewers a question）
    What about you? Do you think ＿＿?
    """

    private static let englishStory = """
    （Opening: start with the moment people can picture best）
    So there I was, ＿＿, and then ＿＿.

    （How it all started）
    All I wanted to do was ＿＿.

    （What went wrong）
    Then, out of nowhere, ＿＿. Right then, I ＿＿.

    （How it ended）
    In the end, I ＿＿.

    （What you changed after that）
    Ever since that day, I ＿＿.

    （Ending: ask viewers to do one thing）
    Have you ever ＿＿? Tell me in the comments.
    """

    private static let englishThree = """
    （Opening: how long you've been doing this）
    I've been ＿＿ for ＿＿ years. Here are three tips I still use today.

    （Number one: start with your best tip）
    Number one: ＿＿. I use this when I ＿＿.

    （Number two）
    Number two: ＿＿.

    （Number three）
    Number three: ＿＿. Not many people talk about this one.

    （Pick one for viewers to start with）
    Don't try all three at once. Just pick one. I'd start with ＿＿, because ＿＿.

    （Ending: ask viewers to do one thing）
    Which one will you try first? Tell me in the comments.
    """

    private static let englishMistake = """
    （Opening: go straight to the mistake）
    When you ＿＿, don't ＿＿. I used to do that too, and ＿＿.

    （What it looks like）
    I see this all the time. People ＿＿, and then ＿＿.

    （How to fix it. Give one thing they can do right now）
    Do this instead: ＿＿.

    （Show it on camera）
    Here, watch me do it. ＿＿.

    （Ending: ask viewers to do one thing）
    Have you done this too? Tell me in the comments.
    """

    private static let englishAnswer = """
    （Opening: read the question out loud）
    Someone asked me, ＿＿?

    （Answer first, in one sentence）
    The short answer is ＿＿.

    （Why that's your answer）
    When I ＿＿, ＿＿.

    （Who should do something else）
    But if you're ＿＿, then ＿＿.

    （Ending: ask viewers to do one thing）
    Got another question? Leave it in the comments, and I'll answer it in my next video.
    """

    private static let englishCompare = """
    （Opening: say which one you'd pick）
    I've used both ＿＿ and ＿＿. I'd go with ＿＿.

    （The first one: what's good and what's not）
    The good thing about ＿＿ is ＿＿. The bad thing is ＿＿.

    （The second one: what's good and what's not）
    The good thing about ＿＿ is ＿＿. The bad thing is ＿＿.

    （How far apart they are. Use a number）
    The difference between the two is ＿＿.

    （Who each one is for）
    If you ＿＿, get ＿＿.

    （Ending: ask viewers to do one thing）
    Which one do you use? Tell me in the comments.
    """

    private static let englishBook = """
    （Opening: the one thing from the book you want to share）
    I just read ＿＿, and there's one thing I can't stop thinking about: ＿＿.

    （Who wrote it. One sentence is enough）
    The author, ＿＿, used to be ＿＿.

    （An example from the book, in your own words）
    There's a part in the book about ＿＿.

    （Where it fits in your own life）
    It made me think about myself, because I ＿＿. So now I ＿＿.

    （Who should read it）
    If you've been ＿＿ lately too, this book is worth a read.

    （Ending: ask viewers to do one thing）
    What are you reading right now? Tell me in the comments.
    """

    private static let englishTrial = """
    （Opening: what you tried, for how long, and how it went）
    I did this for ＿＿ days in a row: ＿＿. Here's what happened: ＿＿.

    （Why you wanted to try it）
    I wanted to try it because ＿＿.

    （What the first few days were like）
    For the first ＿＿ days, I ＿＿. The hardest part was ＿＿.

    （What changed later. If you have a number, use it）
    By day ＿＿, ＿＿.

    （Will you keep going?）
    From now on, I'm going to ＿＿.

    （Ending: ask viewers to do one thing）
    What should I try next? Tell me in the comments.
    """

    private static let englishNews = """
    （Opening: what happened, in one sentence）
    A lot of people are talking about ＿＿ right now.

    （The story. Check the facts before you talk about it）
    Here's what happened. ＿＿.

    （What it has to do with your viewers）
    Here's why it matters to you. ＿＿.

    （What you think）
    Here's what I think. ＿＿.

    （Ending: ask viewers a question）
    If it were you, would you ＿＿?
    """

    private static let englishIntro = """
    （Opening: your name and what you do）
    Hi, I'm ＿＿, and I ＿＿.

    （One thing you've done, so people remember you）
    The most ＿＿ thing I've ever done is ＿＿.

    （How you got started）
    I got into this because ＿＿.

    （What you'll talk about on this account）
    On this account, I'll be talking about ＿＿.

    （Ending: ask viewers to do one thing）
    What do you want to hear about first? Tell me in the comments.
    """

    private static let englishEvent = """
    （Opening: who needs this）
    If you've been ＿＿ lately, this video is for you.

    （What it is, and when）
    I'm hosting ＿＿. It's on ＿＿.

    （What you'll do there. Be specific）
    I'll show you how to ＿＿. By the end, you'll have ＿＿.

    （Who can skip it）
    If you already know how to ＿＿, you don't need this one.

    （The price, the deadline, and where to sign up）
    It costs ＿＿. Sign up by ＿＿. The link is in ＿＿.

    （Ending: ask viewers to do one thing）
    Any questions? Ask me in the comments.
    """
    // i18n-on
}
