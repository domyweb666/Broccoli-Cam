import AVFoundation
import CoreGraphics
import XCTest
@testable import BroccoliCam

/// 真的做幾支小影片，照剪法剪時間軸，看畫面和聲音是不是剪在同一個地方、長度和算出來的一不一樣。
final class EditedCompositionTests: XCTestCase {
    private var folder: URL!
    /// 影片是 30 格、聲音 44.1k，容許差一格左右。
    private let accuracy = 0.04

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("edit-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - 做測試影片

    private struct MovieError: Error {
        let reason: String
        var isStalled = false
    }

    /// H.264 畫面加沒壓縮的聲音，長度剛好 seconds 秒。channels 是 1 或 2，聲音是 hertz 的正弦波。
    /// CI 的模擬器偶爾整個停住，卡住就重做一次，跟 ExportPipelineTests 一樣。
    private func makeMovie(_ name: String, seconds: Double, channels: Int, hertz: Double = 440) async throws -> URL {
        do {
            return try await writeMovie(name, seconds: seconds, channels: channels, hertz: hertz)
        } catch let error as MovieError where error.isStalled {
            print("[剪接測試] \(error.reason)，重做一次")
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            return try await writeMovie(name, seconds: seconds, channels: channels, hertz: hertz)
        }
    }

    private func writeMovie(_ name: String, seconds: Double, channels: Int, hertz: Double) async throws -> URL {
        let url: URL = folder.appendingPathComponent(name)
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
        guard writer.canAdd(video) else { throw MovieError(reason: "加不了畫面") }
        writer.add(video)

        let rate: Double = 44100
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)) else {
            throw MovieError(reason: "聲音格式建不出來")
        }
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVChannelLayoutKey: AudioFormatKeeper.channelLayoutData(channels: channels),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        audio.expectsMediaDataInRealTime = false
        guard writer.canAdd(audio) else { throw MovieError(reason: "加不了聲音") }
        writer.add(audio)

        guard writer.startWriting() else { throw writer.error ?? MovieError(reason: "寫不了") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw MovieError(reason: "沒有影格緩衝區") }

        // 一格畫面配一格長的聲音。兩條軌誰收得下就先寫誰：寫檔器要兩條交錯，
        // 只等其中一條的話，它可能正在等另一條補資料，兩邊就卡住了（第一次在 CI 上就是這樣）。
        let frames: Int = Int((seconds * 30).rounded())
        let perFrame: Int = Int(rate) / 30
        var videoIndex = 0
        var audioIndex = 0
        var idle = 0
        while videoIndex < frames || audioIndex < frames {
            if writer.status == .failed { throw writer.error ?? MovieError(reason: "寫檔器失敗") }
            var wrote = false
            if videoIndex < frames, video.isReadyForMoreMediaData {
                try appendFrame(videoIndex, pool: pool, adaptor: adaptor, writer: writer)
                videoIndex += 1
                // 這條寫完就馬上說。不說的話寫檔器會一直等它的下一筆，另一條也不收，兩邊互等。
                if videoIndex == frames { video.markAsFinished() }
                wrote = true
            }
            if audioIndex < frames, audio.isReadyForMoreMediaData {
                try appendAudio(audioIndex, perFrame: perFrame, channels: channels, format: format, hertz: hertz,
                                to: audio, writer: writer)
                audioIndex += 1
                if audioIndex == frames { audio.markAsFinished() }
                wrote = true
            }
            if wrote {
                idle = 0
            } else {
                idle += 1
                if idle > 5000 {
                    writer.cancelWriting()
                    throw MovieError(reason: "寫檔器一直不收資料（畫面 \(videoIndex)、聲音 \(audioIndex)／\(frames)）", isStalled: true)
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MovieError(reason: "沒寫完") }
        return url
    }

    /// 第 index 格畫面：整格同一個灰階，格數不同顏色不同。
    private func appendFrame(_ index: Int, pool: CVPixelBufferPool, adaptor: AVAssetWriterInputPixelBufferAdaptor,
                             writer: AVAssetWriter) throws {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made)
        guard let frame = made else { throw MovieError(reason: "要不到影格") }
        CVPixelBufferLockBaseAddress(frame, [])
        if let base = CVPixelBufferGetBaseAddress(frame) {
            memset(base, Int32(index % 200), CVPixelBufferGetBytesPerRow(frame) * CVPixelBufferGetHeight(frame))
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        guard adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30)) else {
            throw writer.error ?? MovieError(reason: "畫面寫不進去")
        }
    }

    /// 第 index 格畫面那段時間的聲音：hertz 的正弦波。
    private func appendAudio(_ index: Int, perFrame: Int, channels: Int, format: AVAudioFormat, hertz: Double,
                             to audio: AVAssetWriterInput, writer: AVAssetWriter) throws {
        let rate: Double = format.sampleRate
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(perFrame)),
              let samples = buffer.floatChannelData else { throw MovieError(reason: "聲音緩衝區建不出來") }
        buffer.frameLength = AVAudioFrameCount(perFrame)
        for channel in 0..<channels {
            for offset in 0..<perFrame {
                let position = Double(index * perFrame + offset)
                samples[channel][offset] = Float(sin(position * 2 * Double.pi * hertz / rate) * 0.2)
            }
        }
        let time = CMTime(value: CMTimeValue(index * perFrame), timescale: CMTimeScale(rate))
        guard let sample = AudioReformatter.sampleBuffer(from: buffer, description: format.formatDescription, at: time),
              audio.append(sample) else {
            throw writer.error ?? MovieError(reason: "聲音寫不進去")
        }
    }

    // MARK: - 看時間軸

    /// 一條軌上有東西的每一段：來源的起訖、放在時間軸的哪裡。
    private func pieces(of track: AVCompositionTrack) -> [(source: ClosedRange<Double>, target: ClosedRange<Double>)] {
        track.segments.filter { !$0.isEmpty }.map { segment in
            let mapping: CMTimeMapping = segment.timeMapping
            return (mapping.source.start.seconds...mapping.source.end.seconds,
                    mapping.target.start.seconds...mapping.target.end.seconds)
        }
    }

    private func assertPieces(_ track: AVCompositionTrack, source: [(Double, Double)], target: [(Double, Double)],
                              file: StaticString = #filePath, line: UInt = #line) {
        let found = pieces(of: track)
        XCTAssertEqual(found.count, source.count, "段數不對：\(found)", file: file, line: line)
        for (index, piece) in found.enumerated() where index < source.count {
            XCTAssertEqual(piece.source.lowerBound, source[index].0, accuracy: accuracy, "第 \(index) 段來源起點", file: file, line: line)
            XCTAssertEqual(piece.source.upperBound, source[index].1, accuracy: accuracy, "第 \(index) 段來源終點", file: file, line: line)
            XCTAssertEqual(piece.target.lowerBound, target[index].0, accuracy: accuracy, "第 \(index) 段放的起點", file: file, line: line)
            XCTAssertEqual(piece.target.upperBound, target[index].1, accuracy: accuracy, "第 \(index) 段放的終點", file: file, line: line)
        }
    }

    private func videoTrack(_ composition: AVMutableComposition) throws -> AVCompositionTrack {
        try XCTUnwrap(composition.tracks.first { $0.mediaType == .video })
    }

    private func audioTracks(_ composition: AVMutableComposition) -> [AVCompositionTrack] {
        composition.tracks.filter { $0.mediaType == .audio }
    }

    private func cut(_ start: Double, _ end: Double, enabled: Bool = true) -> CaptionCut {
        CaptionCut(start: start, end: end, reason: .manual, isEnabled: enabled)
    }

    // MARK: - 沒有剪法：和原本一樣

    func testNoCutsGivesTheSameTimelineAsBefore() async throws {
        let first = try await makeMovie("a.mov", seconds: 3, channels: 1)
        let second = try await makeMovie("b.mov", seconds: 2, channels: 2)
        let clips = [VideoStitcher.Clip(url: first, start: 0.5, end: 2.5),
                     VideoStitcher.Clip(url: second, start: nil, end: nil)]

        let plain = try await VideoStitcher.composition(clips)
        let plainDuration: CMTime = try await plain.composition.load(.duration)

        let cases: [[CaptionCut]] = [[], [cut(1, 2, enabled: false)], [cut(.nan, 2)], [cut(0.05, 3.95)]]
        for cuts in cases {
            let edited = try await VideoStitcher.composition(clips, cuts: cuts)
            let duration: CMTime = try await edited.composition.load(.duration)
            XCTAssertTrue(edited.timeline.isIdentity)
            XCTAssertEqual(duration, plainDuration)
            XCTAssertEqual(edited.offsets, plain.offsets)
            XCTAssertEqual(edited.durations, plain.durations)
            XCTAssertEqual(edited.transform, plain.transform)
            XCTAssertEqual(edited.timeline.duration, plainDuration.seconds, accuracy: 1e-9)
            XCTAssertEqual(edited.composition.tracks.count, plain.composition.tracks.count)
            for (track, original) in zip(edited.composition.tracks, plain.composition.tracks) {
                XCTAssertEqual(track.segments.map(\.timeMapping.target), original.segments.map(\.timeMapping.target))
                XCTAssertEqual(track.segments.map(\.timeMapping.source), original.segments.map(\.timeMapping.source))
                XCTAssertEqual(track.segments.map(\.isEmpty), original.segments.map(\.isEmpty))
            }
        }
        XCTAssertEqual(plainDuration.seconds, 4, accuracy: accuracy)
        // 最後一組是剪完剩太短被擋下來的。
        let blocked = try await VideoStitcher.composition(clips, cuts: [cut(0.05, 3.95)])
        XCTAssertTrue(blocked.timeline.isTooShort)
    }

    // MARK: - 同一個檔中間剪好幾處

    func testSeveralCutsInsideOneFile() async throws {
        let movie = try await makeMovie("one.mov", seconds: 4, channels: 1)
        let clips = [VideoStitcher.Clip(url: movie, start: nil, end: nil)]
        let edited = try await VideoStitcher.composition(clips, cuts: [cut(1, 2), cut(3, 3.5)])

        XCTAssertFalse(edited.timeline.isIdentity)
        XCTAssertEqual(edited.timeline.outputDuration, 2.5, accuracy: accuracy)
        let duration: CMTime = try await edited.composition.load(.duration)
        XCTAssertEqual(duration.seconds, 2.5, accuracy: accuracy)
        XCTAssertEqual(duration.seconds, edited.timeline.outputDuration, accuracy: accuracy)
        XCTAssertEqual(edited.offsets, [0])
        XCTAssertEqual(edited.durations.count, 1)
        XCTAssertEqual(edited.durations[0], 2.5, accuracy: accuracy)

        // 畫面留三段：0–1、2–3、3.5–4，一段接一段。
        let source: [(Double, Double)] = [(0, 1), (2, 3), (3.5, 4)]
        let target: [(Double, Double)] = [(0, 1), (1, 2), (2, 2.5)]
        assertPieces(try videoTrack(edited.composition), source: source, target: target)
        // 聲音剪在同一個地方。
        let sounds = audioTracks(edited.composition)
        XCTAssertEqual(sounds.count, 1)
        for sound in sounds {
            assertPieces(sound, source: source, target: target)
        }
        // 字幕用同一份時間換算，句子會落在對的地方。
        XCTAssertEqual(edited.timeline.outputTime(for: 2.5), 1.5, accuracy: 1e-9)
        XCTAssertEqual(edited.timeline.sourceTime(for: 2.25), 3.75, accuracy: 1e-9)
    }

    // MARK: - 兩個檔、單聲道和立體聲各一條音軌

    func testCutsAcrossTwoFilesKeepBothAudioTracksInSync() async throws {
        let mono = try await makeMovie("mono.mov", seconds: 3, channels: 1)
        let stereo = try await makeMovie("stereo.mov", seconds: 3, channels: 2)
        let clips = [VideoStitcher.Clip(url: mono, start: nil, end: nil),
                     VideoStitcher.Clip(url: stereo, start: nil, end: nil)]
        // 第一刀跨過兩段的接縫（2–4），第二刀在第二段中間（5–5.5）。
        let edited = try await VideoStitcher.composition(clips, cuts: [cut(2, 4), cut(5, 5.5)])

        let duration: CMTime = try await edited.composition.load(.duration)
        XCTAssertEqual(duration.seconds, 3.5, accuracy: accuracy)
        XCTAssertEqual(edited.timeline.outputDuration, 3.5, accuracy: accuracy)
        XCTAssertEqual(edited.offsets.count, 2)
        XCTAssertEqual(edited.offsets[0], 0, accuracy: accuracy)
        XCTAssertEqual(edited.offsets[1], 2, accuracy: accuracy)
        XCTAssertEqual(edited.durations[0], 2, accuracy: accuracy)
        XCTAssertEqual(edited.durations[1], 1.5, accuracy: accuracy)

        // 畫面：第一段留 0–2，第二段留 1–2、2.5–3。
        assertPieces(try videoTrack(edited.composition),
                     source: [(0, 2), (1, 2), (2.5, 3)], target: [(0, 2), (2, 3), (3, 3.5)])

        // 聲音分兩條軌（單聲道一條、立體聲一條），各自只有自己那一段的聲音，位置和畫面一樣。
        let sounds = audioTracks(edited.composition)
        XCTAssertEqual(sounds.count, 2)
        var found = 0
        for sound in sounds {
            let first = try XCTUnwrap(pieces(of: sound).first)
            if first.target.lowerBound < 1 {
                assertPieces(sound, source: [(0, 2)], target: [(0, 2)])
            } else {
                assertPieces(sound, source: [(1, 2), (2.5, 3)], target: [(2, 3), (3, 3.5)])
            }
            found += 1
        }
        XCTAssertEqual(found, 2)
    }

    // MARK: - 各段原本的頭尾裁切照舊，剪法再疊上去

    func testCutsStackOnTopOfClipTrimming() async throws {
        let movie = try await makeMovie("trim.mov", seconds: 4, channels: 1)
        // 接片時裁掉頭尾各 0.5 秒，整支變 3 秒；剪法的時間是裁完之後的。
        let clips = [VideoStitcher.Clip(url: movie, start: 0.5, end: 3.5)]
        let edited = try await VideoStitcher.composition(clips, cuts: [cut(1, 2)])
        let duration: CMTime = try await edited.composition.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: accuracy)
        assertPieces(try videoTrack(edited.composition), source: [(0.5, 1.5), (2.5, 3.5)], target: [(0, 1), (1, 2)])
        for sound in audioTracks(edited.composition) {
            assertPieces(sound, source: [(0.5, 1.5), (2.5, 3.5)], target: [(0, 1), (1, 2)])
        }
    }

    // MARK: - 頭尾

    func testHeadAndTailCuts() async throws {
        let movie = try await makeMovie("ends.mov", seconds: 4, channels: 2)
        let clips = [VideoStitcher.Clip(url: movie, start: nil, end: nil)]
        let cuts = CaptionCut.silenceCuts(duration: 4, firstSound: 1.5, lastSound: 2.2, lead: 0.5, tail: 0.8)
        XCTAssertEqual(cuts.count, 2)
        let edited = try await VideoStitcher.composition(clips, cuts: cuts)
        let duration: CMTime = try await edited.composition.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: accuracy)
        assertPieces(try videoTrack(edited.composition), source: [(1, 3)], target: [(0, 2)])
        for sound in audioTracks(edited.composition) {
            assertPieces(sound, source: [(1, 3)], target: [(0, 2)])
        }
    }

    // MARK: - 字幕預覽與燒錄共用的那一份

    func testCaptionVideoWithoutCutsIsUnchanged() async throws {
        let movie = try await makeMovie("plain.mov", seconds: 3, channels: 1)
        let video = CaptionVideo(clips: [(url: movie, start: nil, end: nil)], isLandscape: true)
        XCTAssertFalse(video.isEdited)
        XCTAssertNil(video.timeline)
        try await video.prepare()
        XCTAssertEqual(video.duration, 3, accuracy: accuracy)
        XCTAssertEqual(video.offsets, [0])
        XCTAssertEqual(video.timeline?.isIdentity, true)
        XCTAssertEqual(video.outputTime(for: 1.234), 1.234)
        XCTAssertEqual(video.sourceTime(for: 1.234), 1.234)
        XCTAssertEqual(try video.media().durations.first ?? 0, 3, accuracy: accuracy)
    }

    func testCaptionVideoWithCuts() async throws {
        let movie = try await makeMovie("edited.mov", seconds: 4, channels: 1)
        let cuts = [cut(1, 2), cut(3, 3.5), cut(0, 0.5, enabled: false)]
        let video = CaptionVideo(clips: [(url: movie, start: nil, end: nil)], isLandscape: true, cuts: cuts)
        XCTAssertTrue(video.isEdited)
        // 還沒準備好之前給字幕也沒關係。
        video.update(lines: [CaptionLine(text: "一", start: 2.2, end: 2.8, status: .heard)], style: CaptionStyle())
        try await video.prepare()

        XCTAssertEqual(video.duration, 2.5, accuracy: accuracy)
        let timeline = try XCTUnwrap(video.timeline)
        XCTAssertEqual(timeline.removed.count, 2)
        XCTAssertEqual(timeline.outputDuration, video.duration, accuracy: accuracy)
        XCTAssertEqual(video.outputTime(for: 2.5), 1.5, accuracy: 1e-9)
        XCTAssertEqual(video.sourceTime(for: 1.5), 2.5, accuracy: 1e-9)

        let media = try video.media()
        XCTAssertEqual(media.duration.seconds, 2.5, accuracy: accuracy)
        XCTAssertEqual(media.durations.first ?? 0, 2.5, accuracy: accuracy)
        // 中間剪過，聲音不能原封不動搬，要解開重壓。
        XCTAssertEqual(media.audio?.canPassThrough, false)
        // 播放器拿到的就是剪完的長度。
        let item = try await video.playerItem()
        let length: CMTime = try await item.asset.load(.duration)
        XCTAssertEqual(length.seconds, 2.5, accuracy: accuracy)
    }

    func testCaptionVideoWithOnlyDisabledCutsIsPlain() async throws {
        let movie = try await makeMovie("restored.mov", seconds: 3, channels: 1)
        let video = CaptionVideo(clips: [(url: movie, start: nil, end: nil)], isLandscape: false,
                                 cuts: [cut(1, 2, enabled: false)])
        XCTAssertFalse(video.isEdited)
        try await video.prepare()
        XCTAssertEqual(video.duration, 3, accuracy: accuracy)
        XCTAssertEqual(video.timeline?.isIdentity, true)
    }

    // MARK: - 回歸：分段接片（錄影接片那條，第十四輪沒改）

    /// 分段錄影錄完走 VideoStitcher.stitch（AVAssetExportSession 寫檔），這輪只在旁邊加了帶剪法的 composition，
    /// stitch 本身和它用的 composition(_:) 沒動。三段現做的小影片（每段聲音音高不同、畫面灰階照格數），
    /// 第三段照錄影時裁靜音那樣裁頭尾，接出來的長度、聲音和畫面要對得上，每段的聲音和畫面落在自己那段。
    func testStitchedSegmentsKeepLengthAndSoundInPlace() async throws {
        let first = try await makeMovie("seg1.mov", seconds: 2, channels: 1, hertz: 440)
        let second = try await makeMovie("seg2.mov", seconds: 1.5, channels: 1, hertz: 880)
        let third = try await makeMovie("seg3.mov", seconds: 2, channels: 1, hertz: 220)
        // 第三段留 0.5–1.5。接起來：0–2 第一段、2–3.5 第二段、3.5–4.5 第三段。
        let clips = [VideoStitcher.Clip(url: first, start: nil, end: nil),
                     VideoStitcher.Clip(url: second, start: nil, end: nil),
                     VideoStitcher.Clip(url: third, start: 0.5, end: 1.5)]

        // 時間軸：沒有剪法時和不帶剪法的那一份一模一樣（第 1 片起的保證）。
        let plain = try await VideoStitcher.composition(clips)
        XCTAssertEqual(plain.offsets.count, 3)
        for (found, expected) in zip(plain.offsets, [0, 2, 3.5]) {
            XCTAssertEqual(found, expected, accuracy: accuracy)
        }
        let edited = try await VideoStitcher.composition(clips, cuts: [])
        XCTAssertTrue(edited.timeline.isIdentity)
        XCTAssertEqual(edited.offsets, plain.offsets)
        XCTAssertEqual(edited.durations, plain.durations)

        // 真的寫成檔（錄影接片用的那一條）。
        let output = folder.appendingPathComponent("stitched.mov")
        try await VideoStitcher.stitch(clips, to: output)
        let asset = AVURLAsset(url: output)
        let videos: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .video)
        let audios: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videos.count, 1)
        XCTAssertEqual(audios.count, 1, "三段都是單聲道，接出來一條聲音")
        let videoRange: CMTimeRange = try await XCTUnwrap(videos.first).load(.timeRange)
        let audioRange: CMTimeRange = try await XCTUnwrap(audios.first).load(.timeRange)
        XCTAssertEqual(videoRange.duration.seconds, 4.5, accuracy: 0.05, "畫面長度＝三段加起來")
        XCTAssertEqual(audioRange.duration.seconds, videoRange.duration.seconds, accuracy: 0.05, "聲音和畫面一樣長")
        XCTAssertEqual(audioRange.start.seconds, videoRange.start.seconds, accuracy: 0.05, "聲音和畫面同時開始")

        // 每段的聲音落在自己那段（看音高）。
        let firstHertz = try await hertz(output, from: 0.3, length: 1.4)
        let secondHertz = try await hertz(output, from: 2.15, length: 1.2)
        let thirdHertz = try await hertz(output, from: 3.65, length: 0.7)
        XCTAssertEqual(firstHertz, 440, accuracy: 30, "0.3–1.7 秒應該是第一段的 440 Hz")
        XCTAssertEqual(secondHertz, 880, accuracy: 40, "2.15–3.35 秒應該是第二段的 880 Hz")
        XCTAssertEqual(thirdHertz, 220, accuracy: 30, "3.65–4.35 秒應該是第三段的 220 Hz")

        // 畫面在接點換段：第 k 格的灰階是 k。1.9 秒是第一段第 57 格、2.1 秒是第二段第 3 格；
        // 3.4 秒是第二段第 42 格、3.6 秒是第三段第 18 格（從 0.5 秒裁起）、4.4 秒是第三段第 42 格。
        let beforeFirstJoin = try await gray(output, at: 1.9)
        let afterFirstJoin = try await gray(output, at: 2.1)
        let beforeSecondJoin = try await gray(output, at: 3.4)
        let afterSecondJoin = try await gray(output, at: 3.6)
        let thirdLate = try await gray(output, at: 4.4)
        XCTAssertGreaterThan(beforeFirstJoin - afterFirstJoin, 25, "第一個接點：\(beforeFirstJoin) → \(afterFirstJoin)")
        XCTAssertGreaterThan(beforeSecondJoin - afterSecondJoin, 12, "第二個接點：\(beforeSecondJoin) → \(afterSecondJoin)")
        XCTAssertGreaterThan(thirdLate - afterSecondJoin, 12, "第三段照格數往上：\(afterSecondJoin) → \(thirdLate)")
    }

    /// from 秒起 length 秒的聲音大約幾 Hz（數過零的次數）。讀成單聲道 44.1k。
    private func hertz(_ url: URL, from start: Double, length: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let rate: Double = 44100
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: length, preferredTimescale: 600))
        XCTAssertTrue(reader.startReading())
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let size = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: size / 4)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: raw.baseAddress!)
            }
            samples += chunk
        }
        guard samples.count > 1 else { return 0 }
        var crossings = 0
        for index in 1..<samples.count where (samples[index - 1] < 0) != (samples[index] < 0) {
            crossings += 1
        }
        return Double(crossings) / 2 / (Double(samples.count) / rate)
    }

    /// 某一刻那一格縮成 8×8 之後的平均灰階（綠色那一層）。
    private func gray(_ url: URL, at seconds: Double) async throws -> Double {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image: CGImage = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: 8, height: 8, bitsPerComponent: 8,
                                          bytesPerRow: 8 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        guard drawn else { throw MovieError(reason: "畫不出來") }
        var sum = 0
        for index in stride(from: 1, to: pixels.count, by: 4) {
            sum += Int(pixels[index])
        }
        return Double(sum) / 64
    }
}
