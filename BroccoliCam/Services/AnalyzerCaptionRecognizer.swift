import AVFoundation
import Foundation
import Speech

/// 新引擎回來的一小截字。時間是聲音檔的秒數，沒給就是 nil。
struct AnalyzerRun: Equatable, Sendable {
    let text: String
    let start: Double?
    let end: Double?
    /// 0 到 1。沒給就是 nil。
    let confidence: Double?
}

/// 新引擎定稿的一段話。start、end 是整段的時間，裡面的字沒帶時間時拿它來攤。
struct AnalyzerPhrase: Equatable, Sendable {
    let start: Double
    let end: Double
    let runs: [AnalyzerRun]
}

/// 字幕用哪個辨識引擎，還有新引擎的結果怎麼換成和舊引擎一樣的字。純邏輯，iOS 17 也編得過。
enum CaptionEngines {
    /// 測試用：設 debugLegacyCaptions 就一律用舊引擎，好比較兩邊。
    static var forcesLegacy: Bool {
        UserDefaults.standard.bool(forKey: "debugLegacyCaptions")
    }

    /// 系統會給「差不多的語言」，回來的要是繁體台灣的國語才算，免得拿到簡體或台語。
    static func isTaiwanMandarin(_ locale: Locale) -> Bool {
        let code: String = locale.language.languageCode?.identifier ?? ""
        guard code == "zh" || code == "cmn" else { return false }
        let full: String = locale.language.maximalIdentifier
        return full.contains("Hant") && full.contains("TW")
    }

    /// 新引擎要這支手機能跑、對得到要的語言、模型也裝好了才用，少一樣就用舊引擎。
    static func usesModern(forcesLegacy: Bool, isAvailable: Bool, matched: Locale?, isInstalled: Bool,
                           language: SpokenLanguage = .current) -> Bool {
        guard !forcesLegacy, isAvailable, isInstalled, let matched else { return false }
        return language.matchesRecognizer(matched)
    }

    /// 新引擎聽完要不要用舊引擎重聽。一個字都沒有也重聽：分不出是真的沒人講話，還是新引擎沒作用。
    static func needsLegacy(failed: Bool, wordCount: Int) -> Bool {
        failed || wordCount == 0
    }

    /// 這支手機現在能用的新引擎。系統太舊、不支援這種語言、模型還沒裝好都是 nil。
    static func modern(language: SpokenLanguage = .current) async -> CaptionRecognizing? {
        guard !forcesLegacy else { return nil }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return await AnalyzerCaptionRecognizer.make(language: language)
        }
        #endif
        return nil
    }

    // MARK: - 換成聽到的字

    /// 新引擎一截可能是好幾個字，還帶標點。切成和舊引擎一樣：中文一個字一個詞、連著的英數一個詞、不要標點，
    /// 時間照字數平均分。duration 是這段聲音多長，時間不會超出去。
    static func words(from phrases: [AnalyzerPhrase], duration: Double,
                      language: SpokenLanguage = .current) -> [HeardWord] {
        let limit: Double = max(0, duration)
        var result: [HeardWord] = []
        for phrase in phrases {
            var spoken: [(pieces: [String], run: AnalyzerRun)] = []
            for run in phrase.runs {
                let found: [String] = pieces(run.text, language: language)
                if !found.isEmpty { spoken.append((pieces: found, run: run)) }
            }
            guard !spoken.isEmpty else { continue }
            let isTimed: Bool = spoken.allSatisfy { span(of: $0.run) != nil }
            if isTimed {
                for item in spoken {
                    guard let time = span(of: item.run) else { continue }
                    result.append(contentsOf: spread(item.pieces, over: time, confidence: item.run.confidence,
                                                     limit: limit))
                }
            } else if phrase.start.isFinite, phrase.end.isFinite, phrase.end > phrase.start {
                // 有的字沒帶時間：整段話照字數平均攤，總比丟掉好。
                let all: [String] = spoken.flatMap { $0.pieces }
                result.append(contentsOf: spread(all, over: phrase.start...phrase.end, confidence: nil, limit: limit))
            }
        }
        return result
    }

    /// 中文一個字一個詞，連著的英數算一個詞（30%、1,000），標點和空白不要。有空格的語言照空格切。
    static func pieces(_ text: String, language: SpokenLanguage = .current) -> [String] {
        guard !language.spacesWords else { return spacedPieces(text) }
        let characters: [Character] = Array(text)
        var result: [String] = []
        var canJoin = false
        for (index, character) in characters.enumerated() {
            if SpokenKeys.isSpoken(character) {
                if canJoin, character.isASCII, !result.isEmpty {
                    result[result.count - 1].append(character)
                } else {
                    result.append(String(character))
                }
                canJoin = character.isASCII
                continue
            }
            let isNextDigit: Bool = index + 1 < characters.count && characters[index + 1].isASCII
                && characters[index + 1].isNumber
            if canJoin, !result.isEmpty, character == "%" {
                result[result.count - 1].append(character)
                canJoin = false
            } else if canJoin, !result.isEmpty, isNextDigit, [".", ",", ":"].contains(character) {
                result[result.count - 1].append(character)
            } else {
                canJoin = false
            }
        }
        return result
    }

    /// 照空格切，去掉頭尾的標點，don't、1,000、well-known 都是一個詞。$20、50%、#1 的符號跟著數字留著。
    private static func spacedPieces(_ text: String) -> [String] {
        let marks: Set<Character> = ["$", "£", "€", "¥", "₩", "#"]
        return text.split { $0.isWhitespace || "—–…".contains($0) }.compactMap { part -> String? in
            let token: [Character] = Array(part)
            guard var first = token.firstIndex(where: { SpokenKeys.isSpoken($0) }),
                  var last = token.lastIndex(where: { SpokenKeys.isSpoken($0) }) else { return nil }
            if first > 0, token[first].isNumber, marks.contains(token[first - 1]) { first -= 1 }
            if last + 1 < token.count, token[last].isNumber, token[last + 1] == "%" { last += 1 }
            // U.S.、a.m. 最後那一點是寫法的一部分。
            let letters: [Character] = Array(token[first...last])
            let isInitials: Bool = letters.count >= 3 && letters.indices.allSatisfy {
                $0 % 2 == 0 ? letters[$0].isLetter : letters[$0] == "."
            }
            if isInitials, last + 1 < token.count, token[last + 1] == "." { last += 1 }
            return String(token[first...last])
        }
    }

    private static func span(of run: AnalyzerRun) -> ClosedRange<Double>? {
        guard let start = run.start, let end = run.end, start.isFinite, end.isFinite, end >= start else { return nil }
        return start...end
    }

    /// 一段時間照每個詞有幾個音分下去。
    private static func spread(_ pieces: [String], over time: ClosedRange<Double>, confidence: Double?,
                               limit: Double) -> [HeardWord] {
        let counts: [Int] = pieces.map { max(1, SpokenKeys.count(in: $0)) }
        let total: Int = counts.reduce(0, +)
        guard total > 0 else { return [] }
        let each: Double = (time.upperBound - time.lowerBound) / Double(total)
        // 和舊引擎一樣，0 當作沒給。
        var known: Double?
        if let confidence, confidence > 0 { known = min(1, confidence) }
        var result: [HeardWord] = []
        var cursor: Double = time.lowerBound
        for (index, piece) in pieces.enumerated() {
            let length: Double = each * Double(counts[index])
            let start: Double = min(limit, max(0, cursor))
            let end: Double = min(limit, max(start, cursor + length))
            result.append(HeardWord(word: CaptionWord(text: piece, start: start, end: end), confidence: known))
            cursor += length
        }
        return result
    }
}

#if compiler(>=6.2)
/// iOS 26 的新語音引擎（SpeechAnalyzer 加 SpeechTranscriber），整個在手機裡做，沒有一分鐘的限制。
/// 支不支援台灣中文要到手機上才查得出來，所以只能用 make() 拿；拿不到、或聽到一半失敗，外面會退回舊引擎。
@available(iOS 26.0, *)
final class AnalyzerCaptionRecognizer: CaptionRecognizing {
    let info = CaptionRecognizerInfo(engine: "裝置端新引擎", onDevice: true, maxSeconds: nil) // i18n: 存檔、除錯紀錄
    private let locale: Locale
    private let language: SpokenLanguage

    private init(locale: Locale, language: SpokenLanguage) {
        self.locale = locale
        self.language = language
    }

    /// 查這支手機能不能用。模型還沒裝就先在背景請系統下載，這一次回 nil（用舊引擎），裝好之後才會換過來。
    static func make(language: SpokenLanguage) async -> AnalyzerCaptionRecognizer? {
        let isAvailable: Bool = SpeechTranscriber.isAvailable
        var matched: Locale?
        if isAvailable {
            matched = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale)
        }
        var isInstalled = false
        if let found = matched, language.matchesRecognizer(found) {
            let status: AssetInventory.Status = await AssetInventory.status(forModules: [module(found)])
            isInstalled = status == .installed
            if status == .supported { startDownload(found) }
        }
        guard CaptionEngines.usesModern(forcesLegacy: false, isAvailable: isAvailable, matched: matched,
                                        isInstalled: isInstalled, language: language), let locale = matched else { return nil }
        return AnalyzerCaptionRecognizer(locale: locale, language: language)
    }

    /// 不要標點、不要還沒定稿的結果；每個字要帶時間和信心。
    private static func module(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                          attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    }

    // MARK: - 模型

    private static let downloadLock = NSLock()
    private static var isDownloading = false

    /// 已經在下載就回 false。
    private static func beginDownload() -> Bool {
        downloadLock.lock()
        defer { downloadLock.unlock() }
        if isDownloading { return false }
        isDownloading = true
        return true
    }

    private static func endDownload() {
        downloadLock.lock()
        isDownloading = false
        downloadLock.unlock()
    }

    /// 請系統下載模型，不等它。下載不成就算了，下次做字幕會再問一次，這段時間都用舊引擎。
    private static func startDownload(_ locale: Locale) {
        guard beginDownload() else { return }
        Task.detached(priority: .utility) {
            if let request = try? await AssetInventory.assetInstallationRequest(supporting: [module(locale)]) {
                try? await request.downloadAndInstall()
            }
            endDownload()
        }
    }

    // MARK: - 辨識

    func transcribe(asset: AVAsset, range: CMTimeRange) async throws -> [HeardWord] {
        let audio: URL = try await SystemCaptionRecognizer.exportAudio(asset, range: range)
        defer { try? FileManager.default.removeItem(at: audio) }
        try Task.checkCancellation()

        let transcriber: SpeechTranscriber = Self.module(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let race = Race()
        let work = Task {
            do {
                let heard: [AnalyzerPhrase] = try await AnalyzerCaptionRecognizer.run(audio, transcriber: transcriber,
                                                                                      analyzer: analyzer)
                race.finish(.success(heard))
            } catch {
                race.finish(.failure(error))
            }
        }
        // 系統不回來的話不能讓使用者一直等：時間到就當失敗，外面會換舊引擎。
        let patience: Double = 60 + range.duration.seconds * 2
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
            guard !Task.isCancelled else { return }
            race.finish(.failure(CaptionRecognizerError.timedOut))
            work.cancel()
            await analyzer.cancelAndFinishNow()
        }
        defer { watchdog.cancel() }
        let phrases: [AnalyzerPhrase] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[AnalyzerPhrase], Error>) in
                race.wait(continuation)
            }
        } onCancel: {
            race.finish(.failure(CancellationError()))
            work.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
        let words: [HeardWord] = CaptionEngines.words(from: phrases, duration: range.duration.seconds,
                                                      language: language)
        // 順利聽完卻沒有字，是沒人講話。
        if words.isEmpty { throw CaptionRecognizerError.noSpeech }
        return words
    }

    /// 整個聲音檔餵進去，等全部定稿。結果的時間從聲音檔的開頭算起，和舊引擎一樣。
    private static func run(_ audio: URL, transcriber: SpeechTranscriber,
                            analyzer: SpeechAnalyzer) async throws -> [AnalyzerPhrase] {
        let file = try AVAudioFile(forReading: audio)
        let reading = Task<[AnalyzerPhrase], Error> {
            var phrases: [AnalyzerPhrase] = []
            for try await result in transcriber.results {
                guard result.isFinal else { continue }
                phrases.append(phrase(of: result))
            }
            return phrases
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                // 空的聲音檔。
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            reading.cancel()
            throw error
        }
        return try await withTaskCancellationHandler {
            try await reading.value
        } onCancel: {
            reading.cancel()
        }
    }

    /// 一段結果拆成一截一截：時間和信心掛在文字的屬性上。
    private static func phrase(of result: SpeechTranscriber.Result) -> AnalyzerPhrase {
        let text: AttributedString = result.text
        var runs: [AnalyzerRun] = []
        for piece in text.runs {
            let time: CMTimeRange? = piece[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self]
            let confidence = piece[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self]
            runs.append(AnalyzerRun(text: String(text[piece.range].characters), start: time?.start.seconds,
                                    end: time?.end.seconds, confidence: confidence.map { Double($0) }))
        }
        return AnalyzerPhrase(start: result.range.start.seconds, end: result.range.end.seconds, runs: runs)
    }

    /// 辨識做完、等太久、被取消，三個誰先到就用誰，而且只回報一次。系統卡住不回來也等得到結果。
    private final class Race: @unchecked Sendable {
        private let lock = NSLock()
        private var outcome: Swift.Result<[AnalyzerPhrase], Error>?
        private var continuation: CheckedContinuation<[AnalyzerPhrase], Error>?

        func wait(_ continuation: CheckedContinuation<[AnalyzerPhrase], Error>) {
            lock.lock()
            if let early = outcome {
                lock.unlock()
                continuation.resume(with: early)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func finish(_ result: Swift.Result<[AnalyzerPhrase], Error>) {
            lock.lock()
            if outcome != nil {
                lock.unlock()
                return
            }
            outcome = result
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
        }
    }
}
#endif
