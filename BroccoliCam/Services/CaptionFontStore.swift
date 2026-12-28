import CoreText
import Foundation

/// 字幕可以選的字型。黑體手機裡本來就有，其他的由 iOS 向 Apple 下載，不包在 App 裡。
enum CaptionFont: String, Codable, CaseIterable, Identifiable {
    case pingfang, rounded, kaiti, songti, hannotate, hanzipen, weibei, wawati

    var id: String { rawValue }
    var label: String {
        switch self {
        case .pingfang: return "黑體"
        case .rounded: return "圓體"
        case .kaiti: return "楷體"
        case .songti: return "宋體"
        case .hannotate: return "手札體"
        case .hanzipen: return "手寫體"
        case .weibei: return "魏碑"
        case .wawati: return "娃娃體"
        }
    }

    /// 照順序試，第一個有的就用。
    var names: [String] {
        switch self {
        case .pingfang: return [CaptionFontStore.fallback]
        case .rounded: return ["STYuanti-TC-Bold", "STYuanti-TC-Regular"]
        case .kaiti: return ["STKaitiTC-Black", "STKaitiTC-Bold", "STKaitiTC-Regular"]
        case .songti: return ["STSongti-TC-Black", "STSongti-TC-Bold"]
        case .hannotate: return ["HannotateTC-W7", "HannotateTC-W5"]
        case .hanzipen: return ["HanziPenTC-W5", "HanziPenTC-W3"]
        case .weibei: return ["WeibeiTC-Bold"]
        case .wawati: return ["DFWaWaTC-W5"]
        }
    }
}

/// 字型有沒有在手機裡、去下載。還沒下載好的一律先用黑體畫，下載好之後下一張圖就換過來。
/// 任何執行緒都能叫。
final class CaptionFontStore: @unchecked Sendable {
    static let shared = CaptionFontStore()
    static let fallback = "PingFangTC-Semibold"

    private let lock = NSLock()
    private var ready: [CaptionFont: String] = [.pingfang: CaptionFontStore.fallback]
    private var asked = Set<CaptionFont>()

    /// 現在畫得出來的字型名。沒有就給黑體，並在背景要一次（以前下載過的，新開 App 要先跟系統要才用得到）。
    func usableName(_ font: CaptionFont) -> String {
        if let name = readyName(font) { return name }
        let isFirst: Bool = lock.withLock { asked.insert(font).inserted }
        if isFirst { Task.detached(priority: .utility) { await self.load(font) } }
        return Self.fallback
    }

    func isReady(_ font: CaptionFont) -> Bool { readyName(font) != nil }

    private func readyName(_ font: CaptionFont) -> String? {
        if let known = lock.withLock({ ready[font] }) { return known }
        guard let found = font.names.first(where: Self.isInstalled) else { return nil }
        lock.withLock { ready[font] = found }
        return found
    }

    /// 找不到的字型 CoreText 會悄悄換成別的，要對名字才知道。
    private static func isInstalled(_ name: String) -> Bool {
        let made: CTFont = CTFontCreateWithName(name as CFString, 12, nil)
        return CTFontCopyPostScriptName(made) as String == name
    }

    /// 這支手機的系統給得出來的字型（已經有、或能下載）。不會真的下載。
    func offered() -> [CaptionFont] {
        CaptionFont.allCases.filter { isReady($0) || !Self.downloadable($0).isEmpty }
    }

    private static func downloadable(_ font: CaptionFont) -> [String] {
        font.names.filter { name in
            let attributes: [String: Any] = [
                kCTFontNameAttribute as String: name,
                kCTFontDownloadableAttribute as String: true
            ]
            let wanted = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
            let required: Set<String> = [kCTFontNameAttribute as String, kCTFontDownloadableAttribute as String]
            let found = CTFontDescriptorCreateMatchingFontDescriptors(wanted, required as CFSet) as? [CTFontDescriptor]
            return !(found ?? []).isEmpty
        }
    }

    /// 向系統要這個字型，沒有就下載。progress 0…1，可能在任何執行緒。最多等 timeout 秒。
    @discardableResult
    func load(_ font: CaptionFont, timeout: Double = 60,
              progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Bool {
        if isReady(font) { return true }
        guard let name = Self.downloadable(font).first ?? font.names.first else { return false }
        let gate = Gate()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            gate.set(continuation)
            let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute as String: name] as CFDictionary)
            let started = CTFontDescriptorMatchFontDescriptorsWithProgressHandler([descriptor] as CFArray, nil) { state, info in
                switch state {
                case .downloading:
                    let key = kCTFontDescriptorMatchingPercentage as String
                    if let percent = (info as NSDictionary)[key] as? NSNumber { progress(percent.doubleValue / 100) }
                case .didFinish, .didFailWithError:
                    gate.open()
                default:
                    break
                }
                // 等太久就不等了，回 false 會停止下載。
                return !gate.isOpen || state == .didFinish
            }
            if !started { gate.open() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { gate.open() }
        }
        return isReady(font)
    }

    /// 只放行一次。
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Void, Never>?
        private var opened = false
        var isOpen: Bool { lock.withLock { opened } }
        func set(_ continuation: CheckedContinuation<Void, Never>) { lock.withLock { waiting = continuation } }
        func open() {
            let next: CheckedContinuation<Void, Never>? = lock.withLock {
                opened = true
                defer { waiting = nil }
                return waiting
            }
            next?.resume()
        }
    }
}
