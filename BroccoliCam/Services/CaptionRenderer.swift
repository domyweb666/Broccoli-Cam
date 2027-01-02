import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation

/// 把一句字幕畫成圖。校對頁的預覽、樣式頁拖曳時的預覽和燒錄都用同一套排版、同一批像素，看到的就是會燒的。
enum CaptionRenderer {
    /// 已經放在畫布上該在的位置（Core Image 座標，原點左下），直接疊到影格上就好。沒有字就回 nil。
    /// emphasis 是這句要放大的詞（CaptionProject.withEmphasis 挑好的），nil 或空字串是不放大；樣式關掉重點字放大也不放大。
    static func image(text: String, emphasis: String? = nil, style: CaptionStyle, canvas: CGSize) -> CIImage? {
        bitmap(text: text, emphasis: emphasis, style: style, canvas: canvas)?.image
    }

    /// 同一句字每一格都會要一次，畫好的留著。任何執行緒都能叫。
    static func bitmap(text: String, emphasis: String? = nil, style: CaptionStyle, canvas: CGSize) -> CaptionBitmap? {
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        guard width >= 16, height >= 16 else { return nil }
        let mark: String? = activeEmphasis(emphasis, style: style)
        let key = "\(width)x\(height)|\(style.drawingKey)|\(mark ?? "")|\(text)" as NSString
        if let kept = cache.object(forKey: key) { return kept }
        guard let painted = paint(text: text, emphasis: mark, style: style, width: width, height: height) else {
            return nil
        }
        let made = CaptionBitmap(pixels: painted.pixels, x: painted.left, y: painted.upper,
                                 width: painted.width, height: painted.height,
                                 canvasWidth: width, canvasHeight: height)
        cache.setObject(made, forKey: key, cost: made.byteCount)
        return made
    }

    /// 樣式頁拖字幕時給畫面看的。和 bitmap 是同一次排版、同一批像素，只是不做疊到影格用的換算，
    /// 拖一下就畫一張也跟得上。位置是畫布座標（原點左上），畫面照比例縮放就和燒出來的一樣。
    static func preview(text: String, emphasis: String? = nil, style: CaptionStyle, canvas: CGSize) -> CaptionPreview? {
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        guard width >= 16, height >= 16 else { return nil }
        let mark: String? = activeEmphasis(emphasis, style: style)
        let key = "\(width)x\(height)|\(style.drawingKey)|\(mark ?? "")|\(text)" as NSString
        if let kept = previewCache.object(forKey: key) { return kept }
        guard let painted = paint(text: text, emphasis: mark, style: style, width: width, height: height),
              let made = previewed(painted) else { return nil }
        previewCache.setObject(made, forKey: key)
        return made
    }

    /// 封面標題：和字幕同一套字型、顏色、描邊、底框（照字幕樣式），字比字幕大很多，最多兩行。
    /// 放在 IG 個人頁裁成 3:4 之後還看得到的地方，中間偏上（CoverPick.titleBlock）。位置是畫布座標（原點左上）。
    /// face 是這一格的臉（0…1、原點左上），標題會擋到臉就移開。
    static func cover(text: String, style: CaptionStyle, canvas: CGSize, avoiding face: CGRect? = nil)
        -> CaptionPreview? {
        title(text: text, style: style, canvas: canvas, avoiding: face).flatMap(previewed)
    }

    /// 開場大標題：和封面標題同一個樣子，疊到影格上用。
    static func opener(text: String, style: CaptionStyle, canvas: CGSize, avoiding measured: CGRect?) -> CaptionBitmap? {
        // 臉還沒量到、或量不到：直式先當成臉在一般自拍的位置，字才不會蓋在嘴上，量好之後也不會跳很遠。
        let face: CGRect? = measured ?? (canvas.height > canvas.width ? usualFace : nil)
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        let spot: String = face.map { String(format: "%.3f,%.3f,%.3f,%.3f", $0.minX, $0.minY, $0.width, $0.height) } ?? ""
        let key = "\(width)x\(height)|opener|\(style.drawingKey)|\(spot)|\(text)" as NSString
        if let kept = cache.object(forKey: key) { return kept }
        guard let painted = title(text: text, style: style, canvas: canvas, avoiding: face) else { return nil }
        let made = CaptionBitmap(pixels: painted.pixels, x: painted.left, y: painted.upper,
                                 width: painted.width, height: painted.height, canvasWidth: width, canvasHeight: height)
        cache.setObject(made, forKey: key, cost: made.byteCount)
        return made
    }

    /// 直式自拍時臉大概的位置（0…1、原點左上）。
    static let usualFace = CGRect(x: 0.3, y: 0.16, width: 0.4, height: 0.27)

    private static func title(text: String, style: CaptionStyle, canvas: CGSize, avoiding face: CGRect?) -> Painted? {
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        guard width >= 16, height >= 16 else { return nil }
        let ink = Ink(style)
        let size = CGSize(width: width, height: height)
        let safe: CGRect = CoverPick.gridSafeRect(canvas: size)
        guard let layout = arrange(text, emphasis: nil, ink: ink, baseSize: safe.width * 0.105,
                                   boxWidth: safe.width * 0.88, place: { block, _ in
                                       CoverPick.titleBlock(size: block, canvas: size, avoiding: face)
                                   }) else { return nil }
        return draw(layout, ink: ink, width: width, height: height)
    }

    private static func previewed(_ painted: Painted) -> CaptionPreview? {
        guard let provider = CGDataProvider(data: Data(painted.pixels) as CFData),
              let image = CGImage(width: painted.width, height: painted.height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: painted.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { return nil }
        return CaptionPreview(
            image: image,
            frame: CGRect(x: painted.left, y: painted.upper, width: painted.width, height: painted.height),
            block: painted.layout.block,
            boxWidth: painted.layout.boxWidth
        )
    }

    /// 樣式開著、有詞才放大。
    private static func activeEmphasis(_ emphasis: String?, style: CaptionStyle) -> String? {
        guard style.emphasize, let emphasis, !emphasis.isEmpty else { return nil }
        return emphasis
    }

    /// NSCache 本身可以跨執行緒。改字時每打一個字就是一張新的，所以要有上限。
    private static let cache: NSCache<NSString, CaptionBitmap> = {
        let cache = NSCache<NSString, CaptionBitmap>()
        cache.countLimit = 60
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    /// 拖的時候每動一下都是新的一張，只留最近的幾張，和燒錄的分開放，才不會把燒錄要用的擠掉。
    private static let previewCache: NSCache<NSString, CaptionPreview> = {
        let cache = NSCache<NSString, CaptionPreview>()
        cache.countLimit = 12
        return cache
    }()

    // MARK: - 尺寸（em 是字級，其他都是字級的倍數）

    /// 這一張用什麼字型、什麼顏色。
    private struct Ink {
        let fontName: String
        /// 缺字借別的字型時，要借哪種語言的字形。
        let language: String
        /// 用單字的語言（英文），重點字要整個單字比。
        let spoken: SpokenLanguage
        let text: CGColor
        let mark: CGColor
        /// 底框的顏色，沒有底框是 nil。
        let box: CGColor?
        /// 描邊的顏色，不描是 nil。
        let stroke: CGColor?
        let hasShadow: Bool
        var isBox: Bool { box != nil }

        init(_ style: CaptionStyle) {
            fontName = CaptionFontStore.shared.usableName(style.font)
            spoken = style.font.language
            language = spoken.textLanguage
            var fill: CaptionColor = .white
            var under: CGColor?
            switch style.look {
            case .outline, .shadow:
                break
            case .yellow:
                fill = CaptionColor(red: 1, green: 0.86, blue: 0.16)
            case .box:
                under = CGColor(red: 0, green: 0, blue: 0, alpha: 0.6)
            case .lightBox:
                fill = CaptionColor(red: 0.1, green: 0.1, blue: 0.1)
                under = CGColor(red: 1, green: 1, blue: 1, alpha: 0.92)
            case .tint:
                let base: CaptionColor = style.boxColor ?? CaptionStyle.defaultTint
                fill = base.readable
                under = base.cgColor
            }
            // 淺色底上用淺綠會看不清楚，換深綠。
            let onLight: Bool = style.look == .lightBox
                || (style.look == .tint && (style.boxColor ?? CaptionStyle.defaultTint).isLight)
            mark = (style.markColor ?? (onLight ? CaptionStyle.defaultDarkMark : CaptionStyle.defaultMark)).cgColor
            let shown: CaptionColor = style.textColor ?? fill
            text = shown.cgColor
            box = under
            hasShadow = style.look == .shadow
            // 深色的字描白邊，淺色的描黑邊。
            stroke = under != nil || hasShadow ? nil : (shown.isLight ? CaptionColor.black : CaptionColor.white).cgColor
        }
    }

    /// 中文字的字框：基線上 0.88、下 0.12。不用字型自己的上下緣，英文、表情符號混進來位置才不會跳。
    private static let ascent: CGFloat = 0.88
    private static let lineStep: CGFloat = 1.3
    /// 描邊向外的寬度。
    private static let outline: CGFloat = 0.075
    private static let boxPadX: CGFloat = 0.4
    private static let boxPadY: CGFloat = 0.26
    private static let boxRadius: CGFloat = 0.28
    /// 圖的四周多留的空間，裝得下描邊和英文下緣。
    private static let margin: CGFloat = 0.4
    /// 一行最多縮到這個倍率，再小就改兩行。
    private static let minimumScale: CGFloat = 0.7
    /// 字幕框最寬到畫面寬的這個比例，兩邊至少留一點，描邊才不會被切掉。
    private static let widestBox: CGFloat = 0.96
    /// 重點字放大幾倍。
    private static let emphasisScale = CGFloat(CaptionEmphasis.scale)

    /// 以畫布寬為準的比例。舊版只有小中大三級（直式 12 字、最大級還放得進安全區），
    /// scale 剛好是那三級時一定給舊版的值；中間照直線內插，超出就沿最近那一段往外延伸。
    private static func fontRatio(_ scale: Double, portrait: Bool) -> CGFloat {
        let knots: [(scale: Double, ratio: Double)] = portrait
            ? [(CaptionStyle.Size.small.scale, 0.046), (CaptionStyle.Size.medium.scale, 0.055),
               (CaptionStyle.Size.large.scale, 0.064)]
            : [(CaptionStyle.Size.small.scale, 0.027), (CaptionStyle.Size.medium.scale, 0.032),
               (CaptionStyle.Size.large.scale, 0.038)]
        if let exact = knots.first(where: { $0.scale == scale }) { return CGFloat(exact.ratio) }
        let low = scale < knots[1].scale ? knots[0] : knots[1]
        let high = scale < knots[1].scale ? knots[1] : knots[2]
        let along: Double = (scale - low.scale) / (high.scale - low.scale)
        return CGFloat(max(0.005, low.ratio + (high.ratio - low.ratio) * along))
    }

    /// 字幕框（一行最寬）佔畫布寬的比例。width = 1 是舊版的寬。
    private static func boxRatio(_ width: Double, portrait: Bool) -> CGFloat {
        let base: CGFloat = portrait ? 0.78 : 0.84
        return min(widestBox, base * CGFloat(width))
    }

    /// 沒拖過時字幕塊的上緣（從畫面最上面往下算）。和舊版一模一樣，舊專案的字才不會跑位。
    private static func blockTop(_ position: CaptionStyle.Position, portrait: Bool,
                                 canvasHeight: CGFloat, blockHeight: CGFloat) -> CGFloat {
        switch position {
        case .top:
            return canvasHeight * (portrait ? 0.14 : 0.08)
        case .middle:
            return (canvasHeight - blockHeight) / 2
        case .bottom:
            return canvasHeight * (portrait ? 0.65 : 0.92) - blockHeight
        }
    }

    // MARK: - 排版

    private struct Row {
        let line: CTLine
        let width: CGFloat
        /// 有放大的字時，這一行比一般行往上多出來、往下多出來的高度。沒有是 0。
        var lift: CGFloat = 0
        var drop: CGFloat = 0
    }

    /// 排好的一句：每一行、字級、字幕塊在畫布上的範圍（原點左上）。
    private struct Layout {
        let rows: [Row]
        let em: CGFloat
        let padY: CGFloat
        /// 每一行的基線離字的上緣多遠（不含 padY）。
        let baselines: [CGFloat]
        let block: CGRect
        let isBox: Bool
        /// 字幕框（一行最寬）有多寬，像素。
        let boxWidth: CGFloat
    }

    private struct Painted {
        let pixels: [UInt8]
        let left: Int
        let upper: Int
        let width: Int
        let height: Int
        let layout: Layout
    }

    private static func layout(text: String, emphasis: String?, style: CaptionStyle,
                               width: Int, height: Int) -> Layout? {
        let canvasWidth = CGFloat(width)
        let canvasHeight = CGFloat(height)
        let portrait: Bool = height >= width
        let baseSize: CGFloat = canvasWidth * fontRatio(style.scale, portrait: portrait)
        let boxWidth: CGFloat = canvasWidth * boxRatio(style.width, portrait: portrait)
        return arrange(text, emphasis: emphasis, ink: Ink(style), baseSize: baseSize,
                       boxWidth: boxWidth) { size, em in
            let blockWidth: CGFloat = size.width
            let blockHeight: CGFloat = size.height
            if let spot = style.spot {
                // 拖過的：中心放在那個比例上，但整塊（連描邊）要留在畫面裡，拖到邊邊會停住。
                // 邊上再留短邊的 1.5%，字貼著畫面邊緣很難讀，平台裁切時也容易被切到。
                let inset: CGFloat = outline * em + min(canvasWidth, canvasHeight) * 0.015
                let centerX: CGFloat = CGFloat(spot.x) * canvasWidth
                let centerY: CGFloat = CGFloat(spot.y) * canvasHeight
                let left: CGFloat = min(max(centerX - blockWidth / 2, inset), canvasWidth - inset - blockWidth)
                let top: CGFloat = min(max(centerY - blockHeight / 2, inset), canvasHeight - inset - blockHeight)
                return CGRect(x: left, y: top, width: blockWidth, height: blockHeight)
            }
            let top: CGFloat = blockTop(style.position, portrait: portrait,
                                        canvasHeight: canvasHeight, blockHeight: blockHeight)
            return CGRect(x: (canvasWidth - blockWidth) / 2, y: top, width: blockWidth, height: blockHeight)
        }
    }

    /// 斷行、縮放、算行高，最後用 place 決定整塊放哪（給整塊的大小和最後的字級，回畫布上的範圍）。
    private static func arrange(_ text: String, emphasis: String?, ink: Ink, baseSize: CGFloat, boxWidth: CGFloat,
                                place: (CGSize, CGFloat) -> CGRect) -> Layout? {
        let texts: [String] = cleaned(text)
        guard !texts.isEmpty else { return nil }
        let isBox: Bool = ink.isBox
        // 底框和描邊也要在字幕框裡。
        let edge: CGFloat = isBox ? boxPadX : outline
        let available: CGFloat = boxWidth - 2 * edge * baseSize
        guard available > 1 else { return nil }
        let fitted = fit(texts, emphasis: emphasis, ink: ink, baseSize: baseSize, available: available)
        guard !fitted.rows.isEmpty else { return nil }

        let em: CGFloat = fitted.size
        let padX: CGFloat = isBox ? boxPadX * em : 0
        let padY: CGFloat = isBox ? boxPadY * em : 0
        let textWidth: CGFloat = fitted.rows.map(\.width).max() ?? 0
        let stack = baselines(of: fitted.rows, em: em)
        let textHeight: CGFloat = stack.height
        guard textWidth > 0 else { return nil }

        let blockWidth: CGFloat = textWidth + 2 * padX
        let blockHeight: CGFloat = textHeight + 2 * padY
        let block: CGRect = place(CGSize(width: blockWidth, height: blockHeight), em)
        return Layout(rows: fitted.rows, em: em, padY: padY, baselines: stack.baselines, block: block,
                      isBox: isBox, boxWidth: boxWidth)
    }

    /// 每一行的基線位置和整塊字的高度。沒有放大的字時和舊版一樣：基線在 0.88、2.18…，高度 1 + (行數 - 1) × 1.3 個字級。
    /// 有放大的字的那一行，上面多留放大多出來的高度，下一行也往下挪，字才不會疊到上下行或超出底框。
    private static func baselines(of rows: [Row], em: CGFloat) -> (baselines: [CGFloat], height: CGFloat) {
        var list: [CGFloat] = []
        for (index, row) in rows.enumerated() {
            if index == 0 {
                list.append(row.lift + ascent * em)
            } else {
                list.append(list[index - 1] + lineStep * em + rows[index - 1].drop + row.lift)
            }
        }
        let height: CGFloat = (list.last ?? 0) + (1 - ascent) * em + (rows.last?.drop ?? 0)
        return (list, height)
    }

    // MARK: - 畫

    private static func paint(text: String, emphasis: String?, style: CaptionStyle, width: Int, height: Int) -> Painted? {
        guard let layout = layout(text: text, emphasis: emphasis, style: style, width: width, height: height) else {
            return nil
        }
        return draw(layout, ink: Ink(style), width: width, height: height)
    }

    private static func draw(_ layout: Layout, ink: Ink, width: Int, height: Int) -> Painted? {
        let em: CGFloat = layout.em
        let block: CGRect = layout.block

        // 影格的顏色是兩個像素一組，位置和大小都對齊偶數，直接疊上去才不會有色邊。
        let room: CGFloat = margin * em
        let left: Int = max(0, evenDown(block.minX - room))
        let upper: Int = max(0, evenDown(block.minY - room))
        let right: Int = min(width - width % 2, evenUp(block.maxX + room))
        let lower: Int = min(height - height % 2, evenUp(block.maxY + room))
        let imageWidth: Int = right - left
        let imageHeight: Int = lower - upper
        guard imageWidth >= 2, imageHeight >= 2 else { return nil }

        let rowBytes: Int = imageWidth * 4
        var pixels = [UInt8](repeating: 0, count: rowBytes * imageHeight)
        let drawn: Bool = pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: imageWidth, height: imageHeight,
                                          bitsPerComponent: 8, bytesPerRow: rowBytes,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            // 畫布座標（原點左上）換成這張圖的座標（原點左下）。
            let bottomUp: CGFloat = CGFloat(imageHeight) + CGFloat(upper)
            if let color = ink.box {
                let rect = CGRect(x: block.minX - CGFloat(left), y: bottomUp - block.maxY,
                                  width: block.width, height: block.height)
                drawBox(rect, radius: boxRadius * em, color: color, in: context)
            }
            for (index, row) in layout.rows.enumerated() {
                let baseline: CGFloat = block.minY + layout.padY + layout.baselines[index]
                // 每一行對齊字幕塊的中線。沒拖過時字幕塊在正中間，和舊版一樣。
                let origin = CGPoint(x: block.midX - row.width / 2 - CGFloat(left), y: bottomUp - baseline)
                if let stroke = ink.stroke {
                    strokeOutline(of: row.line, at: origin, width: outline * em * 2, color: stroke, in: context)
                }
                if ink.hasShadow {
                    context.setShadow(offset: CGSize(width: 0, height: -0.04 * em), blur: 0.22 * em,
                                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.9))
                }
                fill(row.line, at: origin, color: ink.text, perRun: row.lift > 0, in: context)
            }
            return true
        }
        guard drawn else { return nil }
        return Painted(pixels: pixels, left: left, upper: upper, width: imageWidth, height: imageHeight,
                       layout: layout)
    }

    private static func evenDown(_ value: CGFloat) -> Int {
        Int((value / 2).rounded(.down)) * 2
    }

    private static func evenUp(_ value: CGFloat) -> Int {
        Int((value / 2).rounded(.up)) * 2
    }

    private static func drawBox(_ rect: CGRect, radius: CGFloat, color: CGColor, in context: CGContext) {
        let corner: CGFloat = min(radius, rect.width / 2, rect.height / 2)
        context.setFillColor(color)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.fillPath()
    }

    /// 先把整行的外框描完再填字，隔壁字的描邊才不會蓋到前一個字。轉角用圓的，尖角不會裂出去。
    private static func strokeOutline(of line: CTLine, at origin: CGPoint, width: CGFloat, color: CGColor,
                                      in context: CGContext) {
        let path = CGMutablePath()
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else { continue }
            let font = value as! CTFont
            let count: Int = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            for index in 0..<count {
                // 表情符號沒有外框，就不描。
                guard let glyph = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
                let move = CGAffineTransform(translationX: origin.x + positions[index].x,
                                             y: origin.y + positions[index].y)
                path.addPath(glyph, transform: move)
            }
        }
        guard !path.isEmpty else { return }
        context.addPath(path)
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.strokePath()
    }

    /// perRun：這行有放大的字（自己帶顏色）。一段一段畫，每段前面把顏色設回字幕色，
    /// 放大那段的綠色才不會留在畫布上，染到後面的字。
    private static func fill(_ line: CTLine, at origin: CGPoint, color: CGColor, perRun: Bool,
                             in context: CGContext) {
        context.setTextDrawingMode(.fill)
        context.textMatrix = .identity
        context.textPosition = origin
        guard perRun else {
            context.setFillColor(color)
            CTLineDraw(line, context)
            return
        }
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in runs {
            context.setFillColor(color)
            context.textPosition = origin
            CTRunDraw(run, context, CFRange(location: 0, length: 0))
        }
    }

    // MARK: - 斷行

    /// 使用者自己換行就照他的，最多兩行，多的併到第二行。
    private static func cleaned(_ text: String) -> [String] {
        let parts: [String] = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard parts.count > 2 else { return parts }
        return [parts[0], parts.dropFirst().joined(separator: " ")]
    }

    /// 一行放得下就一行；放不下先縮，縮到底還不行才拆成兩行。放大的字一起算進寬度，不會超出字幕框。
    private static func fit(_ texts: [String], emphasis: String?, ink: Ink, baseSize: CGFloat,
                            available: CGFloat) -> (rows: [Row], size: CGFloat) {
        var wanted: [String] = texts
        if texts.count == 1 {
            let whole: Row = row(texts[0], emphasis: emphasis, ink: ink, size: baseSize)
            if whole.width * minimumScale > available + 0.5 {
                wanted = split(texts[0], emphasis: emphasis, ink: ink, size: baseSize)
            }
        }
        let marks: [String?] = marked(wanted, emphasis: emphasis, language: ink.spoken)
        let widest: CGFloat = zip(wanted, marks).map { row($0, emphasis: $1, ink: ink, size: baseSize).width }.max() ?? 0
        guard widest > 0 else { return ([], baseSize) }
        let scale: CGFloat = widest > available + 0.5 ? available / widest : 1
        let size: CGFloat = baseSize * scale
        return (zip(wanted, marks).map { row($0, emphasis: $1, ink: ink, size: size) }, size)
    }

    /// 放大的詞只放在第一個有它的那一行。
    private static func marked(_ texts: [String], emphasis: String?, language: SpokenLanguage) -> [String?] {
        guard let emphasis, !emphasis.isEmpty else { return texts.map { _ in nil } }
        var used = false
        return texts.map { text in
            let isHere: Bool = language.usesWords
                ? emphasisRange(in: text, emphasis, language) != nil : text.contains(emphasis)
            guard !used, isHere else { return nil }
            used = true
            return emphasis
        }
    }

    /// 英文要整個單字，art 不會對到 start（CaptionEmphasis.range）。
    private static func emphasisRange(in text: String, _ emphasis: String?, _ language: SpokenLanguage) -> NSRange? {
        guard let emphasis, !emphasis.isEmpty else { return nil }
        guard !language.usesWords else {
            return CaptionEmphasis.range(of: emphasis, in: text, language: language).map { NSRange($0, in: text) }
        }
        let range: NSRange = (text as NSString).range(of: emphasis)
        return range.location == NSNotFound || range.length == 0 ? nil : range
    }

    private static func row(_ text: String, emphasis: String?, ink: Ink, size: CGFloat) -> Row {
        let range: NSRange? = emphasisRange(in: text, emphasis, ink.spoken)
        let line: CTLine = CTLineCreateWithAttributedString(attributed(text, emphasis: range, ink: ink, size: size))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard range != nil else { return Row(line: line, width: width) }
        let extra: CGFloat = (emphasisScale - 1) * size
        return Row(line: line, width: width, lift: extra * ascent, drop: extra * (1 - ascent))
    }

    /// 在中間偏後找一個可以斷的地方（不切英文，標點不放行首，放大的詞不切開）。
    private static func split(_ text: String, emphasis: String?, ink: Ink, size: CGFloat) -> [String] {
        let string = text as NSString
        guard string.length >= 2 else { return [text] }
        let range: NSRange? = emphasisRange(in: text, emphasis, ink.spoken)
        let typesetter: CTTypesetter = CTTypesetterCreateWithAttributedString(attributed(text, emphasis: range, ink: ink,
                                                                                         size: size))
        let width = Double(row(text, emphasis: emphasis, ink: ink, size: size).width)
        var cut: Int = CTTypesetterSuggestLineBreak(typesetter, 0, width * 0.56)
        if cut <= 0 || cut >= string.length {
            cut = string.rangeOfComposedCharacterSequence(at: string.length / 2).location
        }
        if let range, range.location < cut, cut < NSMaxRange(range) {
            cut = range.location > 0 ? range.location : NSMaxRange(range)
        }
        guard cut > 0, cut < string.length else { return [text] }
        let parts: [String] = [string.substring(to: cut), string.substring(from: cut)]
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// emphasis 那一段字放大、換成重點字的顏色，其他的顏色由畫布決定。
    private static func attributed(_ text: String, emphasis: NSRange?, ink: Ink, size: CGFloat) -> CFAttributedString {
        let font: CTFont = CTFontCreateWithName(ink.fontName as CFString, size, nil)
        let attributes: [String: Any] = [
            kCTFontAttributeName as String: font,
            // 顏色由畫布決定。
            kCTForegroundColorFromContextAttributeName as String: true,
            kCTLanguageAttributeName as String: ink.language
        ]
        guard let emphasis, NSMaxRange(emphasis) <= (text as NSString).length else {
            return CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attributes as CFDictionary)
        }
        func key(_ name: CFString) -> NSAttributedString.Key { NSAttributedString.Key(name as String) }
        let marked = NSMutableAttributedString(string: text, attributes: [
            key(kCTFontAttributeName): font,
            key(kCTForegroundColorFromContextAttributeName): true,
            key(kCTLanguageAttributeName): ink.language
        ])
        let big: CTFont = CTFontCreateWithName(ink.fontName as CFString, size * emphasisScale, nil)
        marked.addAttributes([
            key(kCTFontAttributeName): big,
            key(kCTForegroundColorFromContextAttributeName): false,
            key(kCTForegroundColorAttributeName): ink.mark
        ], range: emphasis)
        return marked as CFAttributedString
    }
}

/// 樣式頁預覽用的一句字幕。座標都是畫布像素（原點左上），畫面照「畫面寬 ÷ 畫布寬」縮放就對得上。
final class CaptionPreview: @unchecked Sendable {
    let image: CGImage
    /// 圖放在畫布的哪裡。
    let frame: CGRect
    /// 字（連底框）的範圍，拖曳從它的中心開始算。
    let block: CGRect
    /// 字幕框（一行最寬）有多寬。
    let boxWidth: CGFloat

    init(image: CGImage, frame: CGRect, block: CGRect, boxWidth: CGFloat) {
        self.image = image
        self.frame = frame
        self.block = block
        self.boxWidth = boxWidth
    }
}

/// 畫好的一句字幕。x、y 是在畫布上的位置（原點左上），連同寬高都是偶數。
final class CaptionBitmap: @unchecked Sendable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let canvasWidth: Int
    let canvasHeight: Int
    /// 放在畫布位置上的圖，給 Core Image 用。
    let image: CIImage
    let byteCount: Int
    /// 在畫布上的範圍（原點左上）。
    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    // 疊到 YCbCr 影格上用的：新值 = 原值 × keep ÷ 255 + add。先算好，每格只剩乘加。
    private let lumaKeep: [UInt8]
    private let lumaAdd: [UInt8]
    private let chromaKeep: [UInt8]
    private let chromaAdd: [UInt8]
    /// 整塊都不透明（全螢幕的配圖）：直接整排蓋過去，不用一點一點算。
    private let isOpaque: Bool

    /// pixels 是 RGBA、已經乘過透明度、第一列在最上面。數值直接當成 709 的 RGB，和影格同一套。
    init(pixels: [UInt8], x: Int, y: Int, width: Int, height: Int, canvasWidth: Int, canvasHeight: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        byteCount = pixels.count * 2

        // 色彩空間和工作空間一樣，Core Image 不會再換算，黃就是這個黃。
        let flat = CIImage(bitmapData: Data(pixels), bytesPerRow: width * 4,
                           size: CGSize(width: width, height: height),
                           format: .RGBA8, colorSpace: CameraGPU.colorSpace)
        image = flat.transformed(by: CGAffineTransform(translationX: CGFloat(x),
                                                       y: CGFloat(canvasHeight - y - height)))

        let halfWidth: Int = width / 2
        let cells: Int = halfWidth * (height / 2)
        var keep = [UInt8](repeating: 255, count: width * height)
        var add = [UInt8](repeating: 0, count: width * height)
        // 2×2 像素一格，先加總再平均。
        var alphaSum = [Float](repeating: 0, count: cells)
        var cbSum = [Float](repeating: 0, count: cells)
        var crSum = [Float](repeating: 0, count: cells)
        var solid = true

        pixels.withUnsafeBufferPointer { (source: UnsafeBufferPointer<UInt8>) in
            for row in 0..<height {
                for column in 0..<width {
                    let index: Int = row * width + column
                    let alphaByte: UInt8 = source[index * 4 + 3]
                    if alphaByte != 255 { solid = false }
                    if alphaByte == 0 { continue }
                    let red = Float(source[index * 4])
                    let green = Float(source[index * 4 + 1])
                    let blue = Float(source[index * 4 + 2])
                    let alpha: Float = Float(alphaByte) / 255
                    let luma: Float = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                    let scaled: Float = 16 * alpha + luma * 219 / 255
                    keep[index] = 255 - alphaByte
                    add[index] = Self.byte(scaled)

                    let cell: Int = (row / 2) * halfWidth + column / 2
                    let cb: Float = (blue - luma) / 1.8556 * 224 / 255
                    let cr: Float = (red - luma) / 1.5748 * 224 / 255
                    alphaSum[cell] += alpha
                    cbSum[cell] += 128 * alpha + cb
                    crSum[cell] += 128 * alpha + cr
                }
            }
        }

        var colorKeep = [UInt8](repeating: 255, count: cells)
        var colorAdd = [UInt8](repeating: 0, count: cells * 2)
        for cell in 0..<cells where alphaSum[cell] > 0 {
            colorKeep[cell] = Self.byte(255 - alphaSum[cell] * 255 / 4)
            colorAdd[cell * 2] = Self.byte(cbSum[cell] / 4)
            colorAdd[cell * 2 + 1] = Self.byte(crSum[cell] / 4)
        }
        lumaKeep = keep
        lumaAdd = add
        chromaKeep = colorKeep
        chromaAdd = colorAdd
        isOpaque = solid
    }

    /// 直接疊到影格上：字以外的像素完全不動，也不用顯示晶片，所以在背景也能做。
    /// 影格要是 420v、大小和畫布一樣，不合就回 false。
    func blend(onto buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetWidth(buffer) == canvasWidth,
              CVPixelBufferGetHeight(buffer) == canvasHeight,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let lumaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return false }
        blendLuma(lumaBase, rowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
        blendChroma(chromaBase, rowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
        return true
    }

    private func blendLuma(_ base: UnsafeMutableRawPointer, rowBytes: Int) {
        lumaKeep.withUnsafeBufferPointer { (keep: UnsafeBufferPointer<UInt8>) in
            lumaAdd.withUnsafeBufferPointer { (add: UnsafeBufferPointer<UInt8>) in
                for row in 0..<height {
                    let start: Int = (y + row) * rowBytes + x
                    let target = (base + start).assumingMemoryBound(to: UInt8.self)
                    if isOpaque, let from = add.baseAddress {
                        memcpy(target, from + row * width, width)
                        continue
                    }
                    for column in 0..<width {
                        let index: Int = row * width + column
                        let kept: UInt8 = keep[index]
                        if kept == 255 { continue }
                        target[column] = Self.mix(target[column], kept, add[index])
                    }
                }
            }
        }
    }

    private func blendChroma(_ base: UnsafeMutableRawPointer, rowBytes: Int) {
        let halfWidth: Int = width / 2
        let halfHeight: Int = height / 2
        chromaKeep.withUnsafeBufferPointer { (keep: UnsafeBufferPointer<UInt8>) in
            chromaAdd.withUnsafeBufferPointer { (add: UnsafeBufferPointer<UInt8>) in
                for row in 0..<halfHeight {
                    let start: Int = (y / 2 + row) * rowBytes + x
                    let target = (base + start).assumingMemoryBound(to: UInt8.self)
                    if isOpaque, let from = add.baseAddress {
                        memcpy(target, from + row * halfWidth * 2, halfWidth * 2)
                        continue
                    }
                    for column in 0..<halfWidth {
                        let index: Int = row * halfWidth + column
                        let kept: UInt8 = keep[index]
                        if kept == 255 { continue }
                        target[column * 2] = Self.mix(target[column * 2], kept, add[index * 2])
                        target[column * 2 + 1] = Self.mix(target[column * 2 + 1], kept, add[index * 2 + 1])
                    }
                }
            }
        }
    }

    private static func byte(_ value: Float) -> UInt8 {
        UInt8(max(0, min(255, value.rounded())))
    }

    @inline(__always)
    private static func mix(_ value: UInt8, _ keep: UInt8, _ add: UInt8) -> UInt8 {
        let product: UInt32 = UInt32(value) * UInt32(keep) + 128
        let scaled: UInt32 = (product + (product >> 8)) >> 8
        return UInt8(min(255, scaled + UInt32(add)))
    }
}
