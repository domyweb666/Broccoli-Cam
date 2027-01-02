import Foundation

/// 補錄插進去的一段。存在專案裡，完成頁的檢查小卡寫「補好了」、進度條標出補錄那段都靠它。
struct CaptionPatch: Codable, Equatable {
    /// 補的是哪一句（插好之後那句變成講了的）。
    var lineID: UUID
    /// 專案資料夾裡的檔名。
    var file: String
    /// 插在哪（原時間：還沒剪的整支影片，和 lines 同一個基準）。後面又插了補錄會跟著往後挪。
    var time: Double
    /// 補錄那段多長（秒）。
    var length: Double
    /// 補錄講的那句（稿子寫的）。
    var script: String

    /// 同一筆補錄。時間會被後面插的往後挪，不能拿來比。
    func isSame(as other: CaptionPatch) -> Bool {
        lineID == other.lineID && file == other.file
    }
}

/// 剛補錄進來的句子，在剪一剪清單裡走到哪一步：補錄畫面還蓋著時先收著，關掉才展開、亮一下，再淡掉。
struct FreshPatch: Equatable {
    enum Stage: Equatable {
        /// 高度是 0，還看不到。
        case folded
        /// 展開了，底色亮著、上面寫「剛補錄」。
        case lit
        /// 展開了但不亮（系統開了「減少動態效果」）。
        case plain
    }

    /// 補錄畫面最多等幾秒。收到關掉的通知就不等了。
    static let wait: Double = 2
    /// 亮多久。
    static let hold: Double = 2.5

    let ids: Set<UUID>
    var stage: Stage

    func isFolded(_ id: UUID) -> Bool { stage == .folded && ids.contains(id) }
    func isLit(_ id: UUID) -> Bool { stage == .lit && ids.contains(id) }
}

/// 補錄之前的專案，「復原」退回這一份。只記補錄會動到的欄位，其他（樣式、聲音、要不要字幕）不動。
struct PatchSnapshot: Equatable {
    let projectID: UUID
    /// 這次插進去的那一段。
    let patch: CaptionPatch
    let clips: [CaptionClip]
    let originClips: [CaptionClip]?
    let lines: [CaptionLine]
    let cuts: [CaptionCut]
    let patches: [CaptionPatch]
    let duration: Double
    let burnedFile: String?
    let isBurnStale: Bool
}

/// 補錄：漏講的句子另外錄一段，插進影片裡它該在的地方。原片不動，改的是專案的片段清單。
extension CaptionProject {
    /// 漏講的句子（有稿子、沒講到）。照時間排。
    var missingLines: [CaptionLine] {
        lines.filter { $0.status == .missing && !($0.scriptText ?? $0.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
    }

    /// 漏講分成幾處：連著漏掉的句子算同一處，中間有一句講到了就斷開。跟檢查小卡一樣的併法。
    var missingGroups: [[CaptionLine]] {
        var groups: [[CaptionLine]] = []
        var isOpen = false
        for line in lines.sorted(by: { $0.start < $1.start }) {
            if (line.scriptText ?? line.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            guard line.status == .missing else {
                isOpen = false
                continue
            }
            if isOpen {
                groups[groups.count - 1].append(line)
            } else {
                groups.append([line])
                isOpen = true
            }
        }
        return groups
    }

    /// 補錄過（片段清單和建專案時不一樣）。
    var isPatched: Bool {
        guard let originClips else { return false }
        return originClips != clips
    }

    /// 補錄前的長度（秒）：整支扣掉補錄插進去的那幾段。重開 App 拿接好的影片認專案時比這個，
    /// 影片檔本身沒有補錄的部分，拿現在的長度比一定對不上。
    var unpatchedDuration: Double {
        max(0, duration - patches.reduce(0) { $0 + $1.length })
    }

    /// 連著補的幾句，合起來不超過這麼多字才併成一句字幕；再長就照原本一句一句，免得一句字幕塞滿整個畫面。
    static let mergeLimit = 24

    /// 補錄要插在哪裡（原時間）：前一句講完、和後一句開始的中間，才不會切到別句講到一半。
    func patchTime(for missing: CaptionLine) -> Double {
        let spoken: [CaptionLine] = lines
            .filter { $0.id != missing.id && $0.status != .missing }
            .sorted { $0.start < $1.start }
        let before: CaptionLine? = spoken.last { $0.start < missing.start }
        let after: CaptionLine? = spoken.first { $0.start >= missing.start }
        var time: Double = before?.end ?? 0
        if let after {
            time = after.start < time ? after.start : (time + after.start) / 2
        }
        return min(max(0, time), max(0, duration))
    }

    /// 片段清單、補錄紀錄裡還有沒有用到這個檔。一次補錄的好幾處共用一個檔，全部退完才可以刪。
    func usesFile(_ file: String) -> Bool {
        clips.contains { $0.file == file } || (originClips ?? []).contains { $0.file == file }
            || patches.contains { $0.file == file }
    }

    /// 補錄實際從哪裡切開。接片時裁完不到 0.5 秒的片段會整段保留（VideoStitcher），
    /// 插的地方太靠近一段的頭尾，切出來的那一小截會變回整段、後面全部錯位。
    /// 那一小截沒有人講話就整段不切、插在它外面；有講話就把切點挪到剛好夠長的地方。
    func patchCut(near time: Double, offsets: [Double], durations: [Double]) -> Double {
        let edge: Double = 0.05
        let least: Double = PatchSplit.shortest
        func isSpoken(_ from: Double, _ to: Double) -> Bool {
            lines.contains { $0.status != .missing && $0.end > from + edge && $0.start < to - edge }
        }
        for index in 0..<min(clips.count, offsets.count, durations.count) {
            let start: Double = offsets[index]
            let end: Double = start + durations[index]
            guard time > start + edge, time < end - edge else { continue }
            if time - start >= least, end - time >= least { return time }
            let canSplit: Bool = end - start >= least * 2
            if time - start < least {
                guard isSpoken(start, time) else { return start }
                return canSplit ? start + least : end
            }
            guard isSpoken(time, end) else { return end }
            return canSplit ? end - least : start
        }
        return time
    }

    // MARK: - 找句子

    /// 比字用：只留字和數字，大小寫不分。標點、空白不算。
    static func patchKey(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            kept.append(scalar)
        }
        return String(kept)
    }

    /// 檢查小卡上的一處漏講，對到專案裡的哪幾句。檢查小卡會把連著漏掉的幾行併成一處，專案裡可能是好幾句。
    /// script 是檢查小卡寫的那句；near 是大概在整支影片的第幾秒（對不到段落就是 nil，只看字）。
    /// 找不到回空的。回來的照時間排。
    func missingLineIDs(for script: String, near time: Double?) -> [UUID] {
        let key: String = Self.patchKey(script)
        guard !key.isEmpty else { return [] }
        let missing: [CaptionLine] = missingLines
        let seeds: [CaptionLine] = missing.filter { line in
            let mine: String = Self.patchKey(line.scriptText ?? line.text)
            return !mine.isEmpty && (key.contains(mine) || mine.contains(key))
        }
        guard !seeds.isEmpty else { return [] }
        let seed: CaptionLine
        if let time, time.isFinite {
            seed = seeds.min { abs($0.start - time) < abs($1.start - time) } ?? seeds[0]
        } else {
            seed = seeds[0]
        }
        let seedKey: String = Self.patchKey(seed.scriptText ?? seed.text)
        // 這句比檢查小卡寫的還長（或一樣），就是它了。
        guard key.contains(seedKey), key != seedKey else { return [seed.id] }

        // 往前、往後把連著漏掉、而且字也在這一處裡的句子接起來。
        let ordered: [CaptionLine] = lines
            .filter { !($0.scriptText ?? $0.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
        guard let here = ordered.firstIndex(where: { $0.id == seed.id }) else { return [seed.id] }
        func belongs(_ line: CaptionLine) -> Bool {
            let mine: String = Self.patchKey(line.scriptText ?? line.text)
            return line.status == .missing && !mine.isEmpty && key.contains(mine)
        }
        var first: Int = here
        while first > 0, belongs(ordered[first - 1]) { first -= 1 }
        var last: Int = here
        while last < ordered.count - 1, belongs(ordered[last + 1]) { last += 1 }
        return ordered[first...last].map(\.id)
    }

    /// 補錄畫面上寫的前一句、後一句（講了的句子，不是漏講的）。
    func patchNeighbours(for lineIDs: [UUID]) -> (before: String?, after: String?) {
        let ids = Set(lineIDs)
        let chosen: [CaptionLine] = lines.filter { ids.contains($0.id) }
        guard let start = chosen.map(\.start).min(), let end = chosen.map(\.end).max() else { return (nil, nil) }
        let spoken: [CaptionLine] = lines
            .filter { !ids.contains($0.id) && $0.status != .missing
                && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
        let before: CaptionLine? = spoken.last { $0.start < start }
        let after: CaptionLine? = spoken.first { $0.start >= start && $0.start >= end - 0.05 }
            ?? spoken.first { $0.start >= start }
        return (before?.text, after?.text)
    }

    /// 這幾句在稿子裡原本的樣子，標點、換行、空行都在。字幕的句子拿掉了標點和換行，直接接起來沒辦法唸。
    /// 稿子裡找不到（改過字、跨到補錄的段落）就一句一行。
    func promptText(for lineIDs: [UUID]) -> String {
        let ids = Set(lineIDs)
        let said: [String] = lines.filter { ids.contains($0.id) }
            .sorted { $0.start < $1.start }
            .map { $0.scriptText ?? $0.text }
        let plain: String = said.joined(separator: "\n")
        let whole: String = clips.map(\.script).joined(separator: "\n\n")
        return Self.passage(of: spokenLanguage.join(said), in: whole) ?? plain
    }

    /// said 在 script 裡的那一段原文。只比會唸出來的字，標點和空白不算。分段線那幾行拿掉。
    static func passage(of said: String, in script: String) -> String? {
        func isKey(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        let wanted: [Character] = said.filter(isKey)
        let whole: [Character] = Array(script)
        let places: [Int] = whole.indices.filter { isKey(whole[$0]) }
        guard !wanted.isEmpty, places.count >= wanted.count else { return nil }
        let found: Int? = (0...(places.count - wanted.count)).first { start in
            wanted.indices.allSatisfy { whole[places[start + $0]] == wanted[$0] }
        }
        guard let found else { return nil }
        // 前面的開引號、後面的句號和關引號一起帶走。
        let openers: Set<Character> = ["「", "『", "（", "(", "《", "“"]
        var first: Int = places[found]
        while first > 0, openers.contains(whole[first - 1]) { first -= 1 }
        var last: Int = places[found + wanted.count - 1]
        while last + 1 < whole.count, !isKey(whole[last + 1]), !whole[last + 1].isWhitespace,
              !openers.contains(whole[last + 1]) { last += 1 }
        return String(whole[first...last])
            .components(separatedBy: "\n")
            .filter { !ScriptSegments.isDivider($0) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 這一處漏講補過了沒：補錄講的那句和檢查小卡寫的對得上。
    func patch(for script: String) -> CaptionPatch? {
        let key: String = Self.patchKey(script)
        guard !key.isEmpty else { return nil }
        return patches.first { patch in
            let mine: String = Self.patchKey(patch.script)
            return !mine.isEmpty && (mine.contains(key) || key.contains(mine))
        }
    }

    /// 補錄那一段講的是哪幾句，照時間排：併成一句的是一句，太長又分回去的是好幾句。
    /// 切點挪過的時候，後一句可能有一點點落進這段的尾巴，所以連字也要對得上才算。
    func patchedLines(of patch: CaptionPatch) -> [CaptionLine] {
        let slack: Double = 0.001
        let said: String = Self.patchKey(patch.script)
        return lines.filter { line in
            if line.id == patch.lineID { return true }
            guard line.status != .missing, line.start >= patch.time - slack,
                  line.start < patch.time + patch.length else { return false }
            let mine: String = Self.patchKey(line.scriptText ?? line.text)
            return !mine.isEmpty && said.contains(mine)
        }
        .sorted { $0.start < $1.start }
    }

    /// 這次補錄進來的是哪幾句。拿插完之後的補錄紀錄對（哪一句、哪個檔），
    /// 不用快照裡的時間：同一次在前面又插了別處，那個時間就過時了。
    func patchedLineIDs(_ snapshots: [PatchSnapshot]) -> Set<UUID> {
        let mine: [CaptionPatch] = patches.filter { patch in
            snapshots.contains { $0.patch.isSame(as: patch) }
        }
        return Set(mine.flatMap { patchedLines(of: $0) }.map(\.id))
    }

    /// 檢查小卡記的是「哪一段影片檔的第幾秒」，換成整支影片的第幾秒。offsets 是每一段在整支影片裡從哪裡開始。
    /// 對不到（例如專案是拿接好的整支建的）回 nil。
    func wholeTime(file: String, fileTime: Double, offsets: [Double]) -> Double? {
        guard fileTime.isFinite else { return nil }
        let count: Int = min(clips.count, offsets.count)
        for index in 0..<count where clips[index].file == file {
            let start: Double = clips[index].start ?? 0
            let end: Double = clips[index].end ?? .infinity
            guard fileTime >= start - 0.5, fileTime <= end + 0.5 else { continue }
            return offsets[index] + max(0, fileTime - start)
        }
        return nil
    }

    // MARK: - 插進去、復原

    /// 補錄好的一段插進專案：連著漏掉的幾句先併成一句，插在前後兩句中間，後面的句子、剪法、補錄紀錄往後挪，
    /// 併起來太長的再分回原本的句子（splitPatched）。
    /// 記一筆 CaptionPatch。完成頁和剪一剪頁都走這裡。回來的快照拿來復原；插不進去回 nil，專案不動。
    /// range 是只用檔案的哪一段（一次補錄好幾處共用一個檔），nil 是整個檔；length 是用到的那段多長。
    @discardableResult
    mutating func applyPatch(file: String, range: ClosedRange<Double>? = nil, length: Double, for lineIDs: [UUID],
                             offsets: [Double], durations: [Double]) -> PatchSnapshot? {
        guard length.isFinite, length > 0.05, !lineIDs.isEmpty else { return nil }
        var next: CaptionProject = self
        let wanted = Set(lineIDs)
        let pieces: [CaptionLine] = lines.filter { wanted.contains($0.id) }.sorted { $0.start < $1.start }
        guard let lineID = next.mergeMissing(lineIDs),
              let line = next.lines.first(where: { $0.id == lineID }) else { return nil }
        let said: String = line.scriptText ?? line.text
        let wantedTime: Double = next.patchTime(for: line)
        let time: Double = next.patchCut(near: wantedTime, offsets: offsets, durations: durations)
        guard next.insertPatch(file: file, range: range, length: length, at: time, linesFrom: wantedTime, for: lineID,
                               offsets: offsets, durations: durations) else { return nil }
        if said.count > Self.mergeLimit { next.splitPatched(lineID, into: pieces) }
        let record = CaptionPatch(lineID: lineID, file: file, time: time, length: length, script: said)
        next.patches.append(record)
        next.patches.sort { $0.time < $1.time }
        let snapshot = PatchSnapshot(projectID: id, patch: record, clips: clips, originClips: originClips,
                                     lines: lines, cuts: cuts, patches: patches, duration: duration,
                                     burnedFile: burnedFile, isBurnStale: isBurnStale)
        self = next
        return snapshot
    }

    /// 復原一次補錄：片段、句子、剪法、長度都回到補錄前。之後又燒過字幕的，那份算舊的。
    mutating func undoPatch(_ snapshot: PatchSnapshot) {
        clips = snapshot.clips
        originClips = snapshot.originClips
        lines = snapshot.lines
        cuts = snapshot.cuts
        patches = snapshot.patches
        duration = snapshot.duration
        if burnedFile == snapshot.burnedFile {
            isBurnStale = snapshot.isBurnStale
        } else if burnedFile != nil {
            isBurnStale = true
        }
        updatedAt = Date()
    }

    /// 一起復原同一次補錄的好幾處，從最後插的退回去。
    /// after 是剛補好時的句子：之後在剪一剪頁改過的字（別句的）留著，不跟著退掉。
    mutating func undoPatches(_ snapshots: [PatchSnapshot], after: [CaptionLine]) {
        let patched: Set<UUID> = patchedLineIDs(snapshots)
        let current: [CaptionLine] = lines
        for snapshot in snapshots.reversed() { undoPatch(snapshot) }
        for line in current where !patched.contains(line.id) {
            guard let old = after.first(where: { $0.id == line.id }), old.text != line.text,
                  let index = lines.firstIndex(where: { $0.id == line.id }) else { continue }
            lines[index].text = line.text
            lines[index].clearDoubt()
            lines[index].isConfirmed = true
            if burnedFile != nil { isBurnStale = true }
        }
    }

    /// 在 time 插進 length 秒之後，剪法要怎麼挪：後面的往後挪，跨過插入點的只剪到插入點（不剪到補錄的那段）。
    static func shiftedCuts(_ cuts: [CaptionCut], at time: Double, by length: Double) -> [CaptionCut] {
        let slack: Double = 0.001
        var moved: [CaptionCut] = []
        for var cut in cuts {
            if cut.start >= time - slack {
                cut.start += length
                cut.end += length
            } else if cut.end > time {
                cut.end = time
            }
            if cut.end - cut.start > 0.01 { moved.append(cut) }
        }
        return moved
    }

    /// 連著漏掉的幾句併成第一句（字接起來、時間拉長），其他的拿掉。回併好的那句；一句都找不到回 nil。
    mutating func mergeMissing(_ lineIDs: [UUID]) -> UUID? {
        let ids = Set(lineIDs)
        let chosen: [CaptionLine] = lines.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
        guard var first = chosen.first else { return nil }
        guard chosen.count > 1 else { return first.id }
        let joined: String = spokenLanguage.join(chosen.map { $0.scriptText ?? $0.text })
        first.scriptText = joined
        first.text = joined
        first.end = max(first.end, chosen.map(\.end).max() ?? first.end)
        first.words = chosen.flatMap(\.words)
        let drop: Set<UUID> = Set(chosen.dropFirst().map(\.id))
        lines.removeAll { drop.contains($0.id) }
        if let index = lines.firstIndex(where: { $0.id == first.id }) { lines[index] = first }
        return first.id
    }

    /// 補好的那一長句分回原本的幾句，時間照字數分。沒有逐字時間，是估的，校對頁可以再調。
    mutating func splitPatched(_ lineID: UUID, into pieces: [CaptionLine]) {
        guard pieces.count > 1, let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        let whole: CaptionLine = lines[index]
        let counts: [Int] = pieces.map { max(1, Self.patchKey($0.scriptText ?? $0.text).count) }
        let total = Double(counts.reduce(0, +))
        let span: Double = whole.end - whole.start
        var said = 0
        var made: [CaptionLine] = []
        for (piece, count) in zip(pieces, counts) {
            let text: String = piece.scriptText ?? piece.text
            var line: CaptionLine = piece
            line.text = text
            line.heardText = text
            line.status = .matched
            line.isConfirmed = true
            line.isHidden = false
            line.clearDoubt()
            line.words = []
            line.start = whole.start + span * Double(said) / total
            said += count
            line.end = whole.start + span * Double(said) / total
            made.append(line)
        }
        lines.replaceSubrange(index...index, with: made)
    }

    /// 把補錄的那段插進去。offsets、durations 是現在每一段在整支影片裡從哪裡開始、多長（CaptionBridge.timeline）。
    /// 插的地方落在某一段中間就把那段切成兩段。後面的句子、剪法、補錄紀錄往後挪；漏講那句變成講了的。
    /// linesFrom 是從哪裡開始的句子要往後挪，切點為了不切出太短的片段挪過時和 time 不一樣。
    /// 找不到那句回 false，專案不動。
    @discardableResult
    mutating func insertPatch(file: String, range: ClosedRange<Double>? = nil, length: Double, at time: Double,
                              linesFrom: Double, for lineID: UUID,
                              offsets: [Double], durations: [Double]) -> Bool {
        guard length > 0.05, let lineIndex = lines.firstIndex(where: { $0.id == lineID }) else { return false }
        let edge: Double = 0.05
        if originClips == nil { originClips = clips }

        var insertAt: Int = clips.count
        let count: Int = min(clips.count, offsets.count, durations.count)
        for index in 0..<count {
            let local: Double = time - offsets[index]
            if local <= edge {
                insertAt = index
                break
            }
            guard local < durations[index] - edge else { continue }
            // 落在這一段中間：切成前後兩段。聽過的字跟著整段，切開就不能沿用。
            let cutPoint: Double = (clips[index].start ?? 0) + local
            var front: CaptionClip = clips[index]
            front.end = cutPoint
            front.hearing = nil
            front.lastSound = nil
            var back: CaptionClip = clips[index]
            back.start = cutPoint
            back.hearing = nil
            back.firstSound = nil
            clips[index] = front
            clips.insert(back, at: index + 1)
            insertAt = index + 1
            break
        }
        let said: String = lines[lineIndex].scriptText ?? lines[lineIndex].text
        clips.insert(CaptionClip(file: file, start: range?.lowerBound, end: range?.upperBound, script: said), at: insertAt)

        let slack: Double = 0.001
        for index in lines.indices where index != lineIndex && lines[index].start >= linesFrom - slack {
            lines[index].shift(by: length)
        }
        var line: CaptionLine = lines[lineIndex]
        line.text = said
        line.heardText = said
        line.status = .matched
        line.isConfirmed = true
        line.isHidden = false
        line.clearDoubt()
        line.words = []
        line.start = time + min(0.1, length / 4)
        line.end = max(line.start + 0.3, time + length - min(0.1, length / 4))
        lines[lineIndex] = line

        cuts = Self.shiftedCuts(cuts, at: time, by: length)
        for index in patches.indices where patches[index].time >= time - slack {
            patches[index].time += length
        }
        duration += length
        if burnedFile != nil { isBurnStale = true }
        updatedAt = Date()
        return true
    }
}

extension CaptionLine {
    /// 整句往後挪（補錄插在前面）。
    mutating func shift(by seconds: Double) {
        start += seconds
        end += seconds
        for index in words.indices {
            words[index].start += seconds
            words[index].end += seconds
        }
        if let doubtTime { self.doubtTime = doubtTime + seconds }
    }
}
