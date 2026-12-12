import AudioToolbox
import AVFoundation

// 第十四輪第 5 片從聲音探路（audio-probe）搬進來。探路時只在 Linux 配假宣告過了型別檢查；
// 寫法照公開專案裡跑得動的做法（Audio Unit C API、pull 模式）。細節見 audio-probe.md 的「A」。
// 真機跑不跑得動沒驗過，所以用的地方（SoundPolisher）跑不動一律退回不降噪。

/// 不接音訊裝置、不經 AVAudioEngine，直接驅動一顆 Apple 內建的效果 Audio Unit。
/// 一塊一塊 PCM 進、一塊一塊 PCM 出，延遲在裡面補掉。
///
/// 用法：
/// ```
/// let unit = try OfflineEffectUnit(subType: kAudioUnitSubType_AUSoundIsolation,
///                                  sampleRate: 48000, channels: 1) { setup in
///     try setup.require(kAUSoundIsolationParam_WetDryMixPercent, 100, step: "wetDryMix")
/// }
/// var output = try unit.process(interleaved: chunk)   // 每塊都呼叫
/// output += try unit.finish()                          // 最後呼叫一次，拿尾巴
/// ```
/// 全部加起來的 frame 數跟輸入一樣，而且跟輸入對齊（開頭的延遲已經丟掉）。
///
/// 不是執行緒安全的，固定在同一條佇列用。不要在 Swift 的 async 函式裡直接放掉最後一個參考，
/// 釋放本身已經丟到專用佇列做了（見 `dispose`）。
final class OfflineEffectUnit {
    enum Failure: Error, CustomStringConvertible {
        /// 系統沒有這顆 Audio Unit。
        case notInstalled
        case createFailed(OSStatus)
        /// 這個取樣率／聲道數它不收。
        case formatRejected(OSStatus)
        case setupFailed(step: String, status: OSStatus)
        /// 格式收了，但初始化失敗（公開專案回報過 -10875，原因不明）。
        case initializeFailed(OSStatus)
        case renderFailed(OSStatus)
        /// render 回來沒有資料。
        case noOutput

        var description: String {
            switch self {
            case .notInstalled: return "notInstalled"
            case .createFailed(let status): return "createFailed(\(status))"
            case .formatRejected(let status): return "formatRejected(\(status))"
            case .setupFailed(let step, let status): return "setupFailed(\(step), \(status))"
            case .initializeFailed(let status): return "initializeFailed(\(status))"
            case .renderFailed(let status): return "renderFailed(\(status))"
            case .noOutput: return "noOutput"
            }
        }
    }

    /// 一次 render 最多幾個 frame。
    static let maximumFrames = 4096

    let subType: UInt32
    let sampleRate: Double
    let channels: Int
    /// Audio Unit 回報的延遲（秒）。初始化之後才讀得到正確的值。
    let reportedLatency: Double
    /// 換成 frame、四捨五入。開頭要丟掉這麼多，結尾要多 render 這麼多。
    let latencyFrames: Int
    /// Audio Unit 回報的尾巴長度（秒），記 log 用。
    let reportedTail: Double

    /// 記 log 用的統計。
    private(set) var framesIn = 0
    private(set) var framesOut = 0
    private(set) var renderCalls = 0
    /// pull 被呼叫的次數。正常跟 renderCalls 一樣；不一樣表示這顆 unit 一次 render 拉了不只一次。
    var pullCalls: Int { feed.pulls }

    private let unit: AudioUnit
    private let feed: Feed
    private let outputList: UnsafeMutableAudioBufferListPointer
    private let outputStorage: [UnsafeMutablePointer<Float>]
    private var sampleTime: Float64 = 0
    private var toSkip: Int

    /// render 進行中給 pull 讀的輸入：每個聲道一條，固定 `maximumFrames` 長，沒資料的地方是 0。
    /// pull 每來一次就從 `offset` 往後拿，拿完給無聲。
    /// 這樣不管 unit 是一次拉完、還是一次 render 裡分好幾小塊拉，都不會重複或漏掉（公開專案也是這樣寫）。
    private final class Feed {
        let storage: [UnsafeMutablePointer<Float>]
        /// 這次 render 有效的輸入 frame 數。
        var available = 0
        /// 這次 render 已經被拉走幾個 frame。
        var offset = 0
        var pulls = 0

        init(channels: Int) {
            storage = (0..<channels).map { _ in
                let pointer = UnsafeMutablePointer<Float>.allocate(capacity: OfflineEffectUnit.maximumFrames)
                pointer.initialize(repeating: 0, count: OfflineEffectUnit.maximumFrames)
                return pointer
            }
        }

        deinit {
            storage.forEach { $0.deallocate() }
        }
    }

    /// 系統有沒有這顆 Audio Unit。
    static func isInstalled(subType: UInt32) -> Bool {
        var description = componentDescription(subType)
        return AudioComponentFindNext(nil, &description) != nil
    }

    private static func componentDescription(_ subType: UInt32) -> AudioComponentDescription {
        AudioComponentDescription(componentType: kAudioUnitType_Effect,
                                  componentSubType: subType,
                                  componentManufacturer: kAudioUnitManufacturer_Apple,
                                  componentFlags: 0,
                                  componentFlagsMask: 0)
    }

    /// - Parameters:
    ///   - subType: 例如 `kAudioUnitSubType_AUSoundIsolation`、`kAudioUnitSubType_PeakLimiter`。
    ///   - configure: 初始化之前設參數的地方（降噪的聲音類型要在初始化前設好）。
    init(subType: UInt32, sampleRate: Double, channels: Int,
         configure: (OfflineEffectUnit.Setup) throws -> Void = { _ in }) throws {
        var description = Self.componentDescription(subType)
        guard let component = AudioComponentFindNext(nil, &description) else { throw Failure.notInstalled }
        var instance: AudioUnit?
        let created: OSStatus = AudioComponentInstanceNew(component, &instance)
        guard created == noErr, let unit = instance else { throw Failure.createFailed(created) }

        let feed = Feed(channels: channels)
        do {
            // 32 位元浮點、不交錯（Audio Unit 的標準格式）。
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate,
                                             channels: AVAudioChannelCount(channels)) else {
                throw Failure.formatRejected(kAudioUnitErr_FormatNotSupported)
            }
            var stream = format.streamDescription.pointee
            let streamSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            for scope in [kAudioUnitScope_Input, kAudioUnitScope_Output] {
                let status: OSStatus = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0,
                                                            &stream, streamSize)
                guard status == noErr else { throw Failure.formatRejected(status) }
            }

            var maximum = UInt32(Self.maximumFrames)
            var status: OSStatus = AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                                                        kAudioUnitScope_Global, 0, &maximum,
                                                        UInt32(MemoryLayout<UInt32>.size))
            guard status == noErr else { throw Failure.setupFailed(step: "maximumFrames", status: status) }

            var callback = AURenderCallbackStruct(inputProc: Self.pullInput,
                                                  inputProcRefCon: Unmanaged.passUnretained(feed).toOpaque())
            status = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                          &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
            guard status == noErr else { throw Failure.setupFailed(step: "renderCallback", status: status) }

            try configure(Setup(unit: unit))

            status = AudioUnitInitialize(unit)
            guard status == noErr else { throw Failure.initializeFailed(status) }
        } catch {
            Self.dispose(unit)
            throw error
        }

        var latency: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        if AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &size) != noErr {
            latency = 0
        }
        var tail: Float64 = 0
        size = UInt32(MemoryLayout<Float64>.size)
        if AudioUnitGetProperty(unit, kAudioUnitProperty_TailTime, kAudioUnitScope_Global, 0, &tail, &size) != noErr {
            tail = 0
        }

        self.subType = subType
        self.sampleRate = sampleRate
        self.channels = channels
        self.unit = unit
        self.feed = feed
        reportedLatency = latency
        reportedTail = tail
        latencyFrames = max(0, Int((latency * sampleRate).rounded()))
        toSkip = latencyFrames

        outputList = AudioBufferList.allocate(maximumBuffers: channels)
        outputStorage = (0..<channels).map { _ in
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: Self.maximumFrames)
            pointer.initialize(repeating: 0, count: Self.maximumFrames)
            return pointer
        }
    }

    deinit {
        Self.dispose(unit)
        outputStorage.forEach { $0.deallocate() }
        free(outputList.unsafeMutablePointer)
    }

    // MARK: 參數

    /// 初始化之前設參數用的小把手。
    struct Setup {
        fileprivate let unit: AudioUnit

        @discardableResult
        func setParameter(_ id: AudioUnitParameterID, _ value: Float) -> OSStatus {
            AudioUnitSetParameter(unit, id, kAudioUnitScope_Global, 0, value, 0)
        }

        /// 設參數，失敗就丟 `setupFailed`，讓建立整個失敗、呼叫端退回。
        func require(_ id: AudioUnitParameterID, _ value: Float, step: String) throws {
            let status: OSStatus = setParameter(id, value)
            guard status == noErr else { throw Failure.setupFailed(step: step, status: status) }
        }
    }

    /// 初始化之後改參數（例如處理到一半改乾濕比）。回傳狀態碼，0 是成功。
    @discardableResult
    func setParameter(_ id: AudioUnitParameterID, _ value: Float) -> OSStatus {
        AudioUnitSetParameter(unit, id, kAudioUnitScope_Global, 0, value, 0)
    }

    /// 讀參數現在的值。讀不到回 nil。
    func parameter(_ id: AudioUnitParameterID) -> Float? {
        var value: AudioUnitParameterValue = 0
        return AudioUnitGetParameter(unit, id, kAudioUnitScope_Global, 0, &value) == noErr ? value : nil
    }

    /// 問 Audio Unit 這個參數的範圍與預設值。問不到回 nil。
    func parameterRange(_ id: AudioUnitParameterID) -> (minimum: Float, maximum: Float, defaultValue: Float)? {
        var info = AudioUnitParameterInfo()
        var size = UInt32(MemoryLayout<AudioUnitParameterInfo>.size)
        let status: OSStatus = AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global,
                                                    id, &info, &size)
        guard status == noErr else { return nil }
        return (info.minValue, info.maxValue, info.defaultValue)
    }

    // MARK: 處理

    /// 餵一塊交錯排列的浮點 PCM，回傳這次吐得出來的部分（交錯排列）。
    /// 一開始會少 `latencyFrames` 個 frame，之後每次進多少出多少。
    func process(interleaved input: UnsafeBufferPointer<Float>) throws -> [Float] {
        let frames = input.count / channels
        guard frames > 0, let source = input.baseAddress else { return [] }
        framesIn += frames
        var output = [Float]()
        output.reserveCapacity(frames * channels)
        var done = 0
        while done < frames {
            let count = min(Self.maximumFrames, frames - done)
            // 拆成每個聲道一條，放進 pull 會讀的地方。
            for channel in 0..<channels {
                let target = feed.storage[channel]
                var at = source + done * channels + channel
                for frame in 0..<count {
                    target[frame] = at.pointee
                    at += channels
                }
            }
            try render(count, supplied: count, into: &output)
            done += count
        }
        return output
    }

    func process(interleaved input: [Float]) throws -> [Float] {
        try input.withUnsafeBufferPointer { try process(interleaved: $0) }
    }

    /// 輸入結束了：再 render `latencyFrames` 個 frame（輸入給無聲），把壓在裡面的尾巴拿出來。只能呼叫一次。
    func finish() throws -> [Float] {
        var output = [Float]()
        var remaining = framesIn - framesOut
        output.reserveCapacity(max(0, remaining) * channels)
        while remaining > 0 {
            let count = min(Self.maximumFrames, remaining + toSkip)
            try render(count, supplied: 0, into: &output)
            remaining = framesIn - framesOut
        }
        return output
    }

    /// render 一次。`supplied` 是這次 `feed.storage` 裡有效的輸入 frame 數，其餘補 0。
    private func render(_ count: Int, supplied: Int, into output: inout [Float]) throws {
        // 有效輸入之後一路補 0 到底：unit 若沒給記憶體、直接借我們的指標，也讀不到上一次留下的資料。
        for channel in 0..<channels where supplied < Self.maximumFrames {
            (feed.storage[channel] + supplied).update(repeating: 0, count: Self.maximumFrames - supplied)
        }
        feed.available = supplied
        feed.offset = 0

        // 每次都把輸出的指標指回自己的記憶體（Audio Unit 可能會把指標換成它自己的）。
        for channel in 0..<channels {
            outputList[channel] = AudioBuffer(mNumberChannels: 1,
                                              mDataByteSize: UInt32(count * MemoryLayout<Float>.size),
                                              mData: UnsafeMutableRawPointer(outputStorage[channel]))
        }

        var flags = AudioUnitRenderActionFlags()
        var timestamp = AudioTimeStamp()
        timestamp.mSampleTime = sampleTime
        timestamp.mFlags = .sampleTimeValid
        let status: OSStatus = AudioUnitRender(unit, &flags, &timestamp, 0, UInt32(count), outputList.unsafeMutablePointer)
        guard status == noErr else { throw Failure.renderFailed(status) }
        sampleTime += Float64(count)
        renderCalls += 1

        // 開頭的延遲丟掉；尾巴不要超過輸入的總長。
        let skip = min(toSkip, count)
        toSkip -= skip
        let keep = min(count - skip, framesIn - framesOut)
        guard keep > 0 else { return }
        var pointers = [UnsafePointer<Float>]()
        pointers.reserveCapacity(channels)
        for channel in 0..<channels {
            // 透過 buffer list 讀，不直接讀自己的記憶體（指標可能被換過）。
            guard let data = outputList[channel].mData else { throw Failure.noOutput }
            pointers.append(UnsafePointer(data.assumingMemoryBound(to: Float.self)))
        }
        for frame in skip..<(skip + keep) {
            for channel in 0..<channels {
                output.append(pointers[channel][frame])
            }
        }
        framesOut += keep
    }

    /// Audio Unit 來要輸入時呼叫的 C 回呼。不能抓任何外部變數，資料從 refCon 拿。
    private static let pullInput: AURenderCallback = { refCon, _, _, _, frameCount, ioData in
        guard let ioData else { return kAudio_ParamError }
        let feed = Unmanaged<Feed>.fromOpaque(refCon).takeUnretainedValue()
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        let requested = Int(frameCount)
        // 從上次拉到的地方接著給；這次 render 的輸入拉完了就給無聲，不把同一段再給一次。
        let start = feed.offset
        let available = max(0, min(requested, feed.available - start))
        for index in 0..<buffers.count {
            let source = feed.storage[min(index, feed.storage.count - 1)] + start
            let byteSize = UInt32(requested * MemoryLayout<Float>.size)
            if let destination = buffers[index].mData?.assumingMemoryBound(to: Float.self) {
                if available > 0 { destination.update(from: source, count: available) }
                if available < requested {
                    (destination + available).update(repeating: 0, count: requested - available)
                }
            } else if start + requested <= OfflineEffectUnit.maximumFrames {
                // 它沒給記憶體：直接把指標指到我們的輸入（有效範圍之後本來就補過 0）。
                buffers[index].mData = UnsafeMutableRawPointer(source)
            } else {
                return kAudio_ParamError
            }
            buffers[index].mDataByteSize = byteSize
        }
        feed.offset = start + available
        feed.pulls += 1
        return noErr
    }

    // MARK: 釋放

    /// 釋放 Audio Unit 用的專用佇列。
    /// 公開專案回報：降噪這顆 unit 釋放時會等它自己丟到別的佇列的工作，
    /// 在 Swift 的協作執行緒池裡同時釋放很多顆會把執行緒用光、整個卡死。丟到自己的佇列就不會佔用那個池。
    private static let disposalQueue = DispatchQueue(label: "OfflineEffectUnit.disposal")

    /// AudioUnit 是指標，不是 Sendable；走到 dispose 已經沒有別人拿著它了，用盒子帶過佇列。
    /// （不用 `nonisolated(unsafe) let`：那要 Swift 5.10 以上，盒子在任何版本都編得過。）
    private struct UnitBox: @unchecked Sendable {
        let unit: AudioUnit
    }

    private static func dispose(_ unit: AudioUnit) {
        let box = UnitBox(unit: unit)
        disposalQueue.async {
            AudioUnitUninitialize(box.unit)
            AudioComponentInstanceDispose(box.unit)
        }
    }

    /// 等所有丟出去的釋放做完（測試工具結束前用）。
    static func waitForDisposals() {
        disposalQueue.sync {}
    }
}
