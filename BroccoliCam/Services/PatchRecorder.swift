import AVFoundation
import UIKit

/// 補錄要照原片的哪些設定錄，接起來才看不出是另外錄的。
/// 寬高、幀率、編碼從原片讀；鏡像、畫面優化、防抖照錄影設定（錄原片時用的就是這一組）。
struct PatchMatch: Equatable {
    /// 成品的寬高（直立，像素）。和原片一樣，接片時同一條畫面軌才不會變形。
    var width: Int
    var height: Int
    var fps: Int
    var codec: AVVideoCodecType
    /// 錄出來的檔是不是左右鏡像（設定的「輸出鏡像」）。
    var mirrored: Bool
    var look: LookParams
    var lookEnabled: Bool
    var stabilization: StabilizationLevel

    var isLandscape: Bool { width > height }

    /// 讀不到原片時用：1080p 直式 30 fps。
    static func standard(mirrored: Bool, look: LookParams, lookEnabled: Bool,
                         stabilization: StabilizationLevel) -> PatchMatch {
        PatchMatch(width: 1080, height: 1920, fps: 30, codec: .hevc, mirrored: mirrored,
                   look: look, lookEnabled: lookEnabled, stabilization: stabilization)
    }

    /// 從原片的一段讀寬高、幀率、編碼。
    static func load(from url: URL, mirrored: Bool, look: LookParams, lookEnabled: Bool,
                     stabilization: StabilizationLevel) async -> PatchMatch {
        var match = standard(mirrored: mirrored, look: look, lookEnabled: lookEnabled, stabilization: stabilization)
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first else {
            return match
        }
        if let size = try? await track.load(.naturalSize) {
            let transform: CGAffineTransform = (try? await track.load(.preferredTransform)) ?? .identity
            let shown: CGRect = CGRect(origin: .zero, size: size).applying(transform)
            let width = Int(abs(shown.width).rounded())
            let height = Int(abs(shown.height).rounded())
            if width >= 16, height >= 16 {
                // 編碼器要偶數。
                match.width = width - width % 2
                match.height = height - height % 2
            }
        }
        if let rate = try? await track.load(.nominalFrameRate), rate.isFinite, rate > 1 {
            match.fps = rate > 45 ? 60 : 30
        }
        if let formats = try? await track.load(.formatDescriptions), let first = formats.first {
            match.codec = CMFormatDescriptionGetMediaSubType(first) == kCMVideoCodecType_HEVC ? .hevc : .h264
        }
        return match
    }
}

/// 補錄：用前鏡頭錄一小段（畫面和聲音），插進影片裡漏講的地方。
///
/// 錄的方式和主畫面一樣：影格走 FramePipeline（同一套畫面優化、鏡像、轉向），寫檔走 FrameRecorder，
/// 成品是正的影格、不靠 transform，寬高照原片。接片時整支只有一條畫面軌、方向照第一段，
/// 補錄的寫法和原片不一樣的話會整段轉歪，所以一定要走同一套。
/// 主畫面的相機物件不借用（它的錄完回呼接在錄影流程上），這裡自己開一個 session；完成頁打開時主畫面的鏡頭已經關了。
/// session 的事都在自己的佇列做，畫面要看的狀態回主執行緒改。
final class PatchRecorder: NSObject, ObservableObject, AVCaptureAudioDataOutputSampleBufferDelegate,
                           AVCaptureMetadataOutputObjectsDelegate {
    enum Phase: Equatable {
        case preparing
        case ready
        case recording
        case done(URL)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .preparing
    /// 開始錄的時間，畫面拿來算錄了幾秒。沒在錄是 nil。
    @Published private(set) var startedAt: Date?
    /// 臉在預覽上的位置（0…1、原點左上，和預覽看到的一樣是鏡像的）。沒看到是 nil。
    @Published private(set) var face: CGRect?
    /// 閃一下的字（例如原片是橫的、手機還直著拿）。
    @Published private(set) var notice: String?

    let match: PatchMatch
    let session = AVCaptureSession()
    let pipeline = FramePipeline()
    /// 除錯 log（CameraService.log）。主執行緒、session 佇列都可能叫。
    var log: (String) -> Void = { _ in }
    /// 錄影的聲音另外送一份（跟著唸到哪一處用）。start() 之前設好，在聲音的佇列呼叫。
    var onAudio: ((CMSampleBuffer) -> Void)?

    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let metadataOutput = AVCaptureMetadataOutput()
    private let queue = DispatchQueue(label: "org.domyweb.broccolicam.patch")
    private let audioQueue = DispatchQueue(label: "org.domyweb.broccolicam.patch.audio")
    private let metadataQueue = DispatchQueue(label: "org.domyweb.broccolicam.patch.metadata")
    private let target: URL

    // 以下只在 queue 用
    private var device: AVCaptureDevice?
    private var configured = false
    private var activeFPS = 30
    private var captureAngle: CGFloat = 90

    /// 正在寫的檔。audioQueue 也要讀，用鎖。
    private let recorderLock = NSLock()
    private var storedRecorder: FrameRecorder?

    // 以下只在主執行緒用
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var lastFaceAt: CFTimeInterval = 0
    private var noticeRun = 0
    /// 畫面關掉、錄好的不要了：之後才收尾的檔也刪掉。
    private var isDiscarded = false

    init(match: PatchMatch) {
        self.match = match
        target = FileManager.default.temporaryDirectory
            .appendingPathComponent("patch-\(UUID().uuidString).mov")
        super.init()
        pipeline.setLook(match.look, enabled: match.lookEnabled)
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground(_:)),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// 預覽要不要疊處理過的畫面（有畫面優化或防抖）。沒有就看原生預覽。
    var wantsProcessedPreview: Bool {
        CameraGPU.isAvailable
            && (match.stabilization != .off || (match.lookEnabled && !match.look.needsNoPixelWork))
    }

    private var recorder: FrameRecorder? {
        recorderLock.lock()
        defer { recorderLock.unlock() }
        return storedRecorder
    }

    private func setRecorder(_ next: FrameRecorder?) {
        recorderLock.lock()
        storedRecorder = next
        recorderLock.unlock()
    }

    // MARK: - 開和關

    func start() {
        #if targetEnvironment(simulator)
        if Self.isFake {
            phase = .ready
            return
        }
        #endif
        // 主畫面停錄那一下剛震完就進來的話，震動還開著。
        StopHaptics.silence(log: log)
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try audio.setActive(true)
        } catch {
            // 設不成也照樣試著錄，錄不到聲音時結果會說。
            log("補錄音訊設定失敗：\(error.localizedDescription)")
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else {
                DispatchQueue.main.async { self.phase = .failed(L("沒有相機權限，到設定打開才能補錄")) }
                return
            }
            self.queue.async {
                let problem: String? = self.configure()
                if problem == nil, !self.session.isRunning { self.session.startRunning() }
                DispatchQueue.main.async {
                    if let problem {
                        self.phase = .failed(problem)
                    } else if self.phase == .preparing {
                        self.phase = .ready
                        self.applyRotation()
                    }
                }
            }
        }
    }

    /// 關掉鏡頭。畫面消失時呼叫。錄到一半的直接收尾。
    func stop() {
        queue.async {
            if let recorder = self.recorder, recorder.isActive { recorder.finishNow(at: self.clockTime()) }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    @objc private func enteredBackground(_ note: Notification) {
        guard phase == .recording else { return }
        finish()
    }

    // MARK: - 預覽

    /// 預覽層掛上了：問這支手機直拿時畫面要轉幾度（iPhone 17 和舊機型差 90 度），預覽和影格都轉過去。
    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        if rotation == nil, let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        }
        applyRotation()
    }

    /// 預覽轉成直式，影格跟著。請在主執行緒呼叫；session 還沒設好時之後會再叫一次。
    func applyRotation() {
        let angle: CGFloat = rotation?.videoRotationAngleForHorizonLevelPreview ?? 90
        if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(angle),
           connection.videoRotationAngle != angle {
            connection.videoRotationAngle = angle
        }
        queue.async {
            guard self.configured, self.recorder == nil, self.captureAngle != angle else { return }
            self.captureAngle = angle
            self.updateConnection()
        }
    }

    /// 橫式原片：影格還要再轉幾度（+90、-90）；手機直拿是 0。請在主執行緒呼叫。
    private func landscapeTurn() -> Int {
        guard let rotation else { return 0 }
        let degrees: CGFloat = rotation.videoRotationAngleForHorizonLevelCapture
            - rotation.videoRotationAngleForHorizonLevelPreview
        let quarter = Int((degrees / 90).rounded())
        let steps = ((quarter % 4) + 4) % 4
        if steps == 1 { return 90 }
        if steps == 3 { return -90 }
        return 0
    }

    // MARK: - 錄

    func record() {
        guard phase == .ready else { return }
        #if targetEnvironment(simulator)
        if Self.isFake {
            phase = .recording
            startedAt = Date()
            return
        }
        #endif
        var turn = 0
        if match.isLandscape {
            turn = landscapeTurn()
            guard turn != 0 else {
                show(L("原片是橫的，把手機橫過來再錄"))
                return
            }
        }
        phase = .recording
        let target = self.target
        queue.async {
            try? FileManager.default.removeItem(at: target)
            do {
                let made = try self.makeRecorder(turn: turn)
                self.setRecorder(made)
                self.pipeline.setRecorder(made)
                made.start(at: self.clockTime())
            } catch {
                self.log("補錄沒辦法開始：\(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.phase = .failed(L("沒辦法開始錄：\(error.localizedDescription)"))
                }
            }
        }
    }

    func finish() {
        guard phase == .recording else { return }
        #if targetEnvironment(simulator)
        if Self.isFake {
            startedAt = nil
            try? Data([0]).write(to: target)
            phase = .done(target)
            return
        }
        #endif
        let time: CMTime = clockTime()
        queue.async {
            self.recorder?.stop(at: time)
        }
    }

    #if targetEnvironment(simulator)
    /// 模擬器沒有鏡頭：-debugFakePatch YES 假裝錄得起來，畫面測試才走得完「留用、下一處」。
    static var isFake: Bool { UserDefaults.standard.bool(forKey: "debugFakePatch") }
    #endif

    /// 錄好的這段先收著，鏡頭不關，接著錄下一處。回收著的檔；搬不動回 nil，畫面停在錄好的樣子。
    func keep() -> URL? {
        guard case .done(let url) = phase else { return nil }
        let kept: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("patch-kept-\(UUID().uuidString).mov")
        do {
            try FileManager.default.moveItem(at: url, to: kept)
        } catch {
            log("補錄這段收不起來：\(error.localizedDescription)")
            show(L("這段沒收好，再按一次"))
            return nil
        }
        phase = .ready
        return kept
    }

    /// 錄好的不要，再錄一次。
    func retake() {
        if case .done(let url) = phase { try? FileManager.default.removeItem(at: url) }
        phase = .ready
    }

    /// 離開補錄、沒有交出去：錄好的暫存檔刪掉，還在收尾的等它收完再刪。
    func discard() {
        isDiscarded = true
        if case .done(let url) = phase { try? FileManager.default.removeItem(at: url) }
    }

    private func clockTime() -> CMTime {
        CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
    }

    private func show(_ text: String) {
        notice = text
        noticeRun += 1
        let run = noticeRun
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            guard let self, self.noticeRun == run else { return }
            self.notice = nil
        }
    }

    /// 建寫檔器，寬高照原片。請在 queue 呼叫。
    private func makeRecorder(turn: Int) throws -> FrameRecorder {
        // 鏡像時旋轉方向要反過來（和主畫面的 CameraService.makeRecorder 一樣）。
        let finalTurn: Int = pipeline.isMirrored ? -turn : turn
        let width: Int = match.width
        let height: Int = match.height
        let made = try FrameRecorder(
            url: target, width: width, height: height, turn: finalTurn,
            videoSettings: videoSettings(width: width, height: height),
            audioSettings: audioSettings(),
            audioChannels: 1,
            frameDuration: CMTime(value: 1, timescale: CMTimeScale(activeFPS)),
            startTimeout: 2.6,
            tailTimeout: match.stabilization == .strong ? 2.0 : 1.0
        )
        made.onStarted = { [weak self] _ in
            DispatchQueue.main.async {
                self?.startedAt = Date()
            }
        }
        made.onEnded = { [weak self, weak made] outcome in
            guard let self else {
                // 畫面早就關掉了，沒有人會用這個檔。
                if case .finished(let url, _) = outcome { try? FileManager.default.removeItem(at: url) }
                return
            }
            if let made { self.pipeline.clearRecorder(made) }
            self.setRecorder(nil)
            DispatchQueue.main.async {
                self.startedAt = nil
                if self.isDiscarded {
                    if case .finished(let url, _) = outcome { try? FileManager.default.removeItem(at: url) }
                    return
                }
                switch outcome {
                case .finished(let url, _):
                    self.phase = .done(url)
                case .failed(let message):
                    self.log("補錄沒錄成：\(message)")
                    self.phase = .failed(L("這段沒錄成功，關掉再補錄一次"))
                }
            }
        }
        log("補錄 \(width)x\(height) @\(activeFPS)fps \(match.codec.rawValue) 鏡像\(pipeline.isMirrored ? "開" : "關")"
            + " 畫面優化\(match.lookEnabled ? "開" : "關") 轉 \(finalTurn)")
        return made
    }

    private func videoSettings(width: Int, height: Int) -> [String: Any] {
        #if targetEnvironment(simulator)
        return [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height]
        #else
        let codecs: [AVVideoCodecType] = videoOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov)
        let codec: AVVideoCodecType = codecs.contains(match.codec) ? match.codec : (codecs.contains(.hevc) ? .hevc : .h264)
        var settings: [String: Any] = [:]
        if codecs.contains(codec) {
            settings = videoOutput.recommendedVideoSettings(forVideoCodecType: codec,
                                                            assetWriterOutputFileType: .mov) ?? [:]
        }
        settings[AVVideoCodecKey] = codec
        settings[AVVideoWidthKey] = width
        settings[AVVideoHeightKey] = height
        return settings
        #endif
    }

    /// 單聲道。接片時單聲道和立體聲的段落各放一條音軌，和原片不同也接得起來。
    private func audioSettings() -> [[String: Any]] {
        guard audioOutput.connection(with: .audio) != nil else { return [] }
        var choices: [[String: Any]] = []
        #if !targetEnvironment(simulator)
        if var recommended = audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov) {
            let given: Int = (recommended[AVNumberOfChannelsKey] as? NSNumber)?.intValue ?? 1
            if given != 1 {
                recommended[AVNumberOfChannelsKey] = 1
                recommended[AVChannelLayoutKey] = AudioFormatKeeper.channelLayoutData(channels: 1)
                if let total = (recommended[AVEncoderBitRateKey] as? NSNumber)?.intValue, given > 0 {
                    recommended[AVEncoderBitRateKey] = min(320_000, max(64_000, total / given))
                }
            }
            choices.append(recommended)
        }
        #endif
        choices.append([
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: AudioFormatKeeper.channelLayoutData(channels: 1),
            AVEncoderBitRateKey: 128_000
        ])
        return choices
    }

    // MARK: - 設定（queue）

    private func configure() -> String? {
        if configured { return nil }
        session.beginConfiguration()
        // 和主畫面一樣全程 709 SDR，色彩才接得起來。
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let cameraInput = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(cameraInput) else {
            session.commitConfiguration()
            return L("前鏡頭打不開")
        }
        session.addInput(cameraInput)
        device = camera
        if let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
        } else {
            log("補錄沒有麥克風，只錄畫面")
        }
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            return L("沒辦法錄影")
        }
        session.addOutput(videoOutput)
        videoOutput.automaticallyConfiguresOutputBufferDimensions = false
        videoOutput.deliversPreviewSizedOutputBuffers = false
        videoOutput.alwaysDiscardsLateVideoFrames = true
        let formats: [OSType] = videoOutput.availableVideoPixelFormatTypes
        let wanted: [OSType] = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                kCVPixelFormatType_32BGRA]
        if let type = wanted.first(where: { formats.contains($0) }) ?? formats.first {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: type)]
        }
        videoOutput.setSampleBufferDelegate(pipeline, queue: pipeline.videoQueue)
        if session.canAddOutput(audioOutput) {
            session.addOutput(audioOutput)
            audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
        }
        if session.canAddOutput(metadataOutput) {
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
            if metadataOutput.availableMetadataObjectTypes.contains(.face) {
                metadataOutput.metadataObjectTypes = [.face]
            }
        }
        applyFormat(camera)
        session.commitConfiguration()
        // 預覽層還沒掛上之前，先問直拿時要轉幾度（iPhone 17 是 0 度）。
        let probe = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        let angle: CGFloat = probe.videoRotationAngleForHorizonLevelCapture
        captureAngle = angle == 0 || angle == 90 ? angle : 90
        updateConnection()
        configured = true
        return nil
    }

    /// 挑和原片一樣大、一樣幀率的格式；沒有就退到 1080p、30 fps。
    private func applyFormat(_ device: AVCaptureDevice) {
        let long = Int32(max(match.width, match.height))
        let short = Int32(min(match.width, match.height))
        let attempts: [(Int32, Int32, Int)] = [
            (long, short, match.fps), (long, short, 30), (1920, 1080, match.fps), (1920, 1080, 30)
        ]
        var chosen: (AVCaptureDevice.Format, Int)?
        for (width, height, fps) in attempts {
            if let format = Self.bestFormat(device, width: width, height: height, fps: fps) {
                chosen = (format, fps)
                break
            }
        }
        let preset: AVCaptureSession.Preset = chosen == nil ? .high : .inputPriority
        if session.sessionPreset != preset, session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
        }
        do {
            try device.lockForConfiguration()
            if let (format, fps) = chosen {
                device.activeFormat = format
                let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
                activeFPS = fps
            }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            if device.activeColorSpace != .sRGB, device.activeFormat.supportedColorSpaces.contains(.sRGB) {
                device.activeColorSpace = .sRGB
            }
            // 畫面優化的亮度是曝光補償，套在相機上（和主畫面一樣）。
            let bias: Double = match.lookEnabled && match.look != LookParams.neutral ? match.look.exposure : 0
            let target: Float = min(max(Float(bias), device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(target, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            log("補錄格式設定失敗：\(error.localizedDescription)")
        }
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        log("補錄格式 \(dims.width)x\(dims.height) @\(activeFPS)fps（原片 \(match.width)x\(match.height) @\(match.fps)fps）")
    }

    private static func bestFormat(_ device: AVCaptureDevice, width: Int32, height: Int32,
                                   fps: Int) -> AVCaptureDevice.Format? {
        let target = Double(fps)
        let candidates: [AVCaptureDevice.Format] = device.formats.filter { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width == width, dims.height == height else { return false }
            let subType = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            guard subType == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    || subType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else { return false }
            return format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= target && target <= $0.maxFrameRate }
        }
        func top(_ format: AVCaptureDevice.Format) -> Double {
            format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        }
        return candidates.min { first, second in
            if first.isVideoBinned != second.isVideoBinned { return !first.isVideoBinned }
            return top(first) < top(second)
        }
    }

    /// 影格的方向、鏡像、防抖。請在 queue 呼叫，錄影中不要叫。
    private func updateConnection() {
        guard let connection = videoOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(captureAngle), connection.videoRotationAngle != captureAngle {
            connection.videoRotationAngle = captureAngle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirrored != match.mirrored { connection.isVideoMirrored = match.mirrored }
        }
        pipeline.setMirrored(connection.isVideoMirrored)
        var mode: AVCaptureVideoStabilizationMode = .off
        if connection.isVideoStabilizationSupported, let format = device?.activeFormat {
            let candidates: [AVCaptureVideoStabilizationMode]
            switch match.stabilization {
            case .off: candidates = []
            case .standard: candidates = [.standard]
            case .strong: candidates = [.cinematicExtended, .cinematic, .standard]
            }
            mode = candidates.first { format.isVideoStabilizationModeSupported($0) } ?? .off
            if connection.preferredVideoStabilizationMode != mode { connection.preferredVideoStabilizationMode = mode }
        }
        pipeline.setStabilized(mode != .off)
    }

    // MARK: - 聲音（audioQueue）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        recorder?.appendAudio(sampleBuffer)
        onAudio?(sampleBuffer)
    }

    // MARK: - 臉（metadataQueue）

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        let largest: AVMetadataObject? = metadataObjects
            .filter { $0.type == .face }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        DispatchQueue.main.async {
            self.faceMoved(largest)
        }
    }

    /// 主執行緒：臉的位置換成預覽上的比例（給框線），也交給畫面優化（柔膚跟著臉走）。
    private func faceMoved(_ object: AVMetadataObject?) {
        let now = CACurrentMediaTime()
        guard now - lastFaceAt > 0.09 else { return }
        lastFaceAt = now
        guard let layer = previewLayer else { return }
        let whole: CGRect = layer.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
            .standardized
        guard whole.width > 1, whole.height > 1,
              let object, let converted = layer.transformedMetadataObject(for: object) else {
            if face != nil { face = nil }
            return
        }
        let rect: CGRect = converted.bounds
        let shown = CGRect(x: (rect.minX - whole.minX) / whole.width, y: (rect.minY - whole.minY) / whole.height,
                           width: rect.width / whole.width, height: rect.height / whole.height)
        face = shown
        // 預覽是鏡像的，影格不一定是。
        var frame = shown
        let previewMirrored: Bool = layer.connection?.isVideoMirrored ?? true
        if previewMirrored != pipeline.isMirrored { frame.origin.x = 1 - shown.minX - shown.width }
        pipeline.setFace(frame)
    }
}
