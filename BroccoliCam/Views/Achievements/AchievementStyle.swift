import SwiftUI
import UIKit

/// 成就頁、詳情、拿到那一條、設定頁成就卡的配色。照豆鍵的成就頁，換成 Expertake 的：深灰黑底、奶油白點綴、偏暖白字。
enum AchievementPalette {
    static let background = rgb(0x141214)
    /// 偏暖白字
    static let cream = rgb(0xF6ECEF)
    static let creamSecondary = cream.opacity(0.64)
    static let creamTertiary = cream.opacity(0.42)
    /// 奶油白：日期膠囊、按鈕、進度環、「新」
    static let accent = Theme.accent
    /// 奶油白底上的深色字
    static let onAccent = rgb(0x2A1A20)
    /// 深底上的卡片、灰鈕、分隔線
    static let card = Color.white.opacity(0.07)
    static let muted = Color.white.opacity(0.11)
    static let separator = cream.opacity(0.13)
    /// 進度環的底，和環後面那塊墊底（環疊在郵票上，沒有墊底會跟圖案混在一起）
    static let ringTrack = Color.white.opacity(0.16)
    static let ringBack = rgb(0x1B171A)
    /// 拿到那一條
    static let banner = LinearGradient(colors: [rgb(0x2C2529), rgb(0x1B171A)], startPoint: .top, endPoint: .bottom)
    /// 設定頁最上面的成就卡：偏暖的深棕，跟主色奶油白同一個色相，也跟一般的深灰列分得開。上面是貼紙那一列，下面是「所有成就」
    static let summaryTop = rgb(0x3D3528)
    static let summaryBottom = rgb(0x312B20)
    /// 占位貼紙的深棕框
    static let stickerInk = rgb(0x3A1E1A)

    /// 占位貼紙的底色，一個分區一個色。
    static func stickerTint(_ category: Achievement.Category) -> Color {
        switch category {
        case .recording: return rgb(0xF2C9D6)
        case .editing: return rgb(0xCFE3C8)
        case .export: return rgb(0xF7DFA3)
        }
    }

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
    /// 大貼紙放開手彈回原本的角度
    static let settle = Animation.spring(duration: 0.5, bounce: 0.3)
    /// 新拿到的貼紙「啪」貼上來；等全螢幕蓋上來再開始
    static let stick = Animation.spring(duration: 0.62, bounce: 0.35).delay(0.2)
    /// 那一條幾秒後自己收
    static let bannerSeconds: Double = 5
    /// 按下去縮多少
    static let pressScale: CGFloat = 0.97
    static let pressDuration: Double = 0.12
}

/// 成就畫面上的字。
enum AchievementText {
    static let title = "成就"
    static let secretName = "？？？"
    static let secretCondition = "先不說。碰到了就知道。"
    static let newTag = "新"
    static let notYet = "還沒拿到"
    static let close = "關閉"
    static let done = "完成"
    static let hintGot = "拖著轉轉看，光會跟著走"
    static let hintLocked = "還沒拿到，也可以拿起來轉"
    static let bannerOneHint = "點一下拿起來看"
    static let bannerManyHint = "點一下去看"
    /// 設定頁成就卡底下那一列
    static let allTitle = "所有成就"
    /// 設定頁成就卡：一張都還沒拿到時寫的
    static let firstHint = "錄完第一段，就會拿到第一張貼紙。"

    /// 「4／12 張」
    static func score(_ got: Int, of total: Int) -> String {
        "\(got)／\(total) 張"
    }

    /// 拿到那一條的大字：一張寫名稱，好幾張寫張數。
    static func bannerTitle(_ achievements: [Achievement]) -> String {
        if achievements.count == 1, let one = achievements.first {
            return "拿到新貼紙：\(one.title)"
        }
        return "拿到 \(achievements.count) 張新貼紙"
    }

    /// 秘密的沒拿到時不說名稱。
    static func shownName(_ achievement: Achievement, got: Bool) -> String {
        achievement.secret && !got ? secretName : achievement.title
    }

    static func shownCondition(_ achievement: Achievement, got: Bool) -> String {
        achievement.secret && !got ? secretCondition : achievement.detail
    }

    /// 語音朗讀用。
    static func spoken(_ achievement: Achievement, date: Date?, percent: Int?) -> String {
        if let date {
            return "\(achievement.title)，已拿到，\(date.formatted(date: .long, time: .omitted))"
        }
        if achievement.secret {
            return "秘密貼紙，還沒拿到"
        }
        var text = "\(achievement.title)，還沒拿到，\(achievement.detail)"
        if let percent {
            text += "，進度百分之 \(percent)"
        }
        return text
    }

    /// 「2026/12/13」
    static func day(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 「12/13」：月/日，不補零。設定頁成就卡的小卡放不下年份。
    static func shortDay(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let parts: DateComponents = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }

    /// 「6／20」：沒拿到的累積型給原始數字。
    static func count(_ value: Int, of goal: Int) -> String {
        "\(min(value, goal))／\(goal)"
    }
}

/// 貼紙圖本身（拿到的樣子）。Assets 裡有 sticker-<id> 就用圖，沒有就畫占位：白邊圓形底＋深棕框＋SF Symbol。
struct StickerArt: View {
    let achievement: Achievement
    let size: CGFloat

    var body: some View {
        if let image = UIImage(named: achievement.imageName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else {
            ZStack {
                Circle()
                    .fill(Color.white)
                Circle()
                    .fill(AchievementPalette.stickerTint(achievement.category))
                    .padding(size * 0.065)
                Circle()
                    .strokeBorder(AchievementPalette.stickerInk, lineWidth: max(1.5, size * 0.03))
                    .padding(size * 0.065)
                Image(systemName: achievement.icon)
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(AchievementPalette.stickerInk)
            }
        }
    }
}

/// 貼紙的形狀（不透明的地方），拿來當反光的遮罩、剪影。
struct StickerShape: View {
    let achievement: Achievement
    let color: Color

    var body: some View {
        if let image = UIImage(named: achievement.imageName) {
            Image(uiImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(color)
        } else {
            Circle()
                .fill(color)
        }
    }
}

/// 一張貼紙（2026-12-27 起是郵票）。拿到的是彩色那張，沒拿到的是深灰那張；秘密的那張灰圖上本來就畫著問號。
/// 累積型在右下角疊一圈進度環。圖不給語音朗讀，名稱和狀態由外面那一層唸。
struct StickerView: View {
    let achievement: Achievement
    let got: Bool
    let size: CGFloat
    /// 進度環的百分比；nil 不畫環
    var percent: Int?

    var body: some View {
        ZStack {
            if got {
                StickerArt(achievement: achievement, size: size)
                    .shadow(color: .black.opacity(0.36), radius: size * 0.035, y: size * 0.04)
            } else {
                locked
                if let percent, !achievement.secret {
                    StickerProgressRing(percent: percent, size: size)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// 沒有灰圖時退回同一張圖的淡色剪影。
    @ViewBuilder private var locked: some View {
        if let image = UIImage(named: achievement.lockedImageName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else {
            StickerShape(achievement: achievement, color: Color.white.opacity(0.15))
        }
    }
}

/// 郵票右下角的一圈進度和百分比。
private struct StickerProgressRing: View {
    let percent: Int
    let size: CGFloat

    var body: some View {
        let line: CGFloat = size * 0.06
        ZStack {
            Circle()
                .stroke(AchievementPalette.ringTrack, lineWidth: line)
            Circle()
                .trim(from: 0, to: CGFloat(percent) / 100)
                .stroke(AchievementPalette.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(verbatim: "\(percent)%")
                .font(.system(size: size * 0.12, weight: .bold).monospacedDigit())
                .foregroundStyle(AchievementPalette.cream)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .frame(width: size * 0.36, height: size * 0.36)
        .background {
            Circle()
                .fill(AchievementPalette.ringBack)
                .padding(-line)
        }
        .offset(x: size * 0.26, y: size * 0.28)
    }
}

/// 貼紙卡片、拿到那一條：按下去縮一點。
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

/// 框線小膠囊：日期。
struct AchievementPill: View {
    let text: String
    var color: Color = AchievementPalette.accent

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .overlay {
                Capsule()
                    .strokeBorder(color, lineWidth: 1.5)
            }
    }
}

/// 卡片右上角的「新」。
struct AchievementNewTag: View {
    var body: some View {
        Text(AchievementText.newTag)
            .font(.caption.weight(.bold))
            .foregroundStyle(AchievementPalette.onAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(AchievementPalette.accent, in: Capsule())
            .padding(8)
            .accessibilityHidden(true)
    }
}
