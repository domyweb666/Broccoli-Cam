import AVFoundation

/// 匯出前的聲音處理階段。第十四輪第 5 片（降噪、響度、限幅）接在這裡。
///
/// 做法照 audio-probe.md 的 D 節：響度要整段量完才知道增益、降噪可能卡住要逾時退回，所以**不在寫檔的 soundStep 裡做**，
/// 而是匯出開始、寫影片之前，先把整段聲音算成一個暫存音檔；寫影片時 CaptionBurnJob 開第二個讀檔器讀那個檔，
/// 照樣壓成 AAC。畫面和聲音還是一趟寫完、只壓一次。
///
/// 流程（CaptionExporter.burn）：prepare 影片 → 檢查空間（加上 estimatedBytes）→ share > 0 才叫 render
/// → render 回 true 就用 job.output 那個檔當聲音 → 寫影片 → 換上成品 → 刪掉暫存音檔。
/// 取消、失敗、被系統停掉都照燒錄那套收尾，原片不動。
protocol ExportSoundStage: Sendable {
    /// 這次要不要處理、處理占進度條前面多少（0–1）。回 0 就不叫 render，直接讀原片的聲音。
    func share(for settings: SoundSettings) -> Double
    /// 暫存音檔大約要多少空間（位元組），空間不夠時先擋下來。audio-probe.md D 節第 4 點有估法。
    func estimatedBytes(for job: ExportSoundJob) -> Int64
    /// 把 job.asset 的聲音照 job.settings 處理好，寫到 job.output。
    /// 檔案規格：PCM（Float32 或 16 位元皆可）、取樣率建議 48 kHz、聲道 1 或 2、從 0 秒開始、長度等於 job.duration。
    /// 寫好了回 true；決定不處理（例如降噪跑不動、音量也不用調）回 false，匯出就讀原片的聲音。
    /// 在背景叫，可以花時間；progress 0–1 哪個執行緒叫都可以；job.isCancelled 變 true 時盡快丟 CancellationError。
    /// 另外要用的暫存檔放 job.scratch、檔名用 job.tempPrefix 開頭，匯出結束前自己刪；沒刪掉的下次匯出會被清掉。
    func render(_ job: ExportSoundJob, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool
}

/// 交給聲音處理階段的東西。建好就不改。
final class ExportSoundJob: @unchecked Sendable {
    /// 已經接好、剪好的那條時間軸（CaptionVideo.Media.composition），時間是成品時間。
    let asset: AVAsset
    /// 成品長度。
    let duration: CMTime
    /// 原片聲音的取樣率、聲道數。原片沒有聲音是 nil（這時不會叫 render）。
    let sampleRate: Double
    let channels: Int
    let settings: SoundSettings
    /// 要寫的檔。匯出結束（不管成不成功）會刪掉。
    let output: URL
    /// 放其他暫存檔的資料夾（跟成品同一個資料夾，空間檢查算的是這一顆硬碟）。
    let scratch: URL
    /// 暫存檔的檔名開頭，跟 CaptionExporter 寫到一半的檔一樣，下次匯出前會清掉。
    let tempPrefix: String
    private let stopped: @Sendable () -> Bool

    init(asset: AVAsset, duration: CMTime, sampleRate: Double, channels: Int, settings: SoundSettings,
         output: URL, scratch: URL, tempPrefix: String, stopped: @escaping @Sendable () -> Bool) {
        self.asset = asset
        self.duration = duration
        self.sampleRate = sampleRate
        self.channels = channels
        self.settings = settings
        self.output = output
        self.scratch = scratch
        self.tempPrefix = tempPrefix
        self.stopped = stopped
    }

    /// 使用者按了取消、或系統要收回時間。
    var isCancelled: Bool { stopped() }
}

/// 第 4 片：還沒有聲音處理。share 一律 0（不叫 render），聲音讀原片的。
/// 聲音優化開著時，CaptionBurnJob 會把聲音解開重壓（不原封不動搬），內容還是原音；第 5 片換成真的處理之後走同一條路。
struct PlainSoundStage: ExportSoundStage {
    func share(for settings: SoundSettings) -> Double { 0 }
    func estimatedBytes(for job: ExportSoundJob) -> Int64 { 0 }
    func render(_ job: ExportSoundJob, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool { false }
}

/// 匯出用哪一個聲音處理階段。第 5 片把 PlainSoundStage 換成真的那一個，只改這一行。
enum ExportSound {
    static var stage: any ExportSoundStage { PlainSoundStage() }
}
