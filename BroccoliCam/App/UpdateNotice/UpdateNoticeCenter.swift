import SwiftUI

/// 記著現在等著顯示什麼。畫面（UpdateNoticeHost）來拿 waiting，使用者看完再呼叫 finish
@MainActor
final class UpdateNoticeCenter: ObservableObject {
    let logic: UpdateNoticeLogic

    /// 設定頁的「產品更新」。關掉就不查，也不跳新版本；新功能頁不受影響
    @Published var isEnabled: Bool {
        didSet { logic.records.isEnabled = isEnabled }
    }

    @Published private var notes: UpdateNoticeNotes?
    @Published private var release: UpdateNoticeRelease?
    /// 測試開關叫出來的，只在設定頁顯示
    @Published private(set) var simulated: UpdateNoticeItem?
    /// 要不要放測試開關那一區
    @Published private(set) var showsTests = false

    private var isLaunched = false
    private var didCheckBuild = false

    init(logic: UpdateNoticeLogic) {
        self.logic = logic
        isEnabled = logic.records.isEnabled
    }

    /// 等著在首頁顯示的。兩種都有時先新功能，看完再換新版本
    var waiting: UpdateNoticeItem? {
        if let notes {
            return .whatsNew(notes)
        }
        if isEnabled, let release {
            return .update(release)
        }
        return nil
    }

    /// App 打開時呼叫一次，馬上回來，查詢在背景做。叫第二次沒有作用
    func launch() {
        guard !isLaunched else {
            return
        }
        isLaunched = true
        readRecords()
        Task {
            await checkStore()
        }
    }

    func readRecords() {
        notes = logic.whatsNewAtLaunch()
        release = logic.releaseToPrompt()
    }

    func checkStore() async {
        await logic.check()
        release = logic.releaseToPrompt()
    }

    /// 使用者看過了（按了哪顆都算）
    func finish(_ item: UpdateNoticeItem) {
        switch item {
        case .whatsNew:
            logic.didSeeWhatsNew()
            notes = nil
        case .update(let shown):
            logic.didPrompt(shown)
            release = logic.releaseToPrompt()
        }
    }

    // MARK: - 測試開關（模擬的不寫進紀錄，真的有新版本時照樣會提示）

    /// 設定頁打開時呼叫，App 開一次只問一次
    func checkBuild() async {
        guard !didCheckBuild else {
            return
        }
        let isTest = await UpdateNoticeBuild.isTest()
        didCheckBuild = true
        showsTests = isTest
    }

    func simulateUpdate() {
        // 還沒上架、沒查到過頁面時，先開 App Store
        let fallback = URL(string: "itms-apps://apps.apple.com/\(logic.config.country)/")
        guard let url = logic.records.found?.url ?? fallback else {
            return
        }
        let version = UpdateNoticeVersion.next(after: logic.config.currentVersion)
        simulated = .update(UpdateNoticeRelease(version: version, url: url))
    }

    func simulateWhatsNew() {
        let version = logic.config.currentVersion
        let sample = UpdateNoticeNotes(version: version, lines: UpdateNoticeText.sampleLines)
        simulated = .whatsNew(logic.config.notes(for: version) ?? sample)
    }

    func endSimulation() {
        simulated = nil
    }

    func clearRecords() {
        logic.records.clear()
        notes = nil
        release = nil
        simulated = nil
    }
}
