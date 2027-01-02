import AVFoundation
import UIKit
import Vision

/// 一張封面候選。
struct CoverCandidate: Identifiable {
    let id = UUID()
    /// 成品的第幾秒。
    let time: Double
    /// 給畫面看的小張（長邊 720 以內）。
    let image: UIImage
    let hasFace: Bool
    /// 最大那張臉（0…1、原點左上），標題要避開。沒臉是 nil。
    let face: CGRect?
}

/// 做封面要的東西：從哪裡取畫面、多長、接縫在哪、封面多大、預設標題。
struct CoverSource {
    /// 取原大小的畫面（存檔用）。
    let full: AVAssetImageGenerator
    /// 取小張的畫面（挑選、給畫面看）。
    let small: AVAssetImageGenerator
    let duration: Double
    /// 接縫（成品時間），前後不取樣。
    let seams: [Double]
    /// 封面圖的大小，和成品影片一樣。
    let size: CGSize
    let title: String
    /// 標題的款式、顏色、字型，照這支影片的字幕樣式。
    let style: CaptionStyle
    /// 帶剪法的那支影片。取畫面時要它活著。
    let video: CaptionVideo?
}

/// 自動挑封面：從成品（剪好的那支，不含燒上去的字幕）平均取樣，用 Vision 量臉、眼睛、拍攝品質，
/// 照 CoverPick 打分挑三張；存檔時取原大小的那一格、疊上標題，存成和影片同尺寸的 JPEG。影片檔不動。
enum CoverMaker {
    /// 取樣幾格。
    static let samples = 24

    /// 有字幕專案就照專案的片段和剪法接（和匯出同一條時間軸，但不疊字幕）；沒有就用原片。
    /// size 照成品檔的實際大小（讀不到才照解析度算）。
    static func source(projectID: UUID?, original: URL, output: URL?, script: String) async throws -> CoverSource {
        let productSize: CGSize? = await uprightSize(of: output ?? original)
        if let projectID, var project = try? await CaptionStore.shared.open(projectID) {
            if project.duration <= 0, let measured = try? await CaptionBridge.timeline(project) {
                project.duration = measured.total
            }
            let video = CaptionBridge.makeEditedVideo(project)
            try await video.prepare()
            let shortSide: CGFloat = productSize.map { min($0.width, $0.height) } ?? 1080
            let resolution: CaptionResolution = shortSide > 1100 ? .uhd4K : .hd1080
            let full = try video.frameGenerator(resolution: resolution)
            let small = try video.frameGenerator(resolution: resolution, maximumSize: CGSize(width: 720, height: 720))
            let size: CGSize = try productSize ?? video.pixelSize(resolution)
            let timeline: EditTimeline = video.timeline ?? EditTimeline(duration: video.duration)
            let captions: [String] = project.lines
                .filter { !$0.isHidden && $0.status != .missing }
                .sorted { $0.start < $1.start }
                .map(\.text)
            let title = CoverPick.defaultTitle(script: script.isEmpty ? project.script : script, captions: captions)
            // 選了別的字型：先跟系統要到，預覽和存檔才是同一個字型。要不到就用黑體。
            await CaptionFontStore.shared.load(project.style.font, timeout: 15)
            return CoverSource(full: full, small: small, duration: video.duration,
                               seams: CoverPick.seams(timeline: timeline, clipStarts: video.offsets),
                               size: size, title: title, style: project.style, video: video)
        }
        let asset = AVURLAsset(url: original)
        let length: CMTime = try await asset.load(.duration)
        guard length.isNumeric, length.seconds > 0 else { throw CaptionVideoError.noVideo }
        func generator(_ maximum: CGSize) -> AVAssetImageGenerator {
            let made = AVAssetImageGenerator(asset: asset)
            made.appliesPreferredTrackTransform = true
            made.maximumSize = maximum
            made.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
            made.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
            return made
        }
        return CoverSource(full: generator(.zero), small: generator(CGSize(width: 720, height: 720)),
                           duration: length.seconds, seams: [], size: productSize ?? CGSize(width: 1080, height: 1920),
                           title: CoverPick.defaultTitle(script: script, captions: []), style: CaptionStyle(), video: nil)
    }

    /// 挑 count 張。取不到畫面的格跳過；一格都取不到回空的。
    static func candidates(from source: CoverSource, count: Int = 3) async -> [CoverCandidate] {
        let times: [Double] = CoverPick.sampleTimes(duration: source.duration, avoiding: source.seams, count: samples)
        var frames: [CoverPick.Frame] = []
        var images: [Double: CGImage] = [:]
        for time in times {
            if Task.isCancelled { return [] }
            guard let image = try? await source.small.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            else { continue }
            frames.append(measure(image, time: time))
            images[time] = image
        }
        return CoverPick.choose(frames, count: count, duration: source.duration).compactMap { frame in
            images[frame.time].map { CoverCandidate(time: frame.time, image: UIImage(cgImage: $0),
                                                    hasFace: CoverPick.hasFace(frame),
                                                    face: CoverPick.hasFace(frame) ? frame.face : nil) }
        }
    }

    /// 存檔用的封面：time 那一格原大小、疊上標題（title 是 nil 或空的就不疊），JPEG。
    static func make(from source: CoverSource, at time: Double, title: String?, face: CGRect?) async throws -> Data {
        let frame: CGImage = try await source.full.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        guard let data = render(frame: frame, title: title, style: source.style, size: source.size, face: face) else {
            throw CaptionVideoError.cannotDraw
        }
        return data
    }

    /// 畫面等比例填滿 size（多的裁掉），標題用 CaptionRenderer.cover 畫（和畫面上預覽同一批像素）。
    static func render(frame: CGImage, title: String?, style: CaptionStyle, size: CGSize,
                       face: CGRect? = nil) -> Data? {
        guard size.width >= 16, size.height >= 16, frame.width > 0, frame.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let scale: CGFloat = max(size.width / CGFloat(frame.width), size.height / CGFloat(frame.height))
            let drawn = CGSize(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
            UIImage(cgImage: frame).draw(in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                                    width: drawn.width, height: drawn.height))
            if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let titled = CaptionRenderer.cover(text: title, style: style, canvas: size, avoiding: face) {
                UIImage(cgImage: titled.image).draw(in: titled.frame)
            }
        }
        return picture.jpegData(compressionQuality: 0.92)
    }

    // MARK: - 量

    /// 一格的清晰度、亮度，和最大那張臉的位置、眼睛、拍攝品質。Vision 失敗（例如模擬器）就當沒臉。
    static func measure(_ image: CGImage, time: Double) -> CoverPick.Frame {
        let gray = grayPixels(image, width: 160)
        var frame = CoverPick.Frame(time: time, face: nil, quality: nil, eyes: nil,
                                    sharpness: CoverPick.sharpness(gray: gray.pixels, width: gray.width,
                                                                   height: gray.height),
                                    brightness: CoverPick.brightness(gray: gray.pixels))
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let landmarks = VNDetectFaceLandmarksRequest()
        guard (try? handler.perform([landmarks])) != nil,
              let biggest = (landmarks.results ?? []).max(by: { area($0) < area($1) }) else { return frame }
        let box: CGRect = biggest.boundingBox
        // Vision 的原點在左下。
        frame.face = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        let size = CGSize(width: image.width, height: image.height)
        frame.eyes = CoverPick.eyes(left: biggest.landmarks?.leftEye?.pointsInImage(imageSize: size),
                                    right: biggest.landmarks?.rightEye?.pointsInImage(imageSize: size))
        let quality = VNDetectFaceCaptureQualityRequest()
        quality.inputFaceObservations = [biggest]
        if (try? handler.perform([quality])) != nil, let value = quality.results?.first?.faceCaptureQuality {
            frame.quality = Double(value)
        }
        return frame
    }

    private static func area(_ face: VNFaceObservation) -> CGFloat {
        face.boundingBox.width * face.boundingBox.height
    }

    /// 縮成 width 寬的灰階圖。
    private static func grayPixels(_ image: CGImage, width: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        let height: Int = max(3, Int((Double(image.height) * Double(width) / Double(max(1, image.width))).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (pixels, width, height)
    }

    /// 影片轉正之後的大小。讀不到回 nil。
    private static func uprightSize(of url: URL) async -> CGSize? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let turned: CGRect = CGRect(origin: .zero, size: natural).applying(transform)
        let size = CGSize(width: abs(turned.width).rounded(), height: abs(turned.height).rounded())
        return size.width >= 16 && size.height >= 16 ? size : nil
    }
}

/// 做封面頁背後的事：挑候選、改標題、存到照片。
@MainActor
final class CoverModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    enum Saving: Equatable {
        case idle
        case saving
        case saved
        case denied
        case failed(String)
    }

    struct Request {
        /// 有加工時的字幕專案；沒有加工（成品就是原片）是 nil。
        let projectID: UUID?
        let original: URL
        /// 成品檔，拿來讀封面要多大。
        let output: URL?
        let script: String
        /// 後製成品的封面要算額度，帶那個專案；沒加工的原片做封面是 nil，不扣、不擋。
        var passProject: CaptionProject?
    }

    let request: Request
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var candidates: [CoverCandidate] = []
    @Published var selected = 0 { didSet { edited() } }
    @Published var title = "" { didSet { edited() } }
    @Published var showsTitle = true { didSet { edited() } }
    @Published private(set) var saving: Saving = .idle
    private(set) var source: CoverSource?
    var log: (String) -> Void = { _ in }
    private var started = false

    init(request: Request) {
        self.request = request
    }

    /// 封面的大小（畫布），還沒準備好先當 1080×1920。
    var canvas: CGSize { source?.size ?? CGSize(width: 1080, height: 1920) }
    var style: CaptionStyle { source?.style ?? CaptionStyle() }

    /// 會疊上去的標題。不要字、或是空的是 nil。
    var titleText: String? {
        guard showsTitle else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func start() {
        guard !started else { return }
        started = true
        Task { await load() }
    }

    private func load() async {
        do {
            let made = try await CoverMaker.source(projectID: request.projectID, original: request.original,
                                                   output: request.output, script: request.script)
            source = made
            title = made.title
            let found = await CoverMaker.candidates(from: made)
            guard !found.isEmpty else {
                phase = .failed(L("影片讀不到畫面"))
                return
            }
            candidates = found
            selected = 0
            saving = .idle
            phase = .ready
            let times = found.map { String(format: "%.1f", $0.time) }.joined(separator: "、")
            log("做封面：挑了 \(times) 秒" + (found.contains(where: \.hasFace) ? "（有臉）" : "（沒找到臉，照清晰度挑）"))
        } catch {
            phase = .failed(L("影片讀不到畫面：\(error.localizedDescription)"))
            log("做封面失敗：\(error.localizedDescription)")
        }
    }

    /// 改了字或換了一張，「存好了」就不算數了。
    private func edited() {
        if saving == .saved || saving == .denied { saving = .idle }
        if case .failed = saving { saving = .idle }
    }

    func save() {
        guard let source, candidates.indices.contains(selected), saving != .saving else { return }
        // 走到這一頁的成品都已經帶出去過（記過一支），照理不會被擋；中間退款之類的才會。
        if let project = request.passProject, !PurchaseStore.shared.allows(project, script: "") {
            saving = .failed(PassText.usedUp)
            return
        }
        saving = .saving
        let time: Double = candidates[selected].time
        let face: CGRect? = candidates[selected].face
        let text: String? = titleText
        Task {
            do {
                let data = try await CoverMaker.make(from: source, at: time, title: text, face: face)
                PhotoSaver.save(imageData: data) { [weak self] result in
                    MainActor.assumeIsolated {
                        self?.saved(result)
                    }
                }
            } catch {
                saving = .failed(L("封面做不出來：\(error.localizedDescription)"))
            }
        }
    }

    private func saved(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            saving = .saved
            if let project = request.passProject { PurchaseStore.shared.count(project) }
            log("封面存到照片了")
        case .failure(let error):
            if let known = error as? PhotoSaveError, case .denied = known {
                saving = .denied
            } else {
                saving = .failed(error.localizedDescription)
            }
            log("封面沒存進照片：\(error.localizedDescription)")
        }
    }
}
