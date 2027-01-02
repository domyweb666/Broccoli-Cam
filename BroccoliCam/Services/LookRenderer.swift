import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// 把配圖、人名條畫成可以疊到影格上的圖（CaptionBitmap）。開場大標題跟封面標題同一套，在 CaptionRenderer.opener。
/// 每一格都會要一次，畫好的留著。任何執行緒都能叫。
enum LookRenderer {
    private static let cache: NSCache<NSString, CaptionBitmap> = {
        let cache = NSCache<NSString, CaptionBitmap>()
        cache.countLimit = 12
        cache.totalCostLimit = 160 * 1024 * 1024
        return cache
    }()

    /// 讀不到圖（檔案不見了）回 nil，那一段就照原本的畫面。
    static func picture(_ picture: LookPlan.Picture, canvas: CGSize) -> CaptionBitmap? {
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        let key = "\(width)x\(height)|\(picture.layout.rawValue)|\(picture.url.path)" as NSString
        if let kept = cache.object(forKey: key) { return kept }
        guard width >= 16, height >= 16, let image = load(picture.url, longest: max(width, height)) else { return nil }
        let made: CaptionBitmap?
        switch picture.layout {
        case .full: made = full(image, width: width, height: height)
        case .card: made = card(image, width: width, height: height)
        }
        if let made { cache.setObject(made, forKey: key, cost: made.byteCount) }
        return made
    }

    private static func load(_ url: URL, longest: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// 整張看得到；比例跟畫面不一樣時，後面墊一層糊掉、壓暗的同一張。
    private static func full(_ image: CGImage, width: Int, height: Int) -> CaptionBitmap? {
        let canvas = CGRect(x: 0, y: 0, width: width - width % 2, height: height - height % 2)
        return bitmap(canvas, width: width, height: height) { context in
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(canvas)
            if let tiny = shrunk(image, longest: 24) {
                context.interpolationQuality = .high
                context.draw(tiny, in: placed(image, in: canvas, fills: true))
                context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
                context.fill(canvas)
            }
            context.interpolationQuality = .high
            context.draw(image, in: placed(image, in: canvas, fills: false))
        }
    }

    /// 小卡的範圍（原點左上）：直式放上面中間，橫式放右邊。
    static func cardFrame(aspect: CGFloat, canvas: CGSize) -> CGRect {
        let isPortrait: Bool = canvas.height >= canvas.width
        let area = isPortrait
            ? CGRect(x: canvas.width * 0.08, y: canvas.height * 0.10, width: canvas.width * 0.84, height: canvas.height * 0.30)
            : CGRect(x: canvas.width * 0.55, y: canvas.height * 0.10, width: canvas.width * 0.40, height: canvas.height * 0.62)
        var size = CGSize(width: area.width, height: area.width / max(0.01, aspect))
        if size.height > area.height { size = CGSize(width: area.height * aspect, height: area.height) }
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    private static func card(_ image: CGImage, width: Int, height: Int) -> CaptionBitmap? {
        let canvas = CGSize(width: width, height: height)
        let frame: CGRect = cardFrame(aspect: CGFloat(image.width) / CGFloat(max(1, image.height)), canvas: canvas)
        let unit: CGFloat = min(canvas.width, canvas.height)
        let radius: CGFloat = min(unit * 0.03, min(frame.width, frame.height) / 2)
        return bitmap(frame.insetBy(dx: -unit * 0.03, dy: -unit * 0.03), width: width, height: height) { context in
            let box = CGRect(x: frame.minX, y: canvas.height - frame.maxY, width: frame.width, height: frame.height)
            let path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -unit * 0.006), blur: unit * 0.022,
                              color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
            context.addPath(path)
            context.clip()
            context.interpolationQuality = .high
            context.draw(image, in: box)
        }
    }

    private static func placed(_ image: CGImage, in area: CGRect, fills: Bool) -> CGRect {
        let across: CGFloat = area.width / CGFloat(max(1, image.width))
        let down: CGFloat = area.height / CGFloat(max(1, image.height))
        let scale: CGFloat = fills ? max(across, down) : min(across, down)
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    private static func shrunk(_ image: CGImage, longest: CGFloat) -> CGImage? {
        let scale: CGFloat = longest / CGFloat(max(1, max(image.width, image.height)))
        let width = max(2, Int(CGFloat(image.width) * scale))
        let height = max(2, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    // MARK: - 人名條

    /// 人名條的上緣佔畫面高的比例。預設在字幕下面；字幕被拖到那附近就改放上面。
    static func tagTop(style: CaptionStyle, isPortrait: Bool) -> CGFloat {
        let captionY: Double = style.spot?.y ?? (style.position == .top ? 0.15 : style.position == .middle ? 0.5 : 0.62)
        if isPortrait { return captionY > 0.655 && captionY < 0.85 ? 0.13 : 0.68 }
        return captionY < 0.3 ? 0.72 : 0.08
    }

    /// 左邊一條品牌色，右邊兩行：名字、身分。顏色和字型照字幕樣式。
    static func nameTag(_ tag: NameTag, style: CaptionStyle, canvas: CGSize) -> CaptionBitmap? {
        guard tag.isShown else { return nil }
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        guard width >= 16, height >= 16 else { return nil }
        let name: String = tag.trimmedName
        let role: String = tag.trimmedRole
        let key = "\(width)x\(height)|tag|\(style.drawingKey)|\(name)|\(role)" as NSString
        if let kept = cache.object(forKey: key) { return kept }

        let isPortrait: Bool = height >= width
        let em: CGFloat = CGFloat(width) * (isPortrait ? 0.05 : 0.026)
        let font = (name: CaptionFontStore.shared.usableName(style.font), language: style.font.textLanguage)
        let widest: CGFloat = CGFloat(width) * (isPortrait ? 0.7 : 0.4)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let top = line(name, font: font, size: em, color: white, widest: widest)
        let bottom = role.isEmpty ? nil : line(role, font: font, size: em * 0.66, color: white, widest: widest)
        let pad: CGFloat = em * 0.45
        let bar: CGFloat = em * 0.22
        let blockWidth: CGFloat = bar + pad * 2 + max(top.width, bottom?.width ?? 0)
        let blockHeight: CGFloat = pad * 1.2 + em * 1.1 + (bottom == nil ? 0 : em * 0.95)
        let block = CGRect(x: CGFloat(width) * 0.06, y: CGFloat(height) * tagTop(style: style, isPortrait: isPortrait),
                           width: blockWidth, height: blockHeight)
        let mark: CGColor = ((style.look == .tint ? style.boxColor : nil) ?? style.markColor ?? CaptionStyle.defaultMark).cgColor
        let made = bitmap(block, width: width, height: height) { context in
            let floor: CGFloat = CGFloat(height) - block.maxY
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.62))
            context.fill(CGRect(x: block.minX, y: floor, width: block.width, height: block.height))
            context.setFillColor(mark)
            context.fill(CGRect(x: block.minX, y: floor, width: bar, height: block.height))
            context.textMatrix = .identity
            let left: CGFloat = block.minX + bar + pad
            context.textPosition = CGPoint(x: left, y: floor + block.height - pad * 0.6 - em * 0.92)
            CTLineDraw(top.line, context)
            if let bottom {
                context.textPosition = CGPoint(x: left, y: floor + pad * 0.6 + em * 0.14)
                CTLineDraw(bottom.line, context)
            }
        }
        if let made { cache.setObject(made, forKey: key, cost: made.byteCount) }
        return made
    }

    /// 太長就縮小到放得下。
    private static func line(_ text: String, font: (name: String, language: String), size: CGFloat, color: CGColor,
                             widest: CGFloat) -> (line: CTLine, width: CGFloat) {
        func make(_ size: CGFloat) -> (line: CTLine, width: CGFloat) {
            let attributes: [String: Any] = [
                kCTFontAttributeName as String: CTFontCreateWithName(font.name as CFString, size, nil),
                kCTForegroundColorAttributeName as String: color,
                kCTLanguageAttributeName as String: font.language
            ]
            let made: CTLine = CTLineCreateWithAttributedString(
                CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attributes as CFDictionary))
            return (made, CGFloat(CTLineGetTypographicBounds(made, nil, nil, nil)))
        }
        let first = make(size)
        return first.width > widest ? make(size * widest / first.width) : first
    }

    // MARK: - 共用

    /// 開一張蓋住 area（原點左上）的圖。draw 裡的座標是整張畫布、原點左下。
    private static func bitmap(_ area: CGRect, width: Int, height: Int, draw: (CGContext) -> Void) -> CaptionBitmap? {
        // 影格的顏色兩個像素一組，位置和大小都要偶數。
        let left = max(0, Int((area.minX / 2).rounded(.down)) * 2)
        let upper = max(0, Int((area.minY / 2).rounded(.down)) * 2)
        let right = min(width - width % 2, Int((area.maxX / 2).rounded(.up)) * 2)
        let lower = min(height - height % 2, Int((area.maxY / 2).rounded(.up)) * 2)
        let wide = right - left
        let tall = lower - upper
        guard wide >= 2, tall >= 2 else { return nil }
        var pixels = [UInt8](repeating: 0, count: wide * tall * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: wide, height: tall, bitsPerComponent: 8,
                                          bytesPerRow: wide * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.translateBy(x: -CGFloat(left), y: -CGFloat(height - lower))
            draw(context)
            return true
        }
        guard drawn else { return nil }
        return CaptionBitmap(pixels: pixels, x: left, y: upper, width: wide, height: tall,
                             canvasWidth: width, canvasHeight: height)
    }
}
