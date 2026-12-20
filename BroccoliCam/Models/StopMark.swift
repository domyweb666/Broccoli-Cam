import Foundation

/// 停錄打勾的狀態：使用者自己按停，錄影鍵收成綠底白勾；檔案存好再留一下才收掉。
/// 被系統中斷、錄影失敗、檔案受損都不打勾。只有狀態，不碰相機和畫面，單元測試在 BroccoliCamTests/StopMarkTests.swift。
struct StopMark: Equatable {
    /// 檔案存好之後，勾再留幾秒。
    static let hold: TimeInterval = 1

    /// 現在畫不畫勾。
    private(set) var isShown = false
    /// 好好錄完、存好幾次了。畫面看到它加一，就震一下、聆聽者點一次頭。
    private(set) var saves = 0
    /// 第幾個勾。晚到的收勾靠它認出來不是這一次的。
    private(set) var run = 0

    /// 停錄了。byUser：使用者按的；進背景、來電這些是 false。
    mutating func stopped(byUser: Bool) {
        run += 1
        isShown = byUser
    }

    /// 檔案收好了。回 true 是好好錄完的，勾再留 hold 秒；受損、或不是使用者按停的就收掉。
    mutating func finished(damaged: Bool) -> Bool {
        guard isShown, !damaged else {
            isShown = false
            return false
        }
        saves += 1
        return true
    }

    /// 錄影失敗、開始新的錄影：馬上收掉。
    mutating func clear() {
        run += 1
        isShown = false
    }

    /// 留夠久了。中間又錄了一次的話，這一聲是上一次的，不算。
    mutating func expire(run old: Int) {
        if old == run { isShown = false }
    }
}
