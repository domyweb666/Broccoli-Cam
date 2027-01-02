import AVFoundation

/// 匯出前的聲音處理階段。第十四輪第 5 片（降噪、響度、限幅）接在這裡：PolishedSoundStage。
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

/// 不處理：share 一律 0（不叫 render），聲音讀原片的。測試和「原音」對照用。
/// 聲音優化開著時，CaptionBurnJob 會把聲音解開重壓（不原封不動搬），內容還是原音。
struct PlainSoundStage: ExportSoundStage {
    func share(for settings: SoundSettings) -> Double { 0 }
    func estimatedBytes(for job: ExportSoundJob) -> Int64 { 0 }
    func render(_ job: ExportSoundJob, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool { false }
}

/// 第 5 片：真的處理（降噪 → 量響度 → 增益＋限幅，見 Services/Audio/SoundPolisher.swift）。
/// 完成頁的聲音面板已經算好、設定也沒變（SoundCache 認得出來）就直接拿那一份；沒有就在這裡算，算好順便存回專案資料夾，
/// 回到完成頁不用再算一次。
struct PolishedSoundStage: ExportSoundStage {
    /// 專案資料夾裡的那一份。沒有專案（測試）是 nil，一律現算。
    let cache: SoundCache?
    let log: SoundLog

    func share(for settings: SoundSettings) -> Double {
        guard settings.isOn else { return 0 }
        // 已經算好的只要複製，進度條幾乎不用留位置。比例是猜的：降噪比壓影片快很多，只做音量更快。
        if cache?.load() != nil { return 0.02 }
        return settings.denoise ? 0.25 : 0.1
    }

    func estimatedBytes(for job: ExportSoundJob) -> Int64 {
        SoundPolisher.estimatedBytes(duration: job.duration, channels: job.channels)
    }

    func render(_ job: ExportSoundJob, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        let files = FileManager.default
        try? files.removeItem(at: job.output)
        if let cache, let hit = cache.load(duration: job.duration) {
            try files.copyItem(at: hit.url, to: job.output)
            progress(1)
            log.write("匯出：聲音用完成頁處理好的那一份")  // i18n: 紀錄
            return true
        }
        let sink = log
        let request = SoundPolisher.Request(asset: job.asset, duration: job.duration, channels: job.channels,
                                            settings: job.settings, output: job.output, scratch: job.scratch,
                                            tempPrefix: job.tempPrefix, isCancelled: { job.isCancelled })
        let result = try await SoundPolisher.run(request, progress: progress, log: { sink.write($0) })
        if let cache {
            do {
                try cache.store(job.output, result: result, move: false)
            } catch {
                log.write("聲音優化：處理好的聲音沒存進專案資料夾（下次要再算）：\(error.localizedDescription)")  // i18n: 紀錄
            }
        }
        return true
    }
}

/// 匯出用哪一個聲音處理階段。
enum ExportSound {
    /// project 給 nil 就不存結果、一律現算。log 接除錯紀錄（CameraService.log 那一條）。
    static func stage(for project: CaptionProject?, log: @escaping (String) -> Void = { _ in }) -> any ExportSoundStage {
        PolishedSoundStage(cache: project.map { SoundCache(project: $0) }, log: SoundLog(log))
    }
}
