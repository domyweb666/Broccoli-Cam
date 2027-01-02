import Foundation

/// 一次補錄錄的是一支影片、裡面照順序唸了好幾處。這裡拿聽到的字對稿子，算出每一處在影片檔裡從第幾秒到第幾秒。
/// 純計算，不碰辨識和影片。
enum PatchSplit {
    /// 一段最短留多長。接片時裁完不到 0.5 秒的會變回整支（VideoStitcher），後面全部錯位，所以留寬一點。
    static let shortest: Double = 0.6
    /// 第一個字前面、最後一個字後面各多留一點，字頭字尾才不會被切掉。
    static let lead: Double = 0.25
    static let tail: Double = 0.3
    /// 這一處的字要有這麼多比例落在聽到的句子裡才算唸了。兩句只唸一句的不算。
    static let heardRatio: Double = 0.7

    /// 每一處在影片檔的起訖（秒），沒聽到是 nil。scripts 是每一處的稿子（裡面好幾句就用換行隔開），照唸的順序。
    /// 會花一點時間，不要在主執行緒做。
    static func ranges(scripts: [String], hearing: TakeHearing, maxChars: Int,
                       language: SpokenLanguage = .current) -> [ClosedRange<Double>?] {
        let from: Double = hearing.from
        let duration: Double = max(0, hearing.to - from)
        let words: [CaptionWord] = hearing.words.map { word in
            CaptionWord(text: word.text, start: word.start - from, end: word.end - from)
        }
        let failed: [ClosedRange<Double>] = hearing.failed.map { range in
            (range.lowerBound - from)...(range.upperBound - from)
        }
        let outcome = CaptionAligner.lines(script: scripts.joined(separator: "\n"), words: words, failed: failed,
                                           duration: duration, maxChars: language.lineWidth(setting: maxChars),
                                           language: language,
                                           boundaries: { CaptionBreaker.wordBoundaries($0, language: language) })
        let spans: [ClosedRange<Double>?] = spoken(scripts: scripts, lines: outcome.lines)
        return spans.indices.map { index in
            guard let span = spans[index] else { return nil }
            let before: Double? = spans[..<index].compactMap { $0?.upperBound }.max()
            let after: Double? = spans[(index + 1)...].compactMap { $0?.lowerBound }.min()
            guard let range = padded(span, before: before, after: after, words: words, duration: duration,
                                     language: language) else {
                return nil
            }
            return (range.lowerBound + from)...(range.upperBound + from)
        }
    }

    /// 每一處在接起來的稿子裡從哪裡開始（UTF-16），給「唸到哪一處」用。接法要和 followScript 一樣。
    static func starts(of scripts: [String]) -> [Int] {
        var result: [Int] = []
        var offset = 0
        for script in scripts {
            result.append(offset)
            offset += script.utf16.count + 1
        }
        return result
    }

    static func followScript(_ scripts: [String]) -> String {
        scripts.joined(separator: "\n")
    }

    /// 下一個要唸的字在 offset，是第幾處。全部唸完了回處數。
    static func place(at offset: Int, in scripts: [String]) -> Int {
        guard offset < followScript(scripts).utf16.count else { return scripts.count }
        return starts(of: scripts).lastIndex { $0 <= offset } ?? 0
    }

    // MARK: - 對回是哪一處

    private static func isKey(_ character: Character) -> Bool {
        SpokenKeys.isSpoken(character)
    }

    /// 每一處真的有聲音的範圍。對出來的行照字認回稿子的位置：短句會和隔壁那處併成一行，
    /// 漏講的行時間只是佔位，所以不看行的順序和時間，一個詞一個詞算是哪一處的。
    private static func spoken(scripts: [String], lines: [CaptionLine]) -> [ClosedRange<Double>?] {
        var owner: [Int] = []
        var script: [Character] = []
        for (index, text) in scripts.enumerated() {
            for character in text where isKey(character) {
                owner.append(index)
                script.append(character)
            }
        }
        var rest: [(line: CaptionLine, keys: [Character])] = lines.compactMap { line in
            guard let text = line.scriptText else { return nil }
            let keys: [Character] = text.filter(isKey)
            return keys.isEmpty ? nil : (line, keys)
        }
        var heard = [Int](repeating: 0, count: scripts.count)
        var lower = [Double](repeating: .infinity, count: scripts.count)
        var upper = [Double](repeating: -.infinity, count: scripts.count)
        var position = 0
        while position < script.count {
            let here = script[position...]
            guard let found = rest.firstIndex(where: { here.starts(with: $0.keys) }) else { break }
            let item = rest.remove(at: found)
            if item.line.status == .matched || item.line.status == .uncertain {
                var at: Int = position
                for word in item.line.words {
                    let count: Int = word.text.filter(isKey).count
                    guard count > 0, at < owner.count else { continue }
                    let place: Int = owner[at]
                    heard[place] += count
                    lower[place] = min(lower[place], word.start)
                    upper[place] = max(upper[place], word.end)
                    at += count
                }
            }
            position += item.keys.count
        }
        return scripts.indices.map { index in
            let total: Int = owner.filter { $0 == index }.count
            guard total > 0, Double(heard[index]) >= Double(total) * heardRatio,
                  upper[index] > lower[index] else { return nil }
            return lower[index]...upper[index]
        }
    }

    // MARK: - 前後留空

    /// 前後各留一點，最多留到和隔壁聲音的正中間；隔壁可能是另一處，也可能是同一處前面唸壞的那次。
    /// 太短就往兩邊擴，擴不到 shortest 回 nil。
    private static func padded(_ span: ClosedRange<Double>, before: Double?, after: Double?,
                               words: [CaptionWord], duration: Double,
                               language: SpokenLanguage) -> ClosedRange<Double>? {
        var previous: Double? = before
        var next: Double? = after
        for word in words {
            let count: Int = word.text.filter(isKey).count
            guard count > 0 else { continue }
            // 有些詞的長度把後面的停頓也算進去，照字數封頂（CaptionAligner 也這樣算）。
            let end: Double = min(word.end, word.start + language.longestDuration(of: word.text))
            let middle: Double = (word.start + end) / 2
            if middle < span.lowerBound { previous = max(previous ?? 0, end) }
            if middle > span.upperBound { next = min(next ?? duration, word.start) }
        }
        let floor: Double = previous.map { $0 < span.lowerBound ? ($0 + span.lowerBound) / 2 : span.lowerBound } ?? 0
        let ceiling: Double = next.map { $0 > span.upperBound ? ($0 + span.upperBound) / 2 : span.upperBound } ?? duration
        guard ceiling > floor else { return nil }
        var start: Double = min(max(floor, span.lowerBound - lead), ceiling)
        var end: Double = max(min(ceiling, span.upperBound + tail), start)
        if end - start < shortest {
            end = min(ceiling, end + (shortest - (end - start)) / 2)
            start = max(floor, end - shortest)
            end = min(ceiling, max(end, start + shortest))
        }
        guard end - start >= shortest - 0.000_001 else { return nil }
        // 接片的時間是 1/600 秒一格，先對齊，算的長度才和接出來的一樣。
        return ((start * 600).rounded() / 600)...((end * 600).rounded() / 600)
    }
}
