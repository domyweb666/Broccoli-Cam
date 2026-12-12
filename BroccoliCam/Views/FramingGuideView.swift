import SwiftUI

/// 頭像／肩膀構圖輪廓。只是預覽上的 Overlay，不會進入影片。
/// 大小跟著人的遠近縮放，位置固定在「頭該放的地方」，所以坐近坐遠都對得準。
/// 位置大致正確時輪廓變色；偵測不到臉時保持中性，不跳警告。
struct FramingGuideView: View {
    @ObservedObject var faces: FaceDetectionService
    /// 使用者自己調的倍率，乘在推估的頭部大小上。
    let scale: CGFloat
    /// 橫放時這個 view 會被轉 90 度（±90）；直放是 0。
    var angle: Double = 0
    /// 上方被聆聽者佔掉的高度（佔畫面高度的比例），頭頂要在這之下。
    var topReserve: CGFloat = 0.06
    /// 線的濃淡 0.2–1。
    var strength: Double = 0.85
    /// 自己的畫面被藏起來了（不看自己）。這時在框裡另外標出臉在哪，黑畫面上才看得出偏哪邊。
    var marksFace: Bool = false
    /// 品牌開關：虛線橢圓改成 App 圖示取景框那種四角括號（奶油色）。肩線照畫，對準時一樣變綠。
    var corners: Bool = false
    /// 偵測到臉、但頭不在框裡：框變紅，畫面四周也描一圈紅邊提醒。沒偵測到臉照舊不警告。
    var alertsRed: Bool = false
    /// 除錯層開著時給：橫放時把臉框和頭像框的座標記進除錯 log，真機上查正負號和大小對不對。
    var onLog: ((String) -> Void)?

    /// App 圖示取景框角的奶油色 #F8EAD2（30-prototype-spec 1.5 brandCorner）。
    static let cream = Color(red: 248 / 255, green: 234 / 255, blue: 210 / 255)
    /// 頭跑出框的提醒紅。
    static let alertRed = Color(red: 1, green: 0.27, blue: 0.23)

    /// 目前頭像框的寬（佔短邊的比例）。看不到臉時維持上一次的大小。
    @State private var fraction: CGFloat = 0.46
    /// 上次寫除錯 log 的時間（systemUptime），兩秒寫一次就好。
    @State private var lastLog: Double = 0

    private static let minFraction: CGFloat = 0.26
    private static let maxFraction: CGFloat = 0.68
    /// 頭的中心放在畫面高度的這個位置，眼睛會落在上方四成左右。
    private static let centerY: CGFloat = 0.40
    /// 為了避開聆聽者往下讓，頭的中心最低到這裡；再低構圖就不對了，改成縮小頭像框。
    private static let lowestCenterY: CGFloat = 0.56

    /// 頭像框最寬能畫多寬。橫式畫面的高度短，頭最高只到畫面高度的 62%；
    /// 頭頂在 topReserve 之下、中心不低於 lowestCenterY，兩個都要成立時頭最高只能這麼高。
    /// 畫框和跟著臉縮放（follow）都用這個上限，框畫多大、比對就用多大。
    static func widthLimit(in size: CGSize, topReserve: CGFloat) -> CGFloat {
        let aspect = FaceDetectionService.headAspect
        let tallest = max(0, size.height * (lowestCenterY - topReserve) * 2)
        return min(size.height * 0.62, tallest) / aspect
    }

    /// 頭部輪廓在預覽座標中的位置。臉部比對也用同一個矩形。
    static func headRect(in size: CGSize, fraction: CGFloat, scale: CGFloat, topReserve: CGFloat) -> CGRect {
        let aspect = FaceDetectionService.headAspect
        let wanted = min(size.width, size.height) * fraction * scale
        let width = min(wanted, widthLimit(in: size, topReserve: topReserve))
        let height = width * aspect
        let midY = max(size.height * centerY, size.height * topReserve + height / 2)
        return CGRect(x: (size.width - width) / 2, y: midY - height / 2, width: width, height: height)
    }

    var body: some View {
        GeometryReader { geo in
            outline(in: geo.size)
                .onChange(of: faces.faceRect) { _, _ in
                    follow(in: geo.size)
                }
        }
        .clipped()
        .allowsHitTesting(false)
    }

    private func outline(in size: CGSize) -> some View {
        let head = Self.headRect(in: size, fraction: fraction, scale: scale, topReserve: topReserve)
        let status: FramingStatus = FaceDetectionService.status(face: turnedFace(in: size), guide: head)
        let isGood = status == .good
        let isOff = alertsRed && status == .adjust
        // 變綠是回饋，比平常的線再清楚一點；預設濃淡 0.85 時綠線就是原本的不透明。
        let base: Color = corners ? Self.cream : Color.white
        let color: Color
        if isGood {
            color = Theme.good.opacity(min(1, strength + 0.15))
        } else if isOff {
            color = Self.alertRed.opacity(min(1, strength + 0.15))
        } else {
            color = base.opacity(strength)
        }
        // 視訊通話的小窗也會畫頭像框，線要跟著變細。
        let line: CGFloat = max(0.5, min(1, min(size.width, size.height) / 300))
        let stroke = StrokeStyle(lineWidth: max(1, 2 * line), dash: [8 * line, 7 * line])
        // 看得到自己就不用標，臉就在畫面上。
        let marked: CGRect? = marksFace ? turnedFace(in: size) : nil

        return ZStack {
            // 四周的紅邊：頭跑出框才出現，貼著預覽邊緣。
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Self.alertRed.opacity(isOff ? 0.9 : 0), lineWidth: 5)
                .frame(width: size.width, height: size.height)
                .position(x: size.width / 2, y: size.height / 2)

            if let marked {
                faceMark(marked, isGood: isGood, line: line)
            }

            if corners {
                CornerShape(arm: head.width * 0.16)
                    .stroke(color, style: StrokeStyle(lineWidth: max(1.5, 3 * line), lineCap: .round, lineJoin: .round))
                    .frame(width: head.width, height: head.height)
                    .position(x: head.midX, y: head.midY)
            } else {
                Ellipse()
                    .stroke(color, style: stroke)
                    .frame(width: head.width, height: head.height)
                    .position(x: head.midX, y: head.midY)
            }

            ShoulderShape(headMidX: head.midX, headMaxY: head.maxY, headWidth: head.width)
                .stroke((corners && !isGood ? Color.white.opacity(strength) : color).opacity(0.7), style: stroke)
        }
        // 自己藏起來時，框底下可能是聆聽者的畫面（視訊通話的小窗），淺色衣服上綠線看不清楚，墊一圈淡黑邊。
        .shadow(color: Color.black.opacity(marksFace ? 0.6 : 0), radius: 1.5)
        .animation(.easeInOut(duration: 0.25), value: isGood)
        .animation(.easeInOut(duration: 0.25), value: isOff)
        .animation(.easeOut(duration: 0.35), value: fraction)
        .animation(.easeInOut(duration: 0.3), value: marked == nil)
    }

    /// 臉的位置：淡淡一個實心橢圓加細邊，比虛線框小、在框裡面，不會跟框搶。
    /// 對準時跟著框一起變綠。臉的回報一秒約三次，中間用動畫滑過去，不會一跳一跳的。
    private func faceMark(_ face: CGRect, isGood: Bool, line: CGFloat) -> some View {
        let tint: Color = isGood ? Theme.good : Color.white
        return Ellipse()
            .fill(tint.opacity(0.18))
            .overlay(Ellipse().stroke(tint.opacity(0.55), lineWidth: max(0.5, line)))
            .frame(width: face.width, height: face.height)
            .position(x: face.midX, y: face.midY)
            .animation(.easeOut(duration: 0.3), value: face)
            .transition(.opacity)
    }

    /// 把頭像框縮放到現在這顆頭的大小。差不到 6% 就不動，免得一直抖。
    /// 上限跟畫框用同一個（widthLimit）：橫式畫面畫不下那麼大的框，存的比例也不超過，
    /// 存的、畫的、拿來比對的才會是同一個框。
    private func follow(in size: CGSize) {
        guard let face = turnedFace(in: size) else { return }
        let side = min(size.width, size.height)
        guard side > 0 else { return }
        let wanted = FaceDetectionService.head(from: face).width / side
        let reach: CGFloat = Self.widthLimit(in: size, topReserve: topReserve) / max(side * scale, 1)
        let upper: CGFloat = min(Self.maxFraction, reach)
        let lower: CGFloat = min(Self.minFraction, upper)
        let next = min(upper, max(lower, wanted))
        if fraction <= 0 || abs(next - fraction) / fraction > 0.06 {
            fraction = next
        }
        logSideways(face: face, in: size)
    }

    /// 橫放時兩秒記一次：手機回報的臉（直放座標）、換算後的臉、頭像框、判斷結果。
    /// 臉框和頭像框如果剛好上下或左右顛倒，就是 turnedFace 的正負號和 rotationEffect 對不上。
    private func logSideways(face: CGRect, in size: CGSize) {
        guard angle != 0, let onLog else { return }
        let now: Double = ProcessInfo.processInfo.systemUptime
        guard now - lastLog >= 2 else { return }
        lastLog = now
        let head = Self.headRect(in: size, fraction: fraction, scale: scale, topReserve: topReserve)
        let status: FramingStatus = FaceDetectionService.status(face: face, guide: head)
        let raw: String = faces.faceRect.map { Self.describe($0) } ?? "無"
        let verdict: String = status == .good ? "對準" : "沒對準"
        onLog("橫放 \(Int(angle)) 度：原始臉框 \(raw)，換算後 \(Self.describe(face))，"
              + "頭 \(Self.describe(FaceDetectionService.head(from: face)))，"
              + "頭像框 \(Self.describe(head))，畫面 \(Int(size.width))×\(Int(size.height))，\(verdict)")
    }

    private static func describe(_ rect: CGRect) -> String {
        "(\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height)))"
    }

    /// 臉的位置是用「直放的螢幕」座標回報的。橫放時這個 view 被轉了 90 度，要換算成 view 自己的座標才能比。
    /// 對過正負號：rotationEffect(+90) 是順時針，view 裡的點 (u, v) 轉完落在外框的 (H - v, u)（H 是外框寬 = size.height），
    /// 反推 u = y、v = H - x；-90 是逆時針，落在 (v, W - u)（W = size.width），反推 u = W - y、v = x。下面兩條就是這樣來的。
    /// 真機若還是對不上，打開除錯層看 logSideways 記的座標。
    private func turnedFace(in size: CGSize) -> CGRect? {
        // 模擬器測試用的假臉要用直放的螢幕大小算，跟「不看自己」那邊同一個座標。
        let upright: CGSize = angle == 0 ? size : CGSize(width: size.height, height: size.width)
        guard let face = FaceDetectionService.debugFace(faces.faceRect, frame: upright) else { return nil }
        if angle > 0 {
            // 螢幕寬 = size.height
            return CGRect(x: face.minY, y: size.height - face.maxX, width: face.height, height: face.width)
        }
        if angle < 0 {
            // 螢幕高 = size.width
            return CGRect(x: size.width - face.maxY, y: face.minX, width: face.height, height: face.width)
        }
        return face
    }
}

/// 頭像框的四個角括號，畫在頭的外接矩形四角（30-prototype-spec 1.5：每邊長約頭寬的 16%）。
private struct CornerShape: Shape {
    let arm: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let a = min(arm, rect.width / 2, rect.height / 2)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + a))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + a, y: rect.minY))
        path.move(to: CGPoint(x: rect.maxX - a, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + a))
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - a))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + a, y: rect.maxY))
        path.move(to: CGPoint(x: rect.maxX - a, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - a))
        return path
    }
}

/// 脖子和肩膀。尺寸全部從頭的大小推，比例才會像一個人：脖子約頭寬的一半，肩寬約頭寬的 2.4 倍。
private struct ShoulderShape: Shape {
    var headMidX: CGFloat
    var headMaxY: CGFloat
    var headWidth: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(headMidX, AnimatablePair(headMaxY, headWidth)) }
        set {
            headMidX = newValue.first
            headMaxY = newValue.second.first
            headWidth = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = headWidth
        let h = headWidth * FaceDetectionService.headAspect
        let neckTop = headMaxY - h * 0.07
        let neckBottom = headMaxY + h * 0.10
        let shoulderEnd = headMaxY + h * 0.48
        let sides: [CGFloat] = [-1, 1]
        for side in sides {
            path.move(to: CGPoint(x: headMidX + side * w * 0.27, y: neckTop))
            path.addLine(to: CGPoint(x: headMidX + side * w * 0.28, y: neckBottom))
            path.addCurve(
                to: CGPoint(x: headMidX + side * w * 1.2, y: shoulderEnd),
                control1: CGPoint(x: headMidX + side * w * 0.34, y: neckBottom + h * 0.14),
                control2: CGPoint(x: headMidX + side * w * 1.14, y: neckBottom + h * 0.08)
            )
        }
        return path
    }
}
