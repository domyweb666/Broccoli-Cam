import Foundation
import CoreGraphics

/// 錄影畫質。設定頁只列這支手機前鏡頭真的有的（CameraService.availableResolutions），排序照這裡。
enum VideoResolution: String, CaseIterable, Identifiable {
    /// 檔案小，舊手機、空間不夠時用。匯出照原尺寸，不會放大成 1080p。
    case hd720
    case hd1080
    case uhd4k

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hd720: return "720p"
        case .hd1080: return "1080p"
        case .uhd4k: return "4K"
        }
    }

    var width: Int32 {
        switch self {
        case .hd720: return 1280
        case .hd1080: return 1920
        case .uhd4k: return 3840
        }
    }

    var height: Int32 {
        switch self {
        case .hd720: return 720
        case .hd1080: return 1080
        case .uhd4k: return 2160
        }
    }
}

/// 陪伴模式裡聆聽者放在哪裡。每種都做，多米在真機上切著比。
/// 共同規則：自己的畫面一定是完整的 9:16，看到頭在哪，錄出來就在哪。
enum CompanionLayout: String, CaseIterable, Identifiable {
    /// 鏡頭下方一個小圓（原本的做法）
    case circle
    /// 鏡頭下方一張 9:16 小卡
    case topCard
    /// 聆聽者滿版，自己縮在角落（像視訊通話）
    case fullCall
    /// 鏡頭正下方一條她的眼睛，自己滿版
    case eyeStrip
    /// 她在上、自己完整的 9:16 畫面在下，互不遮擋
    case fullFrame
    /// 開錄前自己滿版對位，開錄後她滿版、自己縮成小窗
    case alignFirst

    var id: String { rawValue }

    var label: String {
        switch self {
        case .circle: return "圓形頭像"
        case .topCard: return "頂部小窗"
        case .fullCall: return "視訊通話"
        case .eyeStrip: return "眼神條"
        case .fullFrame: return "完整取景"
        case .alignFirst: return "對位再開講"
        }
    }
}

/// 錄的時候看多少字。和有沒有人聽分開選。
enum PromptAmount: String, CaseIterable, Identifiable {
    /// 整篇稿子照著唸
    case full
    /// 只看每一點的關鍵字，用自己的話講
    case outline
    /// 不看稿
    case none

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "全稿"
        case .outline: return "提綱"
        case .none: return "不看"
        }
    }
}

/// 三位聆聽者。不取名字，畫面上只用頭像分辨。
enum CompanionPerson: String, CaseIterable, Identifiable {
    case a, b, c

    var id: String { rawValue }

    var accessibilityName: String {
        switch self {
        case .a: return "聆聽者 1"
        case .b: return "聆聽者 2"
        case .c: return "聆聽者 3"
        }
    }
}

/// 播放器和反應狀態機直接看 UserDefaults 的變化，主畫面不用在中間轉手。
/// 屬性名稱要和存的鍵一模一樣，KVO 才收得到。
extension UserDefaults {
    @objc dynamic var companionPerson: String? { string(forKey: "companionPerson") }
    @objc dynamic var instantReaction: Bool { (object(forKey: "instantReaction") as? Bool) ?? true }
}

/// 構圖輔助線。只畫在預覽上，不會錄進影片。
enum GuideStyle: String, CaseIterable, Identifiable {
    case off
    case head
    case grid

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "關"
        case .head: return "頭像框"
        case .grid: return "九宮格"
        }
    }

    /// 主畫面按一下換下一種。
    var next: GuideStyle {
        switch self {
        case .off: return .head
        case .head: return .grid
        case .grid: return .off
        }
    }
}

/// 防抖強度。裝置不支援的不會列出來。
enum StabilizationLevel: String, CaseIterable, Identifiable {
    case off
    case standard
    case strong

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "關"
        case .standard: return "標準"
        case .strong: return "加強"
        }
    }
}

/// 按了一鍵優化後，預覽從舊樣子換成新樣子的過場（QC-0012）。只畫在預覽上，不會錄進影片。
/// 三種都做，多米在真機上切著比。
enum LookTransition: String, CaseIterable, Identifiable {
    /// 一條亮線從上往下掃，掃過的地方變成新的樣子
    case scan
    /// 從臉（畫面中間偏上）往外一圈圈擴散
    case ripple
    /// 像百葉窗，一條條橫的由上往下翻成新的
    case blinds
    /// 不要過場，直接換
    case none

    var id: String { rawValue }

    var label: String {
        switch self {
        case .scan: return "由上往下掃"
        case .ripple: return "從臉擴散"
        case .blinds: return "百葉窗"
        case .none: return "不要"
        }
    }
}

/// 跳轉一次跳多遠。
enum JumpMode: String, CaseIterable, Identifiable {
    case paragraph
    case line

    var id: String { rawValue }
    var label: String { self == .paragraph ? "逐段" : "逐行" }
}

/// 主畫面的工具擺哪裡。兩種都做，多米在真機上切著比；兩種共用同一套狀態和動作，只換擺放。
enum HomeLayout: String, CaseIterable, Identifiable {
    /// 排法 A：回開頭、上下一行、試捲、跟讀、字大小、調整字框排成一條，掛在提詞框正下方
    case underPrompt
    /// 排法 B：提詞框上面只有把手，工具收成快門上方一排有字的小圓鈕
    case bottom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .underPrompt: return "工具在字下面"
        case .bottom: return "工具在底部"
        }
    }
}

/// 直放時相機主畫面怎麼擺（12 月改版，兩版都做加開關，多米真機比；橫放不受影響）。
enum CameraLayout: String, CaseIterable, Identifiable {
    /// B：預覽貼頂，底下一排膠囊，再下面是實心黑底工具列，預覽上不疊控制（預設）
    case separated
    /// A：預覽貼頂，膠囊列和優化鈕疊在預覽下緣、底下墊一層漸層，工具列在預覽下方
    case overlay

    var id: String { rawValue }

    var label: String {
        switch self {
        case .separated: return "畫面和按鈕分開"
        case .overlay: return "按鈕疊在畫面下緣"
        }
    }
}

/// 分段錄完一段，按「看這段」時怎麼播（研究 21 改善 1 的 A／B，兩版都做加開關）。
enum SegmentPlayback: String, CaseIterable, Identifiable {
    /// A：決定區上面一張小卡原地播（預設）
    case inline
    /// B：拉起半頁播，看完收回
    case sheet

    var id: String { rawValue }

    var label: String {
        switch self {
        case .inline: return "原地播"
        case .sheet: return "拉起半頁播"
        }
    }
}

/// 主畫面模式膠囊怎麼寫狀態（研究 21 改善 10 的 A／B，兩版都做加開關，預設 A）。
enum ModeChipStyle: String, CaseIterable, Identifiable {
    /// A：一顆膠囊寫兩三個狀態「全稿・有人聽 ⌄」，我的畫面關掉時加一個眼睛劃線
    case states
    /// B：膠囊只寫看稿方式「全稿 ⌄」，旁邊一排小圖示表示有人聽、我的畫面關掉、構圖線開著
    case icons

    var id: String { rawValue }

    var label: String {
        switch self {
        case .states: return "膠囊寫出狀態"
        case .icons: return "看稿方式加小圖示"
        }
    }
}

/// 使用者偏好。全部存在 UserDefaults，改了就寫入。
final class SettingsStore: ObservableObject {
    private let defaults = UserDefaults.standard

    /// 正在用的那篇稿子的內文。列表在 ScriptLibrary，這裡是它的鏡像，由 ScriptLibrary 寫入。
    ///
    /// 不用 @Published：腳本頁打字停一下就會改一次，發布的話每個看設定的畫面（整個相機主畫面）都要重算。
    /// 只有「有沒有字」變了才通知，提詞要不要顯示（usesPrompter）看的是它。
    /// 內文本身只有 RecordingView 的 onChange 在看。這個值只由 ScriptLibrary.syncScript 改，
    /// 每次都和 library 的 items 或 activeID 一起變，RecordingView 也看著 library，會一起重算到。
    /// 要在別的地方改它，記得自己叫 objectWillChange.send()。
    var script: String {
        willSet {
            if SettingsStore.hasText(newValue) != hasScript { objectWillChange.send() }
        }
        didSet {
            defaults.set(script, forKey: "script")
            hasScript = SettingsStore.hasText(script)
        }
    }
    /// 稿子裡有沒有字（空白不算）。usesPrompter 一次畫面更新會叫十幾次，每次都整篇去頭尾太浪費，
    /// 改成稿子一改就算好存著。不用 @Published：它一變，script 的 willSet 就會通知。
    private(set) var hasScript: Bool

    @Published var resolution: VideoResolution { didSet { defaults.set(resolution.rawValue, forKey: "resolution") } }
    @Published var fps: Int { didSet { defaults.set(fps, forKey: "fps") } }
    @Published var mirrorOutput: Bool { didSet { defaults.set(mirrorOutput, forKey: "mirrorOutput") } }

    /// 提詞字級（pt）
    @Published var fontSize: Double { didSet { defaults.set(fontSize, forKey: "fontSize") } }
    /// 提詞速度（pt／秒）
    @Published var speed: Double { didSet { defaults.set(speed, forKey: "speed") } }
    /// 提詞底色不透明度 0–0.9
    @Published var promptBackground: Double { didSet { defaults.set(promptBackground, forKey: "promptBackground") } }
    @Published var autoStartPrompter: Bool { didSet { defaults.set(autoStartPrompter, forKey: "autoStartPrompter") } }

    @Published var guideStyle: GuideStyle { didSet { defaults.set(guideStyle.rawValue, forKey: "guideStyle") } }
    /// 構圖線的濃淡 0.2–1，頭像框和九宮格共用
    @Published var guideOpacity: Double { didSet { defaults.set(guideOpacity, forKey: "guideOpacity") } }
    /// 頭像框大小倍率 0.7–1.4
    @Published var guideScale: Double { didSet { defaults.set(guideScale, forKey: "guideScale") } }
    /// 提詞開始後構圖線還留著（濃淡減半），不看自己、畫面暗掉時也留著。
    /// 關掉就是舊的樣子：頭像框在提詞開始後淡出、不看自己時構圖線跟著畫面一起淡掉。
    @Published var guideWhileRolling: Bool { didSet { defaults.set(guideWhileRolling, forKey: "guideWhileRolling") } }

    /// 錄影倒數秒數：0／3／5／10
    @Published var countdown: Int { didSet { defaults.set(countdown, forKey: "countdown") } }

    /// 語速（字／分鐘），用來估算稿件時長
    @Published var speechRate: Double { didSet { defaults.set(speechRate, forKey: "speechRate") } }
    /// 錄影中停頓時，提詞自動暫停，開口再繼續
    @Published var waitOnPause: Bool { didSet { defaults.set(waitOnPause, forKey: "waitOnPause") } }
    /// 接片時裁掉每段頭尾沒有聲音的部分
    @Published var trimSilence: Bool { didSet { defaults.set(trimSilence, forKey: "trimSilence") } }

    /// 提詞跟著聲音走（語音辨識），唸過的字會變色。還沒在真機驗過。
    @Published var voiceFollow: Bool { didSet { defaults.set(voiceFollow, forKey: "voiceFollow") } }
    /// 字幕每行最多幾個字
    @Published var subtitleMaxChars: Double { didSet { defaults.set(subtitleMaxChars, forKey: "subtitleMaxChars") } }
    /// 燒進影片的字幕，直式一行最多幾個字
    @Published var captionCharsPortrait: Double {
        didSet { defaults.set(captionCharsPortrait, forKey: "captionCharsPortrait") }
    }
    /// 燒進影片的字幕，橫式一行最多幾個字
    @Published var captionCharsLandscape: Double {
        didSet { defaults.set(captionCharsLandscape, forKey: "captionCharsLandscape") }
    }
    /// 新的字幕專案用的樣式。已經建好的專案各自記各自的
    @Published var captionStyle: CaptionStyle {
        didSet {
            if let data = try? JSONEncoder().encode(captionStyle) { defaults.set(data, forKey: "captionStyle") }
        }
    }
    /// 「我的風格」裡字幕樣式以外的部分（自動推近、開場大標題、人名條）。
    /// 別的頁會直接用 LookPreset.save 寫 UserDefaults，要改之前先用 LookPreset.load 重讀一次。
    @Published var lookPreset: LookPreset { didSet { lookPreset.save(defaults) } }

    /// 看多少字
    @Published var promptAmount: PromptAmount { didSet { defaults.set(promptAmount.rawValue, forKey: "promptAmount") } }
    /// 畫面上有沒有一位聆聽者
    @Published var hasListener: Bool { didSet { defaults.set(hasListener, forKey: "hasListener") } }
    /// 聆聽者擺法
    @Published var companionLayout: CompanionLayout { didSet { defaults.set(companionLayout.rawValue, forKey: "companionLayout") } }
    /// 選哪一位聆聽者
    @Published var companionPerson: CompanionPerson { didSet { defaults.set(companionPerson.rawValue, forKey: "companionPerson") } }
    /// 聆聽者跟著講話的停頓和音量反應。關掉就是隨機點頭
    @Published var instantReaction: Bool { didSet { defaults.set(instantReaction, forKey: "instantReaction") } }
    /// 開錄後看不到自己，跑出框才淡回來。
    /// 畫面上的開關叫「顯示我的畫面」，意思跟這個值相反（40-decisions #12），用 showSelf 綁。
    /// 存的值和鍵名照舊，舊使用者的設定不用轉換，也不會顛倒。
    @Published var hideSelf: Bool { didSet { defaults.set(hideSelf, forKey: "hideSelf") } }
    /// 「顯示我的畫面」開關：開＝錄影中看得到自己＝hideSelf 關。
    var showSelf: Bool {
        get { !hideSelf }
        set { hideSelf = !newValue }
    }
    /// 用 AirPods 高品質收音（iOS 26 以上才有作用）
    @Published var airPodsMic: Bool { didSet { defaults.set(airPodsMic, forKey: "airPodsMic") } }
    /// 用哪支麥克風：auto（有外接就用外接）、builtin，或指定某一支。格式見 MicChoice。
    @Published var micChoice: String { didSet { defaults.set(micChoice, forKey: "micChoice") } }
    /// 藍牙麥克風（DJI Mic Mini／Mic 3 直連手機、AirPods）也能用
    @Published var bluetoothMic: Bool { didSet { defaults.set(bluetoothMic, forKey: "bluetoothMic") } }
    /// 外接麥是雙聲道時：合成單聲道或錄成立體聲
    @Published var micChannelMode: MicChannelMode { didSet { defaults.set(micChannelMode.rawValue, forKey: "micChannelMode") } }
    /// 手機麥克風用正面那支、心形指向
    @Published var frontMic: Bool { didSet { defaults.set(frontMic, forKey: "frontMic") } }
    /// 消除風聲（iOS 18 以上才有作用）
    @Published var windNoiseRemoval: Bool { didSet { defaults.set(windNoiseRemoval, forKey: "windNoiseRemoval") } }
    /// 錄完一段自動檢查漏講和講錯的數字
    @Published var takeCheck: Bool { didSet { defaults.set(takeCheck, forKey: "takeCheck") } }
    /// 錄前檢查：按錄影後先看一下光線和背景聲音，有問題跳小卡。分段錄影只在第一段前。
    @Published var recordPrecheck: Bool { didSet { defaults.set(recordPrecheck, forKey: "recordPrecheck") } }
    /// 錄前暖身：主畫面多一顆「暖身」，按了才開始（呼吸、開嗓、繞口令、笑一下）。關掉就整個不出現。
    @Published var recordWarmup: Bool { didSet { defaults.set(recordWarmup, forKey: "recordWarmup") } }
    /// 手機橫放時錄橫式 16:9
    @Published var autoLandscape: Bool { didSet { defaults.set(autoLandscape, forKey: "autoLandscape") } }
    /// 字幕照實際講的字（以語音為主），稿子只拿來對時間和校正錯字。關掉就照以前用稿子的字
    @Published var captionsFollowSpeech: Bool { didSet { defaults.set(captionsFollowSpeech, forKey: "captionsFollowSpeech") } }
    /// 頭沒在頭像框裡時，頭像框和畫面四周變紅
    @Published var redFrameAlert: Bool { didSet { defaults.set(redFrameAlert, forKey: "redFrameAlert") } }
    /// 匯出的成品另外存一份到 iCloud 雲碟的「河馬相機」資料夾。預設關（MaterialsFolder.isOnByDefault）
    @Published var iCloudMaterials: Bool { didSet { defaults.set(iCloudMaterials, forKey: "iCloudMaterials") } }
    /// 使用者已經知道可以橫著拍（橫過來過一次，或點過比例小標）。之前比例小標會多寫一句提示
    @Published var landscapeHintDone: Bool { didSet { defaults.set(landscapeHintDone, forKey: "landscapeHintDone") } }

    /// 稿件編輯頁的字級倍率 0.8–1.8
    @Published var scriptTextScale: Double { didSet { defaults.set(scriptTextScale, forKey: "scriptTextScale") } }
    /// 照使用者插的分段線（`---`）分段錄。關掉就整篇一鏡到底，分段線只當閱讀的分隔（預設關：素材一支，後續剪輯比較方便）
    @Published var segmentedRecording: Bool { didSet { defaults.set(segmentedRecording, forKey: "segmentedRecording") } }
    /// 跳轉一次跳一段或一行
    @Published var jumpMode: JumpMode { didSet { defaults.set(jumpMode.rawValue, forKey: "jumpMode") } }
    @Published var stabilization: StabilizationLevel { didSet { defaults.set(stabilization.rawValue, forKey: "stabilization") } }
    /// 畫面優化的參數。lookEnabled 關著就不套
    @Published var look: LookParams {
        didSet {
            if let data = try? JSONEncoder().encode(look) { defaults.set(data, forKey: "look") }
        }
    }
    @Published var lookEnabled: Bool { didSet { defaults.set(lookEnabled, forKey: "lookEnabled") } }
    /// 一鍵優化套上去時的過場
    @Published var lookTransition: LookTransition {
        didSet { defaults.set(lookTransition.rawValue, forKey: "lookTransition") }
    }
    /// 主畫面側邊也放構圖線、防抖兩顆（QC-0012 起預設收進設定，只留語音跟隨和一鍵優化）
    @Published var showAllQuickToggles: Bool {
        didSet { defaults.set(showAllQuickToggles, forKey: "showAllQuickToggles") }
    }
    /// 藍牙踏板、翻頁器的按鍵對應
    @Published var remoteBindings: RemoteBindings {
        didSet {
            if let data = try? JSONEncoder().encode(remoteBindings) { defaults.set(data, forKey: "remoteBindings") }
        }
    }

    /// 主畫面排法，預設 A（工具在字下面）
    @Published var homeLayout: HomeLayout { didSet { defaults.set(homeLayout.rawValue, forKey: "homeLayout") } }
    /// 直放時的相機版面，預設 B（畫面和按鈕分開）。
    @Published var cameraLayout: CameraLayout {
        didSet { defaults.set(cameraLayout.rawValue, forKey: "cameraLayout") }
    }
    /// 分段「看這段」的樣子，預設 A（原地播）。
    @Published var segmentPlayback: SegmentPlayback {
        didSet { defaults.set(segmentPlayback.rawValue, forKey: "segmentPlayback") }
    }
    /// 模式膠囊寫法，預設 A（一顆寫狀態）。
    @Published var modeChipStyle: ModeChipStyle {
        didSet { defaults.set(modeChipStyle.rawValue, forKey: "modeChipStyle") }
    }
    /// 品牌開關：頭像框的虛線橢圓改成 App 圖示那種四角括號（40-decisions #13，預設關）。
    @Published var brandCorners: Bool { didSet { defaults.set(brandCorners, forKey: "brandCorners") } }
    /// 直放時提詞框的位置和大小，用預覽區的比例存（0–1），換手機、換尺寸都套得上。nil 是預設位置。
    /// 橫放不套這個，提詞照舊是貼著鏡頭的一直欄。
    @Published var promptFrame: CGRect? {
        didSet {
            if let promptFrame {
                let values: [Double] = [promptFrame.minX, promptFrame.minY, promptFrame.width, promptFrame.height]
                    .map { Double($0) }
                defaults.set(values, forKey: "promptFrame")
            } else {
                defaults.removeObject(forKey: "promptFrame")
            }
        }
    }

    @Published var showDebug: Bool { didSet { defaults.set(showDebug, forKey: "showDebug") } }

    init() {
        let d = UserDefaults.standard
        // init 裡設值不會走 didSet，hasScript 要自己算。self 還沒初始化完不能讀 script，用區域變數。
        let savedScript = d.string(forKey: "script") ?? ""
        script = savedScript
        hasScript = SettingsStore.hasText(savedScript)
        resolution = VideoResolution(rawValue: d.string(forKey: "resolution") ?? "") ?? .hd1080
        fps = (d.object(forKey: "fps") as? Int) ?? 30
        mirrorOutput = (d.object(forKey: "mirrorOutput") as? Bool) ?? false
        fontSize = (d.object(forKey: "fontSize") as? Double) ?? 26
        speed = (d.object(forKey: "speed") as? Double) ?? 36
        promptBackground = (d.object(forKey: "promptBackground") as? Double) ?? 0.45
        autoStartPrompter = (d.object(forKey: "autoStartPrompter") as? Bool) ?? true
        if let raw = d.string(forKey: "guideStyle"), let style = GuideStyle(rawValue: raw) {
            guideStyle = style
        } else {
            // 舊版只有「顯示頭像框」一個開關。
            guideStyle = ((d.object(forKey: "showGuide") as? Bool) ?? true) ? .head : .off
        }
        guideOpacity = (d.object(forKey: "guideOpacity") as? Double) ?? 0.85
        guideScale = (d.object(forKey: "guideScale") as? Double) ?? 1.0
        guideWhileRolling = (d.object(forKey: "guideWhileRolling") as? Bool) ?? true
        countdown = (d.object(forKey: "countdown") as? Int) ?? 3
        speechRate = (d.object(forKey: "speechRate") as? Double) ?? 220
        waitOnPause = (d.object(forKey: "waitOnPause") as? Bool) ?? true
        trimSilence = (d.object(forKey: "trimSilence") as? Bool) ?? true
        voiceFollow = (d.object(forKey: "voiceFollow") as? Bool) ?? true
        subtitleMaxChars = (d.object(forKey: "subtitleMaxChars") as? Double) ?? 14
        captionCharsPortrait = (d.object(forKey: "captionCharsPortrait") as? Double) ?? 12
        captionCharsLandscape = (d.object(forKey: "captionCharsLandscape") as? Double) ?? 18
        captionStyle = d.data(forKey: "captionStyle")
            .flatMap { try? JSONDecoder().decode(CaptionStyle.self, from: $0) } ?? CaptionStyle()
        lookPreset = LookPreset.load(d)
        // 舊版只有「提詞／陪伴」一個開關：陪伴等於不看稿加有人聽。
        let wasCompanion = (d.object(forKey: "companionMode") as? Bool) ?? false
        promptAmount = PromptAmount(rawValue: d.string(forKey: "promptAmount") ?? "") ?? (wasCompanion ? .none : .full)
        hasListener = (d.object(forKey: "hasListener") as? Bool) ?? wasCompanion
        companionLayout = CompanionLayout(rawValue: d.string(forKey: "companionLayout") ?? "") ?? .fullCall
        companionPerson = CompanionPerson(rawValue: d.string(forKey: "companionPerson") ?? "") ?? .a
        instantReaction = (d.object(forKey: "instantReaction") as? Bool) ?? true
        hideSelf = (d.object(forKey: "hideSelf") as? Bool) ?? false
        airPodsMic = (d.object(forKey: "airPodsMic") as? Bool) ?? false
        micChoice = d.string(forKey: "micChoice") ?? "auto"
        bluetoothMic = (d.object(forKey: "bluetoothMic") as? Bool) ?? false
        micChannelMode = MicChannelMode(rawValue: d.string(forKey: "micChannelMode") ?? "") ?? .mono
        frontMic = (d.object(forKey: "frontMic") as? Bool) ?? true
        windNoiseRemoval = (d.object(forKey: "windNoiseRemoval") as? Bool) ?? true
        takeCheck = (d.object(forKey: "takeCheck") as? Bool) ?? true
        recordPrecheck = (d.object(forKey: "recordPrecheck") as? Bool) ?? true
        recordWarmup = (d.object(forKey: "recordWarmup") as? Bool) ?? true
        // 12 月改版：專注直式。橫放偵測頭不準，預設一律錄直的；改版前存過的值也收回一次，之後使用者再打開就照他的。
        if !d.bool(forKey: "portraitFocus1212") {
            d.set(true, forKey: "portraitFocus1212")
            d.set(false, forKey: "autoLandscape")
        }
        autoLandscape = (d.object(forKey: "autoLandscape") as? Bool) ?? false
        captionsFollowSpeech = (d.object(forKey: "captionsFollowSpeech") as? Bool) ?? true
        redFrameAlert = (d.object(forKey: "redFrameAlert") as? Bool) ?? true
        iCloudMaterials = MaterialsFolder.isOn(in: d)
        landscapeHintDone = d.bool(forKey: "landscapeHintDone")
        scriptTextScale = (d.object(forKey: "scriptTextScale") as? Double) ?? 1.0
        segmentedRecording = (d.object(forKey: "segmentedRecording") as? Bool) ?? false
        jumpMode = JumpMode(rawValue: d.string(forKey: "jumpMode") ?? "") ?? .paragraph
        stabilization = StabilizationLevel(rawValue: d.string(forKey: "stabilization") ?? "") ?? .off
        look = d.data(forKey: "look").flatMap { try? JSONDecoder().decode(LookParams.self, from: $0) } ?? .neutral
        lookEnabled = (d.object(forKey: "lookEnabled") as? Bool) ?? false
        lookTransition = LookTransition(rawValue: d.string(forKey: "lookTransition") ?? "") ?? .scan
        showAllQuickToggles = (d.object(forKey: "showAllQuickToggles") as? Bool) ?? false
        remoteBindings = d.data(forKey: "remoteBindings")
            .flatMap { try? JSONDecoder().decode(RemoteBindings.self, from: $0) } ?? .standard
        homeLayout = HomeLayout(rawValue: d.string(forKey: "homeLayout") ?? "") ?? .underPrompt
        cameraLayout = CameraLayout(rawValue: d.string(forKey: "cameraLayout") ?? "") ?? .separated
        segmentPlayback = SegmentPlayback(rawValue: d.string(forKey: "segmentPlayback") ?? "") ?? .inline
        modeChipStyle = ModeChipStyle(rawValue: d.string(forKey: "modeChipStyle") ?? "") ?? .states
        brandCorners = (d.object(forKey: "brandCorners") as? Bool) ?? false
        promptFrame = SettingsStore.savedFrame(d.array(forKey: "promptFrame"))
        showDebug = (d.object(forKey: "showDebug") as? Bool) ?? false
    }

    /// 選了要用哪篇稿子，就是要看稿：之前按過「不看稿直接錄」的，改回全稿。
    func showScriptAgain() {
        if promptAmount == PromptAmount.none { promptAmount = .full }
    }

    /// 存下來的四個數字（x、y、寬、高）。缺了、或不是 0–1 之間的比例就當沒有，回到預設位置。
    private static func savedFrame(_ raw: [Any]?) -> CGRect? {
        guard let values = raw?.compactMap({ ($0 as? NSNumber)?.doubleValue }), values.count == 4 else { return nil }
        let rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard rect.width > 0, rect.height > 0, unit.insetBy(dx: -0.01, dy: -0.01).contains(rect) else { return nil }
        return rect
    }

    /// 給相機的收音設定。
    var micPreferences: AudioRouter.Preferences {
        AudioRouter.Preferences(choice: MicChoice(storage: micChoice), allowsBluetooth: bluetoothMic,
                                channelMode: micChannelMode, bluetoothHQ: airPodsMic,
                                frontMic: frontMic, windNoiseRemoval: windNoiseRemoval)
    }

    private static func hasText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 現在要不要顯示提詞：有稿子，而且沒有選不看。
    var usesPrompter: Bool {
        hasScript && promptAmount != .none
    }

    /// 錄影流程實際要用的稿子。選不看就沒有。
    var activeScript: String {
        promptAmount == .none ? "" : script
    }
}
