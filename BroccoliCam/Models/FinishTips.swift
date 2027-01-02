import Combine
import Foundation

/// 第一支影片在完成頁的兩個提示：先指「一鍵整理」，整理好了指「匯出」。
enum FinishTip: String, CaseIterable {
    case tidy
    case export

    var text: String {
        switch self {
        case .tidy: return L("先按這裡。停下來和重講的地方，會幫你剪掉。")
        case .export: return L("剪好了！按這裡存進照片。")
        }
    }
}

/// 哪些提示已經用過。照著按了、按叉叉關掉、或成品存進照片了，就不再出現。
/// 設定的「再看一次教學」會重來。
@MainActor
final class FinishTips: ObservableObject {
    static let shared = FinishTips.make()

    @Published private var done: Set<FinishTip>
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        done = Set(FinishTip.allCases.filter { defaults.bool(forKey: Self.key($0)) })
    }

    /// 現在要出哪一個。一次最多一個；正在整理、正在準備時先不出。
    func current(isTidied: Bool, isBusy: Bool) -> FinishTip? {
        guard !isBusy else { return nil }
        let next: FinishTip = isTidied ? .export : .tidy
        return done.contains(next) ? nil : next
    }

    func finish(_ tip: FinishTip) {
        guard !done.contains(tip) else { return }
        done.insert(tip)
        defaults.set(true, forKey: Self.key(tip))
    }

    func finishAll() {
        for tip in FinishTip.allCases { finish(tip) }
    }

    func reset() {
        done = []
        for tip in FinishTip.allCases { defaults.removeObject(forKey: Self.key(tip)) }
    }

    private static func key(_ tip: FinishTip) -> String { "finishTip.\(tip.rawValue)" }

    private static func make() -> FinishTips {
        #if targetEnvironment(simulator)
        // 示範模式預設不出提示，既有的畫面測試和商店截圖才不會變；-debugTips YES 每次都從頭出。
        if DemoProject.mode != nil, let own = UserDefaults(suiteName: "finishTipsDemo") {
            let tips = FinishTips(defaults: own)
            tips.reset()
            if !UserDefaults.standard.bool(forKey: "debugTips") { tips.finishAll() }
            return tips
        }
        #endif
        return FinishTips(defaults: .standard)
    }
}
