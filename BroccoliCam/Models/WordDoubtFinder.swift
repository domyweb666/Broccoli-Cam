import Foundation

/// 講的和寫的不一樣，給用單字比對的語言（英文）：數字不同、少了或多了 not、意思相反的字（buy／sell）。
/// 國語的在 CaptionDoubtFinder，兩邊各寫各的。辨識也會聽錯，所以只標出來給人聽，不下判斷。
struct WordDoubtFinder {
    /// 兩個對上的字中間差幾個字以內才看，再長就不是一字之差。
    private static let reach = 3

    /// 兩個對上的字中間那一小段，一邊有否定、另一邊沒有（或個數不同）。
    private struct Flip {
        /// 稿子的哪幾個字，可能是空的（多講了 not）。
        let script: Range<Int>
        let heard: Range<Int>
        /// 算在稿子的第幾個字頭上。
        let owner: Int
    }

    private let scriptGlyphs: [Character]
    private let heardGlyphs: [Character]
    private let script: [SpokenWord]
    private let heard: [SpokenWord]
    private let heardKeys: [CaptionAligner.HeardKey]
    private let pair: [Int]
    private let hit: [Bool]
    private let failed: [ClosedRange<Double>]
    private let language: SpokenLanguage
    private var flips: [Flip] = []

    init(script glyphs: [CaptionBreaker.Glyph], heard: CaptionAligner.Heard, pair: [Int], hit: [Bool],
         failed: [ClosedRange<Double>], language: SpokenLanguage) {
        scriptGlyphs = glyphs.map { $0.character }
        heardGlyphs = heard.glyphs.map { $0.character }
        script = SpokenKeys.words(in: scriptGlyphs, language: language)
        self.heard = heard.words
        heardKeys = heard.keys
        self.pair = pair
        self.hit = hit
        self.failed = failed
        self.language = language
        flips = findFlips()
    }

    func find(in row: CaptionDoubtFinder.Row) -> CaptionDoubtFinder.Found? {
        // 兩邊切出來的個數對不起來就不比，不會發生，保險。
        guard script.count == pair.count, heard.count == heardKeys.count else { return nil }
        for key in row.keys where script[key].isNumber {
            if let found = number(key) { return found }
        }
        if let flip = flips.first(where: { row.keys.contains($0.owner) }) { return describe(flip, in: row.keys) }
        for key in row.keys {
            if let found = opposite(key) { return found }
        }
        return nil
    }

    // MARK: - 數字

    private func number(_ key: Int) -> CaptionDoubtFinder.Found? {
        let other: Int = pair[key]
        guard other >= 0 else { return unspoken(key) }
        guard !hit[key], heard[other].isNumber else { return nil }
        // 斷的地方不一樣而已：1 2 3 和 123。
        if figures(script, around: key) == figures(heard, around: other) { return nil }
        // 前後都沒對上的，配到的可能是別處的數字。
        let left: Bool = key > 0 && hit[key - 1]
        let right: Bool = key + 1 < pair.count && hit[key + 1]
        guard left || right else { return nil }
        // 貼著辨識失敗的地方，聽到的可能只有半個。
        let before: Double = other > 0 ? heardKeys[other - 1].end : 0
        let after: Double = other + 1 < heardKeys.count ? heardKeys[other + 1].start : .greatestFiniteMagnitude
        if fails(before, heardKeys[other].start) || fails(heardKeys[other].end, after) { return nil }
        return CaptionDoubtFinder.Found(kind: .number, script: text(script, key..<(key + 1), scriptGlyphs),
                                        heard: text(heard, other..<(other + 1), heardGlyphs),
                                        time: heardKeys[other].start)
    }

    /// 稿子的數字沒有聲音，左右兩個字都對上、聽到的又緊接著：多半是漏講了。單獨的 one 常常只是順口，不標。
    private func unspoken(_ key: Int) -> CaptionDoubtFinder.Found? {
        guard value(script[key]) != "1", key > 0, key + 1 < pair.count, hit[key - 1], hit[key + 1],
              pair[key + 1] == pair[key - 1] + 1 else { return nil }
        let left: Int = pair[key - 1]
        let right: Int = pair[key + 1]
        // 隔壁也是數字：併在一起聽到了（five ten 聽成 510）。
        if heard[left].isNumber || heard[right].isNumber { return nil }
        guard !fails(heardKeys[left].end, heardKeys[right].start) else { return nil }
        return CaptionDoubtFinder.Found(kind: .number, script: text(script, key..<(key + 1), scriptGlyphs), heard: nil,
                                        time: heardKeys[right].start)
    }

    /// 連著的幾個數字接起來。
    private func figures(_ words: [SpokenWord], around index: Int) -> String {
        var lower: Int = index
        while lower > 0, words[lower - 1].isNumber { lower -= 1 }
        var upper: Int = index + 1
        while upper < words.count, words[upper].isNumber { upper += 1 }
        return words[lower..<upper].map { value($0) }.joined()
    }

    /// 只留數字：$20、20% 都是 20。
    private func value(_ word: SpokenWord) -> String {
        language.looseSound(word.value)
    }

    // MARK: - 否定

    private func findFlips() -> [Flip] {
        guard script.count == pair.count, heard.count == heardKeys.count else { return [] }
        var result: [Flip] = []
        var anchor: Int = -1
        for next in 0...pair.count where next == pair.count || hit[next] {
            let last: Int = anchor
            anchor = next
            let mine: Range<Int> = (last + 1)..<next
            let from: Int = last >= 0 ? pair[last] + 1 : 0
            let to: Int = next < pair.count ? pair[next] : heard.count
            guard from <= to, mine.count <= Self.reach, to - from <= Self.reach else { continue }
            let said: Range<Int> = from..<to
            let written: [Int] = mine.filter { negates(script, $0) }
            guard written.count != said.filter({ negates(heard, $0) }).count else { continue }
            // 整段的頭尾只有一邊對得上，那一邊要連著兩個字才算。
            if last < 0 {
                guard next + 1 < pair.count, hit[next + 1], pair[next + 1] == to + 1 else { continue }
            }
            if next == pair.count {
                guard last > 0, hit[last - 1], pair[last - 1] == from - 2 else { continue }
            }
            let start: Double = last >= 0 ? heardKeys[from - 1].end : 0
            let end: Double = to < heard.count ? heardKeys[to].start : .greatestFiniteMagnitude
            guard !fails(start, end) else { continue }
            let fallback: Int = next < pair.count ? next : last
            result.append(Flip(script: mine, heard: said, owner: written.first ?? mine.first ?? fallback))
        }
        return result
    }

    /// 帶著隔壁對上的那個字一起寫（can't go／can go），校對頁才知道換哪裡。同一行有下一個字就帶下一個，不然帶前一個。
    private func describe(_ flip: Flip, in row: Range<Int>) -> CaptionDoubtFinder.Found? {
        var mine: Range<Int> = flip.script.clamped(to: row)
        var said: Range<Int> = flip.heard
        if row.contains(flip.script.upperBound) {
            mine = mine.lowerBound..<(flip.script.upperBound + 1)
            if flip.script.isEmpty { mine = flip.script.upperBound..<(flip.script.upperBound + 1) }
            said = said.lowerBound..<(said.upperBound + 1)
        } else if flip.script.lowerBound > row.lowerBound, said.lowerBound > 0 {
            mine = (flip.script.lowerBound - 1)..<max(mine.upperBound, flip.script.lowerBound)
            said = (said.lowerBound - 1)..<said.upperBound
        }
        guard !mine.isEmpty, !said.isEmpty, said.upperBound <= heard.count else { return nil }
        return CaptionDoubtFinder.Found(kind: .word, script: text(script, mine, scriptGlyphs),
                                        heard: text(heard, said, heardGlyphs), time: heardKeys[said.lowerBound].start)
    }

    /// 這個字在否定。No. 5 的 no、whether or not 的 not 不算。
    private func negates(_ words: [SpokenWord], _ index: Int) -> Bool {
        guard language.isNegationWord(words[index].value) else { return false }
        if words[index].value == "no", index + 1 < words.count, words[index + 1].isNumber { return false }
        return index == 0 || words[index - 1].value != "or"
    }

    // MARK: - 相反的字

    private func opposite(_ key: Int) -> CaptionDoubtFinder.Found? {
        let other: Int = pair[key]
        guard other >= 0, !hit[key], language.wordOpposites[script[key].value]?.contains(heard[other].value) == true else {
            return nil
        }
        let left: Bool = key > 0 && hit[key - 1] && pair[key - 1] == other - 1
        let right: Bool = key + 1 < pair.count && hit[key + 1] && pair[key + 1] == other + 1
        guard left || right else { return nil }
        return CaptionDoubtFinder.Found(kind: .word, script: text(script, key..<(key + 1), scriptGlyphs),
                                        heard: text(heard, other..<(other + 1), heardGlyphs),
                                        time: heardKeys[other].start)
    }

    // MARK: - 小工具

    /// 這幾個單字原文怎麼寫，中間的空白照舊。
    private func text(_ words: [SpokenWord], _ range: Range<Int>, _ glyphs: [Character]) -> String {
        let lower: Int = words[range.lowerBound].range.lowerBound
        let upper: Int = words[range.upperBound - 1].range.upperBound
        return String(glyphs[lower..<upper])
    }

    /// 這段時間碰到辨識失敗，不知道有沒有講。
    private func fails(_ lower: Double, _ upper: Double) -> Bool {
        failed.contains { min(upper, $0.upperBound) - max(lower, $0.lowerBound) >= 0.3 }
    }
}
