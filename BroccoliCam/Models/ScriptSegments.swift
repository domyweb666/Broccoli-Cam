import Foundation

/// 錄影的一段：畫面上看的字，和對字幕、檢查用的稿子。
struct ScriptPiece: Equatable {
    /// 畫面上顯示的字。
    let text: String
    /// 照著唸的稿子。重點是用自己的話講，沒有稿子可以比，一律是空字串。
    let captionScript: String
    /// 只是提醒要講什麼的重點。
    let isPoint: Bool

    static func spoken(_ text: String) -> ScriptPiece {
        ScriptPiece(text: text, captionScript: text, isPoint: false)
    }

    static func point(_ text: String) -> ScriptPiece {
        ScriptPiece(text: text, captionScript: "", isPoint: true)
    }
}

/// 稿件分段與時長估算。
///
/// 分段由使用者自己插：單獨一行只打 `---` 就是分段點。空行、換行只是排版，照原樣顯示在提詞上，
/// 多米有時只是為了好讀才換行，不能看到空行就切段（第十三輪起；以前是空行切段）。
/// 沒有任何分段線，整份稿就是一段。舊稿的空行不會自動轉成分段線，打開一律當一整段。
enum ScriptSegments {
    /// 提詞畫面上代表分段線的那一行字。只有破折號，不算會唸出來的字，估時、語音跟隨、檢查都跳過它；
    /// 畫的時候不畫這個字，改畫一條細橫線和「第 N 段」（PromptLayout）。
    static let dividerMark = "⸻"

    /// 插入分段時寫進稿子裡的字。
    static let dividerText = "---"

    /// 算分段線的字元。iOS 鍵盤的智慧標點會把 `---` 換成破折號，中文輸入法打出來的是「——」，全都要認。
    private static let dashes: Set<Character> = ["-", "—", "–", "―", "‒", "⸺", "⸻", "－", "─", "━", "﹣"]

    /// 這一行是不是分段線：前後空白不算，剩下的全是破折號類的字。
    /// 只有一個半形減號不算：提綱裡那是還沒寫字的列點。
    static func isDivider(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != "-" else { return false }
        return trimmed.allSatisfy { dashes.contains($0) }
    }

    /// 一鏡到底時各段接成一份，中間夾一行 dividerMark。
    private static func joinedWithMarks(_ parts: [String]) -> String {
        parts.joined(separator: "\n" + dividerMark + "\n")
    }

    /// 照看多少字切出要錄的各段。選不看、或空稿，回傳空陣列。
    static func pieces(of script: String, amount: PromptAmount, segmented: Bool) -> [ScriptPiece] {
        switch amount {
        case .full:
            let parts = split(script)
            if segmented || parts.count <= 1 { return parts.map { ScriptPiece.spoken($0) } }
            // 一鏡到底：分段線留在提詞上當閱讀的分隔，對字幕、檢查用的稿子不要它。
            return [ScriptPiece(text: joinedWithMarks(parts), captionScript: parts.joined(separator: "\n"),
                                isPoint: false)]
        case .outline:
            return outline(of: script, segmented: segmented)
        case .none:
            return []
        }
    }

    // MARK: - 提綱

    /// 提綱：有列點符號的行一點一張，其餘照念（連續幾行照念的，到空行為止算一張）；
    /// 整篇都沒有符號，就每個段落只留第一句。這裡的「段落」還是看空行，跟錄影的分段是兩回事；
    /// 分段線在提綱裡也當一個分隔，而且不會變成字。
    /// 一鏡到底時全部併成一張，不分照念和重點，使用者插的分段線留著當閱讀的分隔。
    static func outline(of script: String, segmented: Bool) -> [ScriptPiece] {
        let lines: [String] = normalized(script)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let marked: Bool = lines.contains { !isDivider($0) && point(in: $0) != nil }
        let groups: [[ScriptPiece]] = marked ? markedPieces(lines) : firstSentences(of: script)
        guard !segmented else { return groups.flatMap { $0 } }
        let texts: [String] = groups
            .filter { !$0.isEmpty }
            .map { group in group.map(\.text).joined(separator: "\n") }
        let whole: String = joinedWithMarks(texts)
        return whole.isEmpty ? [] : [ScriptPiece.point(whole)]
    }

    /// 照分段線分組，每組裡面一點一張。
    private static func markedPieces(_ lines: [String]) -> [[ScriptPiece]] {
        var groups: [[ScriptPiece]] = []
        var result: [ScriptPiece] = []
        var spoken: [String] = []
        func flush() {
            guard !spoken.isEmpty else { return }
            result.append(ScriptPiece.spoken(spoken.joined(separator: "\n")))
            spoken = []
        }
        for line in lines {
            if isDivider(line) {
                flush()
                groups.append(result)
                result = []
            } else if let text = point(in: line) {
                flush()
                // 只打了符號、還沒寫字的不算一段。
                if !text.isEmpty { result.append(ScriptPiece.point(text)) }
            } else if line.isEmpty {
                flush()
            } else {
                spoken.append(line)
            }
        }
        flush()
        groups.append(result)
        return groups
    }

    /// 第一個段落照念，開場才講得穩；其他段落只留第一句當提醒。照分段線分組。
    private static func firstSentences(of script: String) -> [[ScriptPiece]] {
        var groups: [[ScriptPiece]] = []
        var isFirst = true
        // 語言看整篇，不一段一段看。中文照原本的規則。
        let language: SpokenLanguage = .guess(script) ?? .current
        for part in split(script) {
            var group: [ScriptPiece] = []
            for paragraph in paragraphs(part) {
                let text: String = firstSentence(of: paragraph, language: language)
                guard !text.isEmpty else { continue }
                group.append(isFirst ? ScriptPiece.spoken(text) : ScriptPiece.point(text))
                isFirst = false
            }
            groups.append(group)
        }
        return groups
    }

    /// 到第一個句號、驚嘆號、問號（連同後面的引號）或換行為止。
    private static func firstSentence(of paragraph: String, language: SpokenLanguage) -> String {
        let text: String = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        if let isEnd = language.sentenceEnd {
            let characters: [Character] = Array(text)
            guard var end = characters.indices.first(where: { isEnd(characters, $0) }) else { return text }
            if characters[end].isNewline { return String(characters[..<end]).trimmingCharacters(in: .whitespaces) }
            while end + 1 < characters.count, language.closers.contains(characters[end + 1]) { end += 1 }
            return String(characters[...end]).trimmingCharacters(in: .whitespaces)
        }
        let enders: Set<Character> = ["。", "！", "？", "!", "?"]
        let closers: Set<Character> = ["」", "』", "”", "）", ")"]
        var result = ""
        var ended = false
        for character in text {
            if character.isNewline { break }
            if ended && !enders.contains(character) && !closers.contains(character) { break }
            result.append(character)
            if enders.contains(character) { ended = true }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// 這一行是重點的話，回傳去掉符號的字。傳進來的行頭尾已經沒有空白。
    private static func point(in line: String) -> String? {
        guard let first = line.first else { return nil }
        let dots: Set<Character> = ["・", "•", "·", "‧", "●"]
        // 減號和星號後面要有空白才算，「-5 度」這種不能當成列點。只有一個符號的行尾端空白已經被修掉了。
        let isDash: Bool = line.hasPrefix("- ") || line.hasPrefix("* ") || line == "-" || line == "*"
        guard dots.contains(first) || isDash else { return nil }
        return line.dropFirst().trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 全稿

    /// 錄影要用的各段（畫面上的字）。segmented 關著就是一整段，分段線換成 dividerMark 留著；空稿回傳空陣列。
    static func segments(of script: String, segmented: Bool) -> [String] {
        let parts = split(script)
        if segmented || parts.count <= 1 { return parts }
        return [joinedWithMarks(parts)]
    }

    /// 用分段線切段。每段裡的空行、換行原樣留著，只去掉頭尾的空白和空行；沒有字的段不算。
    static func split(_ script: String) -> [String] {
        var segments: [String] = []
        var current: [String] = []
        func flush() {
            let text = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { segments.append(text) }
            current = []
        }
        for line in normalized(script).components(separatedBy: "\n") {
            if isDivider(line) {
                flush()
            } else {
                current.append(line)
            }
        }
        flush()
        return segments
    }

    /// 用空行（可含空白字元）切段落，提綱取第一句用。去掉每段前後空白與空段。
    private static func paragraphs(_ text: String) -> [String] {
        var result: [String] = []
        var current: [String] = []
        for line in normalized(text).components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    result.append(current.joined(separator: "\n"))
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            result.append(current.joined(separator: "\n"))
        }
        return result
    }

    private static func normalized(_ script: String) -> String {
        script
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// 會唸出來的字數：只算文字與數字，不算空白和標點。英文算單字。
    static func spokenCount(_ text: String, language: SpokenLanguage = .current) -> Int {
        if language.usesWords { return SpokenKeys.count(in: text, language: language) }
        var count = 0
        for scalar in text.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            count += 1
        }
        return count
    }

    /// 依語速（字／分鐘）估算秒數。charsPerMinute 一律給設定裡的值（中文字），別的語言在這裡換算。
    static func estimatedSeconds(_ text: String, charsPerMinute: Double,
                                 language: SpokenLanguage = .current) -> TimeInterval {
        guard charsPerMinute > 0 else { return 0 }
        return Double(spokenCount(text, language: language)) / language.readingRate(setting: charsPerMinute) * 60
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
