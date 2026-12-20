import AudioToolbox
import AVFoundation

// 第十四輪第 5 片從聲音探路（audio-probe）搬進來；探路時只在 Linux 配假宣告過了型別檢查。
// 參數編號、範圍來自 SDK 標頭（iPhoneOS 26.4 的 AudioUnitParameters.h），行為的部分是照公開專案的回報寫的。
// 最低支援 iOS 17 可以直接編：unit 與 Voice 類型是 iOS 16 起；HighQualityVoice 是 iOS 18 起，已經用 #available 包住。

/// Apple 內建的人聲隔離（AUSoundIsolation）：建立、強度換算、跑得動與否的檢查。
enum SoundIsolation {
    enum Quality: String {
        /// 標準模型，iOS 16 起。公開專案回報的延遲：單聲道約 56 ms、立體聲約 76 ms（48 kHz）。
        case standard
        /// 高品質模型，iOS 18 起。公開專案回報的延遲：單聲道 92.5 ms、立體聲 132.5 ms（48 kHz）。
        case high
    }

    /// 系統有沒有這顆 Audio Unit。
    static var isInstalled: Bool {
        OfflineEffectUnit.isInstalled(subType: kAudioUnitSubType_AUSoundIsolation)
    }

    /// 這台機器能用的最好品質。
    static var bestQuality: Quality {
        if #available(iOS 18.0, macOS 15.0, *) { return .high }
        return .standard
    }

    /// 介面上的強度（0...1）換成乾濕比（0...100）。
    /// 標頭寫的範圍是 0 到 100、預設 100；100 是只留隔離出來的人聲，0 是原音。
    /// 直線對應，中間不做曲線。建議介面預設放 0.7～0.8，留一點環境音比較自然（這是建議，沒有試聽過）。
    static func mixPercent(strength: Double) -> Float {
        Float(min(1, max(0, strength)) * 100.0)
    }

    /// 建立一顆降噪用的 unit。丟錯就表示這個組合不能用，呼叫端退回不降噪。
    ///
    /// - Parameters:
    ///   - channels: 1 或 2。立體聲是兩個聲道一起算的（左邊的輸出會受右邊的輸入影響）。
    ///   - quality: `.high` 在 iOS 18 以下會自動改成 `.standard`。
    ///   - mixPercent: 0...100。
    static func makeUnit(sampleRate: Double, channels: Int, quality: Quality, mixPercent: Float) throws -> OfflineEffectUnit {
        let mix: Float = min(100, max(0, mixPercent))
        return try OfflineEffectUnit(subType: kAudioUnitSubType_AUSoundIsolation, sampleRate: sampleRate,
                                     channels: channels) { setup in
            try setup.require(AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), mix, step: "wetDryMix")
            // 聲音類型要在初始化之前設（它決定載入哪個模型）。
            // 標頭的值：HighQualityVoice = 0（iOS 18 起）、Voice = 1（iOS 16 起，也是預設）。
            var soundType = AudioUnitParameterValue(kAUSoundIsolationSoundType_Voice)
            if quality == .high, #available(iOS 18.0, macOS 15.0, *) {
                soundType = AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice)
            }
            try setup.require(AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), soundType, step: "soundType")
        }
    }

    /// 同上，但放到背景佇列做、超過時間就放棄。
    /// 公開專案的程式註解提過這顆 unit 的建立在某些系統上會卡住不回來，所以不要在主執行緒直接建。
    /// 逾時回 nil；那顆卡住的 unit 就放著不管（沒辦法取消）。
    static func makeUnit(sampleRate: Double, channels: Int, quality: Quality, mixPercent: Float,
                         timeout: TimeInterval) -> Result<OfflineEffectUnit, Error>? {
        final class Box: @unchecked Sendable {
            var result: Result<OfflineEffectUnit, Error>?
        }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                box.result = .success(try makeUnit(sampleRate: sampleRate, channels: channels,
                                                   quality: quality, mixPercent: mixPercent))
            } catch {
                box.result = .failure(error)
            }
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return box.result
    }

    // MARK: 建立，失敗時給原因

    /// 降噪不能用的原因，直接寫進除錯 log；介面上一律收掉降噪滑桿、只做音量。
    enum Unavailable: Error, CustomStringConvertible {
        /// 系統沒有這顆 unit。
        case notInstalled
        /// 建立超過時間沒回來（公開專案回報過會卡住）。
        case timedOut(seconds: Double)
        /// 建立、設格式、設參數或初始化失敗。
        case failed(String)

        var description: String {
            switch self {
            case .notInstalled: return "notInstalled"
            case .timedOut(let seconds): return "timedOut(\(String(format: "%.1f", seconds))s)"
            case .failed(let reason): return "failed(\(reason))"
            }
        }
    }

    /// 建一顆降噪 unit，`.high` 失敗會自動改用 `.standard` 再試一次。回傳 unit 和實際用上的品質。
    /// 會擋住呼叫的執行緒（最多大約 2 × timeout），不要在主執行緒或 Swift concurrency 的 task 裡直接叫，
    /// 放在匯出用的那條 DispatchQueue 上。
    static func prepare(sampleRate: Double, channels: Int, quality: Quality, mixPercent: Float,
                        timeout: TimeInterval = 8) -> Result<(unit: OfflineEffectUnit, quality: Quality), Unavailable> {
        guard isInstalled else { return .failure(.notInstalled) }
        var reasons: [String] = []
        var tries: [Quality] = [quality]
        if quality == .high { tries.append(.standard) }
        for attempt in tries {
            guard let made = makeUnit(sampleRate: sampleRate, channels: channels, quality: attempt,
                                      mixPercent: mixPercent, timeout: timeout) else {
                // 卡住的那顆沒辦法取消；不要再建第二顆去搶，直接放棄。
                return .failure(.timedOut(seconds: timeout))
            }
            switch made {
            case .success(let unit): return .success((unit, attempt))
            case .failure(let error): reasons.append("\(attempt.rawValue): \(error)")
            }
        }
        return .failure(.failed(reasons.joined(separator: "; ")))
    }

    // MARK: 開工前的快速檢查

    struct QuickCheck: CustomStringConvertible {
        var installed = false
        var created = false
        var timedOut = false
        var error: String?
        var quality = Quality.standard
        var sampleRate = 0.0
        var channels = 0
        var latencyFrames = 0
        var latencySeconds = 0.0
        var framesIn = 0
        var framesOut = 0
        var outputFinite = false
        var inputRMS = 0.0
        var outputRMS = 0.0
        var seconds = 0.0

        /// 管線通不通：建得起來、長度對、沒有 NaN、乾濕各半時輸出不是靜音、延遲在合理範圍。
        var passed: Bool {
            installed && created && error == nil && framesOut == framesIn && outputFinite
                && outputRMS > inputRMS * 0.1 && latencySeconds >= 0 && latencySeconds < 1.0
        }

        /// 一行，直接寫進除錯 log。
        var description: String {
            "soundIsolation quickCheck passed=\(passed) installed=\(installed) created=\(created) timedOut=\(timedOut) "
                + "error=\(error ?? "none") quality=\(quality.rawValue) rate=\(Int(sampleRate)) ch=\(channels) "
                + "latency=\(latencyFrames)f/\(String(format: "%.1f", latencySeconds * 1000))ms "
                + "frames=\(framesIn)->\(framesOut) finite=\(outputFinite) "
                + "rms=\(String(format: "%.4f", inputRMS))->\(String(format: "%.4f", outputRMS)) "
                + "took=\(String(format: "%.3f", seconds))s"
        }
    }

    /// 快速檢查「這台機器、這個格式，降噪這條路通不通」。大約半秒內做完，要在背景佇列呼叫。
    ///
    /// 做法：建一顆乾濕各半（50%）的 unit，餵 1 秒合成訊號（幾個泛音疊起來的類人聲音調），
    /// 看有沒有丟錯、輸出長度對不對、有沒有 NaN、是不是靜音。
    /// 用 50% 是因為人聲隔離本來就會把不是人聲的東西消掉：全濕的話，合成訊號被消成靜音是「正常」，分不出好壞。
    /// 50% 時至少會有一半的原音穿過去，輸出不該是靜音。
    ///
    /// 這個檢查只管管線通不通，不保證模型的效果。效果要靠處理完整段之後的檢查（見 `ResultCheck`）。
    static func quickCheck(sampleRate: Double, channels: Int, quality: Quality, timeout: TimeInterval = 8) -> QuickCheck {
        var report = QuickCheck()
        report.sampleRate = sampleRate
        report.channels = channels
        report.quality = quality
        report.installed = isInstalled
        guard report.installed else { return report }

        let started = Date()
        guard let made = makeUnit(sampleRate: sampleRate, channels: channels, quality: quality,
                                  mixPercent: 50, timeout: timeout) else {
            report.timedOut = true
            report.seconds = Date().timeIntervalSince(started)
            return report
        }
        do {
            let unit = try made.get()
            report.created = true
            report.latencyFrames = unit.latencyFrames
            report.latencySeconds = unit.reportedLatency

            let frames = Int(sampleRate)
            var input = [Float](repeating: 0, count: frames * channels)
            for frame in 0..<frames {
                let t = Double(frame) / sampleRate
                // 150 Hz 的基頻加幾個泛音，音量約 -20 dBFS。
                var value = 0.0
                for harmonic in 1...6 {
                    value += sin(2.0 * Double.pi * 150.0 * Double(harmonic) * t) / Double(harmonic)
                }
                for channel in 0..<channels {
                    input[frame * channels + channel] = Float(value * 0.05)
                }
            }
            var output = try unit.process(interleaved: input)
            output += try unit.finish()

            report.framesIn = frames
            report.framesOut = output.count / channels
            report.outputFinite = output.allSatisfy { $0.isFinite }
            report.inputRMS = rms(input)
            report.outputRMS = rms(output)
        } catch {
            report.error = "\(error)"
        }
        report.seconds = Date().timeIntervalSince(started)
        return report
    }

    // MARK: 整段處理完之後的檢查

    /// 整段降噪跑完之後，決定「這個結果能不能用」。
    struct ResultCheck: CustomStringConvertible {
        let framesIn: Int
        let framesOut: Int
        /// 輸出有沒有出現 NaN／無限大（處理迴圈裡順手記）。
        let outputFinite: Bool
        /// 降噪前、後的整合響度（LUFS）。量不到給 nil。
        let loudnessBefore: Double?
        let loudnessAfter: Double?
        /// 降噪後的 sample peak（線性）。
        let peakAfter: Float

        /// 能用的條件：
        /// - 長度一樣、沒有 NaN、峰值沒有暴衝（不超過 +6 dBFS）。
        /// - 原本量得到響度的片，降噪後也要量得到，而且不能掉超過 12 LU。
        ///   掉很多通常是這段根本沒有人聲（音樂、環境音）或模型壞了，兩種情況都該退回不降噪。
        /// - 原本就量不到（幾乎全靜音）的片，直接算不能用：沒東西好降。
        var usable: Bool {
            guard framesIn == framesOut, outputFinite, peakAfter < 2.0 else { return false }
            guard let before = loudnessBefore, let after = loudnessAfter else { return false }
            return after > before - 12.0
        }

        var description: String {
            func text(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "unmeasurable" }
            return "soundIsolation resultCheck usable=\(usable) frames=\(framesIn)->\(framesOut) finite=\(outputFinite) "
                + "lufs=\(text(loudnessBefore))->\(text(loudnessAfter)) peakAfter=\(String(format: "%.3f", peakAfter))"
        }
    }

    private static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for sample in samples { sum += Double(sample) * Double(sample) }
        return (sum / Double(samples.count)).squareRoot()
    }
}
