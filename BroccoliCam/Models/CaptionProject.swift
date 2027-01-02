import Foundation

/// 一句字幕是怎麼來的，決定要不要使用者確認。
enum CaptionStatus: String, Codable {
    /// 稿子和聲音對得上。
    case matched
    /// 只對上一部分，要使用者選稿子寫的還是聽到的。
    case uncertain
    /// 稿子有、聲音裡沒有。預設不燒。
    case missing
    /// 聲音裡有、稿子沒有。
    case extra
    /// 沒有稿子，整句是聽出來的。
    case heard
    /// 這一段辨識失敗，時間是猜的。不可以當成漏講。
    case unrecognized

    /// 一開始就要使用者看過的。
    var needsReview: Bool { self != .matched }
}

/// 對上了、但講的可能和稿子不一樣。只標出來給人聽。
enum CaptionDoubt: String, Codable {
    /// 數字不一樣，或數字沒講到。
    case number
    /// 一字之差：相反字，或多一個、少一個「不」。
    case word
}

/// 一個詞和它在整支影片裡的時間（秒）。拆句時用來算切點。
struct CaptionWord: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double
}

/// 一句字幕。時間是接好之後整支影片的秒數。
struct CaptionLine: Codable, Equatable, Identifiable {
    var id = UUID()
    /// 會燒上去的字。
    var text: String
    /// 稿子寫的。沒有稿子、或是多講的句子是 nil。
    var scriptText: String?
    /// 聽到的。漏講的句子是 nil。
    var heardText: String?
    var start: Double
    var end: Double
    var status: CaptionStatus
    /// 不燒這一句。
    var isHidden = false
    /// 使用者看過了。
    var isConfirmed = false
    var words: [CaptionWord] = []
    /// 為什麼標出來。沒有就是 nil。
    var doubt: CaptionDoubt?
    /// 稿子寫的那個字或數字，例如「30%」。
    var doubtScript: String?
    /// 聽到的，例如「13%」。沒聽到是 nil。
    var doubtHeard: String?
    /// 那個字在第幾秒，和 start 同一個時間基準。
    var doubtTime: Double?
    /// 重點字放大：使用者自己選的那個詞。nil 是照規則自動挑（CaptionEmphasis），空字串是這句不放大。
    /// 舊專案沒有這一欄，讀進來是 nil，照自動挑。
    /// 交給畫字幕的那條路之前，CaptionProject.withEmphasis 會把它換成這句真的要放大的詞（沒有就是空字串）。
    var emphasis: String?
    /// 這句配的圖。沒有是 nil。
    var picture: LinePicture?
    /// 這句要不要推近：使用者自己選的。nil 是照規則（LookPlan）。
    var pushIn: Bool?

    /// 併句時記在 doubtHeard 裡的字，會存進專案檔，不能改。給人看的時候才換成畫面的語言。
    private static let unheard = "沒聽到" // i18n: 存檔

    /// 給人看的原因。
    var doubtNote: String? {
        guard doubt != nil, let doubtScript else { return nil }
        let written: String = doubtScript.components(separatedBy: "、").joined(separator: L("、"))
        guard let doubtHeard else { return L("稿子 \(written)，沒聽到") }
        let shown: String = doubtHeard.components(separatedBy: "、")
            .map { $0 == Self.unheard ? L("沒聽到") : $0 }.joined(separator: L("、"))
        return L("稿子 \(written)，聽到 \(shown)")
    }

    /// 稿子寫的那幾個。併過的句子會有好幾個。
    var doubtScripts: [String] {
        doubtScript?.components(separatedBy: "、") ?? []
    }

    /// 稿子和聽到的只差一個字或數字，可以直接選一個。
    /// 沒聽到、併過有好幾個、字改過對不回去的是 nil，照一般的句子看。
    var choice: CaptionChoice? {
        guard doubt != nil, let script = doubtScript, let heard = doubtHeard, !script.isEmpty, !heard.isEmpty,
              script != heard, doubtScripts.count == 1,
              text.components(separatedBy: script).count == 2 else { return nil }
        return CaptionChoice(script: script, heard: heard,
                             heardText: text.replacingOccurrences(of: script, with: heard))
    }

    /// 併進另一句的原因，兩個都寫出來。
    mutating func addDoubt(of other: CaptionLine) {
        guard let mine = doubtScript, let theirs = other.doubtScript else { return }
        if doubtHeard != nil || other.doubtHeard != nil {
            doubtHeard = (doubtHeard ?? Self.unheard) + "、" + (other.doubtHeard ?? Self.unheard)
        }
        doubtScript = mine + "、" + theirs
        if other.doubt == .number { doubt = .number }
        doubtTime = [doubtTime, other.doubtTime].compactMap { $0 }.min()
    }

    /// 字改過了，原因就不一定對。
    mutating func clearDoubt() {
        doubt = nil
        doubtScript = nil
        doubtHeard = nil
        doubtTime = nil
    }

    /// 還擋著燒錄：要看過的句子，沒確認、也沒設成不燒。不燒的句子燒不上去，不用確認；
    /// 漏講的預設不燒，所以也不擋（校對頁把不燒的收起來時，才不會卡著一句看不到的）。
    var blocksBurning: Bool { status.needsReview && !isConfirmed && !isHidden }
    /// 燒了看得到：沒藏起來、真的有字、有時間。平移到片外的會剩零長度，燒了也沒有。
    var isBurnable: Bool {
        !isHidden && end > start && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 二選一。這一句現在的字就是稿子那邊。
struct CaptionChoice: Equatable {
    /// 稿子寫的，例如「30 分鐘」。
    let script: String
    /// 聽到的，例如「13 分鐘」。
    let heard: String
    /// 選聽到的，整句會變成這樣。
    let heardText: String
}

struct CaptionStyle: Codable, Equatable {
    enum Look: String, Codable, CaseIterable, Identifiable {
        /// 白字黑邊
        case outline
        /// 白字半透明黑底
        case box
        /// 黃字黑邊
        case yellow
        /// 黑字白底
        case lightBox
        /// 白字、只有陰影
        case shadow
        /// 彩色底，字是黑是白看底色
        case tint
        var id: String { rawValue }
        var label: String {
            switch self {
            case .outline: return L("白字黑邊")
            case .box: return L("白字黑底")
            case .yellow: return L("黃字黑邊")
            case .lightBox: return L("黑字白底")
            case .shadow: return L("白字陰影")
            case .tint: return L("彩色底")
            }
        }

        var hasBox: Bool { self == .box || self == .lightBox || self == .tint }
    }

    /// 彩色底沒選顏色時的底色（和 App 圖示同一個深棕）。
    static let defaultTint = CaptionColor(red: 0.36, green: 0.22, blue: 0.14)
    /// 重點字沒選顏色時的綠（和 Theme.good 同一個綠）。
    static let defaultMark = CaptionColor(red: 0.45, green: 0.82, blue: 0.60)
    /// 淺色底上的重點字。
    static let defaultDarkMark = CaptionColor(red: 0.05, green: 0.45, blue: 0.25)

    /// 字級的三個快速鍵。真正存的是 scale，這裡只是三個常用的值。
    enum Size: String, Codable, CaseIterable, Identifiable {
        case small, medium, large
        var id: String { rawValue }
        var label: String {
            switch self {
            case .small: return L("caption.size.small", "小")
            case .medium: return L("caption.size.medium", "中")
            case .large: return L("caption.size.large", "大")
            }
        }

        /// 舊版只有這三級。繪製時這三個值會剛好落在舊版的字級上，舊專案字不會變大變小。
        var scale: Double {
            switch self {
            case .small: return 0.84
            case .medium: return 1
            case .large: return 1.17
            }
        }
    }

    /// 位置的三個快速鍵。直式、橫式的「下」高度不一樣，所以沒拖過時存的是這個，不是比例。
    enum Position: String, Codable, CaseIterable, Identifiable {
        case top, middle, bottom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .top: return L("caption.position.top", "上")
            case .middle: return L("caption.position.middle", "中")
            case .bottom: return L("caption.position.bottom", "下")
            }
        }
    }

    /// 拖過的位置：字幕塊的中心，佔畫面寬、高的比例（0 是左邊、上面）。
    struct Spot: Codable, Equatable {
        var x: Double
        var y: Double
    }

    /// 字級可以調的範圍，中 = 1。原本小 0.84、大 1.17，往兩邊再放一些。
    static let scaleRange: ClosedRange<Double> = 0.6...1.6
    /// 字幕框寬度可以調的範圍，1 = 原本的寬（直式畫面寬的 78%、橫式 84%）。
    static let widthRange: ClosedRange<Double> = 0.5...1.2

    var look: Look = .outline
    /// 字級，中 = 1。
    var scale: Double = 1
    /// 沒拖過時用的預設位置。
    var position: Position = .bottom
    /// 拖過的位置。nil 是照 position 放，直式、橫式各自用原本的高度。
    var spot: Spot?
    /// 字幕框寬度（一行最寬多寬），1 = 原本的寬。字放不下會先縮小、再斷成兩行。
    var width: Double = 1
    /// 重點字放大：每句挑一個詞放大、換顏色（見 CaptionEmphasis）。預設開。
    var emphasize: Bool = true
    /// 自己選的字色、重點字色、底色。nil 是照款式。
    var textColor: CaptionColor?
    var markColor: CaptionColor?
    var boxColor: CaptionColor?
    var font: CaptionFont = SpokenLanguage.current.defaultFont

    init(look: Look = .outline, scale: Double = 1, position: Position = .bottom,
         spot: Spot? = nil, width: Double = 1, emphasize: Bool = true, textColor: CaptionColor? = nil,
         markColor: CaptionColor? = nil, boxColor: CaptionColor? = nil,
         font: CaptionFont = SpokenLanguage.current.defaultFont) {
        self.look = look
        self.scale = Self.clampScale(scale)
        self.position = position
        self.spot = spot.map(Self.clampSpot)
        self.width = Self.clampWidth(width)
        self.emphasize = emphasize
        self.textColor = textColor
        self.markColor = markColor
        self.boxColor = boxColor
        self.font = font
    }

    /// 字級剛好是三個快速鍵之一就回那一個，給按鈕亮燈用。
    var size: Size? {
        Size.allCases.first { abs($0.scale - scale) < 0.005 }
    }

    /// 最接近的快速鍵。存檔時寫給舊版 App 看的。
    private var nearestSize: Size {
        Size.allCases.min { abs($0.scale - scale) < abs($1.scale - scale) } ?? .medium
    }

    /// 位置、大小、寬度回到預設，款式（顏色）和重點字放大留著。
    mutating func resetLayout() {
        scale = 1
        position = .bottom
        spot = nil
        width = 1
    }

    /// 字型換成這種口播語言畫得好看的，其他照舊（SpokenLanguage.suited）。
    func suited(_ language: SpokenLanguage) -> CaptionStyle {
        var next = self
        next.font = language.suited(font)
        return next
    }

    /// 三個值不同就是另一張字幕圖，給繪製的快取當鑰匙。
    var drawingKey: String {
        let place: String = spot.map { String(format: "%.4f,%.4f", $0.x, $0.y) } ?? position.rawValue
        return "\(look.rawValue)|\(String(format: "%.4f", scale))|\(place)|\(String(format: "%.4f", width))"
            + (emphasize ? "|em" : "")
            + "|\(textColor?.hex ?? "")|\(markColor?.hex ?? "")|\(boxColor?.hex ?? "")"
            + "|\(CaptionFontStore.shared.usableName(font))|\(font.textLanguage)"
    }

    static func clampScale(_ value: Double) -> Double {
        value.isFinite ? min(max(value, scaleRange.lowerBound), scaleRange.upperBound) : 1
    }

    static func clampWidth(_ value: Double) -> Double {
        value.isFinite ? min(max(value, widthRange.lowerBound), widthRange.upperBound) : 1
    }

    static func clampSpot(_ spot: Spot) -> Spot {
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0.5 }
        return Spot(x: unit(spot.x), y: unit(spot.y))
    }

    // MARK: - 存檔
    //
    // 舊版只存 look、size、position 三個字串。新版多存 scale、spot、width：
    // - 讀舊檔：沒有 scale 就照 size 換（小 0.84、中 1、大 1.17，畫出來和舊版同一個字級）；
    //   沒有 spot 就是 nil，照 position 放，和舊版同一個位置；沒有 width 就是 1，和舊版同寬。
    // - 寫新檔：照樣寫 size（最接近的那級）和 position，舊版 App 讀得進來，只是看不到拖過的位置。
    // - emphasize（重點字放大）是 12 月第五輪加的：沒有這欄就是開（預設開），舊專案重新匯出會多出放大的字。
    // 任何一欄讀壞了都用預設值，不讓整個專案打不開。

    private enum CodingKeys: String, CodingKey {
        case look, size, position, scale, spot, width, emphasize, textColor, markColor, boxColor, font
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let look: Look = (try? box.decode(Look.self, forKey: .look)) ?? .outline
        let oldSize: Size = (try? box.decode(Size.self, forKey: .size)) ?? .medium
        let scale: Double = (try? box.decode(Double.self, forKey: .scale)) ?? oldSize.scale
        let position: Position = (try? box.decode(Position.self, forKey: .position)) ?? .bottom
        let spot: Spot? = try? box.decode(Spot.self, forKey: .spot)
        let width: Double = (try? box.decode(Double.self, forKey: .width)) ?? 1
        let emphasize: Bool = (try? box.decode(Bool.self, forKey: .emphasize)) ?? true
        // 顏色、字型是 12-29 加的：沒有這幾欄就照款式、用原本的字型（那時只有黑體，不跟著口播語言換）。
        self.init(look: look, scale: scale, position: position, spot: spot, width: width, emphasize: emphasize,
                  textColor: try? box.decode(CaptionColor.self, forKey: .textColor),
                  markColor: try? box.decode(CaptionColor.self, forKey: .markColor),
                  boxColor: try? box.decode(CaptionColor.self, forKey: .boxColor),
                  font: (try? box.decode(CaptionFont.self, forKey: .font)) ?? .pingfang)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(look, forKey: .look)
        try box.encode(nearestSize, forKey: .size)
        try box.encode(position, forKey: .position)
        try box.encode(scale, forKey: .scale)
        try box.encodeIfPresent(spot, forKey: .spot)
        try box.encode(width, forKey: .width)
        try box.encode(emphasize, forKey: .emphasize)
        try box.encodeIfPresent(textColor, forKey: .textColor)
        try box.encodeIfPresent(markColor, forKey: .markColor)
        try box.encodeIfPresent(boxColor, forKey: .boxColor)
        try box.encode(font, forKey: .font)
    }
}

/// 一段影片聽到的字。時間是影片檔自己的秒數，不管接片怎麼裁都能換算。
/// 錄完檢查時聽一次就存著，加字幕直接拿來用。
struct TakeHearing: Codable, Equatable {
    var words: [CaptionWord]
    /// 辨識失敗的時間範圍。
    var failed: [ClosedRange<Double>]
    /// 例如「裝置端」「連網」。
    var engine: String
    var onDevice: Bool
    /// 影片檔畫面的結尾在第幾秒，用來認是不是同一個檔。0 是不知道。
    var fileLength: Double
    /// 聽的是檔案的哪一段。
    var from: Double
    var to: Double
    /// 當成哪種語言聽的（SpokenLanguage.id）。以前的存檔沒有，是國語。
    var language: String?

    /// 沒記的換成國語。拿來比是不是同一種語言。
    var languageID: String { SpokenLanguage.named(language).id }

    /// 從頭到尾都聽成了，才可以拿來用。一個字都沒有的不算聽成。
    var isComplete: Bool {
        failed.isEmpty && !words.isEmpty && fileLength > 0 && to > from
    }

    init(words: [CaptionWord], failed: [ClosedRange<Double>], engine: String, onDevice: Bool,
         fileLength: Double, from: Double, to: Double, language: String? = nil) {
        // 錄影清單用一般的 JSON 存，混進一個無限大就整份存不進去，這裡先濾掉。取到毫秒，檔案也小一點。
        self.words = words.filter { $0.start.isFinite && $0.end.isFinite }.map { word in
            CaptionWord(text: word.text, start: Self.rounded(word.start), end: Self.rounded(word.end))
        }
        self.failed = failed.filter { $0.lowerBound.isFinite && $0.upperBound.isFinite }
        self.engine = engine
        self.onDevice = onDevice
        let known = fileLength.isFinite && from.isFinite && to.isFinite
        self.fileLength = known ? fileLength : 0
        self.from = known ? from : 0
        self.to = known ? to : 0
        self.language = language
    }

    /// 讀壞了就當成沒聽過，不可以連累整份錄影清單讀不進來。
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let words = try? box.decode([CaptionWord].self, forKey: .words)
        let failed = try? box.decode([ClosedRange<Double>].self, forKey: .failed)
        let length = try? box.decode(Double.self, forKey: .fileLength)
        let lower = try? box.decode(Double.self, forKey: .from)
        let upper = try? box.decode(Double.self, forKey: .to)
        let isWhole = words != nil && failed != nil
        self.init(words: words ?? [], failed: failed ?? [],
                  engine: (try? box.decode(String.self, forKey: .engine)) ?? "",
                  onDevice: (try? box.decode(Bool.self, forKey: .onDevice)) ?? false,
                  fileLength: isWhole ? (length ?? 0) : 0, from: lower ?? 0, to: upper ?? 0,
                  language: try? box.decode(String.self, forKey: .language))
    }

    private enum CodingKeys: String, CodingKey {
        case words, failed, engine, onDevice, fileLength, from, to, language
    }

    private static func rounded(_ seconds: Double) -> Double {
        (seconds * 1000).rounded() / 1000
    }
}

extension CaptionAligner.Outcome {
    /// 幾乎沒聽到。這種聽寫不留，下次要重新聽。
    /// 稿子太長比不動也算 isSparse，但那是聽到了沒比，字數不會這麼少，不用再聽。
    func heardLittle(words: Int, duration: Double) -> Bool {
        isSparse && Double(words) < max(60, duration)
    }
}

/// 組成影片的一段。單支影片就只有一段。
struct CaptionClip: Codable, Equatable {
    /// 專案資料夾裡的檔名。
    var file: String
    /// 這一段裡保留的範圍（秒）。nil 是整段。
    var start: Double?
    var end: Double?
    /// 照著唸的稿子，沒有就是空字串。
    var script: String
    /// 錄完檢查時聽到的字。沒有檢查過、舊的專案是 nil。
    var hearing: TakeHearing?
    /// 錄影當下量到第一次、最後一次有聲音的時間（影片檔自己的秒數）。一鏡到底那支才有，
    /// 一鍵剪拿來標開頭、結尾空白。沒量到、舊的專案是 nil。
    var firstSound: Double?
    var lastSound: Double?
    /// 沒有稿子、看著提綱講的，提綱寫的是哪種語言（SpokenLanguage.id）。有稿子的用不到，舊的專案是 nil。
    var outlineLanguage: String?
}

/// 辨識的經過，給畫面提醒和除錯用。
struct CaptionRecognition: Codable, Equatable {
    /// 例如「裝置端」「連網」「沒有辨識」。
    var engine: String
    var onDevice: Bool
    /// 辨識失敗的時間範圍（整支影片的秒數）。
    var failedRanges: [ClosedRange<Double>] = []
    /// 稿子有多少比例的字找到了時間。沒有稿子是 nil。
    var coverage: Double?
    /// 整支都沒辨識到、或有的段落沿用聽過的而其他段不能辨識，原因是什麼（CaptionProblem）。
    /// 辨識到一半失敗的不寫。存成字串，之後加新的原因舊版也讀得進來。
    var problem: String?
    /// 當成哪種語言聽的（SpokenLanguage.id）。以前的存檔沒有，是國語。
    var language: String?
}

/// 整支都沒辨識到的原因。
enum CaptionProblem: String {
    case noNetwork, unavailable, timedOut, noSound, failed

    /// language 是當成哪種語言聽的。
    func label(_ language: SpokenLanguage) -> String {
        switch self {
        case .noNetwork: return L("沒有網路，這次沒辨識到聲音")
        case .unavailable:
            return language.id == SpokenLanguage.taiwanMandarin.id
                ? L("這支手機現在不能辨識中文，這次沒辨識到聲音")
                : L("這支手機現在不能辨識\(language.name)，這次沒辨識到聲音")
        case .timedOut: return L("語音辨識沒有回應，這次沒辨識到聲音")
        case .noSound: return L("讀不到影片的聲音，這次沒辨識到")
        case .failed: return L("語音辨識失敗，這次沒辨識到聲音")
        }
    }
}

enum CaptionResolution: String, Codable, CaseIterable, Identifiable {
    case hd1080, uhd4K
    var id: String { rawValue }
    var label: String { self == .hd1080 ? "1080p" : "4K" }
}

/// 一個字幕專案。原片留著，字幕隨時可以重改、重燒。存成專案資料夾裡的 project.json。
struct CaptionProject: Codable, Equatable, Identifiable {
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
    var isLandscape: Bool
    /// 接好之後的總長（秒）。
    var duration: Double
    var clips: [CaptionClip]
    var lines: [CaptionLine] = []
    var style = CaptionStyle()
    var recognition: CaptionRecognition?
    /// 最近一次燒好的檔名（在專案資料夾裡）。
    var burnedFile: String?
    var burnedResolution: CaptionResolution?
    /// 這次燒完之後又改過字幕或樣式。
    var isBurnStale = false
    /// 剪法：要從成品剪掉哪幾段。時間和 lines 同一個基準（還沒剪的整支影片）。原片不動。
    /// 「救回」是把那條的 isEnabled 關掉，不刪。
    var cuts: [CaptionCut] = []
    /// 聲音設定（匯出時怎麼處理聲音）。原片的聲音不動。
    var sound = SoundSettings()
    /// 字幕要做進成品：在完成頁按「字幕」進過校對頁才算。剪輯、一鍵整理為了找句子對出來的字幕不算，
    /// 不然沒說要字幕的人匯出時也會被燒上去。
    var wantsCaptions = false
    /// 補錄之前的片段。補錄會把一段切開、插進新錄的一段，完成頁還是要用原本的片段認出這個專案。
    /// 沒補錄過是 nil。
    var originClips: [CaptionClip]?
    /// 補錄插進去的每一段，照時間排。完成頁的檢查小卡寫「補好了」、進度條標出補錄那段用。沒補錄過是空的。
    var patches: [CaptionPatch] = []
    /// 推近、開場大標題、人名條。配圖在句子上。
    var visuals = VisualSettings()

    /// 認專案用的片段：補錄過用補錄前的。
    var matchClips: [CaptionClip] { originClips ?? clips }
    var script: String { clips.map(\.script).filter { !$0.isEmpty }.joined(separator: "\n") }
    /// 還要確認的有幾句。整句剪掉的不算，它們不會出現在影片上。
    var pendingCount: Int { ExportPlan.pendingCount(self) }
    var canBurn: Bool { pendingCount == 0 && !ExportPlan.captionLines(self).isEmpty }
    /// 真的會燒上去的句子，照時間排。
    var burnLines: [CaptionLine] {
        lines.filter(\.isBurnable).sorted { $0.start < $1.start }
    }

    // 存檔的欄位。加新欄位要一起加在這裡和下面的 init(from:)。
    private enum CodingKeys: String, CodingKey {
        case id, createdAt, updatedAt, isLandscape, duration, clips, lines, style, recognition
        case burnedFile, burnedResolution, isBurnStale, cuts
        case sound, wantsCaptions, originClips, patches, visuals
    }
}

// MARK: - 讀檔

extension CaptionProject {
    /// 第十四輪以前的欄位照原本的讀法（少了就整份讀不進來，CaptionStore 會改從備份救）。
    /// cuts 是後來加的：舊的 project.json 沒有這一欄就是空的，裡面壞掉的那幾條跳過，不連累整個專案。
    /// 寫檔用系統合成的，所有欄位都會寫。放在 extension 裡，原本逐欄位的 init 才留得住。
    /// patches 是 12 月第二輪加的（完成頁補錄）：沒有或讀不懂就是空的，補好的片段照樣在 clips 裡。
    /// sound、wantsCaptions 是第十四輪第 4 片加的：sound 沒有或讀不懂就是預設（原音）；
    /// wantsCaptions 沒有的話，有句子就算要字幕（那時只有「加字幕」會對字幕）。
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let lines: [CaptionLine] = try box.decode([CaptionLine].self, forKey: .lines)
        let sound: SoundSettings = (try? box.decodeIfPresent(SoundSettings.self, forKey: .sound)) ?? SoundSettings()
        let wants: Bool = (try? box.decodeIfPresent(Bool.self, forKey: .wantsCaptions)) ?? !lines.isEmpty
        self.init(
            id: try box.decode(UUID.self, forKey: .id),
            createdAt: try box.decode(Date.self, forKey: .createdAt),
            updatedAt: try box.decode(Date.self, forKey: .updatedAt),
            isLandscape: try box.decode(Bool.self, forKey: .isLandscape),
            duration: try box.decode(Double.self, forKey: .duration),
            clips: try box.decode([CaptionClip].self, forKey: .clips),
            lines: lines,
            style: try box.decode(CaptionStyle.self, forKey: .style),
            recognition: try box.decodeIfPresent(CaptionRecognition.self, forKey: .recognition),
            burnedFile: try box.decodeIfPresent(String.self, forKey: .burnedFile),
            burnedResolution: try box.decodeIfPresent(CaptionResolution.self, forKey: .burnedResolution),
            isBurnStale: try box.decode(Bool.self, forKey: .isBurnStale),
            cuts: CaptionCut.readList(from: box, forKey: .cuts),
            sound: sound,
            wantsCaptions: wants,
            originClips: (try? box.decodeIfPresent([CaptionClip].self, forKey: .originClips)) ?? nil,
            patches: (try? box.decodeIfPresent([CaptionPatch].self, forKey: .patches)) ?? [],
            // 12-29 加的：舊專案沒有這一欄就是全關。
            visuals: (try? box.decodeIfPresent(VisualSettings.self, forKey: .visuals)) ?? VisualSettings()
        )
    }
}

// MARK: - 口播語言

extension CaptionProject {
    /// 現在這些句子是哪種語言：挑重點字、找口頭禪、接字都用它。
    /// 對過字幕的照對的時候那種，舊專案沒記就是國語；還沒對過的看稿子，沒有稿子看句子。
    var spokenLanguage: SpokenLanguage {
        if let recognition { return .named(recognition.language) }
        return .pick(script: script.isEmpty ? lines.map(\.text).joined(separator: "\n") : script,
                     outline: outlineLanguage)
    }

    /// 要對字幕（或重新對）時聽哪種語言：手動選的優先，自動就看稿子。
    /// 自動、稿子又看不出來的，沿用上次聽的那種，不會因為換了畫面語言就變。
    func languageToHear(choice: SpokenChoice = .stored, screen: String = AppLanguage.code) -> SpokenLanguage {
        if choice == .auto, let recognition, SpokenLanguage.guess(script) == nil { return .named(recognition.language) }
        return .pick(script: script, choice: choice, screen: screen, outline: outlineLanguage)
    }

    private var outlineLanguage: String? { clips.lazy.compactMap(\.outlineLanguage).first }
}

// MARK: - 剪法

extension CaptionProject {
    /// 現在有在剪的那幾條。
    var activeCuts: [CaptionCut] { cuts.filter(\.isEnabled) }

    /// 照現在的剪法算出來的時間軸：剪掉哪些、留下哪些、成品多長、時間怎麼換。
    /// 用的是存著的 duration；真的剪影片時 VideoStitcher 會用實際的長度再算一次，差別在毫秒以內。
    var editTimeline: EditTimeline { EditTimeline(duration: duration, cuts: cuts) }

    /// 開或關一條剪法。關掉就是救回，資料留著。找不到這條回 false。
    @discardableResult
    mutating func setCut(_ id: UUID, enabled: Bool) -> Bool {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { return false }
        cuts[index].isEnabled = enabled
        return true
    }

    /// 全部救回：每一條都關掉，一條都不刪。
    mutating func restoreAllCuts() {
        for index in cuts.indices { cuts[index].isEnabled = false }
    }

    /// 一鏡到底（只有一段、沒裁過）的專案，照錄影時量到的有聲音範圍回開頭空白、結尾空白兩條剪法。
    /// 分段接成的、沒量到的回空的；那種要用音量另外掃。
    var silenceCuts: [CaptionCut] {
        guard clips.count == 1, let clip = clips.first, clip.start == nil, clip.end == nil else { return [] }
        return CaptionCut.silenceCuts(duration: duration, firstSound: clip.firstSound, lastSound: clip.lastSound)
    }
}
