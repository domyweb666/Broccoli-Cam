import SwiftUI

/// 進度表裡的小圖示：線條畫在 48×48 的格子裡，一個成就一個，重點那一筆用紅色。
/// 秘密的沒拿到時只畫問號。圖不給語音朗讀，名稱和狀態由外面那一層唸。
struct AchievementGlyph: View {
    let achievement: Achievement
    let got: Bool
    let size: CGFloat

    var body: some View {
        let art: AchievementGlyphArt = achievement.secret && !got ? .question : AchievementGlyphArt(id: achievement.id)
        let color: Color = got ? AchievementPalette.accent : AchievementPalette.glyphOff
        let accent: Color = got ? AchievementPalette.red : AchievementPalette.glyphOff
        let scale: CGFloat = size / AchievementGlyphArt.side
        let zoom = CGAffineTransform(scaleX: scale, y: scale)
        let pen = StrokeStyle(lineWidth: 3 * scale, lineCap: .round, lineJoin: .round)
        ZStack {
            art.lines.applying(zoom).stroke(color, style: pen)
            art.dots.applying(zoom).fill(color)
            art.accentLines.applying(zoom).stroke(accent, style: pen)
            art.accentDots.applying(zoom).fill(accent)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 一個小圖示的四層：線、實心，和紅色的線、紅色的實心。
struct AchievementGlyphArt {
    static let side: CGFloat = 48

    private(set) var lines = Path()
    private(set) var dots = Path()
    private(set) var accentLines = Path()
    private(set) var accentDots = Path()

    init(id: String) {
        switch id {
        case "firstRecording":   // 直的手機，錄影鍵亮著
            box(13, 5, 22, 38, 5)
            line([(21, 10), (27, 10)])
            accentDot(24, 33, 4)
        case "tenRecordings":    // 稿子，唸到第二行
            line([(16, 11), (36, 11)])
            line([(16, 24), (42, 24)])
            line([(16, 37), (32, 37)])
            accentTriangle([(5, 18), (13, 24), (5, 30)])
        case "fiftyRecordings":  // 麥克風
            box(17, 4, 14, 24, 7)
            lines.move(to: CGPoint(x: 38, y: 22))
            lines.addArc(center: CGPoint(x: 24, y: 22), radius: 14,
                         startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            line([(24, 36), (24, 44)])
            line([(17, 44), (31, 44)])
            accentDot(24, 12, 2.6)
        case "days7":            // 月曆，七天
            calendar()
            line([(5, 19), (43, 19)])
            for index in 0..<4 {
                dot(12.5 + CGFloat(index) * 7.7, 27, 2.4)
            }
            dot(12.5, 35, 2.4)
            dot(20.2, 35, 2.4)
            accentDot(27.9, 35, 2.8)
        case "days30":           // 月曆，三十天
            calendar()
            for index in 0..<30 {
                let x: CGFloat = 12 + CGFloat(index % 6) * 4.8
                let y: CGFloat = 18.5 + CGFloat(index / 6) * 4.7
                if index < 29 {
                    dot(x, y, 1.5)
                } else {
                    accentDot(x, y, 1.5)
                }
            }
        case "firstCut":         // 剪刀
            ring(13, 37, 6)
            ring(35, 37, 6)
            line([(16.5, 32), (33, 5)])
            line([(31.5, 32), (15, 5)])
            accentDot(24, 20, 2.4)
        case "firstPatch":       // 兩段中間補一塊
            box(4, 14, 11, 20, 3.5)
            box(33, 14, 11, 20, 3.5)
            accentLine([(24, 18.5), (24, 29.5)])
            accentLine([(18.5, 24), (29.5, 24)])
        case "firstCaption":     // 畫面下面一行字幕
            box(5, 8, 38, 32, 6)
            line([(12, 25), (36, 25)])
            line([(12, 32), (20, 32)])
            accentLine([(26, 32), (36, 32)])
        case "firstTidy":        // 一條條整理好，打勾
            line([(5, 12), (29, 12)])
            line([(5, 24), (21, 24)])
            line([(5, 36), (17, 36)])
            accentLine([(23, 33), (30, 40), (43, 25)])
        case "firstExport":      // 放進盤子
            line([(24, 5), (24, 27)])
            line([(15, 19), (24, 28), (33, 19)])
            corners([(6, 30), (6, 43), (42, 43), (42, 30)])
            accentDot(24, 37, 2.4)
        case "tenExports":       // 一疊直的影片
            box(5, 16, 20, 27, 5)
            corners([(14, 10), (32, 10), (32, 36)])
            corners([(22, 4), (40, 4), (40, 30)])
            accentTriangle([(12.5, 25), (19.5, 29.5), (12.5, 34)])
        case "longTake":         // 碼錶
            ring(24, 27, 16)
            line([(20, 4), (28, 4)])
            line([(24, 4), (24, 11)])
            line([(37, 11), (40, 14)])
            accentLine([(24, 27), (24, 19)])
        default:
            break
        }
    }

    /// 秘密的還沒拿到
    static let question: AchievementGlyphArt = {
        var art = AchievementGlyphArt(id: "")
        art.lines.move(to: CGPoint(x: 17, y: 18))
        art.lines.addArc(center: CGPoint(x: 24, y: 18), radius: 7,
                         startAngle: .degrees(180), endAngle: .degrees(420), clockwise: false)
        art.lines.addCurve(to: CGPoint(x: 24, y: 29.5),
                           control1: CGPoint(x: 25, y: 25.5), control2: CGPoint(x: 24, y: 27))
        art.dot(24, 36, 2.6)
        return art
    }()

    // MARK: - 畫法

    private mutating func calendar() {
        box(5, 9, 38, 33, 6)
        line([(15, 4), (15, 13)])
        line([(33, 4), (33, 13)])
    }

    private mutating func line(_ points: [(CGFloat, CGFloat)]) {
        lines.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
    }

    /// 一條折線，中間的轉角是圓的。
    private mutating func corners(_ points: [(CGFloat, CGFloat)]) {
        let spots: [CGPoint] = points.map { CGPoint(x: $0.0, y: $0.1) }
        guard let first = spots.first, let last = spots.last else { return }
        lines.move(to: first)
        for index in 1..<(spots.count - 1) {
            lines.addArc(tangent1End: spots[index], tangent2End: spots[index + 1], radius: 5)
        }
        lines.addLine(to: last)
    }

    private mutating func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) {
        lines.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height),
                             cornerSize: CGSize(width: radius, height: radius))
    }

    private mutating func ring(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        lines.addEllipse(in: Self.circle(x, y, radius))
    }

    private mutating func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        dots.addEllipse(in: Self.circle(x, y, radius))
    }

    private mutating func accentDot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        accentDots.addEllipse(in: Self.circle(x, y, radius))
    }

    private mutating func accentLine(_ points: [(CGFloat, CGFloat)]) {
        accentLines.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
    }

    private mutating func accentTriangle(_ points: [(CGFloat, CGFloat)]) {
        accentDots.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        accentDots.closeSubpath()
    }

    private static func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGRect {
        CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
    }
}
