import CoreGraphics
import Foundation

/// 自動挑封面：從成品取樣的那些格要怎麼打分、挑哪三格、標題放哪。全是純函式，量臉和取畫面在 CoverMaker。
///
/// 打分：
/// - 有臉（臉寬至少畫面寬的 8%）的格一定排在沒臉的前面。有臉的照這幾項加起來：
///   系統的臉部拍攝品質（VNDetectFaceCaptureQualityRequest，0…1）35%、眼睛張開 30%、臉靠畫面中間 20%、清晰度 15%。
/// - 整支都找不到臉（例如拍桌面）：照清晰度和亮度挑，候選照給。
/// - 太暗（幾乎全黑）或太亮（幾乎全白）的格扣分，轉場、補錄接縫前後 0.5 秒不取樣。
/// 挑三格時，兩格之間至少隔整支長度的 1/12（最少 1.5 秒），三張才不會幾乎一樣；隔不開就放寬。
enum CoverPick {
    /// 一格量到的東西。
    struct Frame: Equatable {
        /// 成品的第幾秒。
        var time: Double
        /// 最大那張臉的範圍（0…1、原點左上）。沒臉是 nil。
        var face: CGRect?
        /// 系統給的臉部拍攝品質，0…1。量不到是 nil。
        var quality: Double?
        /// 眼睛張開的程度，0（閉）…1（張開）。量不到是 nil。
        var eyes: Double?
        /// 清晰度（拉普拉斯變異數，越大越清楚）。
        var sharpness: Double
        /// 平均亮度，0…1。
        var brightness: Double
    }

    /// 臉至少要這麼寬（佔畫面寬）才算有臉，背景海報上的小臉不算。
    static let smallestFace: Double = 0.08
    /// 接縫前後這麼多秒不取樣。
    static let seamMargin: Double = 0.5
    /// 頭尾各留這麼多秒不取樣（片頭片尾常是黑的或還沒坐好）。
    static let edgeMargin: Double = 0.6

    // MARK: - 取樣

    /// 平均取 count 個時間點，避開頭尾和接縫。避開之後太少就補回最靠近的點，至少給得出一格。
    static func sampleTimes(duration: Double, avoiding seams: [Double], count: Int) -> [Double] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        let start: Double = min(edgeMargin, duration / 4)
        let end: Double = max(start, duration - min(edgeMargin, duration / 4))
        let span: Double = end - start
        let steps: Int = max(1, count)
        let all: [Double] = (0..<steps).map { index in
            steps == 1 ? (start + end) / 2 : start + span * Double(index) / Double(steps - 1)
        }
        let clear: [Double] = all.filter { time in
            !seams.contains { abs($0 - time) < seamMargin }
        }
        if clear.count >= min(3, all.count) { return clear }
        return all
    }

    /// 接縫（成品時間）：剪掉的地方，加上分段、補錄接起來的地方。
    /// 補錄是插成獨立的一段，所以各段的起點（clipStarts，已經是成品時間）就包含補錄的頭尾。
    static func seams(timeline: EditTimeline, clipStarts: [Double]) -> [Double] {
        var list: [Double] = []
        var shift: Double = 0
        for span in timeline.removed {
            list.append(span.start - shift)
            shift += span.length
        }
        list.append(contentsOf: clipStarts.filter { $0 > 0 })
        return list.sorted()
    }

    // MARK: - 量

    /// 眼睛張開的程度：眼睛輪廓的高 ÷ 寬。張開大約 0.25 以上、閉上 0.12 以下，中間照比例。點太少回 nil。
    static func eyeOpenness(_ points: [CGPoint]) -> Double? {
        guard points.count >= 4 else { return nil }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let width = Double(maxX - minX)
        guard width > 0 else { return nil }
        let ratio = Double(maxY - minY) / width
        return min(1, max(0, (ratio - 0.12) / (0.25 - 0.12)))
    }

    /// 兩隻眼睛取比較閉的那隻（眨眼常常只閉一半）。都量不到回 nil。
    static func eyes(left: [CGPoint]?, right: [CGPoint]?) -> Double? {
        let values: [Double] = [left, right].compactMap { $0.flatMap(eyeOpenness) }
        return values.min()
    }

    /// 清晰度：灰階圖的拉普拉斯變異數。gray 是一列接一列、每個像素一個位元組。
    static func sharpness(gray: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, gray.count >= width * height else { return 0 }
        var sum: Double = 0
        var squares: Double = 0
        var count: Double = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let center = Double(gray[index]) * 4
                let around = Double(gray[index - 1]) + Double(gray[index + 1])
                    + Double(gray[index - width]) + Double(gray[index + width])
                let value = around - center
                sum += value
                squares += value * value
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        return max(0, squares / count - mean * mean)
    }

    /// 平均亮度，0…1。
    static func brightness(gray: [UInt8]) -> Double {
        guard !gray.isEmpty else { return 0 }
        let total: Int = gray.reduce(0) { $0 + Int($1) }
        return Double(total) / Double(gray.count) / 255
    }

    // MARK: - 打分

    /// 有沒有夠大的臉。
    static func hasFace(_ frame: Frame) -> Bool {
        guard let face = frame.face else { return false }
        return Double(face.width) >= smallestFace
    }

    /// 臉離畫面中間多近，1 是正中間、0 是貼邊。直式影片臉通常在中間偏上，所以中心點放在高度 40% 的地方。
    static func centered(_ face: CGRect) -> Double {
        let dx = Double(face.midX) - 0.5
        let dy = Double(face.midY) - 0.4
        let distance = (dx * dx + dy * dy).squareRoot()
        return min(1, max(0, 1 - distance / 0.5))
    }

    /// 亮度合不合適：0.2…0.85 之間是 1，越接近全黑全白越低。
    static func exposure(_ brightness: Double) -> Double {
        if brightness < 0.2 { return max(0, brightness / 0.2) }
        if brightness > 0.85 { return max(0, (1 - brightness) / 0.15) }
        return 1
    }

    /// 一格的分數。sharpest 是這次取樣裡最清楚那格的清晰度，拿來換成 0…1。
    /// 有臉的分數一定比沒臉的高（有臉從 1 起跳，沒臉最多 1）。
    static func score(_ frame: Frame, sharpest: Double) -> Double {
        let sharp: Double = sharpest > 0 ? min(1, frame.sharpness / sharpest) : 0
        let light: Double = exposure(frame.brightness)
        guard hasFace(frame), let face = frame.face else {
            return 0.6 * sharp + 0.4 * light
        }
        let quality: Double = frame.quality ?? 0.5
        let eyes: Double = frame.eyes ?? 0.5
        let base: Double = 0.35 * quality + 0.3 * eyes + 0.2 * centered(face) + 0.15 * sharp
        return 1 + base * light
    }

    /// 挑 count 格，分數高的先，兩格之間至少隔 gap 秒；隔不出來就把間隔減半再挑，直到挑滿或沒得挑。
    static func choose(_ frames: [Frame], count: Int, duration: Double) -> [Frame] {
        guard count > 0, !frames.isEmpty else { return [] }
        let sharpest: Double = frames.map(\.sharpness).max() ?? 0
        let ranked: [Frame] = frames.sorted { score($0, sharpest: sharpest) > score($1, sharpest: sharpest) }
        var gap: Double = max(1.5, duration / 12)
        var chosen: [Frame] = []
        while chosen.count < min(count, frames.count) {
            for frame in ranked where chosen.count < count {
                guard !chosen.contains(where: { $0.time == frame.time }) else { continue }
                if chosen.allSatisfy({ abs($0.time - frame.time) >= gap }) { chosen.append(frame) }
            }
            if gap < 0.01 { break }
            gap /= 2
        }
        return chosen
    }

    // MARK: - 標題

    /// IG 個人頁把直式封面裁成 3:4 顯示。這是畫面裡 3:4 那一塊（置中），標題要整個放在這裡面。
    static func gridSafeRect(canvas: CGSize) -> CGRect {
        guard canvas.width > 0, canvas.height > 0 else { return .zero }
        let wanted: CGFloat = 3 / 4
        if canvas.width / canvas.height < wanted {
            let height: CGFloat = canvas.width / wanted
            return CGRect(x: 0, y: (canvas.height - height) / 2, width: canvas.width, height: height)
        }
        let width: CGFloat = canvas.height * wanted
        return CGRect(x: (canvas.width - width) / 2, y: 0, width: width, height: canvas.height)
    }

    /// 標題的中心：3:4 那一塊裡、從上面算 28% 的地方（中間偏上，不擋臉的機會大一點）。
    static func titleCenter(canvas: CGSize) -> CGPoint {
        let safe = gridSafeRect(canvas: canvas)
        return CGPoint(x: safe.midX, y: safe.minY + safe.height * 0.28)
    }

    /// 標題塊放好的位置：中心照 titleCenter，整塊夾進 3:4 那一塊（再往內留 4%）。
    /// face（0…1、原點左上）是這一格的臉：標題會擋到臉就改放臉的下面，下面放不下放上面，都放不下照原位。
    static func titleBlock(size: CGSize, canvas: CGSize, avoiding face: CGRect? = nil) -> CGRect {
        let safe = gridSafeRect(canvas: canvas)
        let inner = safe.insetBy(dx: safe.width * 0.04, dy: safe.height * 0.04)
        let center = titleCenter(canvas: canvas)
        let left: CGFloat = min(max(center.x - size.width / 2, inner.minX), max(inner.minX, inner.maxX - size.width))
        let top: CGFloat = min(max(center.y - size.height / 2, inner.minY), max(inner.minY, inner.maxY - size.height))
        let block = CGRect(x: left, y: top, width: size.width, height: size.height)
        guard let face, face.width > 0, face.height > 0 else { return block }
        let spot = CGRect(x: face.minX * canvas.width, y: face.minY * canvas.height,
                          width: face.width * canvas.width, height: face.height * canvas.height)
        guard block.intersects(spot) else { return block }
        let gap: CGFloat = canvas.height * 0.02
        if spot.maxY + gap + size.height <= inner.maxY {
            return CGRect(x: left, y: spot.maxY + gap, width: size.width, height: size.height)
        }
        if spot.minY - gap - size.height >= inner.minY {
            return CGRect(x: left, y: spot.minY - gap - size.height, width: size.width, height: size.height)
        }
        return block
    }

    /// 標題最多幾個字。封面字很大，再多就要縮得很小。
    static let longestTitle = 18

    /// 預設標題：稿子的第一句；沒有稿子用第一句字幕；都沒有是空的。
    /// 超過 18 個字的，在前 18 個字裡最後一個逗號斷開；沒有逗號就硬截 18 個字。
    static func defaultTitle(script: String, captions: [String]) -> String {
        let fromScript: String? = firstSentence(script)
        let fromCaptions: String? = captions.lazy.compactMap { firstSentence($0) }.first
        guard let found = fromScript ?? fromCaptions else { return "" }
        guard found.count > longestTitle else { return found }
        let head = String(found.prefix(longestTitle))
        if let comma = head.lastIndex(where: { $0 == "，" || $0 == "," }),
           head.distance(from: head.startIndex, to: comma) >= 4 {
            return String(head[..<comma])
        }
        return head
    }

    /// 第一句：遇到句號、問號、驚嘆號、分號或換行就停（逗號不停，「大家好，今天聊一本書」整句才是標題）。
    /// 分段線、列點記號、空白不算。
    static func firstSentence(_ text: String) -> String? {
        let stops: Set<Character> = ["。", "？", "！", "?", "!", "；", ";", "\n"]
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.allSatisfy({ $0 == "-" }) { continue }
            for mark in ["・", "- ", "* ", "• "] where line.hasPrefix(mark) {
                line = String(line.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces)
            }
            let sentence = String(line.prefix { !stops.contains($0) }).trimmingCharacters(in: .whitespaces)
            if !sentence.isEmpty { return sentence }
        }
        return nil
    }
}
