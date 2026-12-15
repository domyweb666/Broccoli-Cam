import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO
import QuartzCore

/// 影格處理：收 AVCaptureVideoDataOutput 的影格，套 LookParams，交給錄影和預覽。
/// 影格一律在 videoQueue 處理；設定值從別的執行緒進來，用鎖交接。
///
/// 影格已經由連線轉成直式（角度跟著 RotationCoordinator，iPhone 17 和舊機型差 90 度都在那裡處理掉）。
final class FramePipeline: NSObject {
    struct Counts {
        var frames = 0
        /// 處理不及，被相機丟掉的影格
        var late = 0
    }

    let videoQueue = DispatchQueue(label: "org.domyweb.broccolicam.video", qos: .userInitiated,
                                   autoreleaseFrequency: .workItem)
    let renderer = MetalPreviewRenderer()

    /// 一個在等原始影格的人。
    private final class SampleRequest {
        let after: CMTime?
        let semaphore = DispatchSemaphore(value: 0)
        var sample: LookSample?

        init(after: CMTime?) {
            self.after = after
        }
    }

    /// 別的執行緒會改的設定。
    private struct Settings {
        var look = LookParams.neutral
        var lookEnabled = false
        var bypassed = false
        var stabilized = false
        var mirrored = false
        /// App 在背景不能用 GPU。
        var gpuAllowed = true
        /// 過熱，降噪和柔膚先不做。
        var heavySkipped = false
        /// 錄影中算不完，這一段剩下的時間降噪和柔膚都不做。
        var tooSlow = false
        /// 畫面上把預覽淡到幾乎看不見（「不看自己」）。只跳過預覽的繪製，錄影、臉、音量照舊。
        var previewHidden = false

        /// 一鍵優化後的過場，只有預覽會看。錄影那條路（render、ticket）完全不讀它。
        var transition: PreviewTransition?

        var skipsHeavy: Bool { heavySkipped || tooSlow }

        /// 這組設定會動到畫面（按住比對的時候也算，才不會在原生預覽和處理過的預覽之間跳來跳去）。
        var changesPixels: Bool { lookEnabled && !look.needsNoPixelWork }
        /// 過場中也要走處理過的預覽：舊的樣子可能是「沒開優化」，那時候原本看的是原生預覽，遮罩畫不上去。
        var needsMetal: Bool {
            #if targetEnvironment(simulator)
            // 測試用：模擬器把相機影格轉成直的時候，原生預覽層只畫得出轉之前的樣子，一律走處理過的預覽。
            if FramePipeline.simulatorTurn != 0 { return CameraGPU.isAvailable }
            #endif
            return CameraGPU.isAvailable && (stabilized || changesPixels || transitionRunning)
        }
        var transitionRunning: Bool {
            transition?.progress(at: CACurrentMediaTime()) != nil
        }
    }

    /// 過場：從 from（和當時開或關）換到現在的設定。新的樣子每一格都看當下的設定，過場中拉滑桿也跟得上。
    private struct PreviewTransition {
        var id: Int
        var style: LookTransition
        var from: LookParams
        var fromEnabled: Bool
        var start: CFTimeInterval
        var duration: CFTimeInterval

        /// 0…1；還沒開始算 0，已經結束回 nil。
        func progress(at time: CFTimeInterval) -> CGFloat? {
            guard duration > 0 else { return nil }
            let passed: Double = (time - start) / duration
            guard passed < 1 else { return nil }
            return CGFloat(max(0, passed))
        }
    }

    /// 臉的目標位置（0…1，原點左上，影格座標）和最後看到的時間。
    private struct FaceTarget {
        var rect: CGRect
        var seenAt: CFTimeInterval
    }

    private let lock = NSLock()
    // 以下都在 lock 裡面讀寫
    private var settings = Settings()
    private var faceTarget: FaceTarget?
    private var currentRecorder: FrameRecorder?
    private var requests: [SampleRequest] = []
    private var counts = Counts()
    private var lastFrameSize: CGSize = .zero
    /// 錄影中每一秒統計一次來不及的影格。
    private var paceStart: CFTimeInterval = 0
    private var paceFrames = 0
    private var paceLate = 0
    private var lastFrameAt: CFTimeInterval = 0
    private var lastFrameTime: CMTime = .invalid
    private var transitionCount = 0

    // 以下只在 videoQueue 用
    /// 第一次用到才建（要算幾張色表），不拖慢開 App。
    private lazy var filter = LookFilter()
    /// 過場時套舊參數用。和 filter 分開，兩組參數輪流套才不用每格重算色表。
    private lazy var fromFilter = LookFilter()
    private var smoothedFace: CGRect?
    private var faceStrength: CGFloat = 0
    /// 這次過場擴散的圓心（0…1，Core Image 方向：原點左下）。第一格決定好就不動，臉晃一下圓心才不會跟著跳。
    private var transitionFocus: (id: Int, point: CGPoint)?

    /// 錄影中算不完、開始略過降噪和柔膚（videoQueue 回呼，只能做「丟到別的佇列」）。
    var onTooSlow: (() -> Void)?

    /// 臉不見多久之後才開始淡出柔膚（秒）。
    private static let faceHold: CFTimeInterval = 1.2

    /// 沒在錄影時，預覽套濾鏡的那張短邊最多幾像素。drawable 是螢幕原生解析度（約 1179），
    /// 照那個大小算比錄 1080p 還重；算小一點，再交給 MetalPreviewRenderer 等比例放大到整個框。
    private static let previewMaxShortSide: CGFloat = 720

    // MARK: - 設定（任何執行緒）

    private func update(_ change: (inout Settings) -> Void) {
        lock.lock()
        change(&settings)
        lock.unlock()
    }

    private var snapshot: Settings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    func setLook(_ params: LookParams, enabled: Bool) {
        update { settings in
            settings.look = params
            settings.lookEnabled = enabled
        }
    }

    func setBypassed(_ on: Bool) {
        update { $0.bypassed = on }
    }

    func setStabilized(_ on: Bool) {
        update { $0.stabilized = on }
    }

    func setMirrored(_ on: Bool) {
        update { $0.mirrored = on }
    }

    func setGPUAllowed(_ on: Bool) {
        update { $0.gpuAllowed = on }
    }

    func setHeavySkipped(_ on: Bool) {
        update { $0.heavySkipped = on }
    }

    /// 預覽藏起來的期間不畫 Metal 預覽。改回 false 之後，下一格進來就會照常畫。
    func setPreviewHidden(_ hidden: Bool) {
        update { $0.previewHidden = hidden }
    }

    /// 開始一段預覽過場：從 params（和 wasEnabled）換到之後 setLook 給的新設定。
    /// 回傳過場多長（秒）；.none 不做過場，回 nil，進行中的也一起停掉。正在進行的會直接被新的取代。
    @discardableResult
    func beginTransition(from params: LookParams, wasEnabled: Bool, style: LookTransition) -> CFTimeInterval? {
        guard let duration = LookTransitionMask.duration(of: style) else {
            cancelTransition()
            return nil
        }
        lock.lock()
        transitionCount += 1
        settings.transition = PreviewTransition(id: transitionCount, style: style, from: params,
                                                fromEnabled: wasEnabled, start: CACurrentMediaTime(),
                                                duration: duration)
        lock.unlock()
        return duration
    }

    func cancelTransition() {
        update { $0.transition = nil }
    }

    var isMirrored: Bool { snapshot.mirrored }
    /// 需不需要用處理過的畫面當預覽。
    var needsMetalPreview: Bool { snapshot.needsMetal }
    /// 現在開著的參數裡有沒有過熱時會略過的項目。
    var usesHeavyFilters: Bool {
        let now = snapshot
        return now.lookEnabled && LookFilter.usesHeavy(now.look)
    }

    /// 臉的位置。rect 是 0…1、原點左上的影格座標；nil 代表這次沒看到。
    func setFace(_ rect: CGRect?) {
        guard let rect else { return }
        lock.lock()
        faceTarget = FaceTarget(rect: rect, seenAt: CACurrentMediaTime())
        lock.unlock()
    }

    /// 影格的大小（直式）。還沒收到影格是 nil。
    var frameSize: CGSize? {
        lock.lock()
        defer { lock.unlock() }
        return lastFrameSize.width > 0 ? lastFrameSize : nil
    }

    /// 換格式了，舊的大小不能再用來開錄影檔。
    func forgetFrameSize() {
        lock.lock()
        lastFrameSize = .zero
        lock.unlock()
    }

    /// 最後一張影格的時間，除錯層用。還沒收到是 nil。
    var lastTime: CMTime? {
        lock.lock()
        defer { lock.unlock() }
        return lastFrameTime.isNumeric ? lastFrameTime : nil
    }

    #if targetEnvironment(simulator)
    /// 現在大概是影格時間的什麼時候。
    var estimatedTime: CMTime? {
        lock.lock()
        defer { lock.unlock() }
        guard lastFrameTime.isNumeric else { return nil }
        let passed: Double = CACurrentMediaTime() - lastFrameAt
        return lastFrameTime + CMTime(seconds: passed, preferredTimescale: 90000)
    }
    #endif

    var currentCounts: Counts {
        lock.lock()
        defer { lock.unlock() }
        return counts
    }

    /// 最近一秒內有沒有影格進來。
    var hasRecentFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lastFrameAt > 0 && CACurrentMediaTime() - lastFrameAt < 1
    }

    // MARK: - 錄影（任何執行緒）

    var recorder: FrameRecorder? {
        lock.lock()
        defer { lock.unlock() }
        return currentRecorder
    }

    /// 還在收影格。收尾寫檔的期間不算。
    var isRecording: Bool {
        recorder?.isActive ?? false
    }

    func setRecorder(_ next: FrameRecorder) {
        lock.lock()
        currentRecorder = next
        settings.tooSlow = false
        // 剛開錄的第一秒本來就會掉幾格，不算。
        paceStart = CACurrentMediaTime() + 1
        paceFrames = 0
        paceLate = 0
        lock.unlock()
    }

    /// 這支錄完了，放掉。中間如果已經換成新的一支就不動。
    func clearRecorder(_ old: FrameRecorder) {
        lock.lock()
        if currentRecorder === old {
            currentRecorder = nil
            settings.tooSlow = false
        }
        lock.unlock()
    }

    /// 每進來（或丟掉）一格記一次，一秒結算：來不及超過 5% 而且開著吃重的處理，就先不做那些。
    /// 一段錄影裡不再自動打開，免得畫面一下有一下沒有。
    private func notePace(late: Bool) {
        lock.lock()
        let now = CACurrentMediaTime()
        guard currentRecorder != nil, !settings.tooSlow, now >= paceStart else {
            lock.unlock()
            return
        }
        if late {
            paceLate += 1
        } else {
            paceFrames += 1
        }
        guard now - paceStart >= 1 else {
            lock.unlock()
            return
        }
        let total = paceFrames + paceLate
        let slow = total >= 10 && Double(paceLate) > Double(total) * 0.05
        paceStart = now
        paceFrames = 0
        paceLate = 0
        let skip = slow && settings.lookEnabled && LookFilter.usesHeavy(settings.look)
        if skip { settings.tooSlow = true }
        lock.unlock()
        if skip { onTooSlow?() }
    }

    // MARK: - 取一張原始影格（分析用）

    /// 等下一張（晚於 after 的）原始影格，縮小後回傳。會擋住呼叫的執行緒，不可以在主執行緒或 videoQueue 呼叫。
    func grabSample(after: CMTime?, timeout: TimeInterval) -> LookSample? {
        let request = SampleRequest(after: after)
        lock.lock()
        requests.append(request)
        lock.unlock()
        if request.semaphore.wait(timeout: .now() + timeout) == .timedOut {
            lock.lock()
            requests.removeAll { $0 === request }
            lock.unlock()
            return nil
        }
        return request.sample
    }

    private func takeRequests(at time: CMTime) -> [SampleRequest] {
        lock.lock()
        defer { lock.unlock() }
        guard !requests.isEmpty else { return [] }
        var ready: [SampleRequest] = []
        var waiting: [SampleRequest] = []
        for request in requests {
            if let after = request.after, time <= after {
                waiting.append(request)
            } else {
                ready.append(request)
            }
        }
        requests = waiting
        return ready
    }

    private func serveRequests(_ pixelBuffer: CVPixelBuffer, at time: CMTime, gpuAllowed: Bool) {
        let ready = takeRequests(at: time)
        guard !ready.isEmpty else { return }
        let sample: LookSample? = gpuAllowed ? makeSample(pixelBuffer) : nil
        for request in ready {
            request.sample = sample
            request.semaphore.signal()
        }
    }

    /// 縮到長邊約 256，讀成 RGB。畫進 BGRA 的緩衝區再讀，第一列一定是畫面最上面。
    private func makeSample(_ pixelBuffer: CVPixelBuffer) -> LookSample? {
        guard let context = CameraGPU.context else { return nil }
        let fullWidth = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let fullHeight = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        guard fullWidth >= 16, fullHeight >= 16 else { return nil }
        let scale: CGFloat = min(1, 256 / max(fullWidth, fullHeight))
        let width = max(8, Int((fullWidth * scale).rounded()))
        let height = max(8, Int((fullHeight * scale).rounded()))

        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: NSNumber(value: true)
        ]
        var made: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary, &made)
        guard status == kCVReturnSuccess, let buffer = made else { return nil }

        let transform = CGAffineTransform(scaleX: CGFloat(width) / fullWidth, y: CGFloat(height) / fullHeight)
        let small: CIImage = CameraGPU.image(pixelBuffer)
            .clampedToExtent()
            .transformed(by: transform, highQualityDownsample: true)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.render(small.cropped(to: bounds), to: buffer, bounds: bounds, colorSpace: CameraGPU.colorSpace)

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        var index = 0
        for y in 0..<height {
            let row = bytes + y * rowBytes
            for x in 0..<width {
                let pixel = row + x * 4
                pixels[index] = pixel[2]
                pixels[index + 1] = pixel[1]
                pixels[index + 2] = pixel[0]
                index += 3
            }
        }
        return LookSample(pixels: pixels, width: width, height: height, face: recentFace())
    }

    private func recentFace() -> CGRect? {
        lock.lock()
        defer { lock.unlock() }
        guard let target = faceTarget, CACurrentMediaTime() - target.seenAt < Self.faceHold else { return nil }
        return target.rect
    }

    // MARK: - 每一格（videoQueue）

    private func handle(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time: CMTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))

        lock.lock()
        counts.frames += 1
        lastFrameSize = size
        lastFrameAt = CACurrentMediaTime()
        lastFrameTime = time
        // 過場結束就清掉。
        if let running = settings.transition, running.progress(at: lastFrameAt) == nil {
            settings.transition = nil
        }
        let now: Settings = settings
        let recorder: FrameRecorder? = currentRecorder
        lock.unlock()

        notePace(late: false)
        let canDraw: Bool = now.gpuAllowed && CameraGPU.isAvailable
        serveRequests(pixelBuffer, at: time, gpuAllowed: canDraw)
        updateFace()

        // 只開柔膚、畫面裡又沒有臉時，濾鏡算出來就是原圖：當成不用處理，錄影直接寫原始影格（零 GPU）。
        // 臉的判斷和 LookFilter.apply 裡一樣（同一格、同一個 faceStrength），有臉的那一格起才會重畫。
        let hasFace: Bool = LookFilter.faceCounts(face(in: size))
        let filtering: Bool = canDraw && now.changesPixels
            && LookFilter.hasWork(now.look, skipHeavy: now.skipsHeavy, hasFace: hasFace)
        // 按住比對只影響預覽，錄下來的不能跟著變。
        let compareOnly: Bool = filtering && now.bypassed

        // 已經算好、可以直接拿去預覽的那張（原點在 0,0、直立）。
        var finished: CIImage?
        if let recorder, let ticket = recorder.ticket(at: time) {
            let sameSize = Int(size.width) == ticket.width && Int(size.height) == ticket.height
            if !filtering && ticket.turn == 0 && sameSize {
                // 不用處理就原封不動寫進去：零 GPU，畫質和相機給的一樣。
                recorder.append(pixelBuffer, at: time)
                finished = CameraGPU.image(pixelBuffer)
            } else if canDraw, let output = render(pixelBuffer, ticket: ticket, settings: now, filtering: filtering) {
                recorder.append(output, at: time)
                // 橫式錄影的成品是轉過的，預覽要轉回直立。
                finished = compareOnly ? nil : Self.turned(CameraGPU.image(output), by: -ticket.turn)
            } else {
                recorder.noteRenderFailure()
            }
        }

        // 預覽藏起來就到此為止：上面錄影那段已經寫完，這裡只省掉預覽。
        // previewHidden 放在 availableSize() 前面，藏著的時候不算成「來不及畫」。
        guard canDraw, now.needsMetal, !now.previewHidden, let target = renderer.availableSize() else { return }
        let image: CIImage
        if let finished {
            image = finished
        } else if recorder == nil, !now.bypassed, let transition = now.transition,
                  let progress = transition.progress(at: CACurrentMediaTime()) {
            // 過場只在沒錄影、沒按住比對時畫，而且只進預覽，上面錄影那段完全沒看過場。
            image = transitionImage(pixelBuffer, size: size, target: target, settings: now,
                                    filtering: filtering, transition: transition, progress: progress)
        } else {
            image = previewImage(pixelBuffer, size: size, target: target, settings: now,
                                 filtering: filtering && !now.bypassed)
        }
        // 預覽一律是鏡像（和原生預覽一樣）。輸出已經鏡像就不用再翻。
        renderer.submit(image, mirrored: !now.mirrored)
    }

    /// 沒在錄影時的預覽：先縮小再套濾鏡，4K 和小窗都不用算滿整張。
    private func previewImage(_ pixelBuffer: CVPixelBuffer, size: CGSize, target: CGSize,
                              settings: Settings, filtering: Bool) -> CIImage {
        let source = CameraGPU.image(pixelBuffer)
        guard filtering else { return source }
        return filtered(shrunkForPreview(source, size: size, target: target), settings: settings, forPreview: true)
    }

    /// 縮到預覽框的大小，短邊再以 previewMaxShortSide 為上限。差不多大就不縮，省一道取樣。
    /// 長寬用同一個倍率縮、原點留在 (0, 0)，比例不變，MetalPreviewRenderer.fit 放大回框裡的位置和裁切跟沒縮時一樣。
    private func shrunkForPreview(_ source: CIImage, size: CGSize, target: CGSize) -> CIImage {
        let shortSide: CGFloat = min(size.width, size.height)
        let targetShort: CGFloat = min(min(target.width, target.height), Self.previewMaxShortSide)
        guard shortSide > 0 else { return source }
        let wanted: CGFloat = min(1, max(0.2, targetShort / shortSide))
        let factor: CGFloat = wanted > 0.9 ? 1 : wanted
        guard factor < 1 else { return source }
        // 四捨五入：1080 × (720 / 1080) 算出 719.9999… 時不會少掉一整排。多出的不到一像素是 clampedToExtent 延伸的邊。
        let extent = CGRect(x: 0, y: 0, width: (size.width * factor).rounded(),
                            height: (size.height * factor).rounded())
        return source
            .clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            .cropped(to: extent)
    }

    /// 過場中的預覽：同一張縮小過的影格，舊參數、新參數各套一次，再用遮罩換過去。
    /// filtering：新設定要不要處理（和一般預覽同一個判斷）。舊的沒開優化或沒事做就是原圖。
    private func transitionImage(_ pixelBuffer: CVPixelBuffer, size: CGSize, target: CGSize, settings: Settings,
                                 filtering: Bool, transition: PreviewTransition, progress: CGFloat) -> CIImage {
        // 兩邊都在預覽大小上算，4K 也只多算一張小圖。
        let source: CIImage = shrunkForPreview(CameraGPU.image(pixelBuffer), size: size, target: target)
        let after: CIImage = filtering ? filtered(source, settings: settings, forPreview: true) : source
        let fromFiltering: Bool = transition.fromEnabled && !transition.from.needsNoPixelWork
            && LookFilter.hasWork(transition.from, skipHeavy: settings.skipsHeavy,
                                  hasFace: LookFilter.faceCounts(face(in: source.extent.size)))
        let before: CIImage = fromFiltering
            ? filtered(source, look: transition.from, skipHeavy: settings.skipsHeavy, forPreview: true,
                       using: fromFilter)
            : source
        let focus: CGPoint = transitionFocusPoint(for: transition, in: source.extent)
        return LookTransitionMask.compose(before: before, after: after, style: transition.style,
                                          progress: progress, focus: focus)
    }

    /// 從臉擴散的圓心：看得到臉就用臉中心，不然用畫面中間偏上（由上往下 38%）。
    private func transitionFocusPoint(for transition: PreviewTransition, in extent: CGRect) -> CGPoint {
        let unit: CGPoint
        if let saved = transitionFocus, saved.id == transition.id {
            unit = saved.point
        } else {
            var point = CGPoint(x: 0.5, y: 1 - 0.38)
            if faceStrength > 0.5, let rect = smoothedFace {
                // smoothedFace 是原點左上，換成原點左下。
                point = CGPoint(x: min(max(rect.midX, 0), 1), y: min(max(1 - rect.midY, 0), 1))
            }
            unit = point
            transitionFocus = (id: transition.id, point: point)
        }
        return CGPoint(x: extent.minX + unit.x * extent.width, y: extent.minY + unit.y * extent.height)
    }

    /// forPreview 一定要寫明：錄影那條路（render）傳 false，錄出來的畫面才不會被預覽的省電做法影響。
    private func filtered(_ image: CIImage, settings: Settings, forPreview: Bool) -> CIImage {
        filtered(image, look: settings.look, skipHeavy: settings.skipsHeavy, forPreview: forPreview, using: filter)
    }

    /// 半徑類的參數用這張圖實際的短邊換算（scale = 短邊 / 1080）。預覽縮到 720 時 scale 約 0.67，
    /// 銳利半徑跟著變小、柔膚一樣在短邊 540 的小圖上算，放大到螢幕上和錄出來的比例一致，不會變成兩倍強。
    private func filtered(_ image: CIImage, look: LookParams, skipHeavy: Bool, forPreview: Bool,
                          using lookFilter: LookFilter) -> CIImage {
        let extent: CGRect = image.extent
        let scale: CGFloat = min(extent.width, extent.height) / 1080
        return lookFilter.apply(look, to: image, face: face(in: extent.size), scale: scale, skipHeavy: skipHeavy,
                                forPreview: forPreview)
    }

    /// 錄影用：套處理、轉到成品方向、畫進寫檔器的緩衝區。
    private func render(_ pixelBuffer: CVPixelBuffer, ticket: FrameRecorder.Ticket,
                        settings: Settings, filtering: Bool) -> CVPixelBuffer? {
        guard let context = CameraGPU.context else { return nil }
        var made: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, ticket.pool, &made)
        guard status == kCVReturnSuccess, let output = made else { return nil }

        let source = CameraGPU.image(pixelBuffer)
        var image: CIImage = source
        if filtering {
            image = filtered(image, settings: settings, forPreview: false)
        }
        image = Self.turned(image, by: ticket.turn)
        let bounds = CGRect(x: 0, y: 0, width: ticket.width, height: ticket.height)
        image = Self.filled(image, in: bounds)

        // 色彩標籤跟原始影格完全一樣，同一支影片裡處理過和沒處理過的影格才會無縫。
        // 先標再畫：Core Image 靠標籤決定 RGB 轉 YCbCr 用哪個矩陣。
        Self.copyColorTags(from: pixelBuffer, to: output)
        context.render(image, to: output, bounds: bounds, colorSpace: CameraGPU.colorSpace)
        Self.copyColorTags(from: pixelBuffer, to: output)
        return output
    }

    // MARK: - 臉

    /// 位置慢慢跟上、出現和消失慢慢變化，柔膚才不會跳。
    private func updateFace() {
        lock.lock()
        let target: FaceTarget? = faceTarget
        lock.unlock()
        let visible: Bool
        if let target {
            visible = CACurrentMediaTime() - target.seenAt < Self.faceHold
        } else {
            visible = false
        }
        if visible, let target {
            if let current = smoothedFace, faceStrength > 0 {
                smoothedFace = Self.blend(current, target.rect, 0.2)
            } else {
                smoothedFace = target.rect
            }
            faceStrength = min(1, faceStrength + 0.06)
        } else {
            faceStrength = max(0, faceStrength - 0.06)
        }
    }

    private func face(in size: CGSize) -> LookFace? {
        guard let rect = smoothedFace, faceStrength > 0 else { return nil }
        let width: CGFloat = rect.width * size.width
        let height: CGFloat = rect.height * size.height
        // 轉成 Core Image 的座標：原點在左下。
        let x: CGFloat = rect.minX * size.width
        let y: CGFloat = (1 - rect.maxY) * size.height
        return LookFace(rect: CGRect(x: x, y: y, width: width, height: height), strength: faceStrength)
    }

    private static func blend(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t,
               y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t,
               height: a.height + (b.height - a.height) * t)
    }

    // MARK: - 影像工具

    /// 順時針轉 degrees 度，結果的原點在 (0, 0)。
    /// CGImagePropertyOrientation.right 的意思就是「要順時針轉 90 度才會正」。
    static func turned(_ image: CIImage, by degrees: Int) -> CIImage {
        let orientation: CGImagePropertyOrientation
        switch degrees {
        case 90: orientation = .right
        case -90: orientation = .left
        case 180, -180: orientation = .down
        default: return image
        }
        let rotated: CIImage = image.oriented(orientation)
        let origin: CGPoint = rotated.extent.origin
        if origin == CGPoint.zero { return rotated }
        return rotated.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }

    /// 尺寸不一樣時等比例填滿、置中裁掉（正常不會發生，保險用）。
    private static func filled(_ image: CIImage, in bounds: CGRect) -> CIImage {
        let extent: CGRect = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        if abs(extent.width - bounds.width) < 1 && abs(extent.height - bounds.height) < 1 { return image }
        let scale: CGFloat = max(bounds.width / extent.width, bounds.height / extent.height)
        let moveX: CGFloat = (bounds.width - extent.width * scale) / 2 - extent.minX * scale
        let moveY: CGFloat = (bounds.height - extent.height * scale) / 2 - extent.minY * scale
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: moveX, ty: moveY)
        return image.transformed(by: transform).cropped(to: bounds)
    }

    /// 原始影格沒有標就標成 709。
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
}

// MARK: - 影格回呼

extension FramePipeline: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        #if targetEnvironment(simulator)
        if Self.simulatorTurn != 0, let upright = simulatorUpright(sampleBuffer) {
            handle(upright)
            return
        }
        #endif
        handle(sampleBuffer)
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didDrop sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        lock.lock()
        counts.late += 1
        lock.unlock()
        notePace(late: true)
    }
}

#if targetEnvironment(simulator)
// MARK: - 模擬器的相機（測試用）

extension FramePipeline {
    /// 測試用（只在模擬器版）：limrun 的假相機固定給 1920×1080 橫的影格，連線的 videoRotationAngle 設了讀回來還是 0，
    /// 預覽和錄影都是橫的。UserDefaults 的 debugCameraTurn 寫 90、-90 或 180（順時針幾度），就先把每張影格轉正，
    /// 後面的預覽、錄影、分析都當成相機給的是直式影格（跟真機一樣）。只看 App 開的時候的值。
    static let simulatorTurn: Int = {
        let value = UserDefaults.standard.integer(forKey: "debugCameraTurn")
        return [90, -90, 180].contains(value) ? value : 0
    }()

    /// 轉好的影格放這裡借。只在 videoQueue 用。
    private static var simulatorPool: CVPixelBufferPool?
    private static var simulatorPoolWidth = 0
    private static var simulatorPoolHeight = 0

    /// 把影格轉正，包回 CMSampleBuffer，時間照舊。本來就是直的、或做不出來，回 nil（照原本的影格處理）。
    fileprivate func simulatorUpright(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer), let context = CameraGPU.context else { return nil }
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let turn = Self.simulatorTurn
        guard width > height || turn == 180 else { return nil }
        let sideways = abs(turn) == 90
        let outWidth = sideways ? height : width
        let outHeight = sideways ? width : height
        guard let pool = Self.uprightPool(width: outWidth, height: outHeight) else { return nil }
        var made: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made) == kCVReturnSuccess,
              let output = made else { return nil }
        let image = Self.turned(CameraGPU.image(source), by: turn)
        Self.copyColorTags(from: source, to: output)
        context.render(image, to: output, bounds: CGRect(x: 0, y: 0, width: outWidth, height: outHeight),
                       colorSpace: CameraGPU.colorSpace)
        var described: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: output,
                                                           formatDescriptionOut: &described) == noErr,
              let format = described else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        var wrapped: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: output,
                                                       formatDescription: format, sampleTiming: &timing,
                                                       sampleBufferOut: &wrapped) == noErr else { return nil }
        return wrapped
    }

    private static func uprightPool(width: Int, height: Int) -> CVPixelBufferPool? {
        if let pool = simulatorPool, simulatorPoolWidth == width, simulatorPoolHeight == height { return pool }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: NSNumber(value: width),
            kCVPixelBufferHeightKey as String: NSNumber(value: height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: NSNumber(value: true)
        ]
        var made: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &made)
        simulatorPool = made
        simulatorPoolWidth = width
        simulatorPoolHeight = height
        return made
    }
}
#endif
