import AVFoundation
import CoreGraphics

/// 找人臉大概在畫面哪裡：從剪好的影片平均取幾格，用 Vision 量，取中間值。推近的中心、大標題避開臉用。
enum FaceFinder {
    static let samples = 7

    /// 找不到臉（模擬器、背對鏡頭）回 nil，推近就用預設的中心。
    static func find(_ project: CaptionProject) async -> CGRect? {
        let video = CaptionBridge.makeEditedVideo(project)
        guard (try? await video.prepare()) != nil,
              let generator = try? video.frameGenerator(resolution: .hd1080, maximumSize: CGSize(width: 480, height: 480))
        else { return nil }
        let length: Double = video.duration
        guard length > 0 else { return nil }
        var faces: [CGRect] = []
        for index in 0..<samples {
            if Task.isCancelled { return nil }
            let time: Double = length * (Double(index) + 0.5) / Double(samples)
            guard let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image,
                  let face = CoverMaker.measure(image, time: time).face else { continue }
            faces.append(face)
        }
        return middle(faces)
    }

    /// 每個數字各取中位數，一兩格認錯不會拉歪。
    static func middle(_ faces: [CGRect]) -> CGRect? {
        guard !faces.isEmpty else { return nil }
        func median(_ pick: (CGRect) -> CGFloat) -> CGFloat {
            let list = faces.map(pick).sorted()
            return list[list.count / 2]
        }
        return CGRect(x: median(\.minX), y: median(\.minY), width: median(\.width), height: median(\.height))
    }
}
