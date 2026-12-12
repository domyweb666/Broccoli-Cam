import Foundation

/// 補錄：漏講的句子另外錄一段，插進影片裡它該在的地方。原片不動，改的是專案的片段清單。
extension CaptionProject {
    /// 漏講的句子（有稿子、沒講到）。照時間排。
    var missingLines: [CaptionLine] {
        lines.filter { $0.status == .missing && !($0.scriptText ?? $0.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
    }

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

    /// 把補錄的那段插進去。offsets、durations 是現在每一段在整支影片裡從哪裡開始、多長（CaptionBridge.timeline）。
    /// 插的地方落在某一段中間就把那段切成兩段。後面的句子和剪法往後挪；漏講那句變成講了的。
    /// 找不到那句回 false，專案不動。
    @discardableResult
    mutating func insertPatch(file: String, length: Double, at time: Double, for lineID: UUID,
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
        clips.insert(CaptionClip(file: file, start: nil, end: nil, script: said), at: insertAt)

        let slack: Double = 0.001
        for index in lines.indices where index != lineIndex && lines[index].start >= time - slack {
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

        var moved: [CaptionCut] = []
        for var cut in cuts {
            if cut.start >= time - slack {
                cut.start += length
                cut.end += length
            } else if cut.end > time {
                // 跨過插入點的剪法只剪到插入點，不剪到補錄的那段。
                cut.end = time
            }
            if cut.end - cut.start > 0.01 { moved.append(cut) }
        }
        cuts = moved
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
