import CoreGraphics
import Foundation

/// 一個顏色，數值直接當 709 的 RGB（0…1）。存檔寫成「#RRGGBB」。
struct CaptionColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = CaptionColor(red: 1, green: 1, blue: 1)
    static let black = CaptionColor(red: 0, green: 0, blue: 0)

    init(red: Double, green: Double, blue: Double) {
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        self.red = unit(red)
        self.green = unit(green)
        self.blue = unit(blue)
    }

    /// 「#RRGGBB」或「RRGGBB」，讀不懂回 nil。
    init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    var hex: String {
        func byte(_ value: Double) -> Int { Int((value * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// 亮不亮：決定疊在上面、或描在外面的要用黑還是白。
    var isLight: Bool { 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.55 }
    /// 疊在這個顏色上看得清楚的字色。
    var readable: CaptionColor { isLight ? .black : .white }
    var cgColor: CGColor { CGColor(red: red, green: green, blue: blue, alpha: 1) }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let made = CaptionColor(hex: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "顏色讀不懂"))  // i18n: 除錯
        }
        self = made
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(hex)
    }
}

/// 一句字幕配的圖。跟著句子走：句子挪、被剪、補錄往後推，圖都跟著。
struct LinePicture: Codable, Equatable {
    enum Layout: String, Codable, CaseIterable, Identifiable {
        /// 整個畫面換成這張圖，聲音照講。
        case full
        /// 上方一張卡片，人還看得到。
        case card
        var id: String { rawValue }
        var label: String { self == .full ? L("全螢幕") : L("上方小卡") }
    }

    /// 專案資料夾裡的檔名，開頭一定是 filePrefix。
    var file: String
    var layout: Layout = .full

    init(file: String, layout: Layout = .full) {
        self.file = file
        self.layout = layout
    }

    private enum CodingKeys: String, CodingKey { case file, layout }

    /// 之後加了新的放法，舊版讀到當成全螢幕，不讓整個專案打不開。
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(file: (try? box.decode(String.self, forKey: .file)) ?? "",
                  layout: (try? box.decode(Layout.self, forKey: .layout)) ?? .full)
    }

    static let filePrefix = "picture-"
    static func newFileName() -> String { filePrefix + UUID().uuidString + ".jpg" }

    /// 重新對字幕之後，把舊句子的圖和推近的選擇搬到新句子上：照中間那一刻落在哪一句。
    /// 圖是使用者自己選的，不能弄丟：沒對到句子、或那一句已經有圖的，放到時間最近、還沒有圖的句子。
    static func carry(from old: [CaptionLine], to fresh: [CaptionLine]) -> [CaptionLine] {
        var result = fresh
        var waiting: [(picture: LinePicture, middle: Double)] = []
        for line in old where line.picture != nil || line.pushIn != nil {
            let middle: Double = (line.start + line.end) / 2
            let match: Int? = result.firstIndex { canHold($0) && $0.start <= middle && middle < $0.end }
            if let match, result[match].pushIn == nil { result[match].pushIn = line.pushIn }
            guard let picture = line.picture else { continue }
            if let match, result[match].picture == nil {
                result[match].picture = picture
            } else {
                waiting.append((picture, middle))
            }
        }
        // 對得到的都放好了才輪到這些，不會搶走別人的句子。
        for item in waiting {
            func distance(_ index: Int) -> Double {
                max(0, result[index].start - item.middle, item.middle - result[index].end)
            }
            let free: [Int] = result.indices.filter { canHold(result[$0]) && result[$0].picture == nil }
            guard let nearest = free.min(by: { distance($0) < distance($1) }) else { continue }
            result[nearest].picture = item.picture
        }
        return result
    }

    /// 漏講的句子不會出現在影片上，圖放上去就看不到了。
    private static func canHold(_ line: CaptionLine) -> Bool {
        line.status != .missing && line.end > line.start
    }
}

/// 開場大標題：影片一開始大字講主題。
struct OpenerCard: Codable, Equatable {
    var isOn = false
    var text = ""

    /// 顯示幾秒。
    static let length: Double = 3
    var shown: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return isOn && !trimmed.isEmpty ? trimmed : nil
    }
}

/// 人名條：名字，和一行身分。
struct NameTag: Codable, Equatable {
    var isOn = false
    var name = ""
    var role = ""

    /// 顯示幾秒。
    static let length: Double = 5
    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedRole: String { role.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isShown: Bool { isOn && !trimmedName.isEmpty }
}

/// 這支影片的「畫面」：推近、開場大標題、人名條。每句的配圖和推近開關放在句子上（CaptionLine）。
struct VisualSettings: Codable, Equatable {
    /// 自動推近。
    var pushIn = false
    /// 臉在哪（0…1、原點左上），推近以它為中心、標題避開它。沒量到是 nil。
    var face: CGRect?
    var opener = OpenerCard()
    var nameTag = NameTag()

    var hasCards: Bool { opener.shown != nil || nameTag.isShown }

    init(pushIn: Bool = false, face: CGRect? = nil, opener: OpenerCard = OpenerCard(), nameTag: NameTag = NameTag()) {
        self.pushIn = pushIn
        self.face = face
        self.opener = opener
        self.nameTag = nameTag
    }

    private enum CodingKeys: String, CodingKey { case pushIn, face, opener, nameTag }

    /// 任何一欄讀壞了都用預設值，不讓整個專案打不開。
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(pushIn: (try? box.decode(Bool.self, forKey: .pushIn)) ?? false,
                  face: try? box.decode(CGRect.self, forKey: .face),
                  opener: (try? box.decode(OpenerCard.self, forKey: .opener)) ?? OpenerCard(),
                  nameTag: (try? box.decode(NameTag.self, forKey: .nameTag)) ?? NameTag())
    }
}

/// 「我的風格」裡字幕樣式以外的部分，每支新影片自動套。字幕樣式是 SettingsStore.captionStyle。
struct LookPreset: Codable, Equatable {
    /// 按一鍵整理時順便打開自動推近。
    var pushIn = true
    /// 新影片自動放開場大標題，字先用稿子第一句。
    var opener = false
    var nameTag = NameTag()

    /// 有開場大標題或人名條要自動放。
    var hasCards: Bool { opener || nameTag.isShown }

    static let key = "lookPreset"

    static func load(_ defaults: UserDefaults = .standard) -> LookPreset {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LookPreset.self, from: $0) } ?? LookPreset()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// 新專案一開始的「畫面」。推近等一鍵整理（或自己打開）才開。
    func visuals(script: String) -> VisualSettings {
        let title: String = opener ? CoverPick.defaultTitle(script: script, captions: []) : ""
        return VisualSettings(opener: OpenerCard(isOn: opener && !title.isEmpty, text: title), nameTag: nameTag)
    }
}
