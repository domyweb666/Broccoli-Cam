import SwiftUI

/// 成就頁、詳情、拿到那一條、設定頁成就卡的配色：深灰黑底、奶油白和圖示的紅、棕、偏暖白字。
/// 有幾個顏色付費頁、設定頁、素材頁也在用，要加就加新的，不要改掉舊的。
enum AchievementPalette {
    static let background = rgb(0x141214)
    /// 偏暖白字
    static let cream = rgb(0xF6ECEF)
    static let creamSecondary = cream.opacity(0.64)
    static let creamTertiary = cream.opacity(0.42)
    /// 奶油白：大字、按鈕、進度線、亮起來的小孔、「新」
    static let accent = Theme.accent
    /// 奶油白底上的深色字
    static let onAccent = rgb(0x2A1A20)
    /// 分隔線
    static let separator = cream.opacity(0.13)
    /// 圖示的深棕和紅：進度表上拿到的圓圈底、紅色播放線和圖示裡的重點
    static let ink = rgb(0x2B1D08)
    static let red = rgb(0xE5432E)
    /// 進度線的卡片，和卡片標題的字
    static let trackCard = rgb(0x201E20)
    static let trackLabel = rgb(0xCFC6C8)
    /// 還沒走到的線、線上的刻度、還沒拿到的圓圈框和空格子的虛線
    static let trackBase = rgb(0x4C464A)
    static let trackTick = rgb(0x5A5356)
    static let nodeOff = rgb(0x6E6668)
    /// 清單裡還沒拿到的圓圈底、還沒拿到的小圖示
    static let rowOff = rgb(0x262326)
    static let glyphOff = rgb(0xA79C8D)
    /// 「下一個」那三個字
    static let warm = rgb(0xC9BCA4)
    /// 沒拿到的郵票，邊上還沒亮的小孔
    static let holeOff = rgb(0x5A524A)
    /// 拿到那一條
    static let banner = LinearGradient(colors: [rgb(0x2C2529), rgb(0x1B171A)], startPoint: .top, endPoint: .bottom)
    /// 設定頁最上面的成就卡：偏暖的深棕，跟主色奶油白同一個色相，也跟一般的深灰列分得開。上面是郵票那一列，下面是「所有成就」
    static let summaryTop = rgb(0x3D3528)
    static let summaryBottom = rgb(0x312B20)

    static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// 成就的動畫（照豆鍵的秒數）。
enum AchievementMotion {
    /// 拿到那一條滑下來、收起來
    static let banner = Animation.spring(duration: 0.38, bounce: 0.2)
    /// 大郵票放開手彈回原本的角度
    static let settle = Animation.spring(duration: 0.5, bounce: 0.3)
    /// 新拿到的郵票「啪」貼上來；等全螢幕蓋上來再開始
    static let stick = Animation.spring(duration: 0.62, bounce: 0.35).delay(0.2)
    /// 那一條幾秒後自己收
    static let bannerSeconds: Double = 5
    /// 按下去縮多少
    static let pressScale: CGFloat = 0.97
    static let pressDuration: Double = 0.12
}

/// 成就畫面上的字。
enum AchievementText {
    static let title = L("成就")
    static let secretName = L("？？？")
    static let secretCondition = L("先不說。碰到了就知道。")
    static let newTag = L("新")
    static let notYet = L("還沒拿到")
    static let close = L("關閉")
    static let done = L("完成")
    static let hintGot = L("拖著轉轉看，光會跟著走")
    static let hintLocked = L("可以拿起來轉轉看")
    static let hintHoles = L("邊邊的小孔全部亮起來就拿到了")
    /// 日期章最下面兩個字
    static let got = L("拿到")
    static let bannerOneHint = L("點一下拿起來看")
    static let bannerManyHint = L("點一下去看")
    /// 設定頁成就卡底下那一列
    static let allTitle = L("所有成就")
    /// 設定頁成就卡：一張都還沒拿到時寫的
    static let firstHint = L("錄完第一段，就會拿到第一張郵票。")

    /// 成就頁：最上面的「下一個」、只要做一次的那張清單
    static let next = L("下一個")
    static let onceTitle = L("做過一次就拿到")

    /// 「還差 2 天」
    static func left(_ count: Int, _ unit: AchievementUnit) -> String {
        switch unit {
        case .recording: return L("還差 \(count) 段")
        case .day: return L("還差 \(count) 天")
        case .save: return L("還差 \(count) 次")
        }
    }

    /// 「就拿到「熟面孔」：有錄影的日子，加起來 7 天」
    static func reward(_ achievement: Achievement) -> String {
        L("就拿到「\(achievement.title)」：\(achievement.detail)")
    }

    /// 「5／7 天，還差 2 天」
    static func progress(_ value: Int, of achievement: Achievement) -> String {
        let rest: Int = AchievementRules.remaining(value: value, goal: achievement.goal)
        return L("\(ratio(min(value, achievement.goal), achievement))，\(left(rest, achievement.unit))")
    }

    /// 「5／7 天」
    private static func ratio(_ value: Int, _ achievement: Achievement) -> String {
        switch achievement.unit {
        case .recording: return L("\(value)／\(achievement.goal) 段")
        case .day: return L("\(value)／\(achievement.goal) 天")
        case .save: return L("\(value)／\(achievement.goal) 次")
        }
    }

    /// 全部拿到之後，最上面改寫累計數字。
    static func allDone(_ total: Int) -> String {
        L("\(total) 個都拿到了")
    }

    static func recordedTotal(_ count: Int) -> String {
        L("錄了 \(count) 段")
    }

    static func otherTotals(days: Int, exports: Int) -> String {
        L("有錄影的日子 \(days) 天，存進照片 \(exports) 次")
    }

    /// 「4／12 張」
    static func score(_ got: Int, of total: Int) -> String {
        L("\(got)／\(total) 張")
    }

    /// 拿到那一條的大字：一張寫名稱，好幾張寫張數。
    static func bannerTitle(_ achievements: [Achievement]) -> String {
        if achievements.count == 1, let one = achievements.first {
            return L("拿到新郵票：\(one.title)")
        }
        return L("拿到 \(achievements.count) 張新郵票")
    }

    /// 秘密的沒拿到時不說名稱。
    static func shownName(_ achievement: Achievement, got: Bool) -> String {
        achievement.secret && !got ? secretName : achievement.title
    }

    static func shownCondition(_ achievement: Achievement, got: Bool) -> String {
        achievement.secret && !got ? secretCondition : achievement.detail
    }

    /// 語音朗讀用。progress 是還沒拿到的累積型數到多少。
    static func spoken(_ achievement: Achievement, date: Date?, progress: Int?) -> String {
        if let date {
            return L("\(achievement.title)，已拿到，\(date.formatted(date: .long, time: .omitted))")
        }
        if achievement.secret {
            return L("秘密郵票，還沒拿到")
        }
        if let progress {
            return L("\(achievement.title)，還沒拿到，\(achievement.detail)，\(spokenProgress(progress, of: achievement))")
        }
        return L("\(achievement.title)，還沒拿到，\(achievement.detail)")
    }

    /// 「已經 5 天，還差 2 天」：斜線唸出來聽不懂，換個說法。
    static func spokenProgress(_ value: Int, of achievement: Achievement) -> String {
        let rest: Int = AchievementRules.remaining(value: value, goal: achievement.goal)
        return L("\(already(value, achievement.unit))，\(left(rest, achievement.unit))")
    }

    /// 「已經 5 天」
    private static func already(_ value: Int, _ unit: AchievementUnit) -> String {
        switch unit {
        case .recording: return L("已經 \(value) 段")
        case .day: return L("已經 \(value) 天")
        case .save: return L("已經 \(value) 次")
        }
    }

    /// 存檔裡的「2026-12-05」寫成「12/5」。
    static func shortDay(key: String) -> String {
        let parts: [Int] = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return key }
        return "\(parts[1])/\(parts[2])"
    }

    /// 日期格子唸成「12 月 5 日」，其他語言照語言排。
    static func spokenDays(_ keys: [String]) -> String {
        let names: [String] = keys.map { key in
            let parts: [Int] = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return key }
            if AppLanguage.isChinese { return L("\(parts[1]) 月 \(parts[2]) 日") }
            let calendar = Calendar(identifier: .gregorian)
            let wanted = DateComponents(year: parts[0], month: parts[1], day: parts[2])
            guard let date = calendar.date(from: wanted) else { return key }
            return ForeignDay.text(date, year: false, wide: true, calendar: calendar)
        }
        return names.joined(separator: L("、"))
    }

    /// 「2026/12/13」，其他語言照語言排。
    static func day(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        guard AppLanguage.isChinese else { return ForeignDay.text(date, year: true, calendar: calendar) }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 「2026」：日期章用。
    static func year(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        "\(calendar.component(.year, from: date))"
    }

    /// 「12/13」：月/日，不補零。小卡和進度表放不下年份。
    static func shortDay(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let parts: DateComponents = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }

    /// 「12/13 拿到」
    static func gotOn(_ date: Date) -> String {
        L("\(shortDay(date)) 拿到")
    }

    /// 「6／20」：沒拿到的累積型給原始數字。
    static func count(_ value: Int, of goal: Int) -> String {
        L("\(min(value, goal))／\(goal)")
    }
}

extension Achievement {
    /// 郵票的尺寸，有直的有橫的。跟 tools/achievement_stamps.py 的 TALL、WIDE 一樣，兩邊要一起改。
    var stampSize: CGSize {
        switch id {
        case "days7", "days30", "firstCut", "firstPatch", "firstCaption", "firstTidy":
            return CGSize(width: 180, height: 124)
        default:
            return CGSize(width: 120, height: 148)
        }
    }

    /// 放進這個框裡，1 單位是幾 pt。
    func stampScale(in box: CGSize) -> CGFloat {
        min(box.width / stampSize.width, box.height / stampSize.height)
    }
}

/// 一張郵票，照原本的比例放進 box。拿到的是彩色那張，沒拿到的是深灰那張、邊上一圈小孔照進度亮；
/// 秘密的那張灰圖上本來就畫著問號。圖不給語音朗讀，名稱和狀態由外面那一層唸。
struct StickerView: View {
    let achievement: Achievement
    let got: Bool
    let box: CGSize
    /// 沒拿到的累積型數到多少；nil 小孔都不亮
    var progress: Int?

    var body: some View {
        let scale: CGFloat = achievement.stampScale(in: box)
        let width: CGFloat = achievement.stampSize.width * scale
        let height: CGFloat = achievement.stampSize.height * scale
        Image(got ? achievement.imageName : achievement.lockedImageName)
            .resizable()
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(got ? 0.36 : 0), radius: height * 0.035, y: height * 0.04)
            .overlay {
                if !got {
                    StampHoles(achievement: achievement, progress: progress ?? 0, scale: scale)
                }
            }
            .accessibilityHidden(true)
    }
}

/// 沒拿到的郵票邊上那圈小孔：從左上角順時針，做到多少亮到多少。亮的也大一點，不只靠顏色分。
private struct StampHoles: View {
    let achievement: Achievement
    let progress: Int
    let scale: CGFloat

    var body: some View {
        let spots: [CGPoint] = StampEdge.holes(achievement.stampSize)
        let lit: Int = StampEdge.lit(total: spots.count, value: progress, goal: achievement.goal)
        ZStack {
            StampEdge.dots(Array(spots.dropFirst(lit)), radius: 1.75, scale: scale)
                .fill(AchievementPalette.holeOff)
            StampEdge.dots(Array(spots.prefix(lit)), radius: 2.2, scale: scale)
                .fill(AchievementPalette.accent)
        }
    }
}

/// 小孔的位置和亮幾顆。純函式。
enum StampEdge {
    /// 離邊多遠、大約隔多遠一顆（郵票單位）。
    private static let inset: CGFloat = 3.2
    private static let pitch: CGFloat = 8.2

    /// 從左上角順時針一圈。
    static func holes(_ size: CGSize) -> [CGPoint] {
        let right: CGFloat = size.width - inset
        let bottom: CGFloat = size.height - inset
        let turns: [CGPoint] = [
            CGPoint(x: inset, y: inset), CGPoint(x: right, y: inset),
            CGPoint(x: right, y: bottom), CGPoint(x: inset, y: bottom)
        ]
        var spots: [CGPoint] = []
        for index in 0..<4 {
            let from: CGPoint = turns[index]
            let to: CGPoint = turns[(index + 1) % 4]
            let length: CGFloat = abs(to.x - from.x) + abs(to.y - from.y)
            let count: Int = max(1, Int((length / pitch).rounded()))
            for step in 0..<count {
                let part: CGFloat = CGFloat(step) / CGFloat(count)
                spots.append(CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
            }
        }
        return spots
    }

    /// 亮幾顆：開始了至少亮一顆，還沒拿到至少留一顆沒亮。
    static func lit(total: Int, value: Int, goal: Int) -> Int {
        guard value > 0, goal > 0, total > 1 else { return 0 }
        let share: Double = Double(value) / Double(goal)
        return min(total - 1, max(1, Int((Double(total) * share).rounded())))
    }

    static func dots(_ spots: [CGPoint], radius: CGFloat, scale: CGFloat) -> Path {
        var path = Path()
        let half: CGFloat = radius * scale
        for spot in spots {
            path.addEllipse(in: CGRect(x: spot.x * scale - half, y: spot.y * scale - half, width: half * 2, height: half * 2))
        }
        return path
    }
}

/// 日期章：蓋在拿到的郵票右下角，寫哪一天拿到。scale 是郵票 1 單位幾 pt。
struct StampPostmark: View {
    let date: Date
    let scale: CGFloat

    /// 章的半徑（郵票單位）。
    static let radius: CGFloat = 20.6

    var body: some View {
        let unit: CGFloat = scale * 0.86
        ZStack {
            Circle()
                .fill(AchievementPalette.background)
            Circle()
                .strokeBorder(AchievementPalette.accent, lineWidth: 1.8 * unit)
                .padding(0.6 * unit)
            Circle()
                .strokeBorder(AchievementPalette.accent, lineWidth: 0.8 * unit)
                .padding(4.8 * unit)
            VStack(spacing: 0) {
                Text(AchievementText.year(date))
                    .font(.system(size: 6.5 * unit, weight: .bold).monospacedDigit())
                Text(AchievementText.shortDay(date))
                    .font(.system(size: 10.5 * unit, weight: .black).monospacedDigit())
                Text(AchievementText.got)
                    .font(.system(size: 6.5 * unit, weight: .bold))
            }
            .foregroundStyle(AchievementPalette.accent)
            .lineLimit(1)
            .fixedSize()
        }
        .frame(width: Self.radius * 2 * scale, height: Self.radius * 2 * scale)
        .rotationEffect(.degrees(-10))
        .accessibilityHidden(true)
    }
}

/// 成就、郵票小卡、拿到那一條：按下去縮一點。
struct StickerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? AchievementMotion.pressScale : 1)
            .animation(.easeOut(duration: AchievementMotion.pressDuration), value: configuration.isPressed)
    }
}

/// 深底上的按鈕：奶油白實心。
struct AchievementButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(AchievementPalette.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(AchievementPalette.accent, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? AchievementMotion.pressScale : 1)
            .animation(.easeOut(duration: AchievementMotion.pressDuration), value: configuration.isPressed)
    }
}

/// 「新」：拿到了、還沒點開看過。
struct AchievementNewTag: View {
    var body: some View {
        Text(AchievementText.newTag)
            .font(.caption.weight(.bold))
            .foregroundStyle(AchievementPalette.onAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(AchievementPalette.accent, in: Capsule())
            .accessibilityHidden(true)
    }
}
