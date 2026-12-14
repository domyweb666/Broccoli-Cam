#if targetEnvironment(simulator)
import AVFoundation
import SwiftUI

/// 測試用（只在模擬器版）：啟動參數 `-debugDemoProject cut` 會在 App 資料夾裡現做一支 1:44 的示範影片
/// 和一份字幕專案（句子照 31 規格 F2 的範例、有稿子），開 App 直接進剪一剪頁。給 CI 的 UI 測試截圖用。
///
/// 影片：直式 360×640、15 格，上下兩塊灰色；聲音：每句講話的時間是 220 Hz 加泛音（約 -26 dBFS），全程有 -55 dBFS 的底噪。
/// 時間設計成一鍵剪剛好剪 6 處共 18 秒（開頭空白 1.8、重講 3.0、停頓 2.4、4.2、4.5、結尾空白 2.1），1:44 → 1:26。
/// 每次開都重做一份新的，舊的示範專案刪掉，測試每次都從「還沒剪」開始。
enum DemoProject {
    /// 啟動參數寫的情境：cut、finish，截圖用的 home、materials、achievements、settings。
    static var mode: String? {
        guard let value = UserDefaults.standard.string(forKey: "debugDemoProject"), !value.isEmpty else { return nil }
        return value
    }

    private static let lastKey = "debugDemoProjectID"
    static let duration: Double = 104
    private static let fps: Int32 = 15
    private static let sampleRate: Double = 44100
    private static let width = 360
    private static let height = 640

    private struct DemoError: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// 一句：字、講話的時間、是不是多講的（重講時講壞的那次）。
    private struct Sentence: Sendable {
        let text: String
        let start: Double
        let end: Double
        var isExtra = false
    }

    /// 前六句照 31 規格 F2 的清單；後面是補滿 1:44 的。時間都是 0.05 秒的整數倍，跟掃音量的小窗對齊。
    private static var sentences: [Sentence] {
        var list: [Sentence] = [
            Sentence(text: "大家好，今天想跟你聊一本書", start: 2.3, end: 4.6),
            Sentence(text: "這本書改變了我看時", start: 5.0, end: 6.6, isExtra: true),
            Sentence(text: "這本書改變了我看時間的方式", start: 8.0, end: 12.0),
            Sentence(text: "我以前總覺得時間不夠用", start: 14.8, end: 18.6),
            Sentence(text: "後來發現是我把時間切得太碎", start: 19.2, end: 23.4),
            Sentence(text: "我們先從一天的開頭講起", start: 24.0, end: 27.6)
        ]
        let more: [String] = [
            "早上起床先不要看手機",
            "先想今天最重要的一件事",
            "把它寫在紙上，放在看得到的地方",
            "接下來的兩個小時只做這件事",
            "中間有人找你，先記下來",
            "等這段時間結束再回覆",
            "一開始會很不習慣",
            "總覺得漏掉了什麼訊息",
            "但做了一個禮拜之後",
            "我發現事情反而做得比較快",
            "因為注意力沒有一直被打斷",
            "書裡說，時間不是不夠，是被切碎了",
            "今天就先講到這裡",
            "下次再聊這本書的後半段",
            "謝謝你聽到最後"
        ]
        // 每句 3.75 秒，中間空 0.6 秒；第 6、11 句後面各停 4.6、4.9 秒（剪掉 4.2、4.5）。最後一句講到 101.1。
        var cursor: Double = 28.15
        for (index, text) in more.enumerated() {
            let end = cursor + 3.75
            list.append(Sentence(text: text, start: rounded(cursor), end: rounded(end)))
            if index == 5 {
                cursor = end + 4.6
            } else if index == 10 {
                cursor = end + 4.9
            } else {
                cursor = end + 0.6
            }
        }
        return list
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    /// 做影片、建專案，回專案編號。
    static func make() async throws -> UUID {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("demo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await build(in: folder).id
    }

    /// 完成頁的示範（-debugDemoProject finish）：影片留在 App 資料夾當「剛錄完的那一支」，
    /// 字幕專案用同一個檔、同一份稿子建，完成頁找得到它。專案裡有句子（一鍵整理不用再辨識），
    /// 但沒有按過「字幕」（wantsCaptions 是 false），所以完成頁的字幕列是「還沒做」。
    static func makeFinish() async throws -> RecordedVideo {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("demo-finish", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = try await build(in: folder)
        return RecordedVideo(url: made.movie, script: made.script, isLandscape: false,
                             firstSound: sentences.first?.start, lastSound: sentences.last?.end)
    }

    /// 在 folder 裡做 demo.mov，再用它建字幕專案。上一份示範專案先刪掉。
    private static func build(in folder: URL) async throws -> (id: UUID, movie: URL, script: String) {
        let store = CaptionStore.shared
        if let old = UserDefaults.standard.string(forKey: lastKey).flatMap(UUID.init(uuidString:)) {
            try? await store.delete(old)
        }
        let movie = folder.appendingPathComponent("demo.mov")
        let list = sentences
        try await Task.detached(priority: .userInitiated) {
            try await writeMovie(to: movie, sentences: list)
        }.value

        let script = list.filter { !$0.isExtra }.map(\.text).joined(separator: "\n")
        let source = CaptionSource(url: movie, start: nil, end: nil, script: script,
                                   firstSound: list.first?.start, lastSound: list.last?.end)
        var project = try await store.create(sources: [source], isLandscape: false, style: CaptionStyle())
        project.lines = list.map { sentence in
            CaptionLine(text: sentence.text,
                        scriptText: sentence.isExtra ? nil : sentence.text,
                        heardText: sentence.text,
                        start: sentence.start, end: sentence.end,
                        status: sentence.isExtra ? .extra : .matched,
                        isConfirmed: !sentence.isExtra,
                        words: [CaptionWord(text: sentence.text, start: sentence.start, end: sentence.end)])
        }
        project.recognition = CaptionRecognition(engine: "示範", onDevice: true, failedRanges: [], coverage: 1)
        let saved = project
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.save(saved, backup: true) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        UserDefaults.standard.set(project.id.uuidString, forKey: lastKey)
        return (project.id, movie, script)
    }

    // MARK: - 做影片

    private static func writeMovie(to url: URL, sentences: [Sentence]) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: NSNumber(value: width),
            kCVPixelBufferHeightKey as String: NSNumber(value: height)
        ])
        guard writer.canAdd(video) else { throw DemoError(reason: "加不了畫面") }
        writer.add(video)

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw DemoError(reason: "聲音格式建不出來")
        }
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: AudioFormatKeeper.channelLayoutData(channels: 1),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        audio.expectsMediaDataInRealTime = false
        guard writer.canAdd(audio) else { throw DemoError(reason: "加不了聲音") }
        writer.add(audio)

        guard writer.startWriting() else { throw writer.error ?? DemoError(reason: "寫不了") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw DemoError(reason: "沒有影格緩衝區") }

        // 講話的範圍換成樣本編號。
        let spans: [(Int, Int)] = sentences.map { sentence in
            (Int((sentence.start * sampleRate).rounded()), Int((sentence.end * sampleRate).rounded()))
        }
        let frames = Int((duration * Double(fps)).rounded())
        let perFrame = Int(sampleRate) / Int(fps)
        var videoIndex = 0
        var audioIndex = 0
        var idle = 0
        // 兩條軌誰收得下先寫誰（只等其中一條會卡住，見 EditedCompositionTests）。
        while videoIndex < frames || audioIndex < frames {
            if writer.status == .failed { throw writer.error ?? DemoError(reason: "寫檔器失敗") }
            var wrote = false
            if videoIndex < frames, video.isReadyForMoreMediaData {
                try appendFrame(videoIndex, pool: pool, adaptor: adaptor, writer: writer)
                videoIndex += 1
                wrote = true
            }
            if audioIndex < frames, audio.isReadyForMoreMediaData {
                try appendAudio(audioIndex, perFrame: perFrame, spans: spans, format: format, to: audio, writer: writer)
                audioIndex += 1
                wrote = true
            }
            if wrote {
                idle = 0
            } else {
                idle += 1
                // CI 的模擬器很忙時會停很久（第二次開 App 時 10 秒就放棄過），放寬到 60 秒。
                if idle > 30000 { throw DemoError(reason: "寫檔器一直不收資料") }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        video.markAsFinished()
        audio.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? DemoError(reason: "沒寫完") }
    }

    /// 上半、下半兩塊灰，隨時間慢慢變亮變暗，看得出影片在動。
    private static func appendFrame(_ index: Int, pool: CVPixelBufferPool,
                                    adaptor: AVAssetWriterInputPixelBufferAdaptor, writer: AVAssetWriter) throws {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made)
        guard let frame = made else { throw DemoError(reason: "要不到影格") }
        CVPixelBufferLockBaseAddress(frame, [])
        if let base = CVPixelBufferGetBaseAddress(frame) {
            let row = CVPixelBufferGetBytesPerRow(frame)
            let rows = CVPixelBufferGetHeight(frame)
            let half = rows / 2
            let wave = Int32(abs((index % 120) - 60))
            memset(base, 70 + wave, row * half)
            memset(base + row * half, 150 - wave, row * (rows - half))
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        guard adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) else {
            throw writer.error ?? DemoError(reason: "畫面寫不進去")
        }
    }

    /// 講話：220 Hz 加兩個泛音、慢慢晃一點音高（比單一正弦像人聲一點），約 -26 dBFS，聲音優化會把它拉大。
    private static func voice(_ position: Int) -> Float {
        let t = Double(position) / sampleRate
        let phase: Double = 2 * Double.pi * 220 * t + 0.6 * sin(2 * Double.pi * 5 * t)
        return Float((sin(phase) + 0.5 * sin(2 * phase) + 0.25 * sin(3 * phase)) * 0.045)
    }

    /// 底噪：約 -55 dBFS 的白噪音（固定的亂數，每次一樣），比一鍵剪的有聲門檻 -45 dBFS 小，不影響剪的地方。
    private static func hiss(_ position: Int) -> Float {
        var state = UInt64(truncatingIfNeeded: position) &* 6364136223846793005 &+ 1442695040888963407
        state ^= state >> 33
        state = state &* 0xff51afd7ed558ccd
        state ^= state >> 33
        return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * 0.003
    }

    /// 第 index 格畫面那段時間的聲音：講話的範圍是 voice，全程有一點底噪。
    private static func appendAudio(_ index: Int, perFrame: Int, spans: [(Int, Int)], format: AVAudioFormat,
                                    to audio: AVAssetWriterInput, writer: AVAssetWriter) throws {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(perFrame)),
              let samples = buffer.floatChannelData else { throw DemoError(reason: "聲音緩衝區建不出來") }
        buffer.frameLength = AVAudioFrameCount(perFrame)
        let first = index * perFrame
        let last = first + perFrame
        // 這一小段碰得到的句子才逐個樣本比，不然 460 萬個樣本每個都比 21 句太慢。
        let near = spans.filter { $0.0 < last && first < $0.1 }
        for offset in 0..<perFrame {
            let position = first + offset
            let speaking = near.contains { $0.0 <= position && position < $0.1 }
            samples[0][offset] = speaking ? voice(position) + hiss(position) : hiss(position)
        }
        let time = CMTime(value: CMTimeValue(first), timescale: CMTimeScale(sampleRate))
        guard let sample = AudioReformatter.sampleBuffer(from: buffer, description: format.formatDescription, at: time),
              audio.append(sample) else {
            throw writer.error ?? DemoError(reason: "聲音寫不進去")
        }
    }
}

/// 示範專案的入口畫面：做好就直接顯示剪一剪頁。
/// finish 顯示完成頁（剛錄完那支），從那裡一鍵整理、匯出；匯出的截圖另外加 -debugPhotoResult ok／denied。
/// 畫面截圖用的另外四種：home 直接開相機主畫面（不等相機權限，模擬器沒有鏡頭、預覽是黑的），
/// materials 先做一支示範專案和一支另存的成品再開素材頁，achievements 先記幾次錄影、剪一剪再開成就頁，
/// settings 跟 achievements 一樣先記幾次再開設定頁（最上面的成就卡才有貼紙可以排）。
struct DemoProjectView: View {
    let mode: String
    @State private var projectID: UUID?
    @State private var recorded: RecordedVideo?
    @State private var problem: String?
    @State private var screenReady = false
    @StateObject private var checker = TakeChecker()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if mode == "home" {
                RecordingView()
            } else if screenReady, mode == "materials" {
                NavigationStack { MaterialsView(onCaptionEditing: { _ in }) }
            } else if screenReady, mode == "achievements" {
                // 跟主畫面打開成就頁一樣有「完成」，導覽列才會在。
                NavigationStack {
                    AchievementsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("完成") {} }
                        }
                }
            } else if screenReady, mode == "settings" {
                // 設定頁自己帶導覽列和「完成」。
                SettingsView()
            } else if let recorded {
                VideoReviewView(video: recorded, checker: checker)
            } else if let projectID {
                CutEditorView(projectID: projectID)
            } else if let problem {
                Text("示範專案做不出來：\(problem)")
                    .foregroundStyle(.yellow)
                    .padding(24)
            } else {
                ProgressView("正在做示範影片")
                    .tint(.white)
                    .foregroundStyle(.white)
            }
        }
        .task {
            guard mode != "home", !screenReady, projectID == nil, recorded == nil, problem == nil else { return }
            do {
                if mode == "materials" {
                    let made = try await DemoProject.makeFinish()
                    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                        MaterialsFolder.keep(made.url) { _ in continuation.resume() }
                    }
                    screenReady = true
                } else if mode == "achievements" || mode == "settings" {
                    let store = AchievementStore.shared
                    for _ in 0..<3 { store.record(.recording) }
                    store.record(.cut)
                    store.record(.caption)
                    store.clearBanner()
                    screenReady = true
                } else if mode == "finish" {
                    recorded = try await DemoProject.makeFinish()
                } else {
                    projectID = try await DemoProject.make()
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
#endif
