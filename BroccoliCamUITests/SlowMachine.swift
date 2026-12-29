import Foundation

/// 等待時間照機器的快慢放大。Intel 的雲端機器跑模擬器慢三到五倍，檢查流程用 TEST_RUNNER_UITEST_SLOW 給倍數；
/// 沒給就是原本的秒數。只放大「等東西出現」，確認「不該出現」的不用。
private let slowness: Double = {
    let given = ProcessInfo.processInfo.environment["UITEST_SLOW"].flatMap(Double.init) ?? 1
    return max(1, given)
}()

func slow(_ seconds: TimeInterval) -> TimeInterval {
    seconds * slowness
}
