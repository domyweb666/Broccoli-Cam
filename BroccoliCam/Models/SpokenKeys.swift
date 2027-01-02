import Foundation

/// 把文字轉成「比對用的音」序列：只留會唸出來的字，中文字轉成不帶聲調的拼音（怎麼轉在 SpokenLanguage）。
/// 語音辨識常把字認成同音字（的／得、在／再），用音比對才對得上稿子。
enum SpokenKeys {
    struct Key {
        /// 比對用的值：中文和數字是拼音，英文是小寫字母。
        let value: String
        /// 這個字在原文裡的位置（UTF-16）。
        let utf16Offset: Int
    }

    /// 同一個字在不同語言是不同的音，鑰匙要帶語言。
    private struct CacheKey: Hashable {
        let language: String
        let character: Character
    }

    private static var cache: [CacheKey: String] = [:]
    private static let lock = NSLock()

    static func keys(of text: String, language: SpokenLanguage = .current) -> [Key] {
        if let cut = language.words { return keys(of: text, words: cut) }
        var result: [Key] = []
        var offset = 0
        for character in text {
            if let value = key(for: character, language: language) {
                result.append(Key(value: value, utf16Offset: offset))
            }
            offset += character.utf16.count
        }
        return result
    }

    /// 一個單字一個，位置是單字的第一個字。
    private static func keys(of text: String, words cut: ([Character]) -> [SpokenWord]) -> [Key] {
        let characters: [Character] = Array(text)
        var offsets: [Int] = []
        offsets.reserveCapacity(characters.count)
        var offset = 0
        for character in characters {
            offsets.append(offset)
            offset += character.utf16.count
        }
        return cut(characters).map { Key(value: $0.value, utf16Offset: offsets[$0.range.lowerBound]) }
    }

    /// 跟讀用的音。日文轉成讀音，英文把聽起來一樣的換成同一個，國語和 keys 一樣。
    static func followKeys(of text: String, language: SpokenLanguage = .current) -> [Key] {
        if let read = language.followKeys { return read(text) }
        let all: [Key] = keys(of: text, language: language)
        guard language.usesWords else { return all }
        return all.map { Key(value: language.looseSound($0.value), utf16Offset: $0.utf16Offset) }
    }

    /// 一段字裡的單字。不用單字比對的語言是空的。
    static func words(in text: [Character], language: SpokenLanguage) -> [SpokenWord] {
        language.words?(text) ?? []
    }

    /// 會唸出來的字（不是標點、空白）。哪一種語言都一樣。
    static func isSpoken(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// 有幾個會唸出來的字，也就是 keys 有幾個。
    static func count(in text: String, language: SpokenLanguage = .current) -> Int {
        if let cut = language.words { return cut(Array(text)).count }
        return text.reduce(0) { $0 + (isSpoken($1) ? 1 : 0) }
    }

    /// 標點和空白回傳 nil。
    static func key(for character: Character, language: SpokenLanguage = .current) -> String? {
        guard isSpoken(character) else { return nil }
        if let digit = language.digitSounds[character] { return digit }
        if character.isASCII {
            return String(character).lowercased()
        }
        let place = CacheKey(language: language.id, character: character)
        lock.lock()
        let cached = cache[place]
        lock.unlock()
        if let cached { return cached }

        let value = language.sound(character)

        lock.lock()
        cache[place] = value
        lock.unlock()
        return value
    }

    /// 中文字轉成不帶聲調的拼音。
    static func pinyin(_ character: Character) -> String {
        let source = String(character)
        let latin = source.applyingTransform(.mandarinToLatin, reverse: false) ?? source
        let plain = (latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        return plain.isEmpty ? source : plain
    }
}

/// 整篇稿子比對用的音和句子邊界。
/// 長稿第一次轉拼音、找句尾要一點時間，以前在開始跟讀那一刻（主執行緒）才算，按下錄影會頓一下。
/// 換稿時先在背景算好放這裡，開始跟讀時直接拿；還沒算好就當下算，結果和以前一模一樣。
/// 可以在任何執行緒呼叫。
final class SpokenScriptCache {
    static let shared = SpokenScriptCache()

    struct Entry {
        let keys: [SpokenKeys.Key]
        let stops: [SpeechLead.Stop]
    }

    /// 哪種語言、稿子全文。
    private struct Key: Hashable {
        let language: String
        let text: String
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    /// 最近一次換稿要的那幾段。背景算好時已經換掉的就不留。
    private var wanted: Set<Key> = []
    private let queue = DispatchQueue(label: "org.domyweb.broccolicam.spoken-keys", qos: .utility)
    /// 當下算的也會留著，太多就只留最近一次換稿要的。
    private static let limit = 24

    private init() {}

    /// 換稿了：這幾段先在背景算好。不在這批裡的舊結果丟掉。
    func prepare(_ texts: [String], language: SpokenLanguage = .current) {
        let next: Set<Key> = Set(texts.filter { !$0.isEmpty }.map { Key(language: language.id, text: $0) })
        lock.lock()
        wanted = next
        entries = entries.filter { next.contains($0.key) }
        let missing = next.filter { entries[$0] == nil }
        lock.unlock()
        guard !missing.isEmpty else { return }
        queue.async {
            for key in missing {
                self.lock.lock()
                let needed = self.wanted.contains(key) && self.entries[key] == nil
                self.lock.unlock()
                guard needed else { continue }
                let entry = Self.compute(key.text, language: language)
                self.lock.lock()
                if self.wanted.contains(key) { self.entries[key] = entry }
                self.lock.unlock()
            }
        }
    }

    /// 這篇稿子的音和句子邊界。背景還沒算好就當下算。
    func entry(for text: String, language: SpokenLanguage = .current) -> Entry {
        let key = Key(language: language.id, text: text)
        lock.lock()
        let known = entries[key]
        lock.unlock()
        if let known { return known }
        let entry = Self.compute(text, language: language)
        lock.lock()
        if entries.count >= Self.limit {
            let keep = wanted
            entries = entries.filter { keep.contains($0.key) }
        }
        entries[key] = entry
        lock.unlock()
        return entry
    }

    func keys(for text: String, language: SpokenLanguage = .current) -> [SpokenKeys.Key] {
        entry(for: text, language: language).keys
    }

    private static func compute(_ text: String, language: SpokenLanguage) -> Entry {
        let keys = SpokenKeys.followKeys(of: text, language: language)
        return Entry(keys: keys, stops: SpeechLead.sentenceStops(in: text, keys: keys, language: language))
    }
}
