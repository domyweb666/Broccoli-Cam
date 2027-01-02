import AVFoundation
import SwiftUI

/// 樣式頁開著時蓋在影片上的那一層。跟著播放時間換句子，自己不碰播放器。
struct CaptionPlacementLayer: View {
    @ObservedObject var model: CaptionEditorModel
    @ObservedObject var clock: CaptionClock
    /// 平常：什麼都不畫，手指開始拖或縮放才出現。
    var isQuiet = false
    var onAdjusting: (Bool) -> Void = { _ in }

    var body: some View {
        let caption = model.caption(near: clock.time)
        return CaptionPlacementView(
            canvas: canvas,
            text: caption?.text,
            emphasis: caption?.emphasis,
            style: model.project.style,
            isQuiet: isQuiet,
            onAdjusting: onAdjusting,
            onChange: { model.setStyle($0) },
            onTap: { model.togglePlay() }
        )
    }

    /// 影片還沒載入好時先用 1080 的標準比例，載入好就換成真的大小。
    private var canvas: CGSize {
        if model.canvasSize.width > 0, model.canvasSize.height > 0 { return model.canvasSize }
        return model.project.isLandscape ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920)
    }
}

/// 字幕可以直接拖、雙指縮放的預覽。
///
/// 字是 CaptionRenderer.preview 畫的，和燒錄同一套排版、同一批像素；這裡只照「畫面寬 ÷ 畫布寬」縮放，
/// 所以在這裡看到的位置和大小，就是燒出來的位置和大小。拖的時候先改自己手上的一份，放手才存，
/// 撤銷才不會被每一格塞滿，影片也不用每一格重畫。
struct CaptionPlacementView: View {
    let canvas: CGSize
    let text: String?
    /// 這句要放大的詞，沒有是 nil。
    var emphasis: String?
    let style: CaptionStyle
    var isQuiet = false
    var onAdjusting: (Bool) -> Void = { _ in }
    let onChange: (CaptionStyle) -> Void
    let onTap: () -> Void

    /// 手指還沒放開時的樣式。
    @State private var draft: CaptionStyle?
    /// 開始拖時字幕塊的中心（畫布比例）。
    @State private var dragStart: CGPoint?
    /// 開始縮放時的字級。
    @State private var pinchStart: Double?
    /// 吸在水平中線上。
    @State private var snapped = false

    /// 靠中線這麼近（點）就吸過去。
    private static let snapDistance: CGFloat = 10

    private var shown: CaptionStyle { draft ?? style }
    private var portrait: Bool { canvas.height >= canvas.width }
    private var isAdjusting: Bool { dragStart != nil || pinchStart != nil }
    private var isShown: Bool { !isQuiet || isAdjusting }

    var body: some View {
        GeometryReader { geo in
            let fit: CGRect = AVMakeRect(aspectRatio: canvas, insideRect: CGRect(origin: .zero, size: geo.size))
            let ratio: CGFloat = fit.width / max(1, canvas.width)
            // 平常不畫，播放時才不用每一格都排一次字。
            let preview: CaptionPreview? = isShown ? makePreview() : nil
            ZStack(alignment: .topLeading) {
                if portrait, isShown {
                    CaptionSafeZoneShade(fit: fit, strong: isAdjusting)
                }
                if snapped {
                    Rectangle()
                        .fill(Theme.accent)
                        .frame(width: 1.5, height: fit.height)
                        .position(x: fit.midX, y: fit.midY)
                }
                if let preview, isShown {
                    caption(preview, fit: fit, ratio: ratio)
                    if portrait, CaptionSafeZone.covers(preview.block, canvas: canvas) {
                        warning(fit: fit, captionLow: preview.block.midY > canvas.height / 2)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            // 拖要排在點前面：點擊容許手指動一小段，排在前面的話短短一拖會被當成點一下，變成播放、字幕沒動。
            .highPriorityGesture(drag(preview: preview, fit: fit).simultaneously(with: pinch))
            .onChange(of: isAdjusting) { _, now in onAdjusting(now) }
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(isQuiet)
            .accessibilityLabel("字幕位置")
            .accessibilityValue(accessibilityPlace)
            .accessibilityHint("拖曳移動，雙指縮放。上下滑動調整高度。")
            .accessibilityAdjustableAction { direction in
                nudge(preview: preview, up: direction == .increment)
            }
        }
        .sensoryFeedback(.alignment, trigger: snapped) { _, now in now }
    }

    private func makePreview() -> CaptionPreview? {
        text.flatMap { CaptionRenderer.preview(text: $0, emphasis: emphasis, style: shown, canvas: canvas) }
    }

    // MARK: - 畫

    private func caption(_ preview: CaptionPreview, fit: CGRect, ratio: CGFloat) -> some View {
        let block: CGRect = preview.block
        let boxWidth: CGFloat = preview.boxWidth * ratio
        let boxHeight: CGFloat = block.height * ratio + 12
        // 字幕框以字的中心為準；字被擋在畫面邊上時，框也收進畫面裡，不畫出去。
        let boxCenterX: CGFloat = min(max(fit.minX + block.midX * ratio, fit.minX + boxWidth / 2),
                                      fit.maxX - boxWidth / 2)
        return ZStack(alignment: .topLeading) {
            // 字幕框：一行最寬到這裡，再長就縮小或斷成兩行。虛線只在這裡看得到，不會燒進去。
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.white.opacity(isAdjusting ? 0.8 : 0.45),
                              style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                // 白虛線在黃色、白色的畫面上看不到，墊一層淡黑影。
                .shadow(color: .black.opacity(0.7), radius: 0.5)
                .frame(width: boxWidth, height: boxHeight)
                .position(x: boxCenterX, y: fit.minY + block.midY * ratio)
            Image(decorative: preview.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: preview.frame.width * ratio, height: preview.frame.height * ratio)
                .position(x: fit.minX + preview.frame.midX * ratio, y: fit.minY + preview.frame.midY * ratio)
        }
    }

    /// 字幕跑進平台會蓋住的地方時提醒一句。放在離字幕遠的那一頭，不擋到字。
    private func warning(fit: CGRect, captionLow: Bool) -> some View {
        Text("這裡可能被平台的按鈕或說明文字蓋住")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.black)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.yellow, in: Capsule())
            .frame(maxWidth: fit.width - 12)
            .position(x: fit.midX, y: captionLow ? fit.minY + 18 : fit.maxY - 18)
            .allowsHitTesting(false)
    }

    // MARK: - 手勢

    private func drag(preview: CaptionPreview?, fit: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard let preview = preview ?? makePreview(), fit.width > 0, fit.height > 0 else { return }
                let start: CGPoint = dragStart ?? CGPoint(x: preview.block.midX / canvas.width,
                                                          y: preview.block.midY / canvas.height)
                if dragStart == nil { dragStart = start }
                var x: Double = start.x + value.translation.width / fit.width
                let y: Double = start.y + value.translation.height / fit.height
                // 水平置中最常用，靠近中線就吸住，手會抖也對得準。
                let isSnapped: Bool = abs(x - 0.5) * fit.width < Self.snapDistance
                if isSnapped { x = 0.5 }
                if isSnapped != snapped { snapped = isSnapped }
                var next: CaptionStyle = draft ?? style
                next.spot = CaptionStyle.clampSpot(CaptionStyle.Spot(x: x, y: y))
                draft = next
            }
            .onEnded { _ in
                dragStart = nil
                snapped = false
                finish()
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start: Double = pinchStart ?? shown.scale
                if pinchStart == nil { pinchStart = start }
                var next: CaptionStyle = draft ?? style
                // 取到小數兩位，和滑桿一樣。
                next.scale = CaptionStyle.clampScale((start * value.magnification * 100).rounded() / 100)
                draft = next
            }
            .onEnded { _ in
                pinchStart = nil
                finish()
            }
    }

    /// 手指都放開了才存。拖和縮放同時做時，先放開的那個也存一次，另一個接著改存好的那份。
    private func finish() {
        guard let next = draft else { return }
        draft = nil
        if next != style { onChange(next) }
    }

    /// 旁白上下滑：一次移動畫面高度的 5%。
    private func nudge(preview: CaptionPreview?, up: Bool) {
        guard let preview else { return }
        var next = style
        let x: Double = preview.block.midX / canvas.width
        let y: Double = preview.block.midY / canvas.height + (up ? -0.05 : 0.05)
        next.spot = CaptionStyle.clampSpot(CaptionStyle.Spot(x: x, y: y))
        onChange(next)
    }

    private var accessibilityPlace: String {
        let percent = Int((shown.scale * 100).rounded())
        guard let spot = shown.spot else { return L("\(shown.position.label)，字級 \(percent)%") }
        let height = Int((spot.y * 100).rounded())
        return L("距離上緣 \(height)%，字級 \(percent)%")
    }
}

// MARK: - 安全區

/// 直式短影音平台（IG Reels、TikTok、YouTube Shorts）會蓋住畫面的地方，用畫面比例表示。
/// 數字是看三家平台的介面估的，不是官方規格，三家也各不相同，取大概涵蓋三家的範圍：
/// - 上面約 8%：「追蹤中／為你推薦」分頁、返回鍵
/// - 下面約 20%：帳號名稱、說明文字、音樂
/// - 右邊約 15%、高度 45%～80%：愛心、留言、分享、收藏那一排按鈕
/// 橫式影片沒有這種疊在畫面上的按鈕，不畫。
enum CaptionSafeZone {
    static let zones: [CGRect] = [
        CGRect(x: 0, y: 0, width: 1, height: 0.08),
        CGRect(x: 0, y: 0.80, width: 1, height: 0.20),
        CGRect(x: 0.85, y: 0.45, width: 0.15, height: 0.35)
    ]

    /// 字幕塊（畫布像素）有沒有碰到任何一塊。
    static func covers(_ block: CGRect, canvas: CGSize) -> Bool {
        guard canvas.width > 0, canvas.height > 0 else { return false }
        let unit = CGRect(x: block.minX / canvas.width, y: block.minY / canvas.height,
                          width: block.width / canvas.width, height: block.height / canvas.height)
        return zones.contains { $0.intersects(unit) }
    }
}

/// 安全區的淡色提示。平常很淡，拖或縮放時深一點。
private struct CaptionSafeZoneShade: View {
    let fit: CGRect
    let strong: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(CaptionSafeZone.zones.enumerated()), id: \.offset) { _, zone in
                Rectangle()
                    .fill(Color.red.opacity(strong ? 0.22 : 0.08))
                    .frame(width: zone.width * fit.width, height: zone.height * fit.height)
                    .position(x: fit.minX + zone.midX * fit.width, y: fit.minY + zone.midY * fit.height)
            }
        }
        .allowsHitTesting(false)
    }
}
