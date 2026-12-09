import AVFoundation
import XCTest
@testable import BroccoliCam

// 第十四輪第 5 片：聲音優化。響度量測、限幅、增益規劃的案例照聲音探路（audio-probe）的自我測試搬過來；
// 另外跑整條處理（寫出的暫存檔長度、響度）、降噪跑不動時的退回、模擬器上真的跑一次 AUSoundIsolation（結果印到 log）。

/// 測試用的訊號。
enum TestSignal {
    /// 正弦波，交錯排列。amplitudes 每個聲道一個振幅。
    static func sine(_ frequency: Double, amplitudes: [Double], seconds: Double, rate: Double) -> [Float] {
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames * amplitudes.count)
        for frame in 0..<frames {
            let value: Double = sin(2.0 * Double.pi * frequency * Double(frame) / rate)
            for channel in 0..<amplitudes.count {
                out[frame * amplitudes.count + channel] = Float(value * amplitudes[channel])
            }
        }
        return out
    }

    static func amplitude(_ decibels: Double) -> Double {
        pow(10.0, decibels / 20.0)
    }

    /// 固定種子的亂數（-1...1），每次一樣。
    struct Noise {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) * 2.0 - 1.0
        }
    }

    /// 像講話的聲音：120–180 Hz 慢慢滑的基頻加 8 個泛音、每 0.6 秒講 0.4 秒，全程加白噪音。單聲道。
    static func noisyVoice(seconds: Double, rate: Double, voice: Double = 0.08, noise: Double = 0.01) -> [Float] {
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames)
        var random = Noise(state: 11)
        var phase = 0.0
        for frame in 0..<frames {
            let t = Double(frame) / rate
            let pitch: Double = 150 + 30 * sin(2 * Double.pi * 0.7 * t)
            phase += 2 * Double.pi * pitch / rate
            let talking: Bool = t.truncatingRemainder(dividingBy: 0.6) < 0.4
            var value = 0.0
            if talking {
                for harmonic in 1...8 {
                    // 500 Hz、1500 Hz 附近大一點，像母音的共振峰。
                    let hertz = pitch * Double(harmonic)
                    let formant = exp(-pow((hertz - 500) / 300, 2)) + 0.6 * exp(-pow((hertz - 1500) / 400, 2))
                    value += sin(phase * Double(harmonic)) * (0.3 + formant) / Double(harmonic)
                }
            }
            out[frame] = Float(value * voice + random.next() * noise)
        }
        return out
    }

    /// 寫一個 Float32 的 CAF。
    static func write(_ samples: [Float], rate: Double, channels: Int, to url: URL) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: AVAudioChannelCount(channels), interleaved: true) else {
            throw NSError(domain: "test", code: 1)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: true)
        let frames = samples.count / channels
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
              let target = buffer.floatChannelData?[0] else { throw NSError(domain: "test", code: 2) }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { target.update(from: base, count: samples.count) }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        try file.write(from: buffer)
    }

    /// 讀回整個檔（交錯）。
    static func read(_ url: URL) throws -> (samples: [Float], rate: Double, channels: Int) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: true)
        let channels = Int(file.processingFormat.channelCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              file.length > 0 else { return ([], file.processingFormat.sampleRate, channels) }
        try file.read(into: buffer)
        let count = Int(buffer.frameLength) * channels
        guard let data = buffer.floatChannelData?[0] else { return ([], file.processingFormat.sampleRate, channels) }
        return (Array(UnsafeBufferPointer(start: data, count: count)), file.processingFormat.sampleRate, channels)
    }

    static func loudness(_ samples: [Float], rate: Double, channels: Int) -> Double? {
        let meter = LoudnessMeter(sampleRate: rate, channels: channels)
        meter.add(interleaved: samples)
        return meter.integratedLoudnessOrNil
    }

    static func peak(_ samples: [Float]) -> Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }
}

// MARK: - 響度量測

final class LoudnessMeterTests: XCTestCase {
    private func measure(_ samples: [Float], rate: Double, channels: Int, chunk: Int? = nil) -> (lufs: Double?, peak: Float) {
        let meter = LoudnessMeter(sampleRate: rate, channels: channels)
        if let chunk {
            var at = 0
            var random = TestSignal.Noise(state: 7)
            while at < samples.count {
                let frames = max(1, Int(abs(random.next()) * Double(chunk)))
                let end = min(samples.count, at + frames * channels)
                samples.withUnsafeBufferPointer { meter.add(interleaved: UnsafeBufferPointer(rebasing: $0[at..<end])) }
                at = end
            }
        } else {
            meter.add(interleaved: samples)
        }
        return (meter.integratedLoudnessOrNil, meter.samplePeak)
    }

    func testKWeightingCoefficientsMatchSpec() {
        let found = LoudnessMeter.coefficientsForInspection(48000)
        let shelf = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585]
        let highpass = [1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621]
        for (mine, spec) in zip(found.shelf, shelf) { XCTAssertEqual(mine, spec, accuracy: 1e-9) }
        for (mine, spec) in zip(found.highpass, highpass) { XCTAssertEqual(mine, spec, accuracy: 1e-9) }
    }

    func testStandardSine() {
        for rate in [44100.0, 48000.0] {
            let full = measure(TestSignal.sine(997, amplitudes: [1], seconds: 10, rate: rate), rate: rate, channels: 1)
            XCTAssertEqual(full.lufs ?? 0, -3.01, accuracy: 0.05, "\(Int(rate)) Hz 0 dBFS 正弦")
            let quiet = measure(TestSignal.sine(997, amplitudes: [TestSignal.amplitude(-23)], seconds: 10, rate: rate),
                                rate: rate, channels: 1)
            XCTAssertEqual(quiet.lufs ?? 0, -26.01, accuracy: 0.05, "\(Int(rate)) Hz -23 dBFS 正弦")
            let a = TestSignal.amplitude(-23)
            let stereo = measure(TestSignal.sine(997, amplitudes: [a, a], seconds: 10, rate: rate), rate: rate, channels: 2)
            XCTAssertEqual(stereo.lufs ?? 0, -23.0, accuracy: 0.1, "\(Int(rate)) Hz 立體聲 -23 dBFS 正弦")
        }
    }

    /// EBU Tech 3341 的閘門案例 3、4、5（立體聲 1 kHz，容許 ±0.1 LU）。
    func testEBUGatingCases() {
        let rate = 48000.0
        func segments(_ parts: [(Double, Double)]) -> [Float] {
            var out = [Float]()
            for (level, seconds) in parts {
                let a = TestSignal.amplitude(level)
                out += TestSignal.sine(1000, amplitudes: [a, a], seconds: seconds, rate: rate)
            }
            return out
        }
        let case3 = measure(segments([(-36, 10), (-23, 60), (-36, 10)]), rate: rate, channels: 2)
        XCTAssertEqual(case3.lufs ?? 0, -23, accuracy: 0.1, "案例 3")
        let case4 = measure(segments([(-72, 10), (-36, 10), (-23, 60), (-36, 10), (-72, 10)]), rate: rate, channels: 2)
        XCTAssertEqual(case4.lufs ?? 0, -23, accuracy: 0.1, "案例 4")
        let case5 = measure(segments([(-26, 20), (-20, 20.1), (-26, 20)]), rate: rate, channels: 2)
        XCTAssertEqual(case5.lufs ?? 0, -23, accuracy: 0.1, "案例 5")
    }

    func testChunkedEqualsWhole() {
        var random = TestSignal.Noise(state: 42)
        var noise = [Float](repeating: 0, count: 48000 * 2 * 8)
        for index in noise.indices { noise[index] = Float(random.next() * 0.25) }
        for index in (48000 * 2 * 3)..<(48000 * 2 * 5) { noise[index] *= 0.001 }
        let whole = measure(noise, rate: 48000, channels: 2)
        let chunked = measure(noise, rate: 48000, channels: 2, chunk: 5000)
        XCTAssertNotNil(whole.lufs)
        XCTAssertEqual(whole.lufs ?? 0, chunked.lufs ?? 1, accuracy: 1e-9)
        XCTAssertEqual(whole.peak, chunked.peak)
    }

    func testUnmeasurable() {
        let silent = LoudnessMeter(sampleRate: 48000, channels: 1)
        silent.add(interleaved: [Float](repeating: 0, count: 48000 * 3))
        XCTAssertThrowsError(try silent.integratedLoudness()) { XCTAssertEqual($0 as? LoudnessMeter.Unmeasurable, .silent) }
        let short = LoudnessMeter(sampleRate: 48000, channels: 1)
        short.add(interleaved: TestSignal.sine(997, amplitudes: [0.5], seconds: 0.3, rate: 48000))
        XCTAssertThrowsError(try short.integratedLoudness()) { XCTAssertEqual($0 as? LoudnessMeter.Unmeasurable, .tooShort) }
    }

    /// 60 秒振幅 0.25 的正弦（-12.04 dBFS），中間一個點是 1.0：99.9 百分位要躲開那一格。
    func testPeakPercentile() {
        var spiky = TestSignal.sine(220, amplitudes: [0.25], seconds: 60, rate: 48000)
        spiky[48000 * 30 + 123] = 1.0
        let meter = LoudnessMeter(sampleRate: 48000, channels: 1)
        meter.add(interleaved: spiky)
        XCTAssertEqual(meter.windowPeaks.count, 1200)
        XCTAssertEqual(meter.peakPercentileDecibels(100) ?? 1, 0, accuracy: 1e-6)
        XCTAssertEqual(meter.peakPercentileDecibels(99.9) ?? 0, -12.04, accuracy: 0.02)
    }
}

// MARK: - 限幅

final class LookaheadLimiterTests: XCTestCase {
    private func run(_ input: [Float], rate: Double, channels: Int, gain: Double, chunk: Int? = nil,
                     ceiling: Double = -1.5) -> (output: [Float], limiter: LookaheadLimiter) {
        let limiter = LookaheadLimiter(sampleRate: rate, channels: channels, ceilingDecibels: ceiling)
        limiter.setGain(decibels: gain)
        var out = [Float]()
        if let chunk {
            var at = 0
            var random = TestSignal.Noise(state: 99)
            while at < input.count {
                let frames = max(1, Int(abs(random.next()) * Double(chunk)))
                let end = min(input.count, at + frames * channels)
                out += input.withUnsafeBufferPointer { limiter.process(interleaved: UnsafeBufferPointer(rebasing: $0[at..<end])) }
                at = end
            }
        } else {
            out += limiter.process(interleaved: input)
        }
        out += limiter.finish()
        return (out, limiter)
    }

    func testLengthAndAlignment() {
        let quiet = TestSignal.sine(440, amplitudes: [0.2, 0.1], seconds: 2, rate: 48000)
        let result = run(quiet, rate: 48000, channels: 2, gain: 6, chunk: 3000)
        XCTAssertEqual(result.output.count, quiet.count, "長度對齊（延遲已補掉）")
        let gain = Float(pow(10.0, 6.0 / 20.0))
        var worst: Float = 0
        for index in quiet.indices where index < result.output.count {
            worst = max(worst, abs(result.output[index] - quiet[index] * gain))
        }
        XCTAssertLessThan(worst, 1e-6, "沒超過上限時輸出＝輸入×增益")
    }

    func testOverloadStaysUnderCeiling() {
        let ceiling = Float(pow(10.0, -1.5 / 20.0))
        for frequency in [100.0, 1000.0] {
            for over in [3.0, 12.0] {
                let gain: Double = -1.5 + over - 20 * log10(0.5)
                let input = TestSignal.sine(frequency, amplitudes: [0.5], seconds: 2, rate: 48000)
                let result = run(input, rate: 48000, channels: 1, gain: gain)
                XCTAssertEqual(result.output.count, input.count)
                XCTAssertLessThanOrEqual(TestSignal.peak(result.output), ceiling + 1e-6, "\(Int(frequency)) Hz 過載 \(Int(over)) dB")
            }
        }
        var impulses = [Float](repeating: 0, count: 48000)
        for index in stride(from: 1000, to: impulses.count, by: 5000) { impulses[index] = 1 }
        XCTAssertLessThanOrEqual(TestSignal.peak(run(impulses, rate: 48000, channels: 1, gain: 20).output), ceiling + 1e-6, "脈衝 +20 dB")
    }

    func testChunkedEqualsWhole() {
        var random = TestSignal.Noise(state: 5)
        var noise = [Float](repeating: 0, count: 48000 * 2 * 3)
        for index in noise.indices { noise[index] = Float(random.next()) }
        let chunked = run(noise, rate: 48000, channels: 2, gain: 9, chunk: 4096)
        let whole = run(noise, rate: 48000, channels: 2, gain: 9)
        XCTAssertEqual(chunked.output, whole.output, "分塊與一次處理逐點相同")
        XCTAssertLessThanOrEqual(TestSignal.peak(whole.output), Float(pow(10.0, -1.5 / 20.0)) + 1e-6)
    }
}

// MARK: - 增益規劃

final class LoudnessGainTests: XCTestCase {
    func testConstants() {
        XCTAssertEqual(LoudnessGain.target, -16)
        XCTAssertEqual(LoudnessGain.ceiling, -1.5)
        XCTAssertEqual(LoudnessGain.maxLimiterLoad, 7)
        XCTAssertEqual(LoudnessGain.maxPasses, 3)
    }

    func testFirstGain() {
        // -24 LUFS、參考峰值 -4：要 +8，上限 -1.5+7+4=9.5，取 8。
        XCTAssertEqual(LoudnessGain.firstGain(measured: -24, referencePeakDecibels: -4), 8, accuracy: 1e-9)
        // -26 LUFS、參考峰值 -2：要 +10，但限幅最多壓 7 dB，上限 7.5。
        XCTAssertEqual(LoudnessGain.firstGain(measured: -26, referencePeakDecibels: -2), 7.5, accuracy: 1e-9)
        // 太安靜：最多加 20 dB。
        XCTAssertEqual(LoudnessGain.decibels(measured: -50), 20, accuracy: 1e-9)
    }

    func testCorrectedGain() {
        XCTAssertNil(LoudnessGain.correctedGain(current: 6, measuredAfter: -16.3, referencePeakDecibels: -10), "差 0.5 內收工")
        XCTAssertEqual(LoudnessGain.correctedGain(current: 6, measuredAfter: -17.2, referencePeakDecibels: -10) ?? 0, 7.2,
                       accuracy: 1e-9)
        // 已經頂到 7 dB 的上限：不再往上拉。
        XCTAssertNil(LoudnessGain.correctedGain(current: 7.5, measuredAfter: -17.5, referencePeakDecibels: -2), "頂到上限就停")
    }
}

// MARK: - 整條處理

final class SoundPolisherTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sound-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func source(_ samples: [Float], rate: Double = 44100, channels: Int = 1) throws -> (asset: AVURLAsset, duration: CMTime) {
        let url = folder.appendingPathComponent("source-\(UUID().uuidString).caf")
        try TestSignal.write(samples, rate: rate, channels: channels, to: url)
        let frames = samples.count / channels
        return (AVURLAsset(url: url), CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(rate)))
    }

    private func polish(_ samples: [Float], rate: Double = 44100, channels: Int = 1, settings: SoundSettings,
                        forced: String? = nil, cancelled: Bool = false) async throws -> (SoundPolishResult, URL, CMTime) {
        let made = try source(samples, rate: rate, channels: channels)
        let output = folder.appendingPathComponent("out-\(UUID().uuidString).caf")
        let request = SoundPolisher.Request(asset: made.asset, duration: made.duration, channels: channels,
                                            settings: settings, output: output, scratch: folder, tempPrefix: ".test-",
                                            isCancelled: { cancelled }, forcedDenoiseFailure: forced)
        let result = try await SoundPolisher.run(request, progress: { _ in }, log: { print("[聲音測試] \($0)") })
        return (result, output, made.duration)
    }

    private func assertLength(_ output: URL, _ duration: CMTime, file: StaticString = #filePath, line: UInt = #line) throws {
        let audio = try AVAudioFile(forReading: output)
        XCTAssertEqual(audio.fileFormat.sampleRate, 48000, file: file, line: line)
        XCTAssertEqual(Int(audio.length), Int((duration.seconds * 48000).rounded()), "暫存檔長度＝原長度", file: file, line: line)
    }

    /// 只調音量：-30 dBFS 的 440 Hz（加一點噪音）拉到 -16 LUFS 附近，長度一樣、峰值不超過上限。
    func testVolumeOnlyReachesTarget() async throws {
        var samples = TestSignal.sine(440, amplitudes: [TestSignal.amplitude(-30)], seconds: 6, rate: 44100)
        var random = TestSignal.Noise(state: 3)
        for index in samples.indices { samples[index] += Float(random.next() * 0.001) }
        let (result, output, duration) = try await polish(samples, settings: SoundSettings(isOn: true, denoise: false))
        try assertLength(output, duration)
        XCTAssertEqual(result.denoise, .off)
        let back = try TestSignal.read(output)
        let lufs = try XCTUnwrap(TestSignal.loudness(back.samples, rate: back.rate, channels: back.channels))
        XCTAssertEqual(lufs, -16, accuracy: 0.6, "拉到目標附近")
        XCTAssertEqual(result.loudnessAfter ?? 0, lufs, accuracy: 0.05)
        XCTAssertLessThanOrEqual(TestSignal.peak(back.samples), Float(pow(10.0, LoudnessGain.ceiling / 20)) + 1e-5)
        XCTAssertEqual(result.waveBefore.count, SoundPolisher.waveBars)
        XCTAssertEqual(result.waveAfter.count, SoundPolisher.waveBars)
        XCTAssertEqual(SoundWords.volume(result, settings: SoundSettings(isOn: true)).text, "原本偏小，已拉高")
    }

    /// 細調音量 -4 dB：目標變 -20。立體聲。
    func testVolumeOffsetStereo() async throws {
        let a = TestSignal.amplitude(-24)
        let samples = TestSignal.sine(300, amplitudes: [a, a * 0.8], seconds: 5, rate: 48000)
        let settings = SoundSettings(isOn: true, denoise: false, loudnessOffset: -4)
        let (result, output, duration) = try await polish(samples, rate: 48000, channels: 2, settings: settings)
        try assertLength(output, duration)
        XCTAssertEqual(result.channels, 2)
        XCTAssertEqual(result.loudnessAfter ?? 0, -20, accuracy: 0.6)
    }

    /// 降噪跑不動：退回不降噪，照樣調音量，輸出不是靜音、長度對。
    func testDenoiseFallbackKeepsSound() async throws {
        let samples = TestSignal.noisyVoice(seconds: 5, rate: 44100)
        let (result, output, duration) = try await polish(samples, settings: SoundSettings(isOn: true),
                                                          forced: "測試：假裝建不起來")
        try assertLength(output, duration)
        XCTAssertEqual(result.denoise, .unavailable)
        XCTAssertEqual(result.denoiseNote, "測試：假裝建不起來")
        let back = try TestSignal.read(output)
        XCTAssertGreaterThan(TestSignal.rms(back.samples), 0.01, "輸出不是靜音")
        XCTAssertNotNil(result.loudnessAfter)
        XCTAssertEqual(SoundWords.noise(result).text, "這次沒辦法降噪，只調了音量")
    }

    /// 第一次在 Apple 平台真的跑 AUSoundIsolation（CI 的模擬器）。跑不動不算失敗，但要有退回、輸出不是靜音、長度對。
    /// 結果印在 test.log（搜「[降噪實測]」）。
    func testSoundIsolationOnThisMachine() async throws {
        let quick = await Task.detached { () -> String in
            let installed = SoundIsolation.isInstalled
            var lines = ["installed=\(installed) best=\(SoundIsolation.bestQuality.rawValue)"]
            for quality in [SoundIsolation.Quality.high, .standard] where installed {
                lines.append(SoundIsolation.quickCheck(sampleRate: 48000, channels: 1, quality: quality).description)
            }
            if installed {
                lines.append(SoundIsolation.quickCheck(sampleRate: 48000, channels: 2, quality: .standard).description)
            }
            return lines.joined(separator: "\n")
        }.value
        print("[降噪實測] \(quick.replacingOccurrences(of: "\n", with: "\n[降噪實測] "))")

        let samples = TestSignal.noisyVoice(seconds: 8, rate: 48000)
        let started = Date()
        let (result, output, duration) = try await polish(samples, rate: 48000, settings: SoundSettings(isOn: true, denoiseStrength: 1))
        let took = Date().timeIntervalSince(started)
        try assertLength(output, duration)
        let back = try TestSignal.read(output)
        let inputRMS = TestSignal.rms(samples)
        let outputRMS = TestSignal.rms(back.samples)
        let drop: String = result.noiseDrop.map { String(format: "%.1f dB", $0) } ?? "-"
        let before: String = result.loudnessBefore.map { String(format: "%.2f", $0) } ?? "-"
        let after: String = result.loudnessAfter.map { String(format: "%.2f", $0) } ?? "-"
        let rmsText = String(format: "%.4f->%.4f", inputRMS, outputRMS)
        let tookText = String(format: "%.2f", took)
        let quality: String = result.denoiseQuality ?? "-"
        let note: String = result.denoiseNote ?? "-"
        print("[降噪實測] 整段 8 秒 48 kHz 單聲道：denoise=\(result.denoise.rawValue) quality=\(quality) note=\(note) noiseDrop=\(drop) lufs=\(before)->\(after) rms=\(rmsText) took=\(tookText)s")
        XCTAssertGreaterThan(outputRMS, 0.005, "輸出不是靜音")
        switch result.denoise {
        case .used:
            XCTAssertNotNil(result.noiseDrop)
            XCTAssertNotNil(result.denoiseQuality)
        case .unavailable, .rejected:
            XCTAssertNotNil(result.denoiseNote, "退回要寫原因")
        case .off:
            XCTFail("降噪開著，不該是 off")
        }
    }

    func testCancelStops() async throws {
        let samples = TestSignal.noisyVoice(seconds: 3, rate: 48000)
        do {
            _ = try await polish(samples, rate: 48000, settings: SoundSettings(isOn: true, denoise: false), cancelled: true)
            XCTFail("取消了應該丟錯")
        } catch {
            XCTAssertTrue(error is CancellationError, "丟的是 \(error)")
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".test-") }
        XCTAssertTrue(left.isEmpty, "中間檔沒刪：\(left)")
    }

    func testNoiseDropAndBars() {
        let before: [Float] = [1e-2, 1e-6, 1e-6, 1e-2, 1e-6, 1e-2, 1e-2, 1e-6]
        let after: [Float] = [1e-2, 1e-8, 1e-8, 1e-2, 1e-8, 1e-2, 1e-2, 1e-8]
        XCTAssertEqual(SoundPolisher.noiseDrop(before: before, after: after), 20, accuracy: 0.01)
        XCTAssertEqual(SoundPolisher.noiseDrop(before: [0, 0], after: [0, 0]), 0)
        let bars = SoundPolisher.bars([1, 1e-6, 1e-12], count: 3)
        XCTAssertEqual(bars[0], 1, accuracy: 1e-6)
        XCTAssertEqual(bars[1], 0, accuracy: 1e-6)
        XCTAssertEqual(SoundPolisher.bars(Array(repeating: 0.01, count: 5), count: 38).count, 38)
    }
}

// MARK: - 快取、文案

final class SoundCacheTests: XCTestCase {
    private func project() -> CaptionProject {
        var made = CaptionProject(isLandscape: false, duration: 10, clips: [CaptionClip(file: "a.mov", start: nil, end: nil, script: "")])
        made.sound = SoundSettings(isOn: true)
        return made
    }

    private func result() -> SoundPolishResult {
        SoundPolishResult(denoise: .used, denoiseQuality: "standard", denoiseNote: nil, loudnessBefore: -25,
                          loudnessAfter: -16.2, gain: 8.8, passes: 2, noiseDrop: 9, deepestLimit: 3, limitedShare: 0.02,
                          seconds: 1, frames: 48000, channels: 1, waveBefore: [0.1], waveAfter: [0.5])
    }

    func testKeyChangesWithSettingsAndCuts() {
        var made = project()
        let first = SoundPolishKey(project: made)
        made.sound.isOn = false
        XCTAssertEqual(SoundPolishKey(project: made), first, "開關不影響處理結果")
        made.sound.denoiseStrength = 0.8
        XCTAssertNotEqual(SoundPolishKey(project: made), first)
        made = project()
        made.cuts = [CaptionCut(start: 1, end: 2, reason: .manual)]
        XCTAssertNotEqual(SoundPolishKey(project: made), first)
        made.cuts[0].isEnabled = false
        XCTAssertEqual(SoundPolishKey(project: made), first, "救回的剪法不算")
    }

    func testStoreAndLoad() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sound-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = project()
        let cache = SoundCache(folder: folder, key: SoundPolishKey(project: made))
        XCTAssertNil(cache.load())
        let file = folder.appendingPathComponent("work.caf")
        try TestSignal.write([Float](repeating: 0.1, count: 48000), rate: 48000, channels: 1, to: file)
        let stored = try cache.store(file, result: result(), move: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "搬過去了")
        XCTAssertEqual(cache.load()?.url, stored)
        XCTAssertEqual(cache.load()?.result, result())
        XCTAssertNotNil(cache.load(duration: CMTime(value: 1, timescale: 1)))
        XCTAssertNil(cache.load(duration: CMTime(value: 2, timescale: 1)), "長度對不上不算")
        var other = made
        other.sound.loudnessOffset = 2
        XCTAssertNil(SoundCache(folder: folder, key: SoundPolishKey(project: other)).load(), "設定不一樣不算")
        // 再存一份：舊的音檔收掉，只留一個。
        let again = folder.appendingPathComponent("work2.caf")
        try TestSignal.write([Float](repeating: 0.1, count: 48000), rate: 48000, channels: 1, to: again)
        try cache.store(again, result: result(), move: false)
        let audio = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(SoundCache.filePrefix) }
        XCTAssertEqual(audio.count, 1)
    }

    func testWords() {
        var made = result()
        XCTAssertEqual(SoundWords.lines(made, settings: SoundSettings(isOn: true)).map(\.text), ["已降低", "原本偏小，已拉高"])
        made.noiseDrop = 1
        XCTAssertEqual(SoundWords.noise(made).text, "原本就不多")
        made.denoise = .off
        XCTAssertEqual(SoundWords.noise(made).text, "降噪關著，沒有處理")
        XCTAssertFalse(SoundWords.noise(made).isDone)
        made.loudnessBefore = -12
        XCTAssertEqual(SoundWords.volume(made, settings: SoundSettings(isOn: true)).text, "原本偏大，已調小")
        made.loudnessBefore = -16.5
        XCTAssertEqual(SoundWords.volume(made, settings: SoundSettings(isOn: true)).text, "原本就剛好")
        made.loudnessBefore = nil
        XCTAssertEqual(SoundWords.volume(made, settings: SoundSettings(isOn: true)).text, "幾乎沒有聲音，沒有調整")
    }

    func testVolumeSlider() {
        XCTAssertEqual(SoundWords.sliderValue(offset: nil), 6.0 / 9.0, accuracy: 1e-9, "自動在 2/3 的地方")
        XCTAssertNil(SoundWords.offset(slider: 6.0 / 9.0))
        XCTAssertEqual(SoundWords.offset(slider: 1) ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(SoundWords.offset(slider: 0) ?? 0, -6, accuracy: 1e-9)
        XCTAssertEqual(SoundWords.volumeNow(nil), "目前：自動")
    }
}
