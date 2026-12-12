import AVFoundation

/// 聲音處理結果認不認得出來：同一份設定、同一批影片、同樣的剪法，才算同一份。
/// 只要有一樣變了，存著的那份就不算數，要重算。
struct SoundPolishKey: Codable, Equatable, Sendable {
    /// 處理方法的版本。改了演算法或常數就加一（SoundPolishKey.currentVersion），舊的一律重算。
    var version: Int
    var denoise: Bool
    /// 降噪強度（百分比）。
    var strength: Int
    /// 音量細調（0.1 dB 為單位）。nil 是自動。
    var offset: Int?
    /// 各段影片：檔名|開頭毫秒|結尾毫秒。
    var clips: [String]
    /// 有啟用的剪法：開頭、結尾（毫秒）。
    var cuts: [[Int]]

    static let currentVersion = 1

    init(project: CaptionProject) {
        let sound = project.sound
        version = Self.currentVersion
        denoise = sound.denoise
        strength = Int((min(1, max(0, sound.denoiseStrength)) * 100).rounded())
        offset = sound.loudnessOffset.map { Int(($0 * 10).rounded()) }
        clips = project.clips.map { clip in
            "\(clip.file)|\(Self.millis(clip.start))|\(Self.millis(clip.end))"
        }
        cuts = project.activeCuts.map { [Self.millis($0.start), Self.millis($0.end)] }
    }

    private static func millis(_ seconds: Double?) -> Int {
        guard let seconds, seconds.isFinite else { return -1 }
        return Int((seconds * 1000).rounded())
    }
}

/// 處理好的聲音放在專案資料夾裡（刪專案一起刪）。一個專案只留最新的一份：
/// `sound-polished.json` 記設定（SoundPolishKey）、檔名和結果，音檔是 `sound-polished-<亂數>.caf`。
/// 換新的時先寫新音檔、再換 json、最後刪舊音檔，中途被滑掉也不會讓 json 指到寫一半的檔。
/// 完成頁（SoundPolishModel）和匯出（PolishedSoundStage）都會讀寫這裡。
struct SoundCache: Sendable {
    let folder: URL
    let key: SoundPolishKey

    static let infoName = "sound-polished.json"
    static let filePrefix = "sound-polished-"

    private struct Saved: Codable {
        var key: SoundPolishKey
        var file: String
        var result: SoundPolishResult
    }

    init(folder: URL, key: SoundPolishKey) {
        self.folder = folder
        self.key = key
    }

    init(project: CaptionProject) {
        self.init(folder: CaptionStore.shared.folder(project.id), key: SoundPolishKey(project: project))
    }

    /// 存著的結果跟現在的設定一樣、音檔也還在，才回傳。
    func load() -> (url: URL, result: SoundPolishResult)? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.infoName)),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.key == key else { return nil }
        let url = folder.appendingPathComponent(saved.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (url, saved.result)
    }

    /// 存著的那一份長度對不對得上（差 50 ms 以內）。對不上就當沒有。
    func load(duration: CMTime) -> (url: URL, result: SoundPolishResult)? {
        guard let hit = load() else { return nil }
        let expected = Int((duration.seconds * SoundPolisher.sampleRate).rounded())
        guard let file = try? AVAudioFile(forReading: hit.url),
              abs(Int(file.length) - expected) <= Int(SoundPolisher.sampleRate * 0.05) else { return nil }
        return hit
    }

    /// 把處理好的檔放進來。move 為 true 用搬的（完成頁自己的暫存檔），false 用複製的（匯出還要用那個檔）。
    /// 回傳放好的位置。
    @discardableResult
    func store(_ file: URL, result: SoundPolishResult, move: Bool) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Self.filePrefix + UUID().uuidString + ".caf"
        let target = folder.appendingPathComponent(name)
        if move {
            try files.moveItem(at: file, to: target)
        } else {
            try files.copyItem(at: file, to: target)
        }
        do {
            let data = try JSONEncoder().encode(Saved(key: key, file: name, result: result))
            try data.write(to: folder.appendingPathComponent(Self.infoName), options: .atomic)
        } catch {
            try? files.removeItem(at: target)
            throw error
        }
        // 舊的音檔收掉（正在播的那一份，播放器開著的檔刪了照樣播得完）。
        let names: [String] = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for old in names where old.hasPrefix(Self.filePrefix) && old != name {
            try? files.removeItem(at: folder.appendingPathComponent(old))
        }
        return target
    }
}

/// 寫除錯 log 的小盒子，帶得過佇列。裡面接的是 CameraService.log（它自己會切回主執行緒）。
final class SoundLog: @unchecked Sendable {
    private let sink: (String) -> Void

    init(_ sink: @escaping (String) -> Void) {
        self.sink = sink
    }

    func write(_ line: String) {
        sink(line)
    }
}

/// 停止旗標，哪個執行緒都可以看、可以設。
final class SoundStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() {
        lock.withLock { value = true }
    }
}
