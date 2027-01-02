import AVFoundation

enum SoundScanError: LocalizedError {
    /// 這支影片沒有聲音軌。
    case noAudio
    /// 有聲音軌，但讀不出來。
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .noAudio: return L("這支影片沒有聲音，找不到空白和停頓。")
        case .unreadable(let reason): return L("讀不到影片的聲音：\(reason)")
        }
    }
}

/// 錄完之後從檔案離線掃音量，給一鍵剪找空白和停頓。
/// 算法跟錄影當下的 AudioLevelTap 一樣（每個聲道各自算均方、取 dB、取最大聲的聲道），
/// 只是改成固定的小窗（AutoCut.levelWindow），整支掃一遍。
enum SoundLevelScanner {
    /// 掃專案的時間軸：各段照接片的排法排好、沒套剪法（原時間），和字幕句子同一個基準。
    /// 可以取消（丟 CancellationError）。沒有聲音軌丟 SoundScanError.noAudio。
    static func scan(_ project: CaptionProject, window: Double = AutoCut.levelWindow) async throws -> SoundLevels {
        let built = try await VideoStitcher.composition(CaptionBridge.stitchClips(project))
        return try await scan(built.composition, window: window)
    }

    /// 掃一支影片（或排好的時間軸）。所有聲音軌都讀，同一格取最大聲的那一條、那一個聲道。
    static func scan(_ asset: AVAsset, window: Double = AutoCut.levelWindow) async throws -> SoundLevels {
        guard window > 0 else { throw SoundScanError.unreadable(L("小窗長度不對")) }
        let tracks: [AVAssetTrack] = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw SoundScanError.noAudio }
        let length: CMTime = try await asset.load(.duration)
        guard length.isNumeric, length.seconds > 0 else { throw SoundScanError.noAudio }
        let count = Int((length.seconds / window).rounded(.up))

        var loudest = [Float](repeating: SoundLevels.silent, count: count)
        for track in tracks {
            try Task.checkCancellation()
            let levels: [Float] = try read(track, of: asset, window: window, count: count)
            for index in 0..<count where levels[index] > loudest[index] {
                loudest[index] = levels[index]
            }
        }
        return SoundLevels(window: window, decibels: loudest)
    }

    /// 讀一條聲音軌，回每一格的音量（dBFS）。沒有聲音資料的格子是 SoundLevels.silent。
    private static func read(_ track: AVAssetTrack, of asset: AVAsset, window: Double, count: Int) throws -> [Float] {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw SoundScanError.unreadable(error.localizedDescription)
        }
        // 只指定格式，取樣率和聲道數照原檔，雙聲道的兩邊才分得開。
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw SoundScanError.unreadable(L("不能讀這種聲音格式")) }
        reader.add(output)
        guard reader.startReading() else {
            throw SoundScanError.unreadable(reader.error?.localizedDescription ?? L("開不起來"))
        }
        defer { if reader.status == .reading { reader.cancelReading() } }

        // 每一格、每個聲道的平方和與樣本數。聲道數讀到第一個樣本才知道。
        var sums: [[Double]] = []
        var frames: [[Int]] = []
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            accumulate(buffer, window: window, count: count, sums: &sums, frames: &frames)
        }
        if reader.status == .failed {
            throw SoundScanError.unreadable(reader.error?.localizedDescription ?? L("讀到一半失敗"))
        }

        var levels = [Float](repeating: SoundLevels.silent, count: count)
        for (channelSums, channelFrames) in zip(sums, frames) {
            for index in 0..<count where channelFrames[index] > 0 {
                let mean: Double = channelSums[index] / Double(channelFrames[index])
                let level: Float = mean > 1e-16 ? Float(max(-160, 10 * log10(mean))) : SoundLevels.silent
                levels[index] = max(levels[index], level)
            }
        }
        return levels
    }

    /// 把一個樣本緩衝的平方和加進對應的格子。只收交錯的 Float32（上面要的格式）。
    private static func accumulate(_ buffer: CMSampleBuffer, window: Double, count: Int,
                                   sums: inout [[Double]], frames: inout [[Int]]) {
        guard CMSampleBufferDataIsReady(buffer),
              let description = CMSampleBufferGetFormatDescription(buffer),
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              basic.mFormatID == kAudioFormatLinearPCM, basic.mBitsPerChannel == 32,
              (basic.mFormatFlags & kAudioFormatFlagIsFloat) != 0, basic.mSampleRate > 0 else { return }
        let rate: Double = basic.mSampleRate
        let start: CMTime = CMSampleBufferGetPresentationTimeStamp(buffer)
        guard start.isNumeric else { return }
        let origin: Double = start.seconds

        do {
            try buffer.withAudioBufferList { (list: UnsafeMutableAudioBufferListPointer, _: CMBlockBuffer) -> Void in
                for audio in list {
                    guard let data = audio.mData else { continue }
                    let channels = max(1, Int(audio.mNumberChannels))
                    let total = Int(audio.mDataByteSize) / 4 / channels
                    guard total > 0 else { continue }
                    while sums.count < channels {
                        sums.append([Double](repeating: 0, count: count))
                        frames.append([Int](repeating: 0, count: count))
                    }
                    let samples = data.assumingMemoryBound(to: Float.self)
                    for frame in 0..<total {
                        let time: Double = origin + Double(frame) / rate
                        let index = Int((time / window).rounded(.down))
                        guard index >= 0, index < count else { continue }
                        for channel in 0..<channels {
                            let value = Double(samples[frame * channels + channel])
                            sums[channel][index] += value * value
                            frames[channel][index] += 1
                        }
                    }
                }
            }
        } catch {
            return
        }
    }
}
