import AVFoundation
import UIKit

/// 補錄：用前鏡頭錄一小段（畫面和聲音），給剪一剪頁補漏講的句子。
/// 跟主畫面的錄影分開，自己開一個 session；剪一剪頁打開時主畫面的鏡頭已經關了。
/// session 的事都在自己的佇列做，畫面要看的狀態回主執行緒改。
final class PatchRecorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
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

    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "org.domyweb.broccolicam.patch")
    private var configured = false
    private let target: URL

    override init() {
        target = FileManager.default.temporaryDirectory
            .appendingPathComponent("patch-\(UUID().uuidString).mov")
        super.init()
    }

    func start() {
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try audio.setActive(true)
        } catch {
            // 設不成也照樣試著錄，錄不到聲音時結果會說。
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else {
                DispatchQueue.main.async { self.phase = .failed("沒有相機權限，到設定打開才能補錄") }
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
                    }
                }
            }
        }
    }

    /// 關掉鏡頭。畫面消失時呼叫。
    func stop() {
        queue.async {
            if self.output.isRecording { self.output.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func record() {
        guard phase == .ready else { return }
        phase = .recording
        startedAt = Date()
        let target = self.target
        queue.async {
            try? FileManager.default.removeItem(at: target)
            self.output.startRecording(to: target, recordingDelegate: self)
        }
    }

    func finish() {
        guard phase == .recording else { return }
        queue.async {
            if self.output.isRecording { self.output.stopRecording() }
        }
    }

    /// 錄好的不要，再錄一次。
    func retake() {
        if case .done(let url) = phase { try? FileManager.default.removeItem(at: url) }
        phase = .ready
    }

    private func configure() -> String? {
        if configured { return nil }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let cameraInput = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(cameraInput) else { return "前鏡頭打不開" }
        session.addInput(cameraInput)
        guard let mic = AVCaptureDevice.default(for: .audio),
              let micInput = try? AVCaptureDeviceInput(device: mic),
              session.canAddInput(micInput) else { return "麥克風打不開" }
        session.addInput(micInput)
        guard session.canAddOutput(output) else { return "沒辦法錄影" }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        configured = true
        return nil
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        var saved = error == nil
        if let error = error as NSError?,
           (error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true {
            saved = true
        }
        DispatchQueue.main.async {
            self.startedAt = nil
            self.phase = saved ? .done(outputFileURL) : .failed("這段沒錄成功，關掉再補錄一次")
        }
    }
}
