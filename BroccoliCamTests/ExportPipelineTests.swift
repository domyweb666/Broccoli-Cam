import AVFoundation
import CoreGraphics
import XCTest
@testable import BroccoliCam

/// 統一匯出管線（第十四輪第 4 片）：真的做一支每秒換一個灰階的小影片，走 CaptionExporter 匯出，
/// 看成品長度、聲音和畫面長度、剪點前後的畫面、字幕有沒有燒在對的地方、被剪掉整句的字幕沒燒，
/// 以及第 5 片要接的聲音處理階段（暫存音檔）接不接得上。
final class ExportPipelineTests: XCTestCase {
    private var folder: URL!
    /// 每一秒的灰階。第 k 秒整格都是 grays[k]。
    private let grays: [Int] = [40, 90, 140, 190]

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private struct TestError: Error {
        let reason: String
    }

    // MARK: - 做測試影片

    /// 320×240、30 格、H.264；聲音 44.1k 單聲道 440 Hz。第 k 秒畫面是 grays[k]。
    /// CI 的模擬器上，幾條匯出跑完之後偶爾會有一次寫檔器 30 秒都不收資料（兩次 run 各卡一條，卡的是不同條），
    /// 那是做測試素材的問題、跟要測的東西無關，所以卡住就丟掉重做一次。
    private func makeMovie(seconds: Int = 4, amplitude: Double = 0.3) async throws -> URL {
        do {
            return try await writeMovie(seconds: seconds, amplitude: amplitude)
        } catch let error as TestError where error.reason == stalled {
            print("[匯出測試] 做測試影片時寫檔器卡住，重做一次")
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("source.mov"))
            return try await writeMovie(seconds: seconds, amplitude: amplitude)
        }
    }

    private let stalled = "寫檔器一直不收資料"

    private func writeMovie(seconds: Int, amplitude: Double) async throws -> URL {
        let url: URL = folder.appendingPathComponent("source.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: NSNumber(value: 320),
            kCVPixelBufferHeightKey as String: NSNumber(value: 240)
        ])
        guard writer.canAdd(video) else { throw TestError(reason: "加不了畫面") }
        writer.add(video)

        let rate: Double = 44100
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw TestError(reason: "聲音格式建不出來")
        }
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: AudioFormatKeeper.channelLayoutData(channels: 1),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        audio.expectsMediaDataInRealTime = false
        guard writer.canAdd(audio) else { throw TestError(reason: "加不了聲音") }
        writer.add(audio)

        guard writer.startWriting() else { throw writer.error ?? TestError(reason: "寫不了") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw TestError(reason: "沒有影格緩衝區") }

        // 兩條軌誰收得下先寫誰（只等其中一條會卡住，見 EditedCompositionTests）。
        let frames: Int = seconds * 30
        let perFrame: Int = Int(rate) / 30
        var videoIndex = 0
        var audioIndex = 0
        var idle = 0
        while videoIndex < frames || audioIndex < frames {
            if writer.status == .failed { throw writer.error ?? TestError(reason: "寫檔器失敗") }
            var wrote = false
            if videoIndex < frames, video.isReadyForMoreMediaData {
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made)
                guard let frame = made else { throw TestError(reason: "要不到影格") }
                CVPixelBufferLockBaseAddress(frame, [])
                if let base = CVPixelBufferGetBaseAddress(frame) {
                    memset(base, Int32(grays[min(grays.count - 1, videoIndex / 30)]),
                           CVPixelBufferGetBytesPerRow(frame) * CVPixelBufferGetHeight(frame))
                }
                CVPixelBufferUnlockBaseAddress(frame, [])
                guard adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(videoIndex), timescale: 30)) else {
                    throw writer.error ?? TestError(reason: "畫面寫不進去")
                }
                videoIndex += 1
                // 這條寫完就馬上說。不說的話寫檔器會一直等它的下一筆，另一條也不收，兩邊互等。
                if videoIndex == frames { video.markAsFinished() }
                wrote = true
            }
            if audioIndex < frames, audio.isReadyForMoreMediaData {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(perFrame)),
                      let samples = buffer.floatChannelData else { throw TestError(reason: "聲音緩衝區建不出來") }
                buffer.frameLength = AVAudioFrameCount(perFrame)
                for offset in 0..<perFrame {
                    let position = Double(audioIndex * perFrame + offset)
                    samples[0][offset] = Float(sin(position * 2 * Double.pi * 440 / rate) * amplitude)
                }
                let time = CMTime(value: CMTimeValue(audioIndex * perFrame), timescale: CMTimeScale(rate))
                guard let sample = AudioReformatter.sampleBuffer(from: buffer, description: format.formatDescription, at: time),
                      audio.append(sample) else {
                    throw writer.error ?? TestError(reason: "聲音寫不進去")
                }
                audioIndex += 1
                if audioIndex == frames { audio.markAsFinished() }
                wrote = true
            }
            if wrote {
                idle = 0
            } else {
                idle += 1
                if idle > 15000 {
                    print("[匯出測試] 卡在畫面 \(videoIndex)、聲音 \(audioIndex)／\(frames)")
                    writer.cancelWriting()
                    throw TestError(reason: stalled)
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? TestError(reason: "沒寫完") }
        return url
    }

    // MARK: - 匯出

    @MainActor
    private func export(_ movie: URL, cuts: [CaptionCut], lines: [CaptionLine],
                        sound: SoundSettings = SoundSettings(),
                        stage: any ExportSoundStage = PlainSoundStage(),
                        name: String = "out.mov") async throws -> URL {
        let video = CaptionVideo(clips: [(url: movie, start: nil, end: nil)], isLandscape: true, cuts: cuts)
        let output = folder.appendingPathComponent(name)
        let exporter = CaptionExporter()
        exporter.start(video: video, lines: lines, style: CaptionStyle(), resolution: .hd1080, output: output,
                       sound: sound, soundStage: stage, purpose: .export)
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            switch exporter.state {
            case .done(let url):
                return url
            case .failed(let message):
                throw TestError(reason: "匯出失敗：\(message)")
            case .cancelled:
                throw TestError(reason: "匯出被取消")
            case .idle, .running:
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        throw TestError(reason: "匯出逾時")
    }

    private func cut(_ start: Double, _ end: Double) -> CaptionCut {
        CaptionCut(start: start, end: end, reason: .manual, isEnabled: true)
    }

    private func line(_ text: String, _ start: Double, _ end: Double,
                      speech: (Double, Double)? = nil) -> CaptionLine {
        let span = speech ?? (start, end)
        return CaptionLine(text: text, start: start, end: end, status: .matched, isConfirmed: true,
                           words: [CaptionWord(text: text, start: span.0, end: span.1)])
    }

    // MARK: - 量成品

    private struct Lengths {
        let total: Double
        let video: Double
        let audio: Double
    }

    private func lengths(_ url: URL) async throws -> Lengths {
        let asset = AVURLAsset(url: url)
        let total: CMTime = try await asset.load(.duration)
        let videos: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .video)
        let audios: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videos.first)
        let audio = try XCTUnwrap(audios.first)
        let videoRange: CMTimeRange = try await video.load(.timeRange)
        let audioRange: CMTimeRange = try await audio.load(.timeRange)
        return Lengths(total: total.seconds, video: videoRange.duration.seconds, audio: audioRange.duration.seconds)
    }

    /// 某一刻那一格的灰階：每 8×8 一塊取平均，回中位數（背景）和離背景最遠的那一塊差多少（有字就會很大）。
    private func frame(_ url: URL, at seconds: Double) async throws -> (gray: Double, spread: Double) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image: CGImage = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw TestError(reason: "畫不出來") }
        var blocks: [Double] = []
        for blockY in stride(from: 0, to: height - 7, by: 8) {
            for blockX in stride(from: 0, to: width - 7, by: 8) {
                var sum = 0
                for y in blockY..<(blockY + 8) {
                    for x in blockX..<(blockX + 8) {
                        sum += Int(pixels[(y * width + x) * 4 + 1])
                    }
                }
                blocks.append(Double(sum) / 64)
            }
        }
        let sorted = blocks.sorted()
        let median = sorted[sorted.count / 2]
        let spread = blocks.map { abs($0 - median) }.max() ?? 0
        return (median, spread)
    }

    private func assertGray(_ url: URL, at seconds: Double, second: Int,
                            file: StaticString = #filePath, line: UInt = #line) async throws {
        let found = try await frame(url, at: seconds)
        XCTAssertEqual(found.gray, Double(grays[second]), accuracy: 18,
                       "成品 \(seconds) 秒那一格應該是原片第 \(second) 秒的灰（\(grays[second])），實際 \(found.gray)",
                       file: file, line: line)
    }

    // MARK: - 剪＋沒有字幕

    @MainActor
    func testCutWithoutCaptions() async throws {
        let movie = try await makeMovie()
        // 剪掉 1–2、3–3.5：留 0–1、2–3、3.5–4，成品 2.5 秒。
        let output = try await export(movie, cuts: [cut(1, 2), cut(3, 3.5)], lines: [])
        let found = try await lengths(output)
        XCTAssertEqual(found.total, 2.5, accuracy: 0.05)
        XCTAssertEqual(found.video, 2.5, accuracy: 0.05)
        XCTAssertEqual(found.audio, found.video, accuracy: 0.1, "聲音和畫面一樣長")
        // 剪點前後的畫面：0–1 是原片第 0 秒、1–2 是第 2 秒、2–2.5 是第 3 秒。
        try await assertGray(output, at: 0.5, second: 0)
        try await assertGray(output, at: 0.95, second: 0)
        try await assertGray(output, at: 1.05, second: 2)
        try await assertGray(output, at: 1.5, second: 2)
        try await assertGray(output, at: 1.95, second: 2)
        try await assertGray(output, at: 2.05, second: 3)
        try await assertGray(output, at: 2.4, second: 3)
        // 沒有字幕：整格都是同一個灰。
        let plain = try await frame(output, at: 0.5)
        XCTAssertLessThan(plain.spread, 15, "沒有字幕，畫面上不該有東西")
    }

    // MARK: - 剪＋字幕

    @MainActor
    func testCutWithCaptions() async throws {
        let movie = try await makeMovie()
        let cuts = [cut(1, 2), cut(3, 3.5)]
        // 第二句的句子時間 0.9–2.1 超出剪掉的 1–2，但講話（詞的時間）1.1–1.9 整段在裡面：算整句被剪掉。
        let first = line("第一句字幕字幕", 0.2, 0.8)
        let gone = line("被剪掉的一句", 0.9, 2.1, speech: (1.1, 1.9))
        let third = line("第三句字幕字幕", 2.2, 2.8)
        var project = CaptionProject(isLandscape: true, duration: 4, clips: [
            CaptionClip(file: "source.mov", start: nil, end: nil, script: "")
        ])
        project.lines = [first, gone, third]
        project.cuts = cuts
        project.wantsCaptions = true

        // 送進渲染的句子：被剪掉的那句不在裡面。
        let sent: [CaptionLine] = ExportPlan.captionLines(project)
        XCTAssertEqual(sent.map(\.id), [first.id, third.id])
        XCTAssertTrue(project.cutLineIDs.contains(gone.id))
        // 不濾掉的話，時間換算會留下頭尾兩小截（0.9–1.0、2.0–2.1 → 成品 0.9–1.0、1.0–1.1），會燒出來。
        let leftover = project.editTimeline.lines([gone])
        XCTAssertFalse(leftover.isEmpty, "這個例子要真的會留下小截，測試才有意義")

        let output = try await export(movie, cuts: cuts, lines: sent)
        let found = try await lengths(output)
        XCTAssertEqual(found.total, 2.5, accuracy: 0.05)
        XCTAssertEqual(found.audio, found.video, accuracy: 0.1)
        // 第一句在成品 0.2–0.8、第三句在 1.2–1.8（原時間 2.2–2.8）。
        let withFirst = try await frame(output, at: 0.5)
        XCTAssertGreaterThan(withFirst.spread, 30, "0.5 秒應該有第一句字幕")
        let withThird = try await frame(output, at: 1.5)
        XCTAssertGreaterThan(withThird.spread, 30, "1.5 秒應該有第三句字幕")
        // 被剪掉的那句沒有燒：成品 0.95、1.05 秒沒有字。
        let beforeJoin = try await frame(output, at: 0.95)
        XCTAssertLessThan(beforeJoin.spread, 15, "0.95 秒不該有字（被剪掉的那句）")
        let afterJoin = try await frame(output, at: 1.05)
        XCTAssertLessThan(afterJoin.spread, 15, "1.05 秒不該有字（被剪掉的那句）")
        // 畫面還是剪在對的地方。
        try await assertGray(output, at: 0.95, second: 0)
        try await assertGray(output, at: 1.05, second: 2)
    }

    // MARK: - 不剪、沒有字幕

    @MainActor
    func testNoCutNoCaptions() async throws {
        let movie = try await makeMovie()
        let output = try await export(movie, cuts: [], lines: [])
        let found = try await lengths(output)
        XCTAssertEqual(found.total, 4, accuracy: 0.05)
        XCTAssertEqual(found.video, 4, accuracy: 0.05)
        XCTAssertEqual(found.audio, found.video, accuracy: 0.1)
        for second in 0..<4 {
            try await assertGray(output, at: Double(second) + 0.5, second: second)
        }
        // 選 1080p 匯出、來源比較小：照原尺寸，不放大。720p 錄的影片走的就是這條。
        let tracks: [AVAssetTrack] = try await AVURLAsset(url: output).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size: CGSize = try await track.load(.naturalSize)
        XCTAssertEqual(size.width, 320, "來源 320 寬，成品不該被放大")
        XCTAssertEqual(size.height, 240, "來源 240 高，成品不該被放大")
    }

    // MARK: - 回歸：一鏡到底、沒加工時「匯出到照片」直接存原片

    /// 一鏡到底的專案沒剪法、聲音優化關著、沒要字幕：完成頁算出來是沒有加工（isPlain），
    /// 匯出頁直接把原片交給照片，不走匯出管線、不重壓，原片檔一個位元都不動，也不多寫任何檔。
    /// 存照片用模擬器的假結果（debugPhotoResult ok），測完拿掉。
    @MainActor
    func testPlainExportSavesOriginalWithoutReencoding() async throws {
        let movie = try await makeMovie()
        let before = try Data(contentsOf: movie)
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()

        // 完成頁的判斷：一鏡到底剛錄完的專案（對過字幕但沒按「字幕」、沒剪、聲音關著）。
        var project = CaptionProject(isLandscape: true, duration: 4, clips: [
            CaptionClip(file: "source.mov", start: nil, end: nil, script: "稿子")
        ])
        project.lines = [line("第一句", 0.2, 1.5), line("第二句", 2, 3.5)]
        project.wantsCaptions = false
        XCTAssertFalse(ExportPlan.hasWork(project, captions: true), "沒剪、聲音關著、沒要字幕：沒有加工")
        XCTAssertFalse(ExportPlan.hasWork(nil, captions: true), "還沒有專案：也是原片")

        let defaults = UserDefaults.standard
        defaults.set("ok", forKey: "debugPhotoResult")
        defer { defaults.removeObject(forKey: "debugPhotoResult") }

        let model = ExportModel(ticket: ExportModel.Ticket(projectID: nil, original: movie, captions: true,
                                                           resolution: .hd1080, isPlain: true, originalSaved: false))
        var savedCount = 0
        var originalCount = 0
        model.onSaved = { savedCount += 1 }
        model.onOriginalSaved = { originalCount += 1 }
        model.start()
        let deadline = Date().addingTimeInterval(20)
        while model.phase != .done, Date() < deadline {
            if case .failed(let message) = model.phase { XCTFail("不該失敗：\(message)"); break }
            if case .photoFailed(_, let message) = model.phase { XCTFail("不該存不進照片：\(message)"); break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(model.phase, .done)
        XCTAssertEqual(model.output, movie, "成品就是原片那個檔")
        XCTAssertEqual(model.length, 4, accuracy: 0.05)
        XCTAssertEqual(model.original, .saved, "原片也算存過了")
        XCTAssertEqual(savedCount, 1)
        XCTAssertEqual(originalCount, 1)
        XCTAssertEqual(model.exporter.state, .idle, "匯出管線沒有動")
        XCTAssertEqual(try Data(contentsOf: movie), before, "原片沒被改")
        let filesAfter = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(filesAfter, filesBefore, "沒有多寫任何檔")
    }

    // MARK: - 聲音處理階段（第 5 片要接的地方）

    /// 假的聲音處理：寫一個 48 kHz、1000 Hz 的暫存音檔，長度等於成品。
    private struct ToneStage: ExportSoundStage {
        func share(for settings: SoundSettings) -> Double { settings.isOn ? 0.3 : 0 }
        func estimatedBytes(for job: ExportSoundJob) -> Int64 { 1_000_000 }
        func render(_ job: ExportSoundJob, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
            let rate: Double = 48000
            guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return false }
            let file = try AVAudioFile(forWriting: job.output, settings: format.settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            let count = Int((job.duration.seconds * rate).rounded())
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let samples = buffer.floatChannelData else { return false }
            buffer.frameLength = AVAudioFrameCount(count)
            for index in 0..<count {
                samples[0][index] = Float(sin(Double(index) * 2 * Double.pi * 1000 / rate) * 0.3)
            }
            try file.write(from: buffer)
            progress(1)
            return true
        }
    }

    /// 成品的聲音：取樣率，和 0.2–1.2 秒之間大約幾 Hz（數過零的次數）。
    private func tone(_ url: URL) async throws -> (rate: Double, hertz: Double) {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let formats: [CMFormatDescription] = try await track.load(.formatDescriptions)
        let basic = try XCTUnwrap(formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee })
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: 0.2, preferredTimescale: 600),
                                       duration: CMTime(seconds: 1, preferredTimescale: 600))
        XCTAssertTrue(reader.startReading())
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            samples += chunk
        }
        var crossings = 0
        for index in 1..<max(1, samples.count) where (samples[index - 1] < 0) != (samples[index] < 0) {
            crossings += 1
        }
        let seconds = Double(samples.count) / basic.mSampleRate
        return (basic.mSampleRate, seconds > 0 ? Double(crossings) / 2 / seconds : 0)
    }

    @MainActor
    func testProcessedSoundFileIsUsed() async throws {
        let movie = try await makeMovie(seconds: 3)
        let output = try await export(movie, cuts: [cut(1, 1.5)], lines: [],
                                      sound: SoundSettings(isOn: true), stage: ToneStage())
        let found = try await lengths(output)
        XCTAssertEqual(found.total, 2.5, accuracy: 0.05)
        XCTAssertEqual(found.audio, found.video, accuracy: 0.1, "處理過的聲音和畫面一樣長")
        let sound = try await tone(output)
        XCTAssertEqual(sound.rate, 48000, "用的是 48 kHz 的暫存音檔")
        XCTAssertEqual(sound.hertz, 1000, accuracy: 60, "聲音是暫存音檔的 1000 Hz，不是原片的 440 Hz")
        // 暫存音檔用完刪掉。
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".caf") }
        XCTAssertTrue(left.isEmpty, "暫存音檔沒刪：\(left)")
    }

    @MainActor
    func testSoundOnWithPlainStageKeepsOriginalSound() async throws {
        let movie = try await makeMovie(seconds: 2)
        let output = try await export(movie, cuts: [], lines: [], sound: SoundSettings(isOn: true))
        let found = try await lengths(output)
        XCTAssertEqual(found.total, 2, accuracy: 0.05)
        XCTAssertEqual(found.audio, found.video, accuracy: 0.1)
        let sound = try await tone(output)
        XCTAssertEqual(sound.hertz, 440, accuracy: 40, "第 4 片還沒有處理，聲音是原音")
    }

    /// 第 5 片：真的處理（PolishedSoundStage，不降噪）。原片 440 Hz 偏小聲（振幅 0.05，約 -29.7 LUFS），
    /// 成品要拉到 -16 LUFS 附近：要加約 +13.7 dB，沒碰到增益上限 +20；峰值約 -12 dBFS，也碰不到限幅。
    /// （振幅 0.02 時原片約 -37.7，要 +21.7 dB，會被上限擋在 -17.7。）
    @MainActor
    func testPolishedStageRaisesQuietSound() async throws {
        let movie = try await makeMovie(seconds: 4, amplitude: 0.05)
        let stage = PolishedSoundStage(cache: nil, log: SoundLog { print("[匯出聲音] \($0)") })
        let output = try await export(movie, cuts: [cut(1, 1.5)], lines: [],
                                      sound: SoundSettings(isOn: true, denoise: false), stage: stage)
        let found = try await lengths(output)
        XCTAssertEqual(found.total, 3.5, accuracy: 0.05)
        XCTAssertEqual(found.audio, found.video, accuracy: 0.1, "處理過的聲音和畫面一樣長")
        let lufs = try await loudness(output)
        print("[匯出聲音] 成品響度 \(String(format: "%.2f", lufs)) LUFS")
        XCTAssertEqual(lufs, -16, accuracy: 1.0, "成品用的是處理過的聲音（拉到 -16 附近）")
        let sound = try await tone(output)
        XCTAssertEqual(sound.hertz, 440, accuracy: 40, "內容還是原本的 440 Hz")
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".caf") }
        XCTAssertTrue(left.isEmpty, "暫存音檔沒刪：\(left)")
    }

    /// 成品（AAC）解開量整合響度，跳過開頭 0.1 秒（AAC 的起頭）。
    private func loudness(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let formats: [CMFormatDescription] = try await track.load(.formatDescriptions)
        let basic = try XCTUnwrap(formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee })
        let channels = Int(basic.mChannelsPerFrame)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: 0.1, preferredTimescale: 600),
                                       duration: CMTime(seconds: 3.3, preferredTimescale: 600))
        XCTAssertTrue(reader.startReading())
        let meter = LoudnessMeter(sampleRate: basic.mSampleRate, channels: channels)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            meter.add(interleaved: chunk)
        }
        return try meter.integratedLoudness()
    }
}

/// 匯出要做進去什麼（ExportPlan）、聲音設定存讀（SoundSettings、CaptionProject 新欄位）。
final class ExportPlanTests: XCTestCase {
    private func line(_ text: String, _ start: Double, _ end: Double, status: CaptionStatus = .matched,
                      confirmed: Bool = true) -> CaptionLine {
        CaptionLine(text: text, start: start, end: end, status: status, isConfirmed: confirmed,
                    words: [CaptionWord(text: text, start: start, end: end)])
    }

    private func project(lines: [CaptionLine], cuts: [CaptionCut] = [], wants: Bool = true) -> CaptionProject {
        var made = CaptionProject(isLandscape: false, duration: 30, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "稿子")
        ])
        made.lines = lines
        made.cuts = cuts
        made.wantsCaptions = wants
        return made
    }

    func testCutLinesDoNotBlockOrBurn() {
        let kept = line("留著", 1, 3)
        let retake = line("講壞的", 5, 7, status: .extra, confirmed: false)
        let after = line("講好的", 8, 10)
        let cut = CaptionCut(start: 4.8, end: 7.8, reason: .retake, isEnabled: true, lineID: retake.id)
        let made = project(lines: [kept, retake, after], cuts: [cut])
        XCTAssertEqual(made.pendingCount, 0, "清單頁、字幕頁跟匯出算的一樣")
        XCTAssertEqual(ExportPlan.pendingCount(made), 0, "整句被剪掉的不擋")
        XCTAssertEqual(ExportPlan.captionLines(made).map(\.id), [kept.id, after.id])
        XCTAssertTrue(ExportPlan.burnsCaptions(made))
        XCTAssertFalse(ExportPlan.captionsBlocked(made))
        XCTAssertTrue(ExportPlan.hasCuts(made))
        XCTAssertTrue(ExportPlan.hasWork(made, captions: false))
    }

    func testPendingLineBlocksCaptions() {
        let made = project(lines: [line("留著", 1, 3), line("沒確認", 5, 7, status: .extra, confirmed: false)])
        XCTAssertEqual(ExportPlan.pendingCount(made), 1)
        XCTAssertFalse(ExportPlan.burnsCaptions(made))
        XCTAssertTrue(ExportPlan.captionsBlocked(made))
        XCTAssertFalse(ExportPlan.hasWork(made, captions: true), "沒剪、聲音沒開、字幕燒不了：就是原片")
    }

    func testCaptionsOnlyWhenWanted() {
        let lines = [line("一", 1, 3), line("二", 4, 6)]
        let unwanted = project(lines: lines, wants: false)
        XCTAssertFalse(ExportPlan.burnsCaptions(unwanted), "剪輯、一鍵整理對出來的字幕不燒")
        XCTAssertFalse(ExportPlan.hasWork(unwanted, captions: true))
        let wanted = project(lines: lines, wants: true)
        XCTAssertTrue(ExportPlan.burnsCaptions(wanted))
        XCTAssertTrue(ExportPlan.hasWork(wanted, captions: true))
        XCTAssertFalse(ExportPlan.hasWork(wanted, captions: false), "選了不加字幕匯出")
        XCTAssertFalse(ExportPlan.hasWork(nil, captions: true))
    }

    func testSoundOnIsWork() {
        var made = project(lines: [], wants: false)
        XCTAssertFalse(ExportPlan.hasWork(made, captions: true))
        made.sound.isOn = true
        XCTAssertTrue(ExportPlan.hasWork(made, captions: true))
    }

    func testDisabledOrTooShortCutsAreNotWork() {
        let restored = project(lines: [], cuts: [CaptionCut(start: 1, end: 2, reason: .pause, isEnabled: false)],
                               wants: false)
        XCTAssertFalse(ExportPlan.hasCuts(restored))
        let tooShort = project(lines: [], cuts: [CaptionCut(start: 0, end: 29.8, reason: .manual, isEnabled: true)],
                               wants: false)
        XCTAssertFalse(ExportPlan.hasCuts(tooShort))
    }

    // MARK: - 存讀

    private let oldJSON = """
    {
      "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
      "createdAt": 786000000,
      "updatedAt": 786000100.5,
      "isLandscape": false,
      "duration": 12.5,
      "clips": [{"file": "a.mov", "script": ""}],
      "lines": LINES,
      "style": {"look": "yellow", "size": "large", "position": "top"},
      "isBurnStale": false
      SOUND
    }
    """

    private func decode(lines: String = "[]", sound: String = "") throws -> CaptionProject {
        let json = oldJSON.replacingOccurrences(of: "LINES", with: lines).replacingOccurrences(of: "SOUND", with: sound)
        return try JSONDecoder().decode(CaptionProject.self, from: Data(json.utf8))
    }

    private let oneLine = """
    [{"id": "11111111-2222-3333-4444-555555555555", "text": "你好", "start": 0.5, "end": 1.5,
      "status": "matched", "isHidden": false, "isConfirmed": true, "words": []}]
    """

    func testOldProjectsReadWithDefaults() throws {
        let empty = try decode()
        XCTAssertEqual(empty.sound, SoundSettings())
        XCTAssertFalse(empty.sound.isOn)
        XCTAssertFalse(empty.wantsCaptions, "沒有句子的舊專案不算要字幕")
        let captioned = try decode(lines: oneLine)
        XCTAssertTrue(captioned.wantsCaptions, "有句子的舊專案是加過字幕的")
    }

    func testPartialAndBrokenSoundSettings() throws {
        let partial = try decode(sound: #", "sound": {"isOn": true}"#)
        XCTAssertTrue(partial.sound.isOn)
        XCTAssertTrue(partial.sound.denoise)
        XCTAssertEqual(partial.sound.denoiseStrength, SoundSettings.defaultStrength)
        XCTAssertNil(partial.sound.loudnessOffset)
        let odd = try decode(sound: #", "sound": {"isOn": "yes", "denoiseStrength": 7, "loudnessOffset": -2.5}"#)
        XCTAssertFalse(odd.sound.isOn, "讀不懂的那一欄用預設值")
        XCTAssertEqual(odd.sound.denoiseStrength, 1, "強度夾在 0–1")
        XCTAssertEqual(odd.sound.loudnessOffset, -2.5)
        let broken = try decode(sound: #", "sound": 5, "wantsCaptions": false"#)
        XCTAssertEqual(broken.sound, SoundSettings(), "整欄壞掉就是預設，不連累整個專案")
        XCTAssertFalse(broken.wantsCaptions)
    }

    func testRoundTrip() throws {
        var made = project(lines: [line("一", 1, 2)], wants: true)
        made.sound = SoundSettings(isOn: true, denoise: false, denoiseStrength: 0.8, loudnessOffset: 1.5)
        let data = try JSONEncoder().encode(made)
        let back = try JSONDecoder().decode(CaptionProject.self, from: data)
        XCTAssertEqual(back, made)
        XCTAssertTrue(back.sound.isTuned)
    }
}
