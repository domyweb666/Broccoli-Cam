import AVFoundation
import Foundation
import Network
import Speech

/// 影片和稿子變成一句一句的字幕。逐段比：每段只拿自己的稿子對自己的聲音，重錄造成的錯位不會跨段。
/// 可以取消：取消呼叫它的 Task，會丟 CancellationError。
enum CaptionBuilder {
    typealias Clip = (url: URL, clip: CaptionClip, offset: Double, duration: Double)

    /// CaptionRecognition.engine 是這個字，代表這次沒有辨識。
    static let noEngine = "沒有辨識" // i18n: 存檔，拿來比對
    /// 切段辨識時前後重疊幾秒。切點剛好在一個詞中間的話兩邊都會聽錯，重疊了就各取沒被切到的那邊。
    private static let overlap = 2.0
    /// 連續幾次失敗就不再試，多半是沒有網路或用完當天的次數。
    private static let maxFailures = 3

    /// log 和 progress（0 到 1）在背景執行緒呼叫。錄完檢查聽過的段落直接拿來用，fresh 是一律重新辨識。
    /// hearings 是各段聽到的字，沒辨識的是 nil。maxChars 給設定裡的值（中文字），別的語言在這裡換算。
    static func build(clips: [Clip], maxChars: Int, fresh: Bool = false, language: SpokenLanguage = .current,
                      log: @escaping (String) -> Void,
                      progress: @escaping (Double) -> Void) async throws
        -> (lines: [CaptionLine], recognition: CaptionRecognition, hearings: [TakeHearing?]) {
        guard !clips.isEmpty else { throw SubtitleError.nothingToWrite }
        var remembered: [Int: Hearing] = [:]
        if !fresh {
            for (index, item) in clips.enumerated() {
                if let known = await recall(item, language: language) { remembered[index] = known }
            }
        }
        var engine = Engine.off
        // 全部聽過就不碰辨識，沒有網路也做得出來。
        let mustListen: Bool = remembered.count < clips.count
        if mustListen {
            engine = try await Engine.prepare(language)
            if engine.isOff {
                // 有稿子就照字數平均排時間，還是給得出字幕；沒稿子就真的做不了。
                guard !remembered.isEmpty || clips.contains(where: { hasWords($0.clip.script) }) else {
                    throw SubtitleError.unavailable(language.id)
                }
                log("字幕：語音辨識不可用，照字數平均排時間")
            }
        }
        if !remembered.isEmpty { log("字幕：\(remembered.count) 段沿用錄完檢查聽到的字") }
        // 有段落要聽卻不能辨識。有的段沿用聽過的，其他段沒辨識的原因一樣要講。
        let isOff: Bool = mustListen && engine.isOff

        let total = max(0.1, clips.reduce(0) { $0 + $1.duration })
        var done = 0.0
        var lines: [CaptionLine] = []
        var recognition = CaptionRecognition(engine: noEngine, onDevice: false, language: language.id)
        var keyCount = 0
        var hitCount = 0
        var wordCount = 0
        var confidences: [Double] = []
        var lastError: Error?
        var hasAudio = false
        var hearings: [TakeHearing?] = []
        progress(0)

        for (index, item) in clips.enumerated() {
            try Task.checkCancellation()
            let before = done
            let hearing: Hearing
            if let known = remembered[index] {
                hearing = known
                hearings.append(item.clip.hearing)
            } else {
                hearing = try await listen(item, engine: engine, language: language) { seconds in
                    progress(min(0.98, (before + seconds) / total))
                }
                hearings.append(record(hearing, duration: item.duration, language: language))
            }
            done += item.duration
            progress(min(0.98, done / total))
            hasAudio = hasAudio || hearing.hasAudio
            if let error = hearing.error { lastError = error }
            if let info = hearing.info {
                recognition.engine = info.engine
                recognition.onDevice = info.onDevice
            }
            wordCount += hearing.words.count
            confidences.append(contentsOf: hearing.words.compactMap { $0.confidence })

            let outcome = CaptionAligner.lines(script: item.clip.script, words: hearing.words.map { $0.word },
                                               failed: hearing.failed, duration: item.duration,
                                               maxChars: language.lineWidth(setting: maxChars), language: language,
                                               boundaries: { CaptionBreaker.wordBoundaries($0, language: language) })
            // 幾乎沒聽到的不交出去，下次才會再聽。
            if outcome.heardLittle(words: hearing.words.count, duration: item.duration) { hearings[index] = nil }
            keyCount += outcome.keyCount
            hitCount += outcome.hitCount
            for line in outcome.lines {
                lines.append(shifted(line, by: item.offset))
            }
            for range in hearing.failed {
                recognition.failedRanges.append((range.lowerBound + item.offset)...(range.upperBound + item.offset))
            }
            log("字幕第 \(index + 1) 段：" + summary(outcome, failures: hearing.failed.count))
        }

        guard hasAudio else { throw SubtitleError.noAudio }
        if keyCount > 0 { recognition.coverage = Double(hitCount) / Double(keyCount) }
        let mean = confidences.isEmpty ? "沒給" : String(format: "%.2f", confidences.reduce(0, +) / Double(confidences.count)) // i18n: 除錯紀錄
        log("字幕辨識：\(recognition.engine)，\(wordCount) 個詞，平均信心 \(mean)，失敗 \(recognition.failedRanges.count) 處"
            + (lastError.map { "（\($0.localizedDescription)）" } ?? ""))
        guard lines.contains(where: { !$0.text.isEmpty }) else {
            if let lastError { throw SubtitleError.failed(lastError.localizedDescription) }
            throw SubtitleError.nothingToWrite
        }
        if isOff || lines.allSatisfy({ $0.status == .unrecognized }) {
            recognition.problem = await problem(isOff, lastError, onDevice: recognition.onDevice,
                                                language: language).rawValue
        }
        progress(1)
        if followsSpeech { lines = lines.map(speechFirst) }
        return (lines, recognition, hearings)
    }

    // MARK: - 以語音為主

    /// 字幕照實際講的字（設定「字幕照我實際講的字」，預設開）。跑單元測試時照舊，測試寫的是稿子為主的規則。
    static var followsSpeech: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
        return (UserDefaults.standard.object(forKey: "captionsFollowSpeech") as? Bool) ?? true
    }

    /// 一句改成以語音為主：有聽到的就用聽到的字，算看過；沒講的藏起來；只有沒辨識到的還要人看。
    /// 狀態不改，剪一剪靠「漏講」找要補錄的句子。
    static func speechFirst(_ line: CaptionLine) -> CaptionLine {
        var result = line
        let heard: String = (line.heardText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch line.status {
        case .matched:
            // 對上了但數字或字可能不一樣：照講的。
            if line.doubt != nil, !heard.isEmpty {
                result.text = heard
                result.clearDoubt()
            }
        case .uncertain:
            if !heard.isEmpty {
                result.text = heard
                result.clearDoubt()
            }
            result.isConfirmed = !heard.isEmpty
        case .missing:
            result.isHidden = true
            result.isConfirmed = true
        case .extra, .heard:
            result.isConfirmed = true
        case .unrecognized:
            break
        }
        return result
    }

    // MARK: - 錄完檢查

    /// 現在能不能直接聽，不會跳出權限視窗。
    static var canListenQuietly: Bool {
        #if targetEnvironment(simulator)
        if FakeCaptionRecognizer.scenario != nil { return true }
        #endif
        return SpeechFollower.isAuthorized
    }

    /// 只聽一支影片，不排字幕。聽不成就丟錯；只聽到一部分的，失敗的範圍會寫在裡面。
    static func hear(_ url: URL, script: String, language: SpokenLanguage = .current) async throws -> TakeHearing {
        guard canListenQuietly else { throw SubtitleError.notAuthorized }
        let engine = try await Engine.prepare(language)
        guard !engine.isOff else { throw SubtitleError.unavailable(language.id) }
        guard let span = try await fileSpan(AVURLAsset(url: url)) else { throw SubtitleError.noAudio }
        let duration: Double = span.upperBound - span.lowerBound
        let clip = CaptionClip(file: url.lastPathComponent, start: nil, end: nil, script: script)
        let item: Clip = (url: url, clip: clip, offset: 0, duration: duration)
        let hearing = try await listen(item, engine: engine, language: language) { _ in }
        guard let result = record(hearing, duration: duration, language: language) else { throw SubtitleError.noAudio }
        return result
    }

    /// 換成影片檔自己的秒數留著。沒有真的聽到的是 nil。
    private static func record(_ hearing: Hearing, duration: Double, language: SpokenLanguage) -> TakeHearing? {
        guard hearing.hasAudio, let info = hearing.info else { return nil }
        let start: Double = hearing.start
        let words: [CaptionWord] = hearing.words.map { heard in
            CaptionWord(text: heard.word.text, start: heard.word.start + start, end: heard.word.end + start)
        }
        let failed: [ClosedRange<Double>] = hearing.failed.map { range in
            (range.lowerBound + start)...(range.upperBound + start)
        }
        return TakeHearing(words: words, failed: failed, engine: info.engine, onDevice: info.onDevice,
                           fileLength: hearing.fileLength, from: start, to: start + duration, language: language.id)
    }

    /// 這一段之前聽過、而且整段都聽成了，就換成這一段的秒數拿來用。裁掉的地方的字不要。
    /// 當成別種語言聽的不能用，要重新聽。
    private static func recall(_ item: Clip, language: SpokenLanguage) async -> Hearing? {
        guard let known = item.clip.hearing, known.isComplete, known.languageID == language.id else { return nil }
        guard let found = try? await fileSpan(AVURLAsset(url: item.url)) else { return nil }
        let span: ClosedRange<Double> = found
        let start: Double = fileStart(span, item.clip)
        guard abs(span.upperBound - known.fileLength) <= 0.1, known.from <= start + 0.1,
              known.to >= start + item.duration - 0.1 else { return nil }
        var hearing = Hearing()
        hearing.start = start
        hearing.fileLength = known.fileLength
        hearing.info = CaptionRecognizerInfo(engine: known.engine, onDevice: known.onDevice, maxSeconds: nil)
        hearing.words = known.words.compactMap { word -> HeardWord? in
            let middle: Double = (word.start + word.end) / 2 - start
            guard middle >= 0, middle <= item.duration else { return nil }
            let moved = CaptionWord(text: word.text, start: max(0, word.start - start),
                                    end: min(item.duration, word.end - start))
            return HeardWord(word: moved, confidence: nil)
        }
        // 留下來的範圍裡一個字都沒有，等於沒聽到。
        guard !hearing.words.isEmpty || !hasWords(item.clip.script) else { return nil }
        return hearing
    }

    /// 整支都沒聽到，是卡在哪裡。查得出來的才講，不要什麼都說成沒網路。
    private static func problem(_ isOff: Bool, _ error: Error?, onDevice: Bool,
                                language: SpokenLanguage) async -> CaptionProblem {
        if isOff {
            #if targetEnvironment(simulator)
            if let scenario = FakeCaptionRecognizer.scenario {
                return scenario.contains("offline") ? .noNetwork : .unavailable
            }
            #endif
            let online = await isOnline()
            return SystemCaptionRecognizer.needsNetwork(language: language) && !online ? .noNetwork : .unavailable
        }
        // 沒有錯誤卻整支沒辨識，是有稿子的段落沒有聲音。
        guard let error else { return .noSound }
        if case CaptionRecognizerError.cannotReadAudio = error { return .noSound }
        if !onDevice {
            let online = await isOnline()
            if !online || (error as NSError).code == NSURLErrorNotConnectedToInternet { return .noNetwork }
        }
        if case CaptionRecognizerError.timedOut = error { return .timedOut }
        return .failed
    }

    /// 現在連不連得上網。
    private static func isOnline() async -> Bool {
        for await path in NWPathMonitor() {
            return path.status == .satisfied
        }
        return true
    }

    private static func hasWords(_ script: String) -> Bool {
        script.contains { SpokenKeys.isSpoken($0) }
    }

    /// 這一段的秒數換成整支影片的秒數。
    private static func shifted(_ line: CaptionLine, by offset: Double) -> CaptionLine {
        var moved = line
        moved.start += offset
        moved.end += offset
        moved.doubtTime = moved.doubtTime.map { $0 + offset }
        for index in moved.words.indices {
            moved.words[index].start += offset
            moved.words[index].end += offset
        }
        return moved
    }

    // i18n-off: 除錯紀錄
    private static func summary(_ outcome: CaptionAligner.Outcome, failures: Int) -> String {
        func count(_ status: CaptionStatus) -> Int { outcome.lines.filter { $0.status == status }.count }
        var text = "\(outcome.lines.count) 句，對上 \(outcome.hitCount)/\(outcome.keyCount) 字"
        text += "，要確認 \(count(.uncertain))、漏講 \(count(.missing))、多講 \(count(.extra))"
        text += "、沒辨識 \(count(.unrecognized))、直接聽 \(count(.heard))"
        if failures > 0 { text += "，失敗 \(failures) 處" }
        if outcome.isSparse { text += "，幾乎沒聽到" }
        return text
    }
    // i18n-on

    // MARK: - 引擎

    /// 這支手機現在有沒有引擎可以辨識。不問權限。
    static func hasEngine(language: SpokenLanguage = .current) async -> Bool {
        if SystemCaptionRecognizer(language: language) != nil { return true }
        return await CaptionEngines.modern(language: language) != nil
    }

    private enum Engine {
        case off
        case system(CaptionRecognizing)
        /// iOS 26 的新引擎。fallback 是舊引擎：新的沒聽成就整段換它重聽，舊的現在不能用是 nil。
        case modern(CaptionRecognizing, fallback: CaptionRecognizing?)
        #if targetEnvironment(simulator)
        case fake(Set<String>)
        #endif

        var isOff: Bool {
            if case .off = self { return true }
            return false
        }

        /// 沒有權限會丟 SubtitleError.notAuthorized。
        static func prepare(_ language: SpokenLanguage) async throws -> Engine {
            #if targetEnvironment(simulator)
            if let scenario = FakeCaptionRecognizer.scenario {
                let off = scenario.contains("offline") || scenario.contains("unavailable")
                return off ? .off : .fake(scenario)
            }
            #endif
            guard await authorize() else { throw SubtitleError.notAuthorized }
            let system: SystemCaptionRecognizer? = SystemCaptionRecognizer(language: language)
            // 新引擎要查得到這種語言、模型也裝好了才有；沒有就和以前一樣只用舊引擎。
            if let modern = await CaptionEngines.modern(language: language) { return .modern(modern, fallback: system) }
            if let system { return .system(system) }
            return .off
        }

        private static func authorize() async -> Bool {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        }
    }

    // MARK: - 聽一段

    private struct Hearing {
        /// 時間是這一段自己的秒數。
        var words: [HeardWord] = []
        var failed: [ClosedRange<Double>] = []
        var hasAudio = true
        var error: Error?
        var info: CaptionRecognizerInfo?
        /// 這一段從影片檔的第幾秒開始、檔案的畫面到第幾秒。
        var start = 0.0
        var fileLength = 0.0
    }

    private struct Chunk {
        let start: Double
        let end: Double
        var words: [HeardWord] = []
        /// 聽到第幾秒為止。整塊失敗是 nil。
        var heardTo: Double?
    }

    /// 影片檔畫面的範圍（秒）。
    private static func fileSpan(_ asset: AVAsset) async throws -> ClosedRange<Double>? {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let range = try await track.load(.timeRange)
        let lower = range.start.seconds
        let upper = range.end.seconds
        guard lower.isFinite, upper.isFinite, upper >= lower else { return nil }
        return lower...upper
    }

    /// 這一段在影片檔裡的起點。規則和接片一樣：裁完太短就整段保留。
    private static func fileStart(_ span: ClosedRange<Double>?, _ clip: CaptionClip) -> Double {
        guard let span else { return clip.start ?? 0 }
        let start = max(span.lowerBound, clip.start ?? span.lowerBound)
        let end = min(span.upperBound, clip.end ?? span.upperBound)
        return end - start < 0.5 ? span.lowerBound : start
    }

    private static func listen(_ item: Clip, engine: Engine, language: SpokenLanguage,
                               tick: (Double) -> Void) async throws -> Hearing {
        let asset = AVURLAsset(url: item.url)
        let hasScript = hasWords(item.clip.script)
        let span = try await fileSpan(asset)
        let start = fileStart(span, item.clip)
        var lower = 0.0
        var upper = item.duration
        let available: CaptionRecognizing?
        var fallback: CaptionRecognizing?

        switch engine {
        case .off:
            available = nil
        case .system(let system):
            available = system
        case .modern(let modern, let legacy):
            available = modern
            fallback = legacy
        #if targetEnvironment(simulator)
        case .fake(let scenario):
            available = FakeCaptionRecognizer(script: item.clip.script, start: start, duration: item.duration,
                                              scenario: scenario, language: language)
        #endif
        }

        #if targetEnvironment(simulator)
        let needsAudio = FakeCaptionRecognizer.scenario == nil
        #else
        let needsAudio = true
        #endif
        if needsAudio {
            var isSilent = true
            if let track = try await asset.loadTracks(withMediaType: .audio).first {
                let range = try await track.load(.timeRange)
                lower = max(0, range.start.seconds - start)
                upper = min(item.duration, range.end.seconds - start)
                isSilent = upper - lower <= 0.05
            }
            if isSilent {
                // 沒有聲音的一段：有稿子就標成沒辨識讓人看，沒稿子就不用字幕。
                var hearing = Hearing()
                hearing.hasAudio = false
                if hasScript { hearing.failed = [0...max(0, item.duration)] }
                return hearing
            }
        }
        guard let first = available else {
            var hearing = Hearing()
            hearing.failed = [0...max(0, item.duration)]
            return hearing
        }

        var recognizer: CaptionRecognizing = first
        // 新引擎可能要換舊引擎重聽，聽成了才報進度，進度條不會倒退。
        var swept = try await sweep(first, asset: asset, start: start, lower: lower, upper: upper,
                                    hasScript: hasScript, reports: fallback == nil, tick: tick)
        if let legacy = fallback {
            let isFailed: Bool = swept.error != nil || swept.chunks.contains(where: { $0.heardTo == nil })
            let count: Int = swept.chunks.reduce(0) { $0 + $1.words.count }
            if CaptionEngines.needsLegacy(failed: isFailed, wordCount: count) {
                let again = try await sweep(legacy, asset: asset, start: start, lower: lower, upper: upper,
                                            hasScript: hasScript, reports: true, tick: tick)
                // 新引擎順利聽完只是沒有字、舊引擎反而出錯，就留新引擎的（當成沒人講話）。
                if again.error == nil || isFailed {
                    recognizer = legacy
                    swept = again
                }
            } else {
                tick(upper)
            }
        }

        var hearing = Hearing()
        hearing.words = spliced(swept.chunks)
        hearing.failed = gaps(swept.chunks, lower: lower, upper: upper)
        hearing.error = swept.error
        hearing.info = recognizer.info
        hearing.start = start
        hearing.fileLength = span?.upperBound ?? 0
        return hearing
    }

    /// 用一個引擎把 lower 到 upper 聽完，引擎一次聽不了那麼長就切塊。reports 關掉就不報進度。
    private static func sweep(_ recognizer: CaptionRecognizing, asset: AVAsset, start: Double, lower: Double,
                              upper: Double, hasScript: Bool, reports: Bool,
                              tick: (Double) -> Void) async throws -> (chunks: [Chunk], error: Error?) {
        var chunks: [Chunk] = []
        var failures = 0
        var lastError: Error?
        var cursor = lower
        while true {
            try Task.checkCancellation()
            var end = upper
            if let most = recognizer.info.maxSeconds { end = min(upper, cursor + most) }
            var chunk = Chunk(start: cursor, end: end)
            if failures < maxFailures {
                let heard = try await hear(recognizer, asset: asset, from: start + cursor, seconds: end - cursor,
                                           hasScript: hasScript)
                chunk.words = heard.words.map { moved($0, by: cursor) }
                chunk.heardTo = heard.seconds.map { min(end, cursor + $0) }
                failures = heard.error == nil ? 0 : failures + 1
                if let error = heard.error { lastError = error }
            }
            chunks.append(chunk)
            if reports { tick(end) }
            if end >= upper - 0.05 { break }
            cursor = max(cursor + 1, end - overlap)
        }
        return (chunks, lastError)
    }

    private static func moved(_ heard: HeardWord, by offset: Double) -> HeardWord {
        var result = heard
        result.word.start += offset
        result.word.end += offset
        return result
    }

    /// 辨識一塊。seconds 是聽到第幾秒為止，整塊失敗是 nil。連網的失敗了再試一次。
    private static func hear(_ recognizer: CaptionRecognizing, asset: AVAsset, from start: Double, seconds: Double,
                             hasScript: Bool) async throws -> (words: [HeardWord], seconds: Double?, error: Error?) {
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                duration: CMTime(seconds: seconds, preferredTimescale: 600))
        var tries = recognizer.info.onDevice ? 1 : 2
        while true {
            do {
                let words = try await recognizer.transcribe(asset: asset, range: range)
                return (words, seconds, nil)
            } catch let error as CancellationError {
                throw error
            } catch CaptionRecognizerError.noSpeech {
                return ([], seconds, nil)
            } catch CaptionRecognizerError.maybeSilent where !hasScript {
                // 沒稿子就沒有漏講這回事，當成沒人講話。有稿子的不能猜，往下算失敗。
                return ([], seconds, nil)
            } catch {
                try Task.checkCancellation()
                tries -= 1
                if tries > 0 {
                    try await Task.sleep(nanoseconds: 800_000_000)
                    continue
                }
                if case CaptionRecognizerError.partial(let words, _) = error {
                    return (words, words.map { $0.word.end }.max(), error)
                }
                return ([], nil, error)
            }
        }
    }

    /// 重疊的地方從中間接起來，前後各取離自己切點遠的詞。
    private static func spliced(_ chunks: [Chunk]) -> [HeardWord] {
        var result: [HeardWord] = []
        var floor = -Double.infinity
        for (index, chunk) in chunks.enumerated() {
            guard let heardTo = chunk.heardTo else {
                floor = -Double.infinity
                continue
            }
            var ceiling = Double.infinity
            if index + 1 < chunks.count, chunks[index + 1].heardTo != nil, chunks[index + 1].start < heardTo {
                ceiling = (chunks[index + 1].start + heardTo) / 2
            }
            for heard in chunk.words {
                let middle = (heard.word.start + heard.word.end) / 2
                if middle >= floor, middle < ceiling { result.append(heard) }
            }
            floor = ceiling.isFinite ? ceiling : -Double.infinity
        }
        return result
    }

    /// 沒有任何一塊聽到的時間。
    private static func gaps(_ chunks: [Chunk], lower: Double, upper: Double) -> [ClosedRange<Double>] {
        var result: [ClosedRange<Double>] = []
        var covered = lower
        for chunk in chunks {
            guard let heardTo = chunk.heardTo else { continue }
            if chunk.start - covered >= 0.3 { result.append(covered...chunk.start) }
            covered = max(covered, heardTo)
        }
        if upper - covered >= 0.3 { result.append(covered...upper) }
        return result
    }
}
