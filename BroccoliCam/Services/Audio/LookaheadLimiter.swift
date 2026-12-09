import Foundation

/// 增益＋look-ahead 峰值限幅，純 Swift，可以一塊一塊餵。
///
/// 流程（每個 frame）：
/// 1. 先乘上增益。
/// 2. 取各聲道絕對值的最大值（聲道連動：左右用同一個衰減量，立體聲的聲像不會跑）。
/// 3. 算「這個 frame 需要的衰減」：峰值超過上限就是 上限／峰值，沒超過是 1。
/// 4. 釋放：衰減量往 1 回升時走指數曲線（預設 150 ms），壓下去是立刻的。
/// 5. 滑動最小值（視窗＝look-ahead＋1）：把壓下去的時間點提前到峰值來之前。
/// 6. 滑動平均（同樣長度）：把「突然壓下去」磨成一條斜線，所以不會有硬削的折角。
/// 7. 聲音本身延後 look-ahead 個 frame 再乘上衰減量。
///
/// 保證：第 5、6 步的視窗都蓋得到被延後的那個 frame，所以乘上去的衰減量一定不大於它自己需要的衰減量，
/// 輸出的 sample peak 不會超過上限。最後還有一道保險的硬夾（只會擋掉浮點誤差等級的超出）。
///
/// 延遲在裡面補掉了：`process` 交出來的聲音跟輸入是對齊的，只是會晚 `latencyFrames` 個 frame 才吐出來，
/// 最後要呼叫一次 `finish()` 把尾巴拿出來。全部加起來的 frame 數跟輸入一樣。
///
/// 上限管的是 sample peak，不是 true peak。壓成 AAC 之後取樣點之間的峰值會再高一點：
/// 實測上限放 -1.0 時，ffmpeg 的 AAC 來回後 true peak 到 +0.1～-0.9 dBTP；放 -1.5 時是 -1.0～-1.5。
/// 所以預設放 -1.5（跟 `LoudnessGain.ceiling` 一樣）。
///
/// 不是執行緒安全的，固定在同一條佇列用。
final class LookaheadLimiter {
    let sampleRate: Double
    let channels: Int
    /// 上限（線性）。
    let ceiling: Float
    /// 裡面延後了幾個 frame（已經補掉，呼叫端不用再處理，只要記得呼叫 `finish()`）。
    let latencyFrames: Int

    /// 限幅前先乘的增益（線性）。可以在兩次 `process` 之間改。
    var gain: Float = 1

    /// 處理過程中壓最深的一次（線性，1 表示沒壓過）。記 log 用。
    private(set) var deepestReduction: Float = 1
    /// 有被壓到（衰減量小於 1）的 frame 數。記 log 用。
    private(set) var reducedFrames = 0
    /// 輸出的 sample peak（線性）。記 log 用。
    private(set) var outputPeak: Float = 0

    private let window: Int
    private let releaseCoefficient: Float

    /// 延後的聲音，環狀，交錯排列（latencyFrames × channels）。
    private let delayed: UnsafeMutablePointer<Float>
    private var delayIndex = 0
    /// 還要丟掉幾個開頭的 frame（補延遲）。
    private var toSkip: Int

    /// 釋放之後的衰減量。
    private var released: Float = 1

    /// 滑動最小值用的單調佇列（環狀，容量 window＋1）：值與它的序號。
    private let queueCapacity: Int
    private let queueValues: UnsafeMutablePointer<Float>
    private let queueIndexes: UnsafeMutablePointer<Int>
    private var queueHead = 0
    private var queueCount = 0
    private var sequence = 0

    /// 滑動平均用的環狀暫存（window 個）與累加。
    private let averaged: UnsafeMutablePointer<Float>
    private var averageIndex = 0
    private var averageSum = 0.0

    /// - Parameters:
    ///   - ceilingDecibels: 上限，預設 -1.5 dBFS。
    ///   - lookaheadMilliseconds: 提前量，預設 5 ms。
    ///   - releaseMilliseconds: 釋放時間常數，預設 150 ms。
    init(sampleRate: Double, channels: Int, ceilingDecibels: Double = -1.5,
         lookaheadMilliseconds: Double = 5.0, releaseMilliseconds: Double = 150.0) {
        precondition(sampleRate > 0 && channels > 0)
        self.sampleRate = sampleRate
        self.channels = channels
        ceiling = Float(pow(10.0, ceilingDecibels / 20.0))
        let lookahead: Int = max(1, Int((sampleRate * lookaheadMilliseconds / 1000.0).rounded()))
        latencyFrames = lookahead
        window = lookahead + 1
        releaseCoefficient = Float(1.0 - exp(-1.0 / (sampleRate * releaseMilliseconds / 1000.0)))
        delayed = .allocate(capacity: lookahead * channels)
        delayed.initialize(repeating: 0, count: lookahead * channels)
        toSkip = lookahead
        queueCapacity = window + 1
        queueValues = .allocate(capacity: window + 1)
        queueValues.initialize(repeating: 1, count: window + 1)
        queueIndexes = .allocate(capacity: window + 1)
        queueIndexes.initialize(repeating: 0, count: window + 1)
        averaged = .allocate(capacity: window)
        averaged.initialize(repeating: 1, count: window)
        averageSum = Double(window)
    }

    deinit {
        delayed.deallocate()
        queueValues.deallocate()
        queueIndexes.deallocate()
        averaged.deallocate()
    }

    /// 設定增益（dB）。
    func setGain(decibels: Double) {
        gain = Float(pow(10.0, decibels / 20.0))
    }

    /// 餵一塊交錯排列的浮點 PCM，回傳這次吐得出來的部分（交錯排列）。
    /// 第一次會少 `latencyFrames` 個 frame，之後每次進多少出多少。
    func process(interleaved input: UnsafeBufferPointer<Float>) -> [Float] {
        let frames = input.count / channels
        guard frames > 0, let source = input.baseAddress else { return [] }
        let produced: Int = max(0, frames - toSkip)
        var output = [Float](repeating: 0, count: produced * channels)
        output.withUnsafeMutableBufferPointer { target in
            run(source, frames: frames, into: target.baseAddress)
        }
        return output
    }

    /// 方便測試用：交錯的陣列。
    func process(interleaved input: [Float]) -> [Float] {
        input.withUnsafeBufferPointer { process(interleaved: $0) }
    }

    /// 輸入結束了，把還壓在裡面的尾巴吐出來。只能呼叫一次。
    /// 正常情況是 `latencyFrames` 個 frame；整段輸入比延遲還短的話，吐出來的就是整段輸入的長度。
    func finish() -> [Float] {
        // 再餵 latencyFrames 個無聲的 frame，把壓在延遲線裡的推出來。
        let silence = [Float](repeating: 0, count: latencyFrames * channels)
        return process(interleaved: silence)
    }

    // MARK: 內部

    /// 主迴圈。狀態先搬到區域變數，跑完再放回去（屬性每個取樣點都讀寫會慢很多）。
    /// `target` 要放得下 max(0, frames - toSkip) 個 frame。
    private func run(_ source: UnsafePointer<Float>, frames: Int, into target: UnsafeMutablePointer<Float>?) {
        let channels = self.channels
        let ceiling = self.ceiling
        let gain = self.gain
        let window = self.window
        let latency = self.latencyFrames
        let capacity = self.queueCapacity
        let coefficient = self.releaseCoefficient
        let windowAsDouble = Double(window)

        var delayIndex = self.delayIndex
        var toSkip = self.toSkip
        var released = self.released
        var queueHead = self.queueHead
        var queueCount = self.queueCount
        var sequence = self.sequence
        var averageIndex = self.averageIndex
        var averageSum = self.averageSum
        var deepest = self.deepestReduction
        var reducedFrames = self.reducedFrames
        var outputPeak = self.outputPeak
        var written = 0

        for frame in 0..<frames {
            let current = source + frame * channels

            // 1、2：乘增益、取各聲道的最大絕對值。
            var peak: Float = 0
            for channel in 0..<channels {
                let magnitude: Float = abs(current[channel] * gain)
                if magnitude > peak { peak = magnitude }
            }
            // 3：這個 frame 需要的衰減。
            let needed: Float = peak > ceiling ? ceiling / peak : 1
            // 4：釋放。回升走指數，下壓立刻到位。
            let recovered: Float = released + (1 - released) * coefficient
            released = needed < recovered ? needed : recovered

            // 5：滑動最小值（單調佇列）。先從尾巴丟掉不比新值小的。
            while queueCount > 0 {
                var tail = queueHead + queueCount - 1
                if tail >= capacity { tail -= capacity }
                if queueValues[tail] >= released { queueCount -= 1 } else { break }
            }
            var slot = queueHead + queueCount
            if slot >= capacity { slot -= capacity }
            queueValues[slot] = released
            queueIndexes[slot] = sequence
            queueCount += 1
            // 頭已經滑出視窗就丟掉。
            if queueIndexes[queueHead] <= sequence - window {
                queueHead += 1
                if queueHead == capacity { queueHead = 0 }
                queueCount -= 1
            }
            sequence += 1
            let held: Float = queueValues[queueHead]

            // 6：滑動平均。
            averageSum += Double(held) - Double(averaged[averageIndex])
            averaged[averageIndex] = held
            averageIndex += 1
            if averageIndex == window { averageIndex = 0 }
            var reduction = Float(averageSum / windowAsDouble)
            if reduction > 1 { reduction = 1 }

            // 7：拿出延後的 frame、乘上衰減量，再把現在這個 frame 放進去。
            let slotBase = delayed + delayIndex * channels
            if toSkip > 0 {
                toSkip -= 1
            } else if let target {
                if reduction < 0.9999 {
                    reducedFrames += 1
                    if reduction < deepest { deepest = reduction }
                }
                let destination = target + written * channels
                for channel in 0..<channels {
                    var value: Float = slotBase[channel] * reduction
                    // 保險：理論上不會超過，只擋浮點誤差。
                    if value > ceiling { value = ceiling } else if value < -ceiling { value = -ceiling }
                    let magnitude: Float = abs(value)
                    if magnitude > outputPeak { outputPeak = magnitude }
                    destination[channel] = value
                }
                written += 1
            }
            for channel in 0..<channels {
                slotBase[channel] = current[channel] * gain
            }
            delayIndex += 1
            if delayIndex == latency { delayIndex = 0 }
        }

        self.delayIndex = delayIndex
        self.toSkip = toSkip
        self.released = released
        self.queueHead = queueHead
        self.queueCount = queueCount
        self.sequence = sequence
        self.averageIndex = averageIndex
        self.averageSum = averageSum
        self.deepestReduction = deepest
        self.reducedFrames = reducedFrames
        self.outputPeak = outputPeak
    }
}
