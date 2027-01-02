import Foundation

// MARK: - 後製額度（純邏輯）
//
// 拍攝和存原片永遠免費；後製成品（剪過、補錄過、聲音優化過、燒了字幕、字幕檔、後製成品的封面）送幾支，之後一次買斷。
// 這個檔只管「能不能帶出去」「要不要記一支」和畫面上的字，不碰 StoreKit、鑰匙圈，單元測試直接測。
// 跟 Apple 買、查有沒有買過在 Services/PurchaseStore.swift；存在哪裡在 Services/PassVault.swift。

/// 買了沒，照上次跟 Apple 確認過的結果。
enum PassStanding: String, Codable {
    /// 從來沒確認過（重裝之後一直沒網路）。先放行，不把付過錢的人擋在外面。
    case unknown
    /// 問到了，沒有買（或退款了）。
    case notOwned
    /// 買過。
    case owned
}

/// 跟 Apple 查到的購買紀錄。
enum PassEvidence {
    /// 有一筆驗證過、沒退款的。
    case owned
    /// 買過，但退款了。
    case refunded
    /// 有紀錄，可是驗證沒過。不能說買過，也不能說沒買過。
    case unverified
    /// 什麼都沒查到。
    case nothing

    /// 查完要改成什麼。nil 是維持原樣。reached：確定連得到 Apple。
    /// 確認買過的人，只有查到退款才收回。Apple 偶爾查不到買過的紀錄，不能因為這樣把付過錢的人擋住。
    func standing(from current: PassStanding, reached: Bool) -> PassStanding? {
        switch self {
        case .owned: return .owned
        case .refunded: return .notOwned
        case .unverified: return nil
        case .nothing: return reached && current != .owned ? .notOwned : nil
        }
    }
}

/// 用掉免費額度的一支影片，照字幕專案的編號記。剪掉幾處、少幾秒給付費頁加總用。
struct PassEntry: Codable, Equatable {
    let project: UUID
    var cuts: Int
    var removed: Double

    init(project: UUID, cuts: Int = 0, removed: Double = 0) {
        self.project = project
        self.cuts = max(0, cuts)
        self.removed = removed.isFinite ? max(0, removed) : 0
    }

    /// 照專案現在的剪法記。剪完太短、整支不剪的算 0。
    init(_ project: CaptionProject) {
        let hasCuts: Bool = ExportPlan.hasCuts(project)
        let summary: CutSummary = project.cutSummary
        self.init(project: project.id, cuts: hasCuts ? summary.count : 0, removed: hasCuts ? summary.removed : 0)
    }
}

/// 額度的帳本：哪幾支算過了、買了沒。
struct PassLedger: Codable, Equatable {
    /// 免費送幾支。
    static let freeCount = 3

    private(set) var entries: [PassEntry]
    var standing: PassStanding
    /// 照練習稿錄的第一支，不算在免費支數裡。只送一次，不然掛著練習稿講別的就能一直免費匯出。舊的存檔沒有這一欄，讀進來是 nil。
    private(set) var practice: UUID?

    init(entries: [PassEntry] = [], standing: PassStanding = .unknown, practice: UUID? = nil) {
        self.entries = Array(entries.prefix(Self.freeCount))
        self.standing = standing
        self.practice = practice
    }

    var isOwned: Bool { standing == .owned }
    var used: Int { entries.count }
    var left: Int { max(0, Self.freeCount - entries.count) }

    /// 這支算過了。
    func contains(_ project: UUID?) -> Bool {
        guard let project else { return false }
        return project == practice || entries.contains { $0.project == project }
    }

    /// 這支匯出時當練習、不扣：照練習稿錄的，而且練習還沒用掉，或用掉的就是這支。買過的不用管這件事。
    /// 已經扣過一支的不會退回來。
    func isFreePractice(_ project: UUID?, practice isPractice: Bool) -> Bool {
        guard isPractice, !isOwned else { return false }
        guard let project else { return practice == nil }
        if project == practice { return true }
        return practice == nil && !entries.contains { $0.project == project }
    }

    /// 這支後製成品能不能帶出去。project 是 nil 表示還沒有專案（還沒算過的新影片）。
    /// practice：是照練習稿錄的。
    func allows(_ project: UUID?, practice: Bool = false) -> Bool {
        isFreePractice(project, practice: practice) || isOwned || contains(project) || left > 0 || standing == .unknown
    }

    /// 現在帶出去會不會多扣一支。
    func wouldCount(_ project: UUID?) -> Bool {
        !isOwned && !contains(project) && left > 0
    }

    /// 帶出去成功了，記一支。算過的不多扣，只把剪掉的數字換成最新的；買過的、額度滿了的不記。
    mutating func count(_ entry: PassEntry, practice isPractice: Bool = false) {
        if isFreePractice(entry.project, practice: isPractice) {
            practice = entry.project
        } else if let index = entries.firstIndex(where: { $0.project == entry.project }) {
            entries[index] = entry
        } else if wouldCount(entry.project) {
            entries.append(entry)
        }
    }

    /// 鑰匙圈一開始讀不到、後來讀到了：存著的那份為主，這段時間記的補進去。
    func merged(with pending: PassLedger) -> PassLedger {
        var result: PassLedger = self
        if pending.standing != .unknown { result.standing = pending.standing }
        if result.practice == nil { result.practice = pending.practice }
        for entry in pending.entries {
            if let index = result.entries.firstIndex(where: { $0.project == entry.project }) {
                result.entries[index] = entry
            } else if result.left > 0 {
                result.entries.append(entry)
            }
        }
        return result
    }

    /// 付費頁那張小卡：用掉額度的那幾支一共剪掉幾處、少了幾秒。都沒剪過是 nil，整張卡不放。
    var savings: PassSavings? {
        let cuts: Int = entries.reduce(0) { $0 + $1.cuts }
        let seconds = Int(entries.reduce(0.0) { $0 + $1.removed }.rounded())
        guard cuts > 0, seconds > 0 else { return nil }
        return PassSavings(cuts: cuts, seconds: seconds)
    }
}

struct PassSavings: Equatable {
    struct Part: Equatable {
        let number: Int
        let unit: String
    }

    let cuts: Int
    let seconds: Int

    /// 不到 1 分鐘只寫秒；滿 1 分鐘寫「2 分 14 秒」，剛好整分的不寫 0 秒。
    var time: [Part] {
        let minutes: Int = seconds / 60
        let rest: Int = seconds % 60
        guard minutes > 0 else { return [Part(number: rest, unit: L("秒"))] }
        let head = Part(number: minutes, unit: L("分"))
        return rest > 0 ? [head, Part(number: rest, unit: L("秒"))] : [head]
    }

    var timeText: String {
        let minutes: Int = seconds / 60
        let rest: Int = seconds % 60
        guard minutes > 0 else { return L("\(rest) 秒") }
        return rest > 0 ? L("\(minutes) 分 \(rest) 秒") : L("\(minutes) 分")
    }
}

/// 按下買斷之後的結果。
enum PassOutcome: Equatable {
    case bought
    /// 等家長同意。
    case pending
    case cancelled
    /// StoreKit 說沒有買成功。
    case failed
    /// 回報不明、或驗證沒過：不知道有沒有扣錢，不能說沒扣，請使用者按恢復購買。
    case unclear
}

/// 恢復購買的結果。
enum PassRestore: Equatable {
    case found
    case nothing
    case cancelled
    case failed
}

/// 收費畫面上的句子。規格寫好的照原句，10 歲小孩要看得懂。
enum PassText {
    static let name = L("後製全開")
    static let usedUp = L("\(PassLedger.freeCount) 支免費的用完了")
    static let owned = L("已買斷")
    static let original = L("這次先存原片")
    static let originalSaved = L("原片已存到照片")
    static let restore = L("恢復購買")
    static let redeem = L("輸入優惠代碼")
    static let again = L("再試一次")
    static let boughtTitle = L("買好了，以後都不用再付錢")
    static let boughtBody = L("這支影片正在存，你不用再按一次。")
    static let refund = L("付錢是透過 Apple。想退錢的話，要找 Apple。")
    static let noPrice = L("現在連不到 App Store，看不到價格。")

    /// 按鍵上的字。price 是 StoreKit 給的 displayPrice，不自己寫價格。
    static func buy(_ price: String) -> String { L("\(price) 買斷") }

    static func left(_ count: Int) -> String { L("還能免費匯出 \(count) 支") }

    /// 練習那支，匯出半頁寫這句。
    static let practiceNote = L("這支是練習，不算在免費的 \(PassLedger.freeCount) 支裡")

    /// 只加了大標題、人名條的那支，說一聲為什麼要算一支。
    static func cardsNote(title: Bool, nameTag: Bool) -> String? {
        if title, nameTag { return L("這支有加大標題和人名條，算後製") }
        if title { return L("這支有加大標題，算後製") }
        return nameTag ? L("這支有加人名條，算後製") : nil
    }

    /// 設定頁那一列右邊的字，也是內頁狀態卡的標題。
    static func status(_ ledger: PassLedger) -> String {
        if ledger.isOwned { return owned }
        return ledger.left > 0 ? left(ledger.left) : usedUp
    }

    /// 內頁狀態卡的說明。
    static func statusDetail(_ ledger: PassLedger) -> String {
        if ledger.isOwned {
            return L("以後做幾支影片都不用再付錢。換手機或重新安裝，按下面的「恢復購買」就會回來。")
        }
        guard ledger.left > 0 else {
            return L("之前做好的 \(PassLedger.freeCount) 支影片，以後想重新下載、修改字幕再下載，都不用再付錢。原本的影片也可以一直重新匯出，不用擔心次數用完。")
        }
        return ledger.used > 0
            ? L("已經用掉 \(ledger.used) 支。同一支影片重新下載、修改字幕再下載，都不會多算。")
            : L("同一支影片重新下載、修改字幕再下載，都不會多算。")
    }

    static func title(_ outcome: PassOutcome) -> String {
        switch outcome {
        case .bought: return boughtTitle
        case .pending: return L("已經通知家長了")
        case .cancelled: return L("沒有付錢")
        case .failed: return L("沒有買成功，也沒有扣到錢")
        case .unclear: return L("還不確定有沒有買成功")
        }
    }

    /// inPaywall：付費頁有「這支影片」在等；設定裡的內頁沒有。
    static func detail(_ outcome: PassOutcome, inPaywall: Bool) -> String? {
        switch outcome {
        case .bought: return inPaywall ? boughtBody : nil
        case .pending:
            return inPaywall
                ? L("家長按同意之後就可以用了。這支剪好的影片會幫你留著，到時候再存。")
                : L("家長按同意之後就可以用了。")
        case .cancelled: return L("剪好的影片都還在。之後想買的時候，買完就可以存。")
        case .failed: return nil
        case .unclear: return L("先不要再買一次。按「恢復購買」，就會再查一次。")
        }
    }

    static func detail(_ restore: PassRestore) -> String? {
        switch restore {
        case .found, .cancelled: return nil
        case .nothing: return L("沒有找到買過的紀錄。要用當初付錢的那個 Apple 帳號。")
        case .failed: return L("現在查不到，等一下再試。")
        }
    }
}
