import Foundation

/// 整合響度量測（ITU-R BS.1770，單位 LUFS／LKFS），順便記 sample peak。
/// 只用 Foundation，可以一塊一塊餵，最後呼叫 `integratedLoudness()` 取值。
///
/// 做法：
/// 1. 每個聲道過 K 加權（高頻擱架＋高通，兩級 biquad），係數照取樣率現算，不只 48 kHz。
/// 2. 400 ms 一個區塊、每 100 ms 往前一步（重疊 75%）。
/// 3. 絕對門檻 -70 LUFS，相對門檻是「過了絕對門檻的區塊平均」再減 10 LU。
/// 4. 過了兩道門檻的區塊取平均，換成 LUFS。
///
/// 聲道權重：單聲道、立體聲都是 1.0（環繞聲道的 1.41 這裡不處理，超過兩聲道一律當 1.0）。
/// 注意：同一份訊號放成立體聲（左右一樣）量出來會比單聲道高 3.01 LU，這是規格的行為，不是錯。
/// 所以要量「最後要寫進檔案的那個聲道配置」。
///
/// 不是執行緒安全的，固定在同一條佇列用。
final class LoudnessMeter {
    /// 量不到的原因。
    enum Unmeasurable: Error, Equatable {
        /// 總長不到 400 ms，一個區塊都湊不滿。
        case tooShort
        /// 每個區塊都在 -70 LUFS 以下（全靜音或幾乎沒聲音）。
        case silent
    }

    let sampleRate: Double
    let channels: Int

    /// 到目前為止的 sample peak（線性，0...1 以上）。
    private(set) var samplePeak: Float = 0
    /// 餵進來的總 frame 數。
    private(set) var frameCount: Int = 0
    /// 每 50 ms 一格的 sample peak（線性，各聲道取最大）。算限幅上限用：
    /// 拿 99.9 百分位當「穩健的峰值」，一兩個突出的爆音才不會卡住整段的音量（見 `peakPercentileDecibels`）。
    /// 3 分鐘是 3600 個 Float，最後不滿 50 ms 的那格在取值時才算進來。
    private(set) var windowPeaks: [Float] = []

    private struct Biquad {
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    }

    private struct State {
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    }

    private let shelf: Biquad
    private let highpass: Biquad
    private var shelfState: [State]
    private var highpassState: [State]

    /// 100 ms 有幾個 frame。
    private let hop: Int
    /// 目前這個 100 ms 小段已經累積的平方和（所有聲道加總）與 frame 數。
    private var hopSum = 0.0
    private var hopFilled = 0
    /// 最近三個 100 ms 小段的平方和，加上剛滿的那一段就是一個 400 ms 區塊。
    private var recent: [Double] = []
    /// 每個 400 ms 區塊的能量（各聲道均方值加總），只留過了絕對門檻的。
    private var gatedEnergies: [Double] = []
    /// 總共出現過幾個區塊（含沒過門檻的）。
    private(set) var blockCount = 0

    /// -70 LUFS 對應的能量：10^((-70 + 0.691) / 10)。
    private static let absoluteGate: Double = pow(10.0, (-70.0 + 0.691) / 10.0)

    init(sampleRate: Double, channels: Int) {
        precondition(sampleRate > 0 && channels > 0)
        self.sampleRate = sampleRate
        self.channels = channels
        shelf = Self.shelfCoefficients(sampleRate)
        highpass = Self.highpassCoefficients(sampleRate)
        shelfState = Array(repeating: State(), count: channels)
        highpassState = Array(repeating: State(), count: channels)
        hop = max(1, Int((sampleRate / 10.0).rounded()))
        peakWindow = max(1, Int((sampleRate / 20.0).rounded()))
        gatedEnergies.reserveCapacity(4096)
        windowPeaks.reserveCapacity(4096)
        scratch.initialize(repeating: 0, count: Self.sliceFrames)
        peakScratch.initialize(repeating: 0, count: Self.sliceFrames)
    }

    // MARK: 餵資料

    /// 交錯排列的浮點 PCM（LRLR…），長度要是聲道數的整數倍。
    func add(interleaved samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        guard frames > 0, let base = samples.baseAddress else { return }
        var done = 0
        while done < frames {
            let count = min(Self.sliceFrames, frames - done)
            clearScratch(count)
            // 每個 frame 各聲道的最大絕對值（另外一個簡單迴圈，放進 weigh 裡會讓它慢好幾倍）。
            var at = base + done * channels
            for frame in 0..<count {
                var top: Float = 0
                for channel in 0..<channels { top = max(top, abs(at[channel])) }
                peakScratch[frame] = top
                at += channels
            }
            for channel in 0..<channels {
                weigh(channel: channel, frames: count) { Double((base + (done + $0) * channels + channel).pointee) }
            }
            pushScratch(count)
            done += count
        }
        frameCount += frames
    }

    /// 交錯排列的 16 位元整數 PCM（匯出時常見的解碼格式）。
    func add(interleavedInt16 samples: UnsafeBufferPointer<Int16>) {
        let frames = samples.count / channels
        guard frames > 0, let base = samples.baseAddress else { return }
        let scale = 1.0 / 32768.0
        var done = 0
        while done < frames {
            let count = min(Self.sliceFrames, frames - done)
            clearScratch(count)
            var at = base + done * channels
            for frame in 0..<count {
                var top: Int32 = 0
                for channel in 0..<channels { top = max(top, abs(Int32(at[channel]))) }
                peakScratch[frame] = Float(top) * Float(scale)
                at += channels
            }
            for channel in 0..<channels {
                weigh(channel: channel, frames: count) {
                    Double((base + (done + $0) * channels + channel).pointee) * scale
                }
            }
            pushScratch(count)
            done += count
        }
        frameCount += frames
    }

    /// 不交錯（每個聲道一條）的浮點 PCM，每條長度要一樣。
    func add(planar: [UnsafeBufferPointer<Float>]) {
        guard planar.count == channels, let frames = planar.map(\.count).min(), frames > 0 else { return }
        var done = 0
        while done < frames {
            let count = min(Self.sliceFrames, frames - done)
            clearScratch(count)
            for channel in 0..<channels {
                guard let base = planar[channel].baseAddress else { continue }
                let start = base + done
                for frame in 0..<count { peakScratch[frame] = max(peakScratch[frame], abs(start[frame])) }
                weigh(channel: channel, frames: count) { Double((base + done + $0).pointee) }
            }
            pushScratch(count)
            done += count
        }
        frameCount += frames
    }

    /// 方便測試用：交錯的陣列。
    func add(interleaved samples: [Float]) {
        samples.withUnsafeBufferPointer { add(interleaved: $0) }
    }

    // MARK: 取值

    /// 整合響度（LUFS）。量不到會丟 `Unmeasurable`，不會回 -inf。
    func integratedLoudness() throws -> Double {
        guard blockCount > 0 else { throw Unmeasurable.tooShort }
        guard !gatedEnergies.isEmpty else { throw Unmeasurable.silent }
        let mean: Double = gatedEnergies.reduce(0, +) / Double(gatedEnergies.count)
        // 相對門檻：比「過了絕對門檻的平均」低 10 LU，也就是能量乘 0.1。
        let relativeGate: Double = mean * 0.1
        var sum = 0.0
        var count = 0
        for energy in gatedEnergies where energy > relativeGate {
            sum += energy
            count += 1
        }
        guard count > 0, sum > 0 else { throw Unmeasurable.silent }
        return -0.691 + 10.0 * log10(sum / Double(count))
    }

    /// 同上，量不到回 nil。
    var integratedLoudnessOrNil: Double? {
        try? integratedLoudness()
    }

    /// sample peak 換成 dBFS。全靜音回 nil。
    var samplePeakDecibels: Double? {
        samplePeak > 0 ? 20.0 * log10(Double(samplePeak)) : nil
    }

    /// 50 ms 格子峰值的百分位（nearest-rank），換成 dBFS。全靜音或沒資料回 nil。
    /// 短片格子少，99.9 百分位就等於最大值；3 分鐘（3600 格）會略過最大的 3 格。
    func peakPercentileDecibels(_ percentile: Double = LoudnessGain.peakPercentile) -> Double? {
        var all = windowPeaks
        if peakFilled > 0 { all.append(peakRunning) }
        guard !all.isEmpty else { return nil }
        all.sort()
        let rank = Int((min(100, max(0, percentile)) / 100.0 * Double(all.count)).rounded(.up))
        let value = all[min(all.count - 1, max(0, rank - 1))]
        return value > 0 ? 20.0 * log10(Double(value)) : nil
    }

    // MARK: 內部

    /// 一次處理幾個 frame（暫存區大小）。
    private static let sliceFrames = 4096
    /// 每個 frame「各聲道加權後平方的總和」的暫存區。
    private let scratch = UnsafeMutablePointer<Double>.allocate(capacity: LoudnessMeter.sliceFrames)
    /// 每個 frame「各聲道絕對值的最大值」的暫存區（算 50 ms 格子峰值用）。
    private let peakScratch = UnsafeMutablePointer<Float>.allocate(capacity: LoudnessMeter.sliceFrames)
    /// 50 ms 有幾個 frame，與目前這格的累積。
    private let peakWindow: Int
    private var peakRunning: Float = 0
    private var peakFilled = 0

    deinit {
        scratch.deallocate()
        peakScratch.deallocate()
    }

    private func clearScratch(_ frames: Int) {
        scratch.update(repeating: 0, count: frames)
        peakScratch.update(repeating: 0, count: frames)
    }

    /// 一個聲道的一小段：記 sample peak、過 K 加權，平方後加進暫存區。
    /// 濾波器狀態先搬到區域變數，迴圈跑完再放回去（比每個取樣點都讀寫屬性快很多）。
    @inline(__always)
    private func weigh(channel: Int, frames: Int, sample: (Int) -> Double) {
        var s = shelfState[channel]
        var h = highpassState[channel]
        let shelf = self.shelf
        let highpass = self.highpass
        var peak = Double(samplePeak)
        for frame in 0..<frames {
            let x: Double = sample(frame)
            let magnitude: Double = abs(x)
            if magnitude > peak { peak = magnitude }

            let shelved: Double = shelf.b0 * x + shelf.b1 * s.x1 + shelf.b2 * s.x2 - shelf.a1 * s.y1 - shelf.a2 * s.y2
            s.x2 = s.x1; s.x1 = x; s.y2 = s.y1; s.y1 = shelved

            let passed: Double = highpass.b0 * shelved + highpass.b1 * h.x1 + highpass.b2 * h.x2
                - highpass.a1 * h.y1 - highpass.a2 * h.y2
            h.x2 = h.x1; h.x1 = shelved; h.y2 = h.y1; h.y1 = passed

            scratch[frame] += passed * passed
        }
        shelfState[channel] = s
        highpassState[channel] = h
        samplePeak = Float(peak)
    }

    /// 把暫存區裡每個 frame 的平方和累積進 100 ms 小段，滿了就結一個小段。
    private func pushScratch(_ frames: Int) {
        var sum = hopSum
        var filled = hopFilled
        for frame in 0..<frames {
            sum += scratch[frame]
            filled += 1
            if filled == hop {
                closeHop(sum)
                sum = 0
                filled = 0
            }
        }
        hopSum = sum
        hopFilled = filled

        // 50 ms 格子的峰值。
        var running = peakRunning
        var count = peakFilled
        for frame in 0..<frames {
            if peakScratch[frame] > running { running = peakScratch[frame] }
            count += 1
            if count == peakWindow {
                windowPeaks.append(running)
                running = 0
                count = 0
            }
        }
        peakRunning = running
        peakFilled = count
    }

    /// 一個 100 ms 小段滿了。湊滿四段就是一個 400 ms 區塊。
    private func closeHop(_ sum: Double) {
        if recent.count == 3 {
            // 各聲道均方值加總＝平方和除以區塊的 frame 數。
            let energy: Double = (recent[0] + recent[1] + recent[2] + sum) / Double(hop * 4)
            blockCount += 1
            if energy > Self.absoluteGate {
                gatedEnergies.append(energy)
            }
            recent.removeFirst()
        }
        recent.append(sum)
    }

    // MARK: K 加權係數

    /// 第一級：高頻擱架（模擬頭部的聲學效果）。
    /// 參數是把 BS.1770 表列的 48 kHz 係數反推回類比原型得到的，libebur128、pyloudnorm 都用同一組。
    /// 48 kHz 代進去會得到規格上的 1.53512485958697、-2.69169618940638、1.19839281085285、
    /// -1.69065929318241、0.73248077421585。
    private static func shelfCoefficients(_ sampleRate: Double) -> Biquad {
        let f0 = 1681.974450955533
        let gain = 3.999843853973347
        let q = 0.7071752369554196
        let k: Double = tan(Double.pi * f0 / sampleRate)
        let vh: Double = pow(10.0, gain / 20.0)
        let vb: Double = pow(vh, 0.4996667741545416)
        let a0: Double = 1.0 + k / q + k * k
        return Biquad(b0: (vh + vb * k / q + k * k) / a0,
                      b1: 2.0 * (k * k - vh) / a0,
                      b2: (vh - vb * k / q + k * k) / a0,
                      a1: 2.0 * (k * k - 1.0) / a0,
                      a2: (1.0 - k / q + k * k) / a0)
    }

    /// 第二級：高通（RLB 加權）。48 kHz 代進去是 1、-2、1、-1.99004745483398、0.99007225036621。
    private static func highpassCoefficients(_ sampleRate: Double) -> Biquad {
        let f0 = 38.13547087602444
        let q = 0.5003270373238773
        let k: Double = tan(Double.pi * f0 / sampleRate)
        let a0: Double = 1.0 + k / q + k * k
        return Biquad(b0: 1.0, b1: -2.0, b2: 1.0,
                      a1: 2.0 * (k * k - 1.0) / a0,
                      a2: (1.0 - k / q + k * k) / a0)
    }

    /// 給測試印出來對照規格用。
    static func coefficientsForInspection(_ sampleRate: Double) -> (shelf: [Double], highpass: [Double]) {
        let s = shelfCoefficients(sampleRate)
        let h = highpassCoefficients(sampleRate)
        return ([s.b0, s.b1, s.b2, s.a1, s.a2], [h.b0, h.b1, h.b2, h.a1, h.a2])
    }
}

/// 第一趟量完之後，算第二趟要加多少增益。要改目標響度、峰值上限、限幅最多壓幾 dB，改這裡的常數。
///
/// 常數是 audio-probe.md「目標響度的建議」那一節的結論（經驗值，沒有平台官方數字）：
/// - 目標 -16 LUFS（HANDOFF 的 -16～-14 取下緣；Apple Podcasts 官方是 -16±1）。
/// - 上限 -1.5 dBFS sample peak：-1.0 時 AAC 來回後 true peak 實測到 +0.1～-0.9，-1.5 時是 -1.0～-1.5。
/// - 限幅最多吃 7 dB，用 50 ms 格子峰值的 99.9 百分位算，吃不下就不再拉，寧可小聲一點。
///   講話的「峰值減響度」常在 20～21 dB，要到 -16 本來就得壓 5～7 dB，-15 要 7～9 dB。
enum LoudnessGain {
    static let target = -16.0
    static let ceiling = -1.5
    static let maxLimiterLoad = 7.0
    static let peakPercentile = 99.9
    static let maxBoost = 20.0
    static let maxCut = 12.0
    /// 跟目標差在這個範圍內就收工。
    static let tolerance = 0.5
    /// 最多跑幾趟「增益＋限幅＋再量」。
    static let maxPasses = 3

    /// 只看響度差、不看峰值的增益。
    /// - Parameters:
    ///   - measured: 量到的整合響度（LUFS）。
    ///   - maxBoost: 最多往上加幾 dB。錄得很小聲的片底噪也會一起被拉上來，要有上限。
    ///   - maxCut: 最多往下減幾 dB。
    /// - Returns: 要加的增益（dB）。
    static func decibels(measured: Double, target: Double = LoudnessGain.target,
                         maxBoost: Double = LoudnessGain.maxBoost, maxCut: Double = LoudnessGain.maxCut) -> Double {
        min(maxBoost, max(-maxCut, target - measured))
    }

    /// 增益最多能加到多少，限幅器才不會吃超過 `maxLimiterLoad`。
    /// - Parameter referencePeakDecibels: 處理前的參考峰值（dBFS），建議用 `LoudnessMeter.peakPercentileDecibels()`。
    static func loadCap(referencePeakDecibels: Double, maxLimiterLoad: Double = LoudnessGain.maxLimiterLoad,
                        ceiling: Double = LoudnessGain.ceiling) -> Double {
        ceiling + maxLimiterLoad - referencePeakDecibels
    }

    /// 第一趟要用的增益：響度差，但不超過限幅負荷的上限。
    static func firstGain(measured: Double, referencePeakDecibels: Double,
                          target: Double = LoudnessGain.target) -> Double {
        min(decibels(measured: measured, target: target), loadCap(referencePeakDecibels: referencePeakDecibels))
    }

    /// 加了這個增益之後，峰值會超過上限幾 dB（要靠限幅器吃掉的量）。不超過回 0。
    static func limiterLoad(referencePeakDecibels: Double, gain: Double,
                            ceiling: Double = LoudnessGain.ceiling) -> Double {
        max(0, referencePeakDecibels + gain - ceiling)
    }

    /// 限幅器壓掉峰值之後，響度會比目標低一點（講話的峰值常比響度高 20 dB 上下，實測會少 0.5～2 LU）。
    /// 這個函式算「再補一次」的增益：把限幅之後量到的響度跟目標的差距加回去。
    ///
    /// 用法：第一趟用 `firstGain` 的增益跑限幅，量輸出的響度；
    /// 回傳不是 nil 就用新的增益從頭再跑一次，最多 `maxPasses` 趟。
    ///
    /// - Parameters:
    ///   - current: 這一次用的增益（dB）。
    ///   - measuredAfter: 這一次限幅之後量到的響度（LUFS）。
    ///   - referencePeakDecibels: 處理前的參考峰值（dBFS），跟 `firstGain` 用同一個。
    /// - Returns: 下一次要用的增益；已經夠近、或已經頂到上限就回 nil（表示收工）。
    static func correctedGain(current: Double, target: Double = LoudnessGain.target, measuredAfter: Double,
                              referencePeakDecibels: Double, tolerance: Double = LoudnessGain.tolerance,
                              maxBoost: Double = LoudnessGain.maxBoost,
                              maxLimiterLoad: Double = LoudnessGain.maxLimiterLoad,
                              ceiling: Double = LoudnessGain.ceiling) -> Double? {
        let shortfall: Double = target - measuredAfter
        guard abs(shortfall) > tolerance else { return nil }
        let cap: Double = loadCap(referencePeakDecibels: referencePeakDecibels, maxLimiterLoad: maxLimiterLoad,
                                  ceiling: ceiling)
        let next: Double = min(current + shortfall, maxBoost, cap)
        // 幾乎沒變就不用再跑。
        return abs(next - current) > 0.05 ? next : nil
    }
}
