import AVFoundation

enum SoundPolishError: LocalizedError {
    /// 這條時間軸沒有聲音軌。
    case noSound
    /// 時間軸長度是 0。
    case empty
    case unreadable(String)
    case cannotWrite(String)

    var errorDescription: String? {
        switch self {
        case .noSound: return L("這支影片沒有聲音")
        case .empty: return L("這支影片太短了")
        case .unreadable(let reason): return L("讀不到影片的聲音：\(reason)")
        case .cannotWrite(let reason): return L("聲音寫不進暫存檔：\(reason)")
        }
    }
}

/// 聲音優化做完的結果。存在專案資料夾（SoundCache），完成頁的 F3 面板拿它寫兩行白話、畫波形。
struct SoundPolishResult: Codable, Equatable {
    enum Denoise: String, Codable {
        /// 降噪用上了。
        case used
        /// 降噪關著（使用者自己關的）。
        case off
        /// 降噪跑不動（系統沒有、建不起來、逾時、跑到一半出錯），退回不降噪。
        case unavailable
        /// 降噪跑完了，但結果不能用（長度不對、靜音、掉太多），退回不降噪。
        case rejected
    }

    var denoise: Denoise
    /// 實際用上的降噪模型（high／standard）。沒用上是 nil。
    var denoiseQuality: String?
    /// 降噪沒用上的原因（寫進除錯 log 的那一句）。
    var denoiseNote: String?
    /// 原音（還沒降噪）的整合響度（LUFS）。量不到（幾乎全靜音、太短）是 nil。
    var loudnessBefore: Double?
    /// 成品的整合響度（LUFS）。
    var loudnessAfter: Double?
    /// 最後一趟用的增益（dB）。
    var gain: Double
    /// 增益＋限幅跑了幾趟。
    var passes: Int
    /// 停頓（最小聲 25% 的 50 ms 格子）降噪前後差幾 dB。降噪沒用上是 nil。
    var noiseDrop: Double?
    /// 限幅最深壓了幾 dB（正數）。
    var deepestLimit: Double
    /// 被限幅壓到的時間比例（0–1）。
    var limitedShare: Double
    /// 整段處理花幾秒。
    var seconds: Double
    /// 寫出來的 frame 數（48 kHz）與聲道數。
    var frames: Int
    var channels: Int
    /// 波形條（F3 的 38 根），0–1，原音與優化後。
    var waveBefore: [Float]
    var waveAfter: [Float]
}

/// 聲音優化的處理本體（第十四輪第 5 片）。原片的聲音永遠不動，這裡只寫一個暫存音檔。
///
/// 順序照 audio-probe.md 的 D 節：
/// 1. 讀剪好的時間軸（CaptionVideo.Media.composition），統一解成 48 kHz、Float32、交錯。
/// 2. 降噪（AUSoundIsolation，可關）。跑不動（建立失敗、逾時、跑到一半出錯、輸出靜音或長度不對）就退回不降噪。
///    原音同時寫一份，退回時直接用它，不用再讀一次。
/// 3. 量整合響度與 50 ms 峰值的 99.9 百分位。
/// 4. 增益＋look-ahead 限幅，量輸出；差目標 0.5 LU 以上換增益從頭再跑，最多 3 趟。最後一趟寫成 output。
///
/// 全部在自己的一條佇列上做：降噪 unit 的建立會擋住執行緒，不能放在 Swift concurrency 的執行緒池裡。
/// 佇列是一條接一條的，完成頁和匯出不會同時搶 CPU。
enum SoundPolisher {
    // MARK: - 常數（經驗值，真機聽過再調）
    // 目標響度、峰值上限、限幅最多壓幾 dB 在 LoudnessGain（LoudnessMeter.swift）。

    /// 處理時統一的取樣率。降噪模型的數字都是 48 kHz 量的；統一之後 AAC 也寫 48 kHz。
    static let sampleRate: Double = 48000
    /// F3「音量」滑桿的範圍（dB，加在目標響度上）。「自動」是 0，在滑桿 2/3 的地方（原型畫在 70%）。
    /// 往大的方向拉時，限幅最多能壓的量也跟著加（不然頂到 7 dB 就拉不動，滑桿像壞掉）。
    static let volumeRange: ClosedRange<Double> = -6...3
    /// 建立降噪 unit 最多等幾秒（公開專案回報過會卡住）。
    static let denoiseCreateTimeout: TimeInterval = 8
    /// 降噪整段最多跑多久：max(這個秒數, 片長 × denoiseBudgetRatio)。超過就當跑不動，退回不降噪。
    static let denoiseBudgetFloor: TimeInterval = 30
    static let denoiseBudgetRatio: Double = 1.5
    /// 停頓的音量降了這麼多 dB 以上，才說「雜音 已降低」。
    static let noiseDropShown: Double = 3
    /// 處理前後響度差在這個範圍內（LU），說「原本就剛好」。
    static let sameLoudness: Double = 1
    /// 一次讀寫幾個 frame。
    static let chunkFrames = 8192
    /// 波形條幾根（F3 原型 38 根）。
    static let waveBars = 38
    /// 波形條的刻度：這個 dBFS（50 ms 均方）以下最矮，0 dBFS 最高。
    static let waveFloor: Double = -60
    /// 完成頁自己處理時的暫存檔開頭（匯出時用的是 CaptionExporter 的 .burning-）。
    static let workPrefix = ".sound-work-"

    /// 處理一次要的東西。
    struct Request: @unchecked Sendable {
        /// 剪好的時間軸，時間是成品時間。
        let asset: AVAsset
        let duration: CMTime
        /// 原片的聲道數（1 或 2），照這個寫。
        let channels: Int
        let settings: SoundSettings
        /// 要寫的檔（48 kHz、Float32、交錯的 CAF），從 0 秒開始、長度等於 duration。
        let output: URL
        /// 中間檔放的資料夾、檔名開頭。做完自己刪。
        let scratch: URL
        let tempPrefix: String
        let isCancelled: @Sendable () -> Bool
        /// 測試用：直接當成降噪建不起來，走退回那條路。
        var forcedDenoiseFailure: String?

        init(asset: AVAsset, duration: CMTime, channels: Int, settings: SoundSettings, output: URL,
             scratch: URL, tempPrefix: String, isCancelled: @escaping @Sendable () -> Bool,
             forcedDenoiseFailure: String? = nil) {
            self.asset = asset
            self.duration = duration
            self.channels = channels
            self.settings = settings
            self.output = output
            self.scratch = scratch
            self.tempPrefix = tempPrefix
            self.isCancelled = isCancelled
            self.forcedDenoiseFailure = forcedDenoiseFailure
        }
    }

    private static let queue = DispatchQueue(label: "org.domyweb.broccolicam.sound", qos: .userInitiated)

    /// 處理一整段。progress 0–1、log 哪個執行緒叫都可以。isCancelled 變 true 時丟 CancellationError。
    static func run(_ request: Request, progress: @escaping @Sendable (Double) -> Void,
                    log: @escaping @Sendable (String) -> Void) async throws -> SoundPolishResult {
        let tracks: [AVAssetTrack] = try await request.asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw SoundPolishError.noSound }
        let work = Work(request: request, tracks: tracks, progress: progress, log: log)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SoundPolishResult, Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try work.run())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 只讀不改：一條時間軸的原音波形（F3 還沒優化時畫的那組）。單聲道、16 kHz，夠畫圖就好。
    static func wave(of asset: AVAsset, duration: CMTime,
                     isCancelled: @escaping @Sendable () -> Bool) async throws -> [Float] {
        let tracks: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw SoundPolishError.noSound }
        let box = WaveJob(asset: asset, tracks: tracks, duration: duration, isCancelled: isCancelled)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[Float], Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try box.run())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 上次被滑掉留下的暫存檔（workPrefix 開頭）。開始處理前清掉。
    static func clearLeftovers(in folder: URL) {
        let files = FileManager.default
        let names: [String] = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(workPrefix) {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// 暫存音檔大約多大：每個中間檔 frame 數 × 聲道 × 4 位元組，最多同時三個（原音、降噪後、成品）。
    static func estimatedBytes(duration: CMTime, channels: Int) -> Int64 {
        let seconds: Double = duration.seconds.isFinite ? max(0, duration.seconds) : 0
        return Int64(seconds * sampleRate) * Int64(max(1, channels)) * 4 * 3
    }

    // MARK: - 波形與停頓

    /// 50 ms 一格的均方值（各聲道平均）換成 count 根波形條，0–1。
    /// 每根取那一段各格 dB 的平均（低於 waveFloor 的格子當 waveFloor），講話和停頓才看得出高低；
    /// 取最大聲的格子的話，一根涵蓋好幾秒、只要有講話就全滿。
    static func bars(_ powers: [Float], count: Int = SoundPolisher.waveBars) -> [Float] {
        guard !powers.isEmpty, count > 0 else { return [] }
        var result: [Float] = []
        result.reserveCapacity(count)
        for bar in 0..<count {
            let start: Int = min(bar * powers.count / count, powers.count - 1)
            let end: Int = min(powers.count, max(start + 1, (bar + 1) * powers.count / count))
            var total = 0.0
            for index in start..<end {
                let power = Double(powers[index])
                total += power > 1e-12 ? max(waveFloor, 10 * log10(power)) : waveFloor
            }
            let decibels: Double = total / Double(end - start)
            result.append(Float(min(1, max(0, (decibels - waveFloor) / -waveFloor))))
        }
        return result
    }

    /// 停頓降了幾 dB：照降噪前的音量排，最小聲的 25% 當停頓，比降噪前後這些格子的平均音量。
    /// 原本停頓就是數位靜音（量不到東西）回 0。
    static func noiseDrop(before: [Float], after: [Float]) -> Double {
        let count = min(before.count, after.count)
        guard count > 0 else { return 0 }
        let order: [Int] = (0..<count).sorted { before[$0] < before[$1] }
        let quiet = order.prefix(max(1, count / 4))
        var dry = 0.0
        var wet = 0.0
        for index in quiet {
            dry += Double(before[index])
            wet += Double(after[index])
        }
        dry /= Double(quiet.count)
        wet /= Double(quiet.count)
        guard dry > 1e-12 else { return 0 }
        guard wet > 1e-14 else { return 60 }
        return min(60, 10 * log10(dry / wet))
    }
}

// MARK: - 50 ms 格子的音量

/// 一塊一塊餵，記每 50 ms 一格的均方值（各聲道平均）。最後不滿一格的那一點也算一格。
struct WindowLevels {
    let size: Int
    private(set) var powers: [Float] = []
    private var sum = 0.0
    private var filled = 0

    init(sampleRate: Double) {
        size = max(1, Int((sampleRate * 0.05).rounded()))
    }

    mutating func add(_ samples: UnsafeBufferPointer<Float>, channels: Int) {
        let frames = samples.count / channels
        guard frames > 0, let base = samples.baseAddress else { return }
        var running = sum
        var count = filled
        let scale = 1.0 / Double(channels)
        for frame in 0..<frames {
            var energy = 0.0
            let at = base + frame * channels
            for channel in 0..<channels {
                let value = Double(at[channel])
                energy += value * value
            }
            running += energy * scale
            count += 1
            if count == size {
                powers.append(Float(running / Double(size)))
                running = 0
                count = 0
            }
        }
        sum = running
        filled = count
    }

    /// 全部格子（含最後不滿的那格）。
    var all: [Float] {
        filled > 0 ? powers + [Float(sum / Double(filled))] : powers
    }
}

// MARK: - 讀時間軸

/// 把一條時間軸的聲音解成固定取樣率、Float32、交錯，一塊一塊交出去。
/// 交出去的總長一定是 expected 個 frame：讀到的比較長就切掉，比較短（聲音軌比畫面短）就補無聲。
private final class TimelineReader {
    let channels: Int
    let expected: Int
    private let reader: AVAssetReader
    private let output: AVAssetReaderAudioMixOutput
    private var scratch: [Float] = []

    init(asset: AVAsset, tracks: [AVAssetTrack], duration: CMTime, sampleRate: Double, channels: Int) throws {
        self.channels = channels
        expected = max(0, Int((duration.seconds * sampleRate).rounded()))
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw SoundPolishError.unreadable(error.localizedDescription)
        }
        reader.timeRange = CMTimeRange(start: .zero, duration: duration)
        output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw SoundPolishError.unreadable(L("不能讀這種聲音格式")) }
        reader.add(output)
    }

    /// 從頭讀到尾。每一塊之間看一次 isCancelled。回傳交出去的 frame 數（＝expected）。
    func forEach(isCancelled: () -> Bool, _ body: (UnsafeBufferPointer<Float>) throws -> Void) throws {
        guard reader.startReading() else {
            throw SoundPolishError.unreadable(reader.error?.localizedDescription ?? L("開不起來"))
        }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var given = 0
        while given < expected, let buffer = output.copyNextSampleBuffer() {
            if isCancelled() { throw CancellationError() }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length: Int = CMBlockBufferGetDataLength(block)
            let count: Int = length / MemoryLayout<Float>.size
            let frames: Int = min(count / channels, expected - given)
            guard frames > 0 else { continue }
            if scratch.count < count { scratch = [Float](repeating: 0, count: count) }
            let copied: OSStatus = scratch.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size,
                                                  destination: base)
            }
            guard copied == kCMBlockBufferNoErr else { throw SoundPolishError.unreadable(L("聲音資料讀不出來（\(Int(copied))）")) }
            try scratch.withUnsafeBufferPointer { all in
                try body(UnsafeBufferPointer(rebasing: all[0..<(frames * channels)]))
            }
            given += frames
        }
        if reader.status == .failed {
            throw SoundPolishError.unreadable(reader.error?.localizedDescription ?? L("讀到一半失敗"))
        }
        // 聲音軌比時間軸短：後面補無聲，長度才對得上畫面。
        if given < expected {
            let silence = [Float](repeating: 0, count: min(expected - given, SoundPolisher.chunkFrames) * channels)
            while given < expected {
                if isCancelled() { throw CancellationError() }
                let frames = min(expected - given, SoundPolisher.chunkFrames)
                try silence.withUnsafeBufferPointer { all in
                    try body(UnsafeBufferPointer(rebasing: all[0..<(frames * channels)]))
                }
                given += frames
            }
        }
    }
}

// MARK: - 讀寫暫存音檔

/// 寫 48 kHz、Float32、交錯的 CAF。物件放掉時檔案才關。
private final class PCMWriter {
    private let file: AVAudioFile
    private let buffer: AVAudioPCMBuffer
    private let channels: Int
    private(set) var frames = 0

    init(url: URL, channels: Int) throws {
        self.channels = channels
        try? FileManager.default.removeItem(at: url)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SoundPolisher.sampleRate,
                                         channels: AVAudioChannelCount(channels), interleaved: true) else {
            throw SoundPolishError.cannotWrite(L("格式建不出來"))
        }
        do {
            file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: true)
        } catch {
            throw SoundPolishError.cannotWrite(error.localizedDescription)
        }
        guard let made = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                          frameCapacity: AVAudioFrameCount(SoundPolisher.chunkFrames)) else {
            throw SoundPolishError.cannotWrite(L("緩衝區建不出來"))
        }
        buffer = made
    }

    func write(_ samples: UnsafeBufferPointer<Float>) throws {
        let total = samples.count / channels
        guard total > 0, let source = samples.baseAddress, let target = buffer.floatChannelData?[0] else { return }
        var done = 0
        while done < total {
            let count = min(Int(buffer.frameCapacity), total - done)
            target.update(from: source + done * channels, count: count * channels)
            buffer.frameLength = AVAudioFrameCount(count)
            do {
                try file.write(from: buffer)
            } catch {
                throw SoundPolishError.cannotWrite(error.localizedDescription)
            }
            done += count
        }
        frames += total
    }

    func write(_ samples: [Float]) throws {
        try samples.withUnsafeBufferPointer { try write($0) }
    }
}

/// 從頭讀一個暫存音檔，一塊一塊交出去（交錯）。
private func readPCM(_ url: URL, isCancelled: () -> Bool, _ body: (UnsafeBufferPointer<Float>) throws -> Void) throws {
    let file: AVAudioFile
    do {
        file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: true)
    } catch {
        throw SoundPolishError.unreadable(error.localizedDescription)
    }
    let channels = Int(file.processingFormat.channelCount)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                        frameCapacity: AVAudioFrameCount(SoundPolisher.chunkFrames)) else {
        throw SoundPolishError.unreadable(L("緩衝區建不出來"))
    }
    while file.framePosition < file.length {
        if isCancelled() { throw CancellationError() }
        do {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(SoundPolisher.chunkFrames))
        } catch {
            throw SoundPolishError.unreadable(error.localizedDescription)
        }
        let frames = Int(buffer.frameLength)
        guard frames > 0, let data = buffer.floatChannelData?[0] else { break }
        try body(UnsafeBufferPointer(start: data, count: frames * channels))
    }
}

// MARK: - 一次處理

/// 在 SoundPolisher 的佇列上跑。裡面的東西只在那條佇列碰。
private final class Work: @unchecked Sendable {
    private let request: SoundPolisher.Request
    private let tracks: [AVAssetTrack]
    private let progress: @Sendable (Double) -> Void
    private let log: @Sendable (String) -> Void

    init(request: SoundPolisher.Request, tracks: [AVAssetTrack], progress: @escaping @Sendable (Double) -> Void,
         log: @escaping @Sendable (String) -> Void) {
        self.request = request
        self.tracks = tracks
        self.progress = progress
        self.log = log
    }

    private func checkCancelled() throws {
        if request.isCancelled() { throw CancellationError() }
    }

    /// 進度至少動 1% 才往外報，不然每一小塊都丟一個主執行緒的工作。
    private var reported = -1.0

    private func report(_ value: Double) {
        guard value >= 1 || value - reported >= 0.01 else { return }
        reported = value
        progress(min(1, max(0, value)))
    }

    /// 第一趟讀完的東西。
    private struct FirstPass {
        var dryMeter: LoudnessMeter
        var dryLevels: WindowLevels
        /// 降噪有跑完才有。
        var wetMeter: LoudnessMeter?
        var wetLevels: WindowLevels?
        var wetFrames = 0
        var wetFinite = true
        /// 降噪跑到一半放棄的原因。
        var dropped: String?
        var denoiseSeconds = 0.0
    }

    func run() throws -> SoundPolishResult {
        let started = Date()
        let rate = SoundPolisher.sampleRate
        let settings = request.settings
        let channels = min(2, max(1, request.channels))
        let length: Double = request.duration.seconds
        guard length.isFinite, length > 0 else { throw SoundPolishError.empty }
        let offset: Double = min(SoundPolisher.volumeRange.upperBound,
                                 max(SoundPolisher.volumeRange.lowerBound, settings.loudnessOffset ?? 0))
        let strength = Int((min(1, max(0, settings.denoiseStrength)) * 100).rounded())
        let layout: String = channels == 1 ? "單聲道" : "立體聲"  // i18n: 只進紀錄
        let denoiseText: String = settings.denoise ? "開（強度 \(strength)%）" : "關"  // i18n: 只進紀錄
        let volumeText: String = settings.loudnessOffset == nil ? "自動" : String(format: "%+.1f dB", offset)  // i18n: 只進紀錄
        log("聲音優化：開始，長 \(String(format: "%.1f", length)) 秒、\(Int(rate)) Hz、\(layout)、降噪\(denoiseText)、音量\(volumeText)")

        let id = UUID().uuidString
        let dry: URL = request.scratch.appendingPathComponent(request.tempPrefix + id + "-dry.caf")
        let wet: URL = request.scratch.appendingPathComponent(request.tempPrefix + id + "-wet.caf")
        defer {
            try? FileManager.default.removeItem(at: dry)
            try? FileManager.default.removeItem(at: wet)
        }

        // 1. 降噪 unit。
        var denoise: SoundPolishResult.Denoise = settings.denoise ? .used : .off
        var note: String?
        var quality: SoundIsolation.Quality?
        var unit: OfflineEffectUnit?
        if settings.denoise {
            let creating = Date()
            if let forced = request.forcedDenoiseFailure {
                denoise = .unavailable
                note = forced
            } else {
                let made = SoundIsolation.prepare(sampleRate: rate, channels: channels,
                                                  quality: SoundIsolation.bestQuality,
                                                  mixPercent: SoundIsolation.mixPercent(strength: settings.denoiseStrength),
                                                  timeout: SoundPolisher.denoiseCreateTimeout)
                switch made {
                case .success(let ready):
                    unit = ready.unit
                    quality = ready.quality
                case .failure(let reason):
                    denoise = .unavailable
                    note = reason.description
                }
            }
            let took = Date().timeIntervalSince(creating)
            let tookText = String(format: "%.2f", took)
            if let unit, let quality {
                let latency = String(format: "%.1f", unit.reportedLatency * 1000)
                log("聲音優化：降噪模型 \(quality.rawValue)，建立花 \(tookText) 秒，延遲 \(unit.latencyFrames) frame（\(latency) ms），\(Int(rate)) Hz \(channels) 聲道")
            } else {
                let reason: String = note ?? "不明"  // i18n: 只進紀錄
                log("聲音優化：降噪跑不動，退回不降噪：\(reason)，花 \(tookText) 秒，想用的模型 \(SoundIsolation.bestQuality.rawValue)，\(Int(rate)) Hz \(channels) 聲道")
            }
        }
        try checkCancelled()

        // 2. 第一趟：讀、降噪、量，原音和降噪後各寫一份。
        let firstShare: Double = unit == nil ? 0.4 : 0.7
        let first = try firstPass(unit: unit, channels: channels, dry: dry, wet: wet, share: firstShare)
        unit = nil
        if let dropped = first.dropped {
            denoise = .unavailable
            note = dropped
            log("聲音優化：降噪跑到一半放棄，退回不降噪：\(dropped)")
        }

        var source: URL = dry
        var sourceMeter: LoudnessMeter = first.dryMeter
        var noiseDrop: Double?
        if denoise == .used, let wetMeter = first.wetMeter, let wetLevels = first.wetLevels {
            let check = SoundIsolation.ResultCheck(framesIn: first.dryMeter.frameCount, framesOut: first.wetFrames,
                                                   outputFinite: first.wetFinite,
                                                   loudnessBefore: first.dryMeter.integratedLoudnessOrNil,
                                                   loudnessAfter: wetMeter.integratedLoudnessOrNil,
                                                   peakAfter: wetMeter.samplePeak)
            let speed: Double = first.denoiseSeconds > 0 ? length / first.denoiseSeconds : 0
            let tookText = String(format: "%.2f", first.denoiseSeconds)
            let speedText = String(format: "%.1f", speed)
            log("聲音優化：降噪跑完，花 \(tookText) 秒（\(speedText) 倍即時）；\(check.description)")
            if check.usable {
                source = wet
                sourceMeter = wetMeter
                let drop = SoundPolisher.noiseDrop(before: first.dryLevels.all, after: wetLevels.all)
                noiseDrop = drop
                log("聲音優化：停頓的音量降了 \(String(format: "%.1f", drop)) dB")
            } else {
                denoise = .rejected
                note = check.description
                log("聲音優化：降噪的結果不能用，退回不降噪")
            }
        }
        try checkCancelled()

        // 3. 增益＋限幅。量不到響度（幾乎全靜音、太短）就不加增益，只過限幅。
        let target: Double = LoudnessGain.target + offset
        let load: Double = LoudnessGain.maxLimiterLoad + max(0, offset)
        let measured: Double? = sourceMeter.integratedLoudnessOrNil
        let reference: Double? = sourceMeter.peakPercentileDecibels() ?? sourceMeter.samplePeakDecibels
        var gain: Double = 0
        if let measured, let reference {
            gain = min(LoudnessGain.decibels(measured: measured, target: target),
                       LoudnessGain.loadCap(referencePeakDecibels: reference, maxLimiterLoad: load))
        }
        // 第 n 趟占進度條的哪一段。
        func span(_ pass: Int) -> ClosedRange<Double> {
            let step: Double = (1 - firstShare) / Double(LoudnessGain.maxPasses)
            return (firstShare + step * Double(pass - 1))...(firstShare + step * Double(pass))
        }
        var passes = 1
        var last = try limitPass(source, channels: channels, gain: gain, range: span(1))
        while passes < LoudnessGain.maxPasses, measured != nil, let reference,
              let after = last.meter.integratedLoudnessOrNil,
              let next = LoudnessGain.correctedGain(current: gain, target: target, measuredAfter: after,
                                                    referencePeakDecibels: reference, maxLimiterLoad: load) {
            gain = next
            passes += 1
            last = try limitPass(source, channels: channels, gain: gain, range: span(passes))
        }
        report(1)

        let before: Double? = first.dryMeter.integratedLoudnessOrNil
        let after: Double? = last.meter.integratedLoudnessOrNil
        // 沒壓到時 reduction 是 1，-20·log10(1) 會算出 -0.0、印成「-0.0」，所以只在真的小於 1 時才算。
        let reduction = Double(last.limiter.deepestReduction)
        let deepest: Double = reduction > 0 && reduction < 1 ? -20 * log10(reduction) : 0
        let limitedShare: Double = Double(last.limiter.reducedFrames) / Double(max(1, last.meter.frameCount))
        let seconds = Date().timeIntervalSince(started)
        func lufs(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "量不到" }  // i18n: 只進紀錄
        let afterDenoise: String = denoise == .used ? "（降噪後 \(lufs(measured))）" : ""  // i18n: 只進紀錄
        let gainText = String(format: "%+.2f", gain)
        let targetText = String(format: "%.1f", target)
        let deepestText = String(format: "%.1f", deepest)
        let shareText = String(format: "%.1f", limitedShare * 100)
        let peakText = String(format: "%.2f", 20 * log10(Double(max(1e-9, last.limiter.outputPeak))))
        log("聲音優化：響度 \(lufs(before))\(afterDenoise) → \(lufs(after)) LUFS（目標 \(targetText)），增益 \(gainText) dB，跑 \(passes) 趟，限幅最深 \(deepestText) dB、壓到的時間 \(shareText)%，成品峰值 \(peakText) dBFS")
        let modelText: String = denoise == .used ? "（\(quality?.rawValue ?? "?")）" : ""
        log("聲音優化：完成，總共花 \(String(format: "%.2f", seconds)) 秒，\(last.meter.frameCount) frame，降噪 \(denoise.rawValue)\(modelText)")

        return SoundPolishResult(
            denoise: denoise,
            denoiseQuality: denoise == .used ? quality?.rawValue : nil,
            denoiseNote: note,
            loudnessBefore: before,
            loudnessAfter: after,
            gain: gain,
            passes: passes,
            noiseDrop: noiseDrop,
            deepestLimit: deepest,
            limitedShare: limitedShare,
            seconds: seconds,
            frames: last.meter.frameCount,
            channels: channels,
            waveBefore: SoundPolisher.bars(first.dryLevels.all),
            waveAfter: SoundPolisher.bars(last.levels.all)
        )
    }

    /// 讀時間軸：原音寫 dry、量原音；有降噪就同時跑降噪寫 wet、量降噪後。
    /// 降噪跑到一半出錯或超過時間，就停掉降噪（記在 dropped），原音照樣讀完。
    private func firstPass(unit: OfflineEffectUnit?, channels: Int, dry: URL, wet: URL, share: Double) throws -> FirstPass {
        let rate = SoundPolisher.sampleRate
        let reader = try TimelineReader(asset: request.asset, tracks: tracks, duration: request.duration,
                                        sampleRate: rate, channels: channels)
        let dryWriter = try PCMWriter(url: dry, channels: channels)
        var wetWriter: PCMWriter?
        if unit != nil { wetWriter = try PCMWriter(url: wet, channels: channels) }
        var active: OfflineEffectUnit? = unit
        var pass = FirstPass(dryMeter: LoudnessMeter(sampleRate: rate, channels: channels),
                             dryLevels: WindowLevels(sampleRate: rate),
                             wetMeter: unit == nil ? nil : LoudnessMeter(sampleRate: rate, channels: channels),
                             wetLevels: unit == nil ? nil : WindowLevels(sampleRate: rate))
        let budget: TimeInterval = max(SoundPolisher.denoiseBudgetFloor,
                                       request.duration.seconds * SoundPolisher.denoiseBudgetRatio)
        var denoiseTime = 0.0
        var done = 0
        let expected = max(1, reader.expected)

        func takeWet(_ samples: [Float]) throws {
            guard !samples.isEmpty else { return }
            for value in samples where !value.isFinite {
                pass.wetFinite = false
                break
            }
            samples.withUnsafeBufferPointer { buffer in
                pass.wetMeter?.add(interleaved: buffer)
                pass.wetLevels?.add(buffer, channels: channels)
            }
            try wetWriter?.write(samples)
            pass.wetFrames += samples.count / channels
        }

        func drop(_ reason: String) {
            pass.dropped = reason
            active = nil
            wetWriter = nil
            pass.wetMeter = nil
            pass.wetLevels = nil
        }

        try reader.forEach(isCancelled: request.isCancelled) { samples in
            pass.dryMeter.add(interleaved: samples)
            pass.dryLevels.add(samples, channels: channels)
            try dryWriter.write(samples)
            if let unit = active {
                let started = Date()
                do {
                    let out = try unit.process(interleaved: samples)
                    denoiseTime += Date().timeIntervalSince(started)
                    try takeWet(out)
                    if denoiseTime > budget {
                        drop("超過時間（跑了 \(String(format: "%.1f", denoiseTime)) 秒，上限 \(String(format: "%.0f", budget)) 秒）")  // i18n: 只進紀錄
                    }
                } catch let failure as OfflineEffectUnit.Failure {
                    drop("處理失敗：\(failure)")  // i18n: 只進紀錄
                }
            }
            done += samples.count / channels
            report(share * Double(done) / Double(expected))
        }
        if let unit = active {
            let started = Date()
            do {
                let tail = try unit.finish()
                denoiseTime += Date().timeIntervalSince(started)
                try takeWet(tail)
            } catch let failure as OfflineEffectUnit.Failure {
                drop("收尾失敗：\(failure)")  // i18n: 只進紀錄
            }
        }
        pass.denoiseSeconds = denoiseTime
        return pass
    }

    /// 一趟增益＋限幅：讀 source、寫 output、量輸出。
    private func limitPass(_ source: URL, channels: Int, gain: Double,
                           range: ClosedRange<Double>) throws -> (meter: LoudnessMeter, levels: WindowLevels, limiter: LookaheadLimiter) {
        let rate = SoundPolisher.sampleRate
        let limiter = LookaheadLimiter(sampleRate: rate, channels: channels, ceilingDecibels: LoudnessGain.ceiling)
        limiter.setGain(decibels: gain)
        let meter = LoudnessMeter(sampleRate: rate, channels: channels)
        var levels = WindowLevels(sampleRate: rate)
        let writer = try PCMWriter(url: request.output, channels: channels)
        let expected = max(1, Int((request.duration.seconds * rate).rounded()))
        var done = 0

        func take(_ samples: [Float]) throws {
            guard !samples.isEmpty else { return }
            samples.withUnsafeBufferPointer { buffer in
                meter.add(interleaved: buffer)
                levels.add(buffer, channels: channels)
            }
            try writer.write(samples)
        }

        try readPCM(source, isCancelled: request.isCancelled) { samples in
            try take(limiter.process(interleaved: samples))
            done += samples.count / channels
            report(range.lowerBound + (range.upperBound - range.lowerBound) * min(1, Double(done) / Double(expected)))
        }
        try take(limiter.finish())
        return (meter, levels, limiter)
    }
}

/// 只讀不改的波形（F3 還沒優化時）。
private final class WaveJob: @unchecked Sendable {
    private let asset: AVAsset
    private let tracks: [AVAssetTrack]
    private let duration: CMTime
    private let isCancelled: @Sendable () -> Bool

    init(asset: AVAsset, tracks: [AVAssetTrack], duration: CMTime, isCancelled: @escaping @Sendable () -> Bool) {
        self.asset = asset
        self.tracks = tracks
        self.duration = duration
        self.isCancelled = isCancelled
    }

    func run() throws -> [Float] {
        let rate: Double = 16000
        let reader = try TimelineReader(asset: asset, tracks: tracks, duration: duration, sampleRate: rate, channels: 1)
        var levels = WindowLevels(sampleRate: rate)
        try reader.forEach(isCancelled: isCancelled) { samples in
            levels.add(samples, channels: 1)
        }
        return SoundPolisher.bars(levels.all)
    }
}
