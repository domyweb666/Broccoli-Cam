import CoreGraphics
import Foundation

/// 錄前檢查找到的問題。光線最多報一項（背光 > 太暗 > 一邊暗），聲音一項。
enum PrecheckIssue: String, CaseIterable, Identifiable {
    case backlight
    case dark
    case uneven
    case noisy

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .backlight: return "sun.max.trianglebadge.exclamationmark"
        case .dark: return "moon.fill"
        case .uneven: return "circle.lefthalf.filled"
        case .noisy: return "speaker.wave.3.fill"
        }
    }
}

/// 畫面量到的東西。沒看到臉就不會有這份，光線那一項直接放行。
struct PrecheckLight: Equatable {
    /// 臉中間那一塊的亮度（gamma 0…1），跟一鍵優化同一種量法（LookAnalyzer）。
    var face: Double
    /// 臉以外的地方，亮的那四分之一從多亮開始（第 75 百分位）。臉以外的地方太少時是 nil。
    var background: Double?
    /// 臉以外的地方快要全白（≥ 0.92）的比例。
    var backgroundClipped: Double
    /// 臉暗的那一半 ÷ 亮的那一半，1 是兩邊一樣亮。量不出來是 1。
    var sideRatio: Double
    /// 兩半差多少（gamma）。
    var sideGap: Double
    /// 感光度已經拉到很高、或拉不到要的亮度：房間本來就暗。
    var gainHigh: Bool
}

/// 錄前檢查的判斷：開錄前看一眼臉的光線、聽一下背景音量。全是純函式，餵 LookSample 和音量就能測。
/// 門檻都是估的，真機上調這裡；白話說明在 docs/錄前檢查.md。
enum RecordPrecheck {
    /// 臉比這個暗，不管相機狀態都算暗。
    static let darkFace: Double = 0.25
    /// 臉比這個暗、而且相機已經把感光度拉很高，也算暗（跟一鍵優化「請靠近光源」同一個數字）。
    static let dimFace: Double = 0.42
    /// 背光：臉比這個暗，而且後面比臉亮很多。
    static let backlitFace: Double = 0.45
    /// 背光：後面亮的地方比臉亮這麼多。
    static let backlightGap: Double = 0.30
    /// 背光：臉以外快要全白的面積比例（窗戶）。
    static let backlightClipped: Double = 0.25
    /// 一邊暗：暗的那半不到亮的那半的這個比例（約差 1.9 格曝光）。
    static let unevenRatio: Double = 0.55
    /// 一邊暗：兩半至少差這麼多，全臉都暗時比例會被放大，要另外擋。
    static let unevenGap: Double = 0.18
    /// 背景音量（dBFS）到這裡算吵。一鍵剪把 -45 以上當有聲音，-40 的底噪會讓停頓剪不乾淨。
    static let noisyFloor: Float = -40
    /// 至少要量到幾次音量才算數。
    static let minLevels = 5
    /// 相機感光度用到最大值的幾成算「拉很高」。
    static let highISORatio: Double = 0.5

    // MARK: - 量畫面

    /// 量臉和背景。landscape：手機橫放，影格裡的臉是側的，左右兩半要改成上下兩半比。
    static func light(_ sample: LookSample, landscape: Bool, gainHigh: Bool) -> PrecheckLight? {
        guard let face = sample.face, let reading = LookAnalyzer.measure(sample), reading.hasFace else { return nil }
        let back = Self.background(sample, face: face)
        let halves = Self.sides(sample, face: face, landscape: landscape)
        return PrecheckLight(face: reading.faceLuma, background: back.bright, backgroundClipped: back.clipped,
                             sideRatio: halves.ratio, sideGap: halves.gap, gainHigh: gainHigh)
    }

    /// 臉框往外擴一半以外的地方。身體也算在裡面，背光要很明顯才會被判出來（寧可少報）。
    private static func background(_ sample: LookSample, face: CGRect) -> (bright: Double?, clipped: Double) {
        let width = Double(sample.width)
        let height = Double(sample.height)
        let x0 = Int((Double(face.minX) - Double(face.width) * 0.5) * width)
        let x1 = Int((Double(face.maxX) + Double(face.width) * 0.5) * width)
        let y0 = Int((Double(face.minY) - Double(face.height) * 0.5) * height)
        let y1 = Int((Double(face.maxY) + Double(face.height) * 0.5) * height)
        var histogram = [Int](repeating: 0, count: 256)
        var total = 0
        var clipped = 0
        for y in 0..<sample.height {
            let insideRows = y >= y0 && y < y1
            for x in 0..<sample.width {
                if insideRows && x >= x0 && x < x1 { continue }
                let luma = Self.luma(sample, x: x, y: y)
                histogram[min(255, max(0, Int(luma * 255 + 0.5)))] += 1
                total += 1
                if luma >= 0.92 { clipped += 1 }
            }
        }
        // 臉占滿大半個畫面，背景太少，量了也不準。
        guard total >= sample.width * sample.height / 10 else { return (nil, 0) }
        return (LookAnalyzer.percentile(histogram, total: total, 0.75), Double(clipped) / Double(total))
    }

    /// 臉中間那塊（跟一鍵優化取的範圍一樣）切兩半，各自去掉太暗、太亮的再平均。
    private static func sides(_ sample: LookSample, face: CGRect, landscape: Bool) -> (ratio: Double, gap: Double) {
        let width = Double(sample.width)
        let height = Double(sample.height)
        let x0 = max(0, Int((Double(face.minX) + Double(face.width) * 0.2) * width))
        let x1 = min(sample.width, Int((Double(face.minX) + Double(face.width) * 0.8) * width))
        let y0 = max(0, Int((Double(face.minY) + Double(face.height) * 0.18) * height))
        let y1 = min(sample.height, Int((Double(face.minY) + Double(face.height) * 0.8) * height))
        guard x1 - x0 >= 4, y1 - y0 >= 4 else { return (1, 0) }
        var first: [Double] = []
        var second: [Double] = []
        let middleX = (x0 + x1) / 2
        let middleY = (y0 + y1) / 2
        for y in y0..<y1 {
            for x in x0..<x1 {
                let luma = Self.luma(sample, x: x, y: y)
                let isFirst: Bool = landscape ? y < middleY : x < middleX
                if isFirst {
                    first.append(luma)
                } else {
                    second.append(luma)
                }
            }
        }
        guard let a = trimmedMean(first), let b = trimmedMean(second) else { return (1, 0) }
        let low = min(a, b)
        let high = max(a, b)
        guard high > 0.01 else { return (1, 0) }
        return (low / high, high - low)
    }

    /// 丟掉太暗（眉眼、鼻孔）和全白的，再取中間那段（30%～88%）平均，跟 LookAnalyzer 量臉的方法一樣。
    static func trimmedMean(_ values: [Double]) -> Double? {
        let kept = values.filter { $0 > 0.03 && $0 < 0.985 }.sorted()
        guard kept.count >= 10 else { return nil }
        let from = Int(Double(kept.count) * 0.30)
        let to = max(from + 1, Int(Double(kept.count) * 0.88))
        let part = kept[from..<to]
        return part.reduce(0, +) / Double(part.count)
    }

    private static func luma(_ sample: LookSample, x: Int, y: Int) -> Double {
        let base = (y * sample.width + x) * 3
        let r = Double(sample.pixels[base]) / 255
        let g = Double(sample.pixels[base + 1]) / 255
        let b = Double(sample.pixels[base + 2]) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    // MARK: - 量聲音

    /// 背景音量：一秒多量到的音量裡，小的那四分之一的位置。中間講一兩句話不會被當成吵。
    /// 量到的次數不夠（模擬器、沒有麥克風權限）回 nil，聲音那一項直接放行。
    static func noiseFloor(_ levels: [Float]) -> Float? {
        let usable = levels.filter { $0.isFinite && $0 > -159 }.sorted()
        guard usable.count >= minLevels else { return nil }
        return usable[Int(Double(usable.count - 1) * 0.25)]
    }

    // MARK: - 判斷

    static func issues(light: PrecheckLight?, noise: Float?) -> [PrecheckIssue] {
        var found: [PrecheckIssue] = []
        if let light {
            let backGap: Double = (light.background ?? 0) - light.face
            if light.face < backlitFace, backGap >= backlightGap || light.backgroundClipped >= backlightClipped {
                found.append(.backlight)
            } else if light.face < darkFace || (light.face < dimFace && light.gainHigh) {
                found.append(.dark)
            } else if light.sideRatio < unevenRatio, light.sideGap >= unevenGap {
                found.append(.uneven)
            }
        }
        if let noise, noise >= noisyFloor {
            found.append(.noisy)
        }
        return found
    }

    /// 除錯層、紀錄用的一行數字。
    static func note(light: PrecheckLight?, noise: Float?) -> String {
        var parts: [String] = []
        if let light {
            parts.append(String(format: "臉%.2f 背景%@ 全白%.0f%% 兩側%.2f(差%.2f) 增益%@",  // i18n: 只進紀錄
                                light.face, light.background.map { String(format: "%.2f", $0) } ?? "—",
                                light.backgroundClipped * 100, light.sideRatio, light.sideGap,
                                light.gainHigh ? "高" : "低"))  // i18n: 只進紀錄
        } else {
            parts.append("沒有臉")  // i18n: 只進紀錄
        }
        if let noise {
            parts.append(String(format: "背景音量%.0fdB", Double(noise)))  // i18n: 只進紀錄
        } else {
            parts.append("沒有音量")  // i18n: 只進紀錄
        }
        return parts.joined(separator: " ")
    }

    // MARK: - 提示卡的字

    static func title(_ issue: PrecheckIssue) -> String {
        switch issue {
        case .backlight: return L("背光，臉比後面暗很多")
        case .dark: return L("臉有點暗")
        case .uneven: return L("臉一邊亮一邊暗")
        case .noisy: return L("背景有點吵")
        }
    }

    /// externalMic：已經接了外接麥克風，就不再叫人去接。
    static func tip(_ issue: PrecheckIssue, externalMic: Bool) -> String {
        switch issue {
        case .backlight: return L("轉個方向讓窗戶在你前面，或在臉前面補一盞燈")
        case .dark: return L("面向窗戶或開燈，會亮很多")
        case .uneven: return L("臉轉正對著光，或在暗的那一邊補一盞燈")
        case .noisy:
            return externalMic
                ? L("換個安靜一點的地方，或把麥克風夾近嘴巴一點")
                : L("換個安靜一點的地方，關掉電扇，或接外接麥克風")
        }
    }
}

/// 有問題時跳的小卡。記著按錄影當下的倒數和自動提詞，「照樣錄」照原本的設定開始。
struct PrecheckCard: Equatable {
    var issues: [PrecheckIssue]
    var externalMic: Bool
    var countdown: Int
    var autoPrompt: Bool
}
