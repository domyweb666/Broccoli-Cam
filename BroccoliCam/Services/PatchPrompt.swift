import AVFoundation
import Combine
import Foundation

/// 補錄一處時的提詞：跟主畫面同一套捲動（TeleprompterModel）和跟讀（SpeechFollower），開口字就跟著走、唸過的變綠。
/// 跟不了（設定關掉、沒授權、辨識沒反應）就跟主畫面一樣改成固定速度捲。
@MainActor
final class PatchPrompt: ObservableObject {
    let prompter = TeleprompterModel()
    /// 錄影的聲音送一份給這兩個。append、consume 可以在任何執行緒叫。
    let follower = SpeechFollower()
    let level = AudioLevelTap()

    /// 整處唸完了，提醒按停。
    @Published private(set) var isFinished = false

    private let meter = SpeechActivityMonitor()
    private var watch: AnyCancellable?
    private var text = ""
    /// 這支影片講哪種語言。
    private var language: SpokenLanguage = .current
    private var isRunning = false
    private var charsPerMinute: Double = 220
    private var speakingTicks = 0
    private var log: (String) -> Void = { _ in }

    /// 講了六秒一個字都沒對上，就是辨識沒作用（跟主畫面一樣）。
    private static let patience = 60

    /// 要唸的字換了（換一處）：回到開頭。
    func load(_ next: String, language spoken: SpokenLanguage = .current) {
        guard next != text || spoken.id != language.id else { return }
        stop()
        text = next
        language = spoken
        prompter.prefersSpoken = true
        SpokenScriptCache.shared.prepare([next], language: spoken)
    }

    /// 開始錄：從頭跟。charsPerMinute 是設定裡的語速。
    func start(voiceFollow: Bool, charsPerMinute rate: Double, log: @escaping (String) -> Void) {
        stop()
        guard !text.isEmpty else { return }
        self.log = log
        charsPerMinute = rate
        speakingTicks = 0
        isRunning = true
        #if targetEnvironment(simulator)
        if PatchRecorder.isFake { return }
        #endif
        let level = self.level
        meter.levelProvider = { level.current() }
        watch = meter.levelSamples.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        follower.onProgress = { [weak self] offset in
            self?.moved(to: offset)
        }
        follower.onGaveUp = { [weak self] in
            self?.useFixedSpeed()
        }
        follower.onLog = log
        guard voiceFollow, follower.start(text: text, from: 0, charsPerMinute: rate, language: language) else {
            useFixedSpeed()
            return
        }
        meter.start()
        prompter.startFollowing(from: 0, in: text)
        prompter.play()
    }

    /// 停錄、重錄、離開。字回到開頭。
    func stop() {
        isRunning = false
        watch = nil
        meter.stop()
        follower.stop()
        prompter.stopFollowing()
        prompter.reset()
        if isFinished { isFinished = false }
    }

    /// 點了某一行：從那裡接著唸。
    func jump(to offset: Int) {
        prompter.jump(toUTF16: offset, in: text)
        guard isRunning, prompter.isFollowing else { return }
        follower.seek(toUTF16: offset)
        speakingTicks = 0
    }

    private func moved(to offset: Int) {
        guard isRunning else { return }
        prompter.follow(utf16Offset: offset, in: text)
        let done: Bool = offset >= text.utf16.count
        if done != isFinished { isFinished = done }
    }

    private func tick() {
        guard isRunning, prompter.isFollowing else { return }
        let speaking: Bool = meter.isSpeaking
        follower.tick(speaking: speaking, voiced: speaking && meter.level > AutoCut.soundFloor)
        if speaking { speakingTicks += 1 }
        if speakingTicks > Self.patience, follower.matchCount == 0 { useFixedSpeed() }
    }

    /// 照設定的語速，整處剛好捲完。
    private func useFixedSpeed() {
        guard isRunning else { return }
        log("補錄：語音跟隨用不了，改成固定速度")
        meter.stop()
        follower.stop()
        prompter.stopFollowing()
        let count: Int = SpokenScriptCache.shared.keys(for: text, language: language).count
        let seconds: Double = Double(count) / max(1, language.followRate(setting: charsPerMinute) / 60)
        if let height = prompter.textHeight, seconds > 0 { prompter.speed = height / CGFloat(seconds) }
        prompter.play()
    }
}
