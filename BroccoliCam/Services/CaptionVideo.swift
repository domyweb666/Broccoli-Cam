import AVFoundation
import CoreImage
import CoreVideo
import UIKit
import VideoToolbox

enum CaptionVideoError: LocalizedError {
    case noVideo
    case notPrepared
    case cannotDraw

    var errorDescription: String? {
        switch self {
        case .noVideo: return L("影片讀不到畫面。")
        case .notPrepared: return L("影片還沒準備好。")
        case .cannotDraw: return L("字幕畫不到畫面上。")
        }
    }
}

/// 一支要上字幕的影片：各段接在同一條時間軸，播放時字幕即時疊上。
/// 預覽和燒錄用同一個 CaptionFrameMaker，看到的就是會燒的。
///
/// 執行緒：prepare、update 哪裡都能叫；playerItem 在主執行緒。會變的東西用鎖交接。
final class CaptionVideo: @unchecked Sendable {
    /// 準備好的東西，建好就不再改。
    struct Media {
        let composition: AVMutableComposition
        let trackID: CMPersistentTrackID
        let duration: CMTime
        let offsets: [Double]
        let durations: [Double]
        let placements: [CaptionFrameMaker.Placement]
        /// 原時間（還沒剪的整支，字幕句子用的那個）和這條時間軸的時間怎麼換。沒有剪法時 isIdentity。
        let timeline: EditTimeline
        /// 轉正之後的大小。
        let size: CGSize
        let is4K: Bool
        let fps: Int
        /// 來源畫面的位元率（每秒幾個位元），讀不到是 0。
        let sourceBitRate: Double
        let audio: Audio?
    }

    struct Audio {
        let sampleRate: Double
        let channels: Int
        /// 整支沒裁、只有一段 AAC，可以原封不動搬過去。
        let canPassThrough: Bool
    }

    let isLandscape: Bool
    private let clips: [VideoStitcher.Clip]
    /// 要套的剪法（只留有啟用的）。空的就是原本那條不剪的路。
    private let cuts: [CaptionCut]
    /// 有剪法時，外面給的字幕是原時間，要換成成品時間才能畫。還沒 prepare 不知道怎麼換，先記在這裡。
    private var rawCaptions: (lines: [CaptionLine], style: CaptionStyle)?
    /// 預覽用的字幕。燒錄用自己的一份，燒到一半改字不會混在一起。
    private let overlay = CaptionOverlay()
    /// 推近、配圖、標題。沒給過就只有字幕（封面、剪一剪、聲音那幾支）。
    private var look: LookSource?
    private let lock = NSLock()
    private var loaded: Media?
    /// 每改一次加一，等 0.2 秒後還是同一號才重畫，連續打字只畫最後一次。
    private var refreshTicket = 0
    /// 上次檢查之後第一次改之前的字幕和「畫面」，用來判斷停著的那一格有沒有變。
    private var refreshBaseline: CaptionOverlay.State?
    @MainActor private weak var currentItem: AVPlayerItem?

    /// cuts：要剪掉的範圍，時間是接好之後整支影片的秒數。不給就是不剪，和以前一樣。
    /// 給了之後這個物件的時間軸就是成品的時間軸：duration、播放器的時間都是剪完的；
    /// update 和燒錄照樣給原時間的字幕，這裡會自己換。
    init(clips: [(url: URL, start: Double?, end: Double?)], isLandscape: Bool, cuts: [CaptionCut] = []) {
        self.clips = clips.map { VideoStitcher.Clip(url: $0.url, start: $0.start, end: $0.end) }
        self.isLandscape = isLandscape
        self.cuts = cuts.filter(\.isEnabled)
    }

    // MARK: - 準備

    private var current: Media? {
        lock.withLock { loaded }
    }

    /// 準備好了才有。燒錄用。
    func media() throws -> Media {
        guard let media = current else { throw CaptionVideoError.notPrepared }
        return media
    }

    /// 總長（秒）。還沒 prepare 是 0。
    var duration: Double { current?.duration.seconds ?? 0 }
    /// 各段在整支影片裡的起點和長度（秒）。還沒 prepare 是空的。
    var offsets: [Double] { current?.offsets ?? [] }
    var durations: [Double] { current?.durations ?? [] }
    /// 每一段都是 4K 才算，才給選 4K 輸出。
    var is4K: Bool { current?.is4K ?? false }

    /// 這支有沒有帶剪法。
    var isEdited: Bool { !cuts.isEmpty }
    /// 原時間和成品時間的換算、剪掉與留下的範圍。還沒 prepare 是 nil；沒有剪法時 isIdentity。
    /// 剪完太短被擋下來的話 isTooShort 是 true，這時候整支沒剪。
    var timeline: EditTimeline? { current?.timeline }

    /// 原時間（字幕句子的時間）→ 這支影片播放器上的時間。還沒 prepare 原樣回傳。
    func outputTime(for source: Double) -> Double {
        current?.timeline.outputTime(for: source) ?? source
    }

    /// 這支影片播放器上的時間 → 原時間。還沒 prepare 原樣回傳。
    func sourceTime(for output: Double) -> Double {
        current?.timeline.sourceTime(for: output) ?? output
    }

    /// 輸出的大小。不放大；寬高一律偶數。
    func pixelSize(_ resolution: CaptionResolution) throws -> CGSize {
        let media: Media = try self.media()
        return Self.outputSize(of: media, resolution: resolution)
    }

    private static func outputSize(of media: Media, resolution: CaptionResolution) -> CGSize {
        let target: CGFloat = resolution == .uhd4K && media.is4K ? 2160 : 1080
        let short: CGFloat = min(media.size.width, media.size.height)
        let scale: CGFloat = min(1, target / max(1, short))
        return CGSize(width: even(media.size.width * scale), height: even(media.size.height * scale))
    }

    private static func even(_ value: CGFloat) -> CGFloat {
        max(16, (value / 2).rounded() * 2)
    }

    func prepare() async throws {
        if current != nil { return }
        // 沒有剪法時，這裡拿到的就是原本 VideoStitcher.composition(clips) 那一份。
        let built = try await VideoStitcher.composition(clips, cuts: cuts)
        guard let track = try await built.composition.loadTracks(withMediaType: .video).first else {
            throw CaptionVideoError.noVideo
        }
        let duration: CMTime = try await built.composition.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else { throw CaptionVideoError.noVideo }

        var placements: [CaptionFrameMaker.Placement] = []
        var size = CGSize.zero
        var is4K = true
        var fps: Float = 0
        var bitRate: Double = 0
        var rates: [Double] = []
        var channels = 0
        var audioClips = 0
        var isAAC = true
        var isTrimmed = false

        for (index, clip) in clips.enumerated() {
            let asset = AVURLAsset(url: clip.url)
            guard let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw CaptionVideoError.noVideo
            }
            let natural: CGSize = try await video.load(.naturalSize)
            var transform: CGAffineTransform = try await video.load(.preferredTransform)
            #if targetEnvironment(simulator)
            // 測試用：模擬器的相機只錄得出橫的，設 debugCaptionPortrait 就把影片當成直拿錄的（和真機直式影片同一種轉法），
            // 才測得到直式字幕的位置。要重開字幕專案才生效。
            if UserDefaults.standard.bool(forKey: "debugCaptionPortrait"), transform.isIdentity, natural.width > natural.height {
                transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: natural.height, ty: 0)
            }
            #endif
            let range: CMTimeRange = try await video.load(.timeRange)
            let frameRate: Float = try await video.load(.nominalFrameRate)
            let dataRate: Float = try await video.load(.estimatedDataRate)
            fps = max(fps, frameRate)
            bitRate = max(bitRate, Double(dataRate))
            placements.append(CaptionFrameMaker.Placement(start: built.offsets[index], transform: transform))

            let turned: CGRect = CGRect(origin: .zero, size: natural).applying(transform)
            let upright = CGSize(width: abs(turned.width), height: abs(turned.height))
            if upright.width * upright.height > size.width * size.height { size = upright }
            if max(upright.width, upright.height) < 3840 { is4K = false }
            // 一個 600 分之一秒的誤差不算裁。
            if range.duration.seconds - built.durations[index] > 0.005 { isTrimmed = true }

            guard let sound = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            audioClips += 1
            let formats: [CMFormatDescription] = try await sound.load(.formatDescriptions)
            for format in formats {
                guard let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { continue }
                rates.append(basic.mSampleRate)
                channels = max(channels, Int(basic.mChannelsPerFrame))
                if basic.mFormatID != kAudioFormatMPEG4AAC { isAAC = false }
            }
        }
        guard size.width >= 16, size.height >= 16 else { throw CaptionVideoError.noVideo }

        var audio: Audio?
        if audioClips > 0 {
            // 各段一樣就照原本的取樣率，不一樣統一成 48k。
            let same: Bool = Set(rates).count == 1 && (rates[0] == 44100 || rates[0] == 48000)
            audio = Audio(sampleRate: same ? rates[0] : 48000,
                          channels: min(2, max(1, channels)),
                          // 中間剪過的，壓縮過的聲音在接點切不準，一樣要解開重壓。
                          canPassThrough: clips.count == 1 && !isTrimmed && isAAC && built.timeline.isIdentity)
        }
        let rounded: Int = fps > 0 ? Int(fps.rounded()) : 30
        let media = Media(composition: built.composition, trackID: track.trackID, duration: duration,
                          offsets: built.offsets, durations: built.durations, placements: placements,
                          timeline: built.timeline, size: size, is4K: is4K, fps: min(120, max(1, rounded)),
                          sourceBitRate: bitRate, audio: audio)
        let waiting: (lines: [CaptionLine], style: CaptionStyle)? = lock.withLock {
            // 同時準備兩次的話，留先好的那一份。
            if loaded == nil { loaded = media }
            return rawCaptions
        }
        overlay.setPlan(lookPlan(media))
        // prepare 之前就給過字幕的，現在才知道怎麼換時間。
        if isEdited, let waiting {
            overlay.set(lines: media.timeline.lines(waiting.lines), style: waiting.style)
        }
    }

    /// 要畫的字幕。沒有剪法就是原本那一份；有剪法換成成品時間，還沒 prepare 先不畫。
    private func placed(_ lines: [CaptionLine], style: CaptionStyle) -> [CaptionLine] {
        guard isEdited else { return lines }
        return lock.withLock {
            rawCaptions = (lines, style)
            return loaded?.timeline.lines(lines) ?? []
        }
    }

    // MARK: - 畫面（推近、配圖、標題）

    /// 換一份「畫面」。還沒 prepare 先記著，準備好再算（要知道接點在哪）。
    /// 算出來一樣就不動；不一樣的，停手 0.2 秒後，停著的那一格附近真的變了才重畫，跟 update 共用同一次。
    func setLook(_ source: LookSource?) {
        let media: Media? = lock.withLock {
            guard look != source else { return nil }
            look = source
            return loaded
        }
        guard let media, let previous = overlay.setPlan(lookPlan(media)) else { return }
        refreshSoon(since: previous)
    }

    /// 照這條時間軸算好的計畫。燒錄也用這一份。
    func lookPlan(_ media: Media) -> LookPlan {
        guard let source = lock.withLock({ look }) else { return LookPlan() }
        return LookPlan(source: source, timeline: media.timeline, clipStarts: media.offsets)
    }

    // MARK: - 播放

    /// 給播放器用的。預覽一律 1080p，4K 來源播起來才不會卡；字級照寬度比例，和 4K 成品一樣。
    @MainActor
    func playerItem() async throws -> AVPlayerItem {
        try await prepare()
        let media: Media = try self.media()
        let item = AVPlayerItem(asset: media.composition)
        item.videoComposition = makeVideoComposition(media)
        currentItem = item
        return item
    }

    /// 聲音面板的預覽：多放一條處理好的聲音軌，用兩組 audio mix 切換聽哪一條（按住聽原音）。
    struct SoundMix {
        /// 只聽處理好的那條。
        let polished: AVAudioMix
        /// 只聽原音。
        let original: AVAudioMix
    }

    /// 跟 playerItem() 一樣，但多一條 sound 檔的聲音軌（從 0 秒開始、長度等於這條時間軸）。
    /// 時間軸複製一份再加，不動燒錄用的那一份。預設聽處理好的那條。
    @MainActor
    func playerItem(sound file: URL) async throws -> (item: AVPlayerItem, mix: SoundMix) {
        try await prepare()
        let media: Media = try self.media()
        guard let copy = media.composition.mutableCopy() as? AVMutableComposition else {
            throw CaptionVideoError.notPrepared
        }
        let originals: [AVAssetTrack] = try await copy.loadTracks(withMediaType: .audio)
        let source = AVURLAsset(url: file)
        guard let sound = try await source.loadTracks(withMediaType: .audio).first,
              let added = copy.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CaptionVideoError.notPrepared
        }
        let range: CMTimeRange = try await sound.load(.timeRange)
        let length: CMTime = CMTimeMinimum(range.duration, media.duration)
        try added.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: sound, at: .zero)

        func mix(polished: Float) -> AVAudioMix {
            let made = AVMutableAudioMix()
            var parameters: [AVAudioMixInputParameters] = originals.map { track in
                let one = AVMutableAudioMixInputParameters(track: track)
                one.setVolume(1 - polished, at: .zero)
                return one
            }
            let mine = AVMutableAudioMixInputParameters(track: added)
            mine.setVolume(polished, at: .zero)
            parameters.append(mine)
            made.inputParameters = parameters
            return made
        }
        let mixes = SoundMix(polished: mix(polished: 1), original: mix(polished: 0))
        let item = AVPlayerItem(asset: copy)
        item.videoComposition = makeVideoComposition(media)
        item.audioMix = mixes.polished
        currentItem = item
        return (item, mixes)
    }

    /// 封面用：照這條時間軸（剪完的）取畫面，大小和 resolution 的成品一樣。字幕照這支現在有的畫，
    /// 封面要乾淨的畫面就用一支沒給過字幕的（update 沒叫過）。maximumSize 是 .zero 時照原大小。
    func frameGenerator(resolution: CaptionResolution, maximumSize: CGSize = .zero) throws -> AVAssetImageGenerator {
        let media: Media = try self.media()
        let generator = AVAssetImageGenerator(asset: media.composition)
        generator.videoComposition = makeVideoComposition(media, resolution: resolution)
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return generator
    }

    private func makeVideoComposition(_ media: Media, resolution: CaptionResolution = .hd1080) -> AVVideoComposition {
        let size = Self.outputSize(of: media, resolution: resolution)
        let maker = CaptionFrameMaker(size: size, placements: media.placements, overlay: overlay, isPreview: true)
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = CaptionCompositor.self
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(media.fps))
        // 每一格的時間照來源，錄影時掉過格也不會重新排。
        composition.sourceTrackIDForFrameTiming = media.trackID
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        composition.instructions = [
            CaptionInstruction(timeRange: CMTimeRange(start: .zero, duration: media.duration),
                               trackID: media.trackID, maker: maker)
        ]
        return composition
    }

    /// 換字幕或樣式。播放中下一格就生效；暫停中停手 0.2 秒後，停著的那一格附近真的變了才重畫。
    /// lines 一律給原時間的（專案裡存的那樣），有剪法時這裡會換成成品時間。
    func update(lines: [CaptionLine], style: CaptionStyle) {
        guard let previous = overlay.replace(lines: placed(lines, style: style), style: style) else { return }
        refreshSoon(since: previous)
    }

    /// 字幕或「畫面」改了，previous 是改之前的。連著改只重畫最後一次，比的是第一次改之前的樣子。
    private func refreshSoon(since previous: CaptionOverlay.State) {
        let ticket: Int = lock.withLock {
            if refreshBaseline == nil { refreshBaseline = previous }
            refreshTicket += 1
            return refreshTicket
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self else { return }
            let due: (isLatest: Bool, baseline: CaptionOverlay.State?) = self.lock.withLock {
                guard self.refreshTicket == ticket else { return (false, nil) }
                let baseline = self.refreshBaseline
                self.refreshBaseline = nil
                return (true, baseline)
            }
            guard due.isLatest else { return }
            self.refresh(since: due.baseline)
        }
    }

    /// 樣式頁拖字幕時，字幕改由畫面上的一層顯示（才跟得上手指），影片裡先不畫，免得同一句出現兩次。
    /// 只影響預覽；燒錄用自己的一份字幕，不受影響。
    @MainActor
    func setCaptionsHidden(_ hidden: Bool) {
        guard overlay.setHidden(hidden) else { return }
        refresh()
    }

    /// 停著的時候播放器不會再要新的一格，要換一份新的 videoComposition 才會重畫。
    /// 播放中不換，換了會頓一下。
    @MainActor
    func refresh() {
        refresh(since: nil)
    }

    /// previous 是改之前的字幕和「畫面」；停著那一格前後跟它一樣就不換。nil 一律換。
    @MainActor
    private func refresh(since previous: CaptionOverlay.State?) {
        guard let media = current, let item = currentItem else { return }
        if let timebase = item.timebase, CMTimebaseGetRate(timebase) != 0 { return }
        if let previous {
            let time: Double = item.currentTime().seconds
            if time.isFinite, !overlay.differs(from: previous, near: time) { return }
        }
        item.videoComposition = makeVideoComposition(media)
    }
}

// MARK: - 字幕

/// 現在有哪些字幕。改的人和畫的人在不同執行緒，用鎖交接。
final class CaptionOverlay: @unchecked Sendable {
    fileprivate struct Entry: Equatable {
        let start: Double
        let end: Double
        let text: String
        /// 放大的詞（CaptionProject.withEmphasis 挑好的），空字串是不放大。
        let emphasis: String
    }

    /// 某一刻的全部字幕和「畫面」，給 CaptionVideo 比對改之前和改之後。
    struct State {
        fileprivate let entries: [Entry]
        fileprivate let style: CaptionStyle
        fileprivate let plan: LookPlan
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var style = CaptionStyle()
    /// 先不畫字幕。句子和樣式照樣更新，打開就是最新的。
    private var isHidden = false
    private var plan = LookPlan()

    /// 有變化時回改之前的，沒有變化回 nil。兩份都是空的，裡面的設定不一樣也畫不出東西，不算變。
    @discardableResult
    func setPlan(_ next: LookPlan) -> State? {
        lock.withLock {
            if next == plan || (next.isEmpty && plan.isEmpty) { return nil }
            let previous = State(entries: entries, style: style, plan: plan)
            plan = next
            return previous
        }
    }

    /// 這個時間推近多少、中心在哪。沒推近是 nil。
    func zoom(at seconds: Double) -> (scale: Double, center: CGPoint)? {
        let now: LookPlan = lock.withLock { plan }
        let scale: Double = now.scale(at: seconds + 0.0008)
        return scale > 1.0005 ? (scale, now.center) : nil
    }

    /// 這個時間要疊的圖，由下往上：配圖、人名條、字幕、開場大標題。
    /// 配圖全螢幕時人名條先不放；大標題會跟字幕疊到時，那幾秒只放大標題。
    func layers(at seconds: Double, canvas: CGSize) -> [CaptionBitmap] {
        let time = seconds + 0.0008
        let now: LookPlan = lock.withLock { plan }
        var list: [CaptionBitmap] = []
        let picture: LookPlan.Picture? = now.picture(at: time)
        let drawn: CaptionBitmap? = picture.flatMap { LookRenderer.picture($0, canvas: canvas) }
        if let drawn { list.append(drawn) }
        let isCovered: Bool = drawn != nil && picture?.layout == .full
        if !isCovered, let span = now.nameTag, span.contains(time),
           let tag = LookRenderer.nameTag(now.visuals.nameTag, style: now.style, canvas: canvas) {
            list.append(tag)
        }
        var title: CaptionBitmap?
        if let span = now.opener, span.contains(time), let text = now.visuals.opener.shown {
            title = CaptionRenderer.opener(text: text, style: now.style, canvas: canvas, avoiding: now.visuals.face)
        }
        if let caption = caption(at: seconds),
           let made = CaptionRenderer.bitmap(text: caption.text, emphasis: caption.emphasis, style: caption.style,
                                             canvas: canvas),
           !(title?.frame.intersects(made.frame) ?? false) {
            list.append(made)
        }
        if let title { list.append(title) }
        return list
    }

    /// 有變才回 true。
    func setHidden(_ hidden: Bool) -> Bool {
        lock.withLock {
            guard isHidden != hidden else { return false }
            isHidden = hidden
            return true
        }
    }

    /// 隱藏的、空的不會畫。沒有變化回 false。
    @discardableResult
    func set(lines: [CaptionLine], style newStyle: CaptionStyle) -> Bool {
        replace(lines: lines, style: newStyle) != nil
    }

    /// 跟 set 一樣，有變化時回改之前的字幕，沒有變化回 nil。
    func replace(lines: [CaptionLine], style newStyle: CaptionStyle) -> State? {
        let fresh: [Entry] = lines
            .filter { !$0.isHidden && !$0.text.isEmpty && $0.end > $0.start }
            .sorted { $0.start < $1.start }
            .map { Entry(start: $0.start, end: $0.end, text: $0.text, emphasis: $0.emphasis ?? "") }
        return lock.withLock {
            if fresh == entries && newStyle == style { return nil }
            let previous = State(entries: entries, style: style, plan: plan)
            entries = fresh
            style = newStyle
            return previous
        }
    }

    /// 停在 seconds 這一刻時，畫面上那一格會不會跟 previous 畫的不一樣。
    /// 播放器停的時間和那一格的時間差不到一格，前後各多看 0.25 秒，寧可多畫不要漏畫。
    func differs(from previous: State, near seconds: Double) -> Bool {
        let margin = 0.25
        func near(_ list: [Entry]) -> [Entry] {
            list.filter { $0.end > seconds - margin && $0.start < seconds + margin }
        }
        return lock.withLock {
            if style != previous.style { return true }
            if plan.differs(from: previous.plan, start: seconds - margin, end: seconds + margin) { return true }
            return near(entries) != near(previous.entries)
        }
    }

    /// 這個時間要畫哪一句。句子不該重疊，重疊了就畫後開始的那句。
    func caption(at seconds: Double) -> (text: String, emphasis: String?, style: CaptionStyle)? {
        // 影格時間和句子時間各自四捨五入過，差不到一毫秒算同一刻。
        let time = seconds + 0.0008
        return lock.withLock {
            guard !isHidden else { return nil }
            guard let entry = entries.last(where: { $0.start <= time && time < $0.end }) else { return nil }
            return (entry.text, entry.emphasis.isEmpty ? nil : entry.emphasis, style)
        }
    }
}

// MARK: - 一格

/// 進背景之後不能用顯示晶片，用了影格會壞掉。
final class CaptionGPUAccess: @unchecked Sendable {
    static let shared = CaptionGPUAccess()

    private let lock = NSLock()
    private var inBackground = false

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                           queue: nil) { [weak self] _ in
            self?.set(true)
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                           queue: nil) { [weak self] _ in
            self?.set(false)
        }
    }

    private func set(_ value: Bool) {
        lock.withLock { inBackground = value }
    }

    var isAllowed: Bool {
        CameraGPU.isAvailable && !lock.withLock { inBackground }
    }
}

/// 把一格來源變成一格成品：轉正、縮到輸出大小、疊字幕。一個物件只能在一條佇列上用。
///
/// - 不用轉、大小一樣、沒有字：原本那格直接交出去，一個像素都不動。
/// - 不用轉、大小一樣、有字：複製一份，只改字的範圍。
/// - 要縮或要轉：Core Image 一次合成（709，跟 CameraGPU 同一套）。在背景不能用顯示晶片，改走系統的縮放。
final class CaptionFrameMaker {
    struct Placement {
        /// 從整支影片的第幾秒開始。
        let start: Double
        /// 原片的方向與鏡像（原點左上）。
        let transform: CGAffineTransform

        var isUpright: Bool {
            abs(transform.a - 1) < 0.001 && abs(transform.d - 1) < 0.001
                && abs(transform.b) < 0.001 && abs(transform.c) < 0.001
        }
    }

    let size: CGSize
    private let width: Int
    private let height: Int
    private let placements: [Placement]
    private let overlay: CaptionOverlay
    private let isPreview: Bool
    private let usesGPU: Bool
    private var transfer: VTPixelTransferSession?

    /// usesGPU 給 false 就一律不用顯示晶片，只有測試會給。
    init(size: CGSize, placements: [Placement], overlay: CaptionOverlay, isPreview: Bool, usesGPU: Bool = true) {
        self.size = size
        self.width = Int(size.width)
        self.height = Int(size.height)
        self.placements = placements
        self.overlay = overlay
        self.isPreview = isPreview
        self.usesGPU = usesGPU
        // 要在前景就開始聽，之後才知道進了背景。
        _ = CaptionGPUAccess.shared
    }

    deinit {
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
    }

    static let pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    /// 做好、或顯示晶片還在畫的一格。要用之前交給 finish。
    struct Pending {
        fileprivate let output: CVPixelBuffer
        fileprivate let drawing: Drawing?
    }

    /// 顯示晶片還在畫的那一格。畫壞了要用這些改走系統的縮放，所以都先留著。
    fileprivate struct Drawing {
        let task: CIRenderTask
        let destination: CIRenderDestination
        let source: CVPixelBuffer
        let placement: Placement
        let layers: [CaptionBitmap]
        let zoom: (scale: Double, center: CGPoint)?
    }

    /// 回來的可能就是 source 本身。newBuffer 給一個 size 大小、420v 的緩衝區。
    func frame(from source: CVPixelBuffer, at seconds: Double,
               newBuffer: () -> CVPixelBuffer?) throws -> CVPixelBuffer {
        try finish(start(from: source, at: seconds, newBuffer: newBuffer))
    }

    /// 跟 frame 一樣，只是顯示晶片那條路不等它畫完就回來，可以先去讀下一格。
    /// 回來的要照順序交給 finish；在那之前 source 和輸出的緩衝區都不能動。
    func start(from source: CVPixelBuffer, at seconds: Double,
               newBuffer: () -> CVPixelBuffer?) throws -> Pending {
        let layers: [CaptionBitmap] = overlay.layers(at: seconds, canvas: size)
        let zoom = overlay.zoom(at: seconds)
        let placement: Placement = self.placement(at: seconds)
        let sourceWidth = CVPixelBufferGetWidth(source)
        let sourceHeight = CVPixelBufferGetHeight(source)
        let isPlain: Bool = placement.isUpright && CVPixelBufferGetPixelFormatType(source) == Self.pixelFormat
        let isSameSize: Bool = sourceWidth == width && sourceHeight == height

        if isPlain, isSameSize, layers.isEmpty, zoom == nil { return Pending(output: source, drawing: nil) }
        guard let output = newBuffer() else { throw CaptionVideoError.cannotDraw }
        Self.copyColorTags(from: source, to: output)

        if isPlain, isSameSize, zoom == nil, Self.copyPixels(from: source, to: output) {
            try Self.blend(layers, onto: output)
            return Pending(output: output, drawing: nil)
        }

        if usesGPU, CaptionGPUAccess.shared.isAllowed,
           let drawing = startDrawing(source, placement: placement, layers: layers, zoom: zoom, to: output) {
            return Pending(output: output, drawing: drawing)
        }
        try scaleInstead(source, placement: placement, layers: layers, zoom: zoom, to: output)
        return Pending(output: output, drawing: nil)
    }

    /// 等顯示晶片畫完這一格。畫失敗（剛好切到背景之類）就改走系統的縮放，跟原本一樣。
    func finish(_ pending: Pending) throws -> CVPixelBuffer {
        guard let drawing = pending.drawing else { return pending.output }
        if (try? drawing.task.waitUntilCompleted()) != nil {
            Self.copyColorTags(from: drawing.source, to: pending.output)
            return pending.output
        }
        try scaleInstead(drawing.source, placement: drawing.placement, layers: drawing.layers,
                         zoom: drawing.zoom, to: pending.output)
        return pending.output
    }

    private static func blend(_ layers: [CaptionBitmap], onto output: CVPixelBuffer) throws {
        for layer in layers where !layer.blend(onto: output) { throw CaptionVideoError.cannotDraw }
    }

    /// 不用顯示晶片的那條路。
    private func scaleInstead(_ source: CVPixelBuffer, placement: Placement, layers: [CaptionBitmap],
                              zoom: (scale: Double, center: CGPoint)?, to output: CVPixelBuffer) throws {
        let sourceWidth = CVPixelBufferGetWidth(source)
        let sourceHeight = CVPixelBufferGetHeight(source)
        // 縮放要等比例，長寬比不一樣會變形，就不走這條。
        let isSameShape: Bool = abs(sourceWidth * height - sourceHeight * width) <= 4 * (width + height)
        if placement.isUpright, isSameShape, scale(source, zoom: zoom, to: output) {
            Self.copyColorTags(from: source, to: output)
            try Self.blend(layers, onto: output)
            return
        }
        throw CaptionVideoError.cannotDraw
    }

    private func placement(at seconds: Double) -> Placement {
        let time = seconds + 0.0008
        if let found = placements.last(where: { $0.start <= time }) ?? placements.first { return found }
        return Placement(start: 0, transform: .identity)
    }

    // MARK: 顯示晶片

    /// 交給顯示晶片就回來，不等它畫完。連交都交不出去回 nil。
    private func startDrawing(_ source: CVPixelBuffer, placement: Placement, layers: [CaptionBitmap],
                              zoom: (scale: Double, center: CGPoint)?, to output: CVPixelBuffer) -> Drawing? {
        guard let context = CameraGPU.context else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var image: CIImage = placed(CameraGPU.image(source), placement: placement, zoom: zoom, in: bounds)
        for layer in layers {
            image = layer.image.composited(over: image)
        }
        let destination = CIRenderDestination(pixelBuffer: output)
        destination.colorSpace = CameraGPU.colorSpace
        do {
            // 用 task 才知道有沒有畫成功；剛好切到背景時會失敗，finish 會改走下一條路。
            let task = try context.startTask(toRender: image.cropped(to: bounds), from: bounds,
                                             to: destination, at: .zero)
            return Drawing(task: task, destination: destination, source: source,
                           placement: placement, layers: layers, zoom: zoom)
        } catch {
            return nil
        }
    }

    /// 轉正、等比例縮到輸出大小、置中。比例不同才會有黑邊。
    /// 推近就以 zoom 的中心再放大，超出畫面的裁掉。
    private func placed(_ image: CIImage, placement: Placement, zoom: (scale: Double, center: CGPoint)?, in bounds: CGRect) -> CIImage {
        let extent: CGRect = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        var move = CGAffineTransform.identity
        var upright: CGSize = extent.size
        if !placement.isUpright {
            // 影片的 transform 是原點左上的座標，Core Image 是左下，前後各翻一次。
            let turned: CGRect = CGRect(origin: .zero, size: extent.size).applying(placement.transform)
            upright = turned.size
            let toTop = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: extent.height)
            let toOrigin = CGAffineTransform(translationX: -turned.minX, y: -turned.minY)
            let toBottom = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: turned.height)
            move = toTop.concatenating(placement.transform).concatenating(toOrigin).concatenating(toBottom)
        }
        let scaleX: CGFloat = bounds.width / upright.width
        let scaleY: CGFloat = bounds.height / upright.height
        // 差不到一個像素就填滿，不留一條黑線。
        let fit: CGFloat = min(scaleX, scaleY)
        let fills: Bool = abs(upright.width * fit - bounds.width) < 2 && abs(upright.height * fit - bounds.height) < 2
        let x: CGFloat = fills ? scaleX : fit
        let y: CGFloat = fills ? scaleY : fit
        let target = CGRect(x: ((bounds.width - upright.width * x) / 2).rounded(),
                            y: ((bounds.height - upright.height * y) / 2).rounded(),
                            width: upright.width * x, height: upright.height * y)
        let resize = CGAffineTransform(a: x, b: 0, c: 0, d: y, tx: target.minX, ty: target.minY)
        var push = CGAffineTransform.identity
        if let zoom {
            let scale = CGFloat(zoom.scale)
            let center = CGPoint(x: zoom.center.x * bounds.width, y: (1 - zoom.center.y) * bounds.height)
            push = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                     tx: center.x * (1 - scale), ty: center.y * (1 - scale))
        }
        let result: CIImage = image
            .clampedToExtent()
            .transformed(by: move.concatenating(resize).concatenating(push), highQualityDownsample: !isPreview)
            .cropped(to: fills ? bounds : target.applying(push).intersection(bounds))
        guard !fills else { return result }
        return result.composited(over: CIImage(color: .black).cropped(to: bounds))
    }

    // MARK: 不用顯示晶片

    private func scale(_ source: CVPixelBuffer, zoom: (scale: Double, center: CGPoint)?,
                       to output: CVPixelBuffer) -> Bool {
        if transfer == nil {
            var made: VTPixelTransferSession?
            let status = VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &made)
            guard status == noErr, let made else { return false }
            transfer = made
        }
        guard let transfer else { return false }
        guard let zoom else {
            VTSessionSetProperty(transfer, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Normal)
            return VTPixelTransferSessionTransferImage(transfer, from: source, to: output) == noErr
        }
        // 推近：標出來源要用的那一塊，系統只拿那一塊去縮放。
        let wide = Double(CVPixelBufferGetWidth(source))
        let tall = Double(CVPixelBufferGetHeight(source))
        let partWidth: Double = wide / zoom.scale
        let partHeight: Double = tall / zoom.scale
        let left: Double = (wide - partWidth) * Double(zoom.center.x)
        let top: Double = (tall - partHeight) * Double(zoom.center.y)
        // 這一塊的中心離整張的中心多遠，往右、往下是正的。
        let offsetX: Double = left + partWidth / 2 - wide / 2
        let offsetY: Double = top + partHeight / 2 - tall / 2
        let aperture: [String: Any] = [
            kCVImageBufferCleanApertureWidthKey as String: partWidth,
            kCVImageBufferCleanApertureHeightKey as String: partHeight,
            kCVImageBufferCleanApertureHorizontalOffsetKey as String: offsetX,
            kCVImageBufferCleanApertureVerticalOffsetKey as String: offsetY
        ]
        CVBufferSetAttachment(source, kCVImageBufferCleanApertureKey, aperture as CFDictionary, .shouldNotPropagate)
        defer { CVBufferRemoveAttachment(source, kCVImageBufferCleanApertureKey) }
        VTSessionSetProperty(transfer, key: kVTPixelTransferPropertyKey_ScalingMode,
                             value: kVTScalingMode_CropSourceToCleanAperture)
        return VTPixelTransferSessionTransferImage(transfer, from: source, to: output) == noErr
    }

    private static func copyPixels(from source: CVPixelBuffer, to output: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(output) == CVPixelBufferGetPixelFormatType(source),
              CVPixelBufferGetPlaneCount(source) == 2, CVPixelBufferGetPlaneCount(output) == 2,
              CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        for plane in 0..<2 {
            guard let from = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                  let to = CVPixelBufferGetBaseAddressOfPlane(output, plane) else { return false }
            let fromRow = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
            let toRow = CVPixelBufferGetBytesPerRowOfPlane(output, plane)
            let rows = min(CVPixelBufferGetHeightOfPlane(source, plane), CVPixelBufferGetHeightOfPlane(output, plane))
            let bytes = min(fromRow, toRow)
            for row in 0..<rows {
                memcpy(to + row * toRow, from + row * fromRow, bytes)
            }
        }
        return true
    }

    /// 原片標什麼就標什麼，沒標就是 709。先標再畫：Core Image 靠標籤決定 RGB 轉 YCbCr 用哪個矩陣。
    private static func copyColorTags(from source: CVPixelBuffer, to target: CVPixelBuffer) {
        let tags: [(key: CFString, fallback: CFString)] = [
            (kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
            (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
            (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        ]
        for tag in tags {
            let value: CFTypeRef = CVBufferCopyAttachment(source, tag.key, nil) ?? tag.fallback
            CVBufferSetAttachment(target, tag.key, value, .shouldPropagate)
        }
    }

    /// 全黑。
    static func clear(_ buffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(buffer) == pixelFormat,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (plane, value) in [(0, Int32(16)), (1, Int32(128))] {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { continue }
            let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            memset(base, value, rowBytes * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
    }
}

// MARK: - 播放器的合成

/// 把要用的東西帶給合成器。合成器是系統建的，只能從這裡拿。
final class CaptionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    /// 字幕會隨時間變，每一格都要問。
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let trackID: CMPersistentTrackID
    let maker: CaptionFrameMaker

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, maker: CaptionFrameMaker) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.maker = maker
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
        super.init()
    }
}

/// 播放時一格一格合成。只給預覽用，燒錄自己讀影格，不經過這裡。
final class CaptionCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: CaptionFrameMaker.pixelFormat,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: CaptionFrameMaker.pixelFormat,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]

    /// 系統會一次要好幾格，排隊一格一格做。
    private let queue = DispatchQueue(label: "org.domyweb.broccolicam.caption", qos: .userInitiated,
                                      autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private var cancelling = false

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            self.compose(asyncVideoCompositionRequest)
        }
    }

    /// 規定要等到排著的都回覆了才能返回。
    func cancelAllPendingVideoCompositionRequests() {
        lock.withLock { cancelling = true }
        queue.sync {}
        lock.withLock { cancelling = false }
    }

    private func compose(_ request: AVAsynchronousVideoCompositionRequest) {
        if lock.withLock({ cancelling }) {
            request.finishCancelledRequest()
            return
        }
        guard let instruction = request.videoCompositionInstruction as? CaptionInstruction else {
            request.finish(with: CaptionVideoError.cannotDraw)
            return
        }
        guard let source = request.sourceFrame(byTrackID: instruction.trackID) else {
            // 頭尾剛好沒有影格，給黑的，不要讓整支播不了。
            guard let blank = request.renderContext.newPixelBuffer() else {
                request.finish(with: CaptionVideoError.cannotDraw)
                return
            }
            CaptionFrameMaker.clear(blank)
            request.finish(withComposedVideoFrame: blank)
            return
        }
        do {
            let frame = try instruction.maker.frame(from: source, at: request.compositionTime.seconds) {
                request.renderContext.newPixelBuffer()
            }
            request.finish(withComposedVideoFrame: frame)
        } catch {
            // 剛好切到背景之類的，黑一格比整支停掉好。
            if let blank = request.renderContext.newPixelBuffer() {
                CaptionFrameMaker.clear(blank)
                request.finish(withComposedVideoFrame: blank)
            } else {
                request.finish(with: error)
            }
        }
    }
}
