import AVFoundation
import Combine
import Foundation

/// 一次補錄錄完一支之後的事：聽一遍、對稿子、算出每一處在檔案的哪一段（PatchSplit）。錄的時候順便跟著唸到哪一處。
/// 錄影本身在 PatchRecorder，這裡壞了不影響錄好的檔。
@MainActor
final class PatchOneTake: ObservableObject {
    enum Support: Equatable {
        case checking
        case usable
        /// 沒有權限或這支手機現在不能辨識：一開始就一處一處錄。
        case unusable
    }

    enum Split: Equatable {
        case none
        case working
        /// 每一處在檔案的起訖，沒聽到是 nil。
        case done([ClosedRange<Double>?])
        /// 沒分成。canRetry 是同一支再分一次可能會成。
        case failed(String, canRetry: Bool)
    }

    @Published private(set) var support: Support = .checking
    @Published private(set) var split: Split = .none
    /// 錄的時候唸到第幾處（從 0 開始，全部唸完是處數）。沒有在跟就是 nil，畫面不變亮。
    @Published private(set) var reading: Int?

    /// 錄影的聲音也送一份給它聽。append 可以在任何執行緒叫，沒在跟的時候什麼都不做。
    let follower = SpeechFollower()
    private var task: Task<Void, Never>?
    private var ticket = 0

    // MARK: - 能不能用

    func check(language: SpokenLanguage = .current) async {
        guard support == .checking else { return }
        support = await Self.canSplit(language) ? .usable : .unusable
    }

    /// 還沒問過語音辨識權限就在這裡問。
    private static func canSplit(_ language: SpokenLanguage) async -> Bool {
        #if targetEnvironment(simulator)
        if PatchRecorder.isFake { return fakeMiss != "off" }
        #endif
        let microphone: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        guard microphone != .denied, microphone != .restricted, !SpeechFollower.isDenied else { return false }
        if !SpeechFollower.isAuthorized {
            let granted: Bool = await withCheckedContinuation { continuation in
                SpeechFollower.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard granted else { return false }
        }
        return await CaptionBuilder.hasEngine(language: language)
    }

    // MARK: - 唸到哪一處

    /// 開始錄了。只有能在手機裡辨識時才跟：要連網的辨識留給錄完分段用。
    func follow(_ scripts: [String], language: SpokenLanguage = .current) {
        reading = nil
        #if targetEnvironment(simulator)
        if PatchRecorder.isFake { return }
        #endif
        guard !SpeechFollower.needsNetwork(language: language) else { return }
        follower.onProgress = { [weak self] offset in
            self?.reading = PatchSplit.place(at: offset, in: scripts)
        }
        follower.onGaveUp = { [weak self] in
            self?.reading = nil
        }
        if follower.start(text: PatchSplit.followScript(scripts), language: language) { reading = 0 }
    }

    func stopFollowing() {
        follower.stop()
        reading = nil
    }

    // MARK: - 分段

    func start(_ url: URL, scripts: [String], maxChars: Int, language: SpokenLanguage = .current,
               log: @escaping (String) -> Void) {
        let wasFollowing: Bool = reading != nil
        stopFollowing()
        task?.cancel()
        ticket += 1
        let mine = ticket
        split = .working
        task = Task { [weak self] in
            // 同時跑兩個辨識會互相打斷：剛停掉的那個先讓它收乾淨。
            if wasFollowing { try? await Task.sleep(nanoseconds: 300_000_000) }
            let made: Split = await Self.divide(url, scripts: scripts, maxChars: maxChars, language: language,
                                                log: log)
            guard let self, self.ticket == mine else { return }
            self.split = made
        }
    }

    /// 重錄、改成一處一處錄、離開。
    func reset() {
        stopFollowing()
        task?.cancel()
        task = nil
        ticket += 1
        split = .none
    }

    private nonisolated static func divide(_ url: URL, scripts: [String], maxChars: Int, language: SpokenLanguage,
                                           log: @escaping (String) -> Void) async -> Split {
        let began = Date()
        do {
            let hearing: TakeHearing = try await hear(url, scripts: scripts, language: language)
            // 辨識斷在開頭、一個字都沒拿到：不是沒唸，不可以說成沒聽到。
            if hearing.words.isEmpty, !hearing.failed.isEmpty {
                log("補錄分段：語音辨識沒有結果")
                return .failed(L("語音辨識沒有回應，還沒分成。"), canRetry: true)
            }
            let ranges: [ClosedRange<Double>?] = PatchSplit.ranges(scripts: scripts, hearing: hearing,
                                                                  maxChars: maxChars, language: language)
            let heard: Int = ranges.compactMap { $0 }.count
            log(String(format: "補錄分段：%d 處聽到 %d 處，%@，影片 %.1f 秒，花 %.1f 秒", ranges.count, heard,
                       hearing.engine, hearing.to - hearing.from, Date().timeIntervalSince(began)))
            return .done(ranges)
        } catch SubtitleError.noAudio {
            log("補錄分段：沒有錄到聲音")
            return .failed(L("這支沒有錄到聲音，分不出每一處。"), canRetry: false)
        } catch {
            log("補錄分段沒成功：\(error.localizedDescription)")
            return .failed(L("語音辨識沒有成功，還沒分成。"), canRetry: true)
        }
    }

    private nonisolated static func hear(_ url: URL, scripts: [String],
                                         language: SpokenLanguage) async throws -> TakeHearing {
        #if targetEnvironment(simulator)
        if PatchRecorder.isFake { return try await fakeHearing(scripts, language) }
        #endif
        return try await CaptionBuilder.hear(url, script: scripts.joined(separator: "\n"), language: language)
    }

    #if targetEnvironment(simulator)
    /// 測試用（搭配 -debugFakePatch YES）：-debugFakePatchMiss 2 是第 2 處沒聽到（好幾處用逗號隔開），
    /// all 全部沒聽到，fail 辨識失敗，off 錄之前就知道不能用。沒寫就是全部聽到。
    private nonisolated static var fakeMiss: String? {
        UserDefaults.standard.string(forKey: "debugFakePatchMiss")
    }

    private nonisolated static func fakeHearing(_ scripts: [String],
                                                _ language: SpokenLanguage) async throws -> TakeHearing {
        try await Task.sleep(nanoseconds: 400_000_000)
        let miss: String = fakeMiss ?? ""
        if miss == "fail" { throw SubtitleError.unavailable(language.id) }
        let missed = Set(miss.split(separator: ",").compactMap { Int($0) })
        return DemoProject.hearing(scripts.enumerated().map { index, script in
            (text: script, heard: miss != "all" && !missed.contains(index + 1))
        }, language: language)
    }
    #endif
}
