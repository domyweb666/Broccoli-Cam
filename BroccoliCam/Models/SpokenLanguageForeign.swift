import Foundation
import NaturalLanguage
import Speech

// 國語以外的語言。門檻是估計值，要真機錄過再調。
extension SpokenLanguage {
    /// 英文，一個單字一個單位。辨識用手機設定的那種英文（英國、澳洲…），系統沒有就用美國的。
    static let english = SpokenLanguage(
        id: "en",
        locale: englishLocale,
        matchesRecognizer: { $0.language.languageCode?.identifier == "en" },
        charsPerMinute: 150,
        textLanguage: "en",
        tokenizerLanguage: .english,
        captionFonts: [.avenir, .helvetica, .futura, .georgia, .typewriter, .marker, .chalkboard],
        defaultFont: .avenir,
        looseSound: { EnglishSpeech.loose($0) },
        sentenceMarks: SentenceMarks.all,
        speechStops: SentenceMarks.all,
        pauseMarks: [",", ":", ";", "\u{2014}", "\u{2013}"],
        sentenceJoiner: " ",
        closers: spacedClosers,
        numberWords: { EnglishSpeech.numberWords(in: $0) },
        stopWords: EnglishSpeech.stopWords,
        words: { EnglishSpeech.words(in: $0) },
        weightlessWords: EnglishSpeech.fillers,
        faintWords: EnglishSpeech.faint,
        fillerWordPhrases: EnglishSpeech.fillerPhrases,
        wordOpposites: EnglishSpeech.opposites,
        isNegationWord: { EnglishSpeech.isNegation($0) },
        spacesWords: true,
        clingingWords: EnglishSpeech.clinging,
        sentenceEnd: { EnglishSpeech.endsSentence($0, $1) },
        match: SpokenMatchRules(matchedRatio: 0.65, missingRatio: 0.3, extraUnits: 3, shortLine: 2, sparseRate: 0.3,
                                defaultPace: 0.4, paceRange: 0.15...0.7, strayLength: 12, tinyLine: 1, retakeLine: 3),
        follow: SpokenFollowRules(tail: 6, forwardReach: 22, backReach: 25, backNeeded: 4, backMargin: 2,
                                  backMinimum: 3, anchorRelease: 12,
                                  jumps: [.init(upTo: 3, needed: 2), .init(upTo: 8, needed: 3)], farNeeded: 4,
                                  shortJump: 2, leastKeys: 2, transcriptTail: 120, dropsCutWord: true, enteredKeys: 2),
        lead: SpokenLeadRules(maxLead: 3, slowest: 1, fastest: 5, sampleJump: 8),
        lineScale: 4.0 / 3.0,
        longestLine: 21
    )

    /// 日文。字幕一字一音；跟讀轉成讀音，一拍一個。
    static let japanese = SpokenLanguage(
        id: "ja",
        locale: Locale(identifier: "ja-JP"),
        matchesRecognizer: { $0.language.languageCode?.identifier == "ja" },
        charsPerMinute: 390,
        textLanguage: "ja",
        tokenizerLanguage: .japanese,
        captionFonts: [.hiragino, .mincho, .maru],
        defaultFont: .hiragino,
        digitSounds: JapaneseSpeech.digits,
        sound: { JapaneseSpeech.sound($0) },
        sentenceMarks: ["。", "！", "？", "!", "?", "…", "⋯", "\n"], // i18n: 斷句的標點
        speechStops: ["。", "．", "？", "?", "！", "!", "…"], // i18n: 斷句的標點
        pauseMarks: ["、", "，", "：", "；", "—", "─", ",", ":", ";"], // i18n: 斷句的標點
        sentenceJoiner: "、", // i18n: 斷句的標點
        closers: JapaneseSpeech.closers,
        openers: JapaneseSpeech.openers,
        particles: JapaneseSpeech.particles,
        match: SpokenMatchRules(matchedRatio: 0.55, missingRatio: 0.2),
        follow: SpokenFollowRules(tail: 10, forwardReach: 45, backReach: 50, backNeeded: 8, backMargin: 2,
                                  backMinimum: 5, anchorRelease: 26, jumps: [.init(upTo: 18, needed: 4)], farNeeded: 6,
                                  transcriptTail: 60),
        lead: SpokenLeadRules(maxLead: 6, slowest: 3, fastest: 10, sampleJump: 18),
        followKeys: { JapaneseSpeech.followKeys(of: $0) },
        readingPerMinute: 300,
        checksTakes: false,
        picksEmphasis: false
    )

    /// 韓文，一個音節一個單位。
    static let korean = SpokenLanguage(
        id: "ko",
        locale: Locale(identifier: "ko-KR"),
        matchesRecognizer: { $0.language.languageCode?.identifier == "ko" },
        charsPerMinute: 300,
        textLanguage: "ko",
        tokenizerLanguage: .korean,
        captionFonts: [.gothic, .gothicHeavy],
        defaultFont: .gothic,
        digitSounds: KoreanSpeech.digits,
        sound: { KoreanSpeech.sound($0) },
        sentenceMarks: SentenceMarks.all,
        speechStops: SentenceMarks.all,
        pauseMarks: [",", ":", ";", "\u{2014}", "\u{2013}"],
        sentenceJoiner: " ",
        closers: spacedClosers,
        spacesWords: true,
        sentenceEnd: { KoreanSpeech.endsSentence($0, $1) },
        lead: SpokenLeadRules(maxLead: 4, slowest: 2.5, fastest: 8, sampleJump: 12),
        checksTakes: false,
        picksEmphasis: false
    )

    /// 標點後面的引號、括號。直的引號開頭結尾長一樣，前面是空白的不算（CaptionBreaker）。
    private static let spacedClosers: Set<Character> = ["\"", "'", "\u{201D}", "\u{2019}", ")", "]", "}"]

    private static let englishLocale: Locale = {
        let region: String = Locale.current.region?.identifier ?? "US"
        let wanted: String = "en-" + region
        let known: [String] = SFSpeechRecognizer.supportedLocales().map {
            $0.identifier.replacingOccurrences(of: "_", with: "-")
        }
        return Locale(identifier: known.contains(wanted) ? wanted : "en-US")
    }()
}
