import Foundation
import EditorCore
import EffectRegistry
import CurveMath

/// 圖層紋理與 LUT 產生錯誤。
public enum LayerTextureError: Error, Sendable, Equatable, LocalizedError {
    case textureAllocationFailed(width: Int, height: Int)
    case imageLoadFailed(String)
    case invalidLUT(String)
    case unsupportedPlatform(String)

    public var errorDescription: String? {
        switch self {
        case .textureAllocationFailed(let width, let height):
            return "無法建立 Metal 紋理（\(width)x\(height)）。"
        case .imageLoadFailed(let reason):
            return "圖片載入失敗：\(reason)"
        case .invalidLUT(let reason):
            return "3D LUT 解析失敗：\(reason)"
        case .unsupportedPlatform(let reason):
            return "目前平台不支援此紋理產生功能：\(reason)"
        }
    }
}

/// 3D LUT 輸入值域範圍（對應 `.cube` 的 `DOMAIN_MIN` / `DOMAIN_MAX`）。
public struct LUTDomain: Sendable, Equatable {
    public static let unit = LUTDomain(min: SIMD3<Float>(0, 0, 0), max: SIMD3<Float>(1, 1, 1))

    public let min: SIMD3<Float>
    public let max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }
}

/// 解析完成的 Adobe `.cube` 3D LUT 資料（純 Swift Sendable）。
public struct ParsedLUT3D: Sendable, Equatable {
    public let dimension: Int
    public let domainMin: SIMD3<Float>
    public let domainMax: SIMD3<Float>
    /// 依 R 最快、G 次之、B 最慢排列之 RGBA Float 資料（元素數量 = dimension^3 * 4）。
    public let rgbaData: [Float]

    public init(
        dimension: Int,
        domainMin: SIMD3<Float>,
        domainMax: SIMD3<Float>,
        rgbaData: [Float]
    ) {
        self.dimension = dimension
        self.domainMin = domainMin
        self.domainMax = domainMax
        self.rgbaData = rgbaData
    }
}

#if canImport(Metal)
@preconcurrency import Metal
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(ImageIO)
import ImageIO
#endif

/// 負責將 Solid / Shape / Text / Image、Adobe `.cube` 3D LUT 與 `[MaskPath]` 柵格化為 Linear FP16 Metal 紋理（含快取）。
public actor LayerTextureGenerator {
    // Request only valid clip times. The decoder resolves retiming and baked proxies per sample.
    static func echoTimes(_ layer: Layer, at time: RationalTime, fps: Double) -> [(UUID, RationalTime)] {
        let local = time - layer.startTime
        guard let fx = layer.effects.first(where: { $0.effectID == "fx.echo" && $0.isEnabled }),
              fx.effectOpacity.evaluate(at: local) > 0, fps.isFinite, fps > 0 else { return [] }
        let p = EffectRegistry.shared.evaluate(instance: fx, at: local)
        guard p.double("decay") > 0 else { return [] }
        let n = Int(min(4, max(1,p.double("count").rounded())))
        let step = min(30, max(1,p.double("interval").rounded())) / fps
        return (1...n).compactMap { i in
            let previous = time - .fromSeconds(step * Double(i))
            return layer.isActive(at: previous) ? (fx.id, previous) : nil
        }
    }
    private let device: any MTLDevice
    private var cache: [String: SendableTextureBox] = [:]
    private var lutDomains: [String: LUTDomain] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries: Int

    public init?(
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
        maxCacheEntries: Int = 64
    ) {
        guard let device else { return nil }
        self.device = device
        self.maxCacheEntries = max(8, maxCacheEntries)
    }

    // MARK: - 公開紋理產生 API

    /// 產生純色圖層紋理（RGBA 轉為 Linear Extended sRGB Premultiplied Alpha, rgba16Float）。
    public func solidTexture(
        color: RGBA,
        width: Int,
        height: Int
    ) throws -> SendableTextureBox {
        let safeW = max(1, min(width, 4096))
        let safeH = max(1, min(height, 4096))
        let key = String(format: "solid_%dx%d_%.4f_%.4f_%.4f_%.4f", safeW, safeH, color.r, color.g, color.b, color.a)
        if let cached = fetchCache(for: key) {
            return cached
        }

        // 以 4x4 小尺寸或原始尺寸建立純色 FP16 紋理；實務上保持請求尺寸以配合圖層局部座標
        let linR = Self.srgbToLinear(Float(color.r))
        let linG = Self.srgbToLinear(Float(color.g))
        let linB = Self.srgbToLinear(Float(color.b))
        let alpha = min(max(Float(color.a), 0.0), 1.0)
        let hR = Self.floatToHalf(linR * alpha)
        let hG = Self.floatToHalf(linG * alpha)
        let hB = Self.floatToHalf(linB * alpha)
        let hA = Self.floatToHalf(alpha)

        let tex = try makeShared2DTexture(width: safeW, height: safeH, pixelFormat: .rgba16Float)
        let rowCount = safeW * 4
        var row = [UInt16](repeating: 0, count: rowCount)
        for x in 0..<safeW {
            let base = x * 4
            row[base] = hR
            row[base + 1] = hG
            row[base + 2] = hB
            row[base + 3] = hA
        }

        var full = [UInt16]()
        full.reserveCapacity(rowCount * safeH)
        for _ in 0..<safeH {
            full.append(contentsOf: row)
        }
        full.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, safeW, safeH),
                mipmapLevel: 0,
                withBytes: ptr,
                bytesPerRow: rowCount * MemoryLayout<UInt16>.stride
            )
        }

        let box = SendableTextureBox(tex)
        storeCache(box, for: key)
        return box
    }

    /// 產生向量形狀圖層紋理（支援 rectangle / ellipse / star / customPath，CoreGraphics 抗鋸齒繪製）。
    public func shapeTexture(
        kind: ShapeKind,
        fillColor: RGBA,
        strokeColor: RGBA,
        strokeWidth: Double,
        width: Int,
        height: Int,
        customPath: BezierShapePath? = nil
    ) throws -> SendableTextureBox {
        let safeW = max(1, min(width, 4096))
        let safeH = max(1, min(height, 4096))
        let pathSignature = customPath.map { "\($0.vertices.count)_\($0.isClosed)" } ?? "default"
        let key = String(
            format: "shape_%@_%dx%d_%.3f_%.3f_%.3f_%.3f_%.3f_%.3f_%.3f_%.3f_%.2f_%@",
            kind.rawValue, safeW, safeH,
            fillColor.r, fillColor.g, fillColor.b, fillColor.a,
            strokeColor.r, strokeColor.g, strokeColor.b, strokeColor.a,
            strokeWidth, pathSignature
        )
        if customPath == nil, let cached = fetchCache(for: key) {
            return cached
        }

        #if canImport(CoreGraphics)
        guard let ctx = Self.makeSRGBBitmapContext(width: safeW, height: safeH) else {
            throw LayerTextureError.textureAllocationFailed(width: safeW, height: safeH)
        }

        ctx.clear(CGRect(x: 0, y: 0, width: safeW, height: safeH))
        ctx.translateBy(x: 0, y: CGFloat(safeH))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let cgPath = Self.buildShapeCGPath(
            kind: kind,
            width: CGFloat(safeW),
            height: CGFloat(safeH),
            strokeWidth: CGFloat(max(0.0, strokeWidth)),
            customPath: customPath
        )

        if fillColor.a > 0.0001 {
            ctx.addPath(cgPath)
            ctx.setFillColor(Self.makeCGColor(fillColor))
            ctx.fillPath()
        }

        if strokeWidth > 0.01 && strokeColor.a > 0.0001 {
            ctx.addPath(cgPath)
            ctx.setStrokeColor(Self.makeCGColor(strokeColor))
            ctx.setLineWidth(CGFloat(strokeWidth))
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.strokePath()
        }

        let tex = try uploadLinearFP16Texture(from: ctx)
        let box = SendableTextureBox(tex)
        if customPath == nil {
            storeCache(box, for: key)
        }
        return box
        #else
        throw LayerTextureError.unsupportedPlatform("CoreGraphics 不可用")
        #endif
    }

    /// 產生文字圖層紋理（CoreText 排版與多行置中繪製）。
    public func textTexture(
        content: String,
        fontName: String,
        fontSize: Double,
        color: RGBA,
        width: Int,
        height: Int,
        style: TextLayerStyle = .init(),
        fontURL: URL? = nil
    ) throws -> SendableTextureBox {
        let safeW = max(1, min(width, 4096))
        let safeH = max(1, min(height, 4096))
        let safeFontSize = max(4.0, min(fontSize, 800.0))
        let key = "text_\(safeW)x\(safeH)_\(style.placement.rawValue)_\(style.alignment.rawValue)_\(style.outlined)_"
            + "\(fontURL?.absoluteString ?? "")_\(safeFontSize)_\(color.r)_\(color.g)_\(color.b)_\(color.a)_"
            + "\(fontName.utf8.count):\(fontName)\(content)"
        if let cached = fetchCache(for: key) {
            return cached
        }

        #if canImport(CoreText) && canImport(CoreGraphics)
        let ctx = try Self.textBitmap(content: content, fontName: fontName, fontSize: safeFontSize,
                                      color: color, width: safeW, height: safeH, style: style, fontURL: fontURL)
        let tex = try uploadLinearFP16Texture(from: ctx)
        let box = SendableTextureBox(tex)
        storeCache(box, for: key)
        return box
        #else
        throw LayerTextureError.unsupportedPlatform("CoreText 或 CoreGraphics 不可用")
        #endif
    }

    /// Measure in texture coordinates, then flip Core Text's bottom-left origin for the canvas.
    nonisolated static func subtitleBounds(_ text: TextLayerValues, width: Int, height: Int, fontURL: URL?) -> CGRect {
        let w = max(1, min(width, 4096)), h = max(1, min(height, 4096))
        let size = max(4.0, min(text.size, 800.0))
        let (frame, _) = textLayout(content: text.content, fontName: text.fontName, fontSize: size,
                                    color: text.color, width: w, height: h, style: text.style, fontURL: fontURL)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        let box = CTFrameGetPath(frame).boundingBox
        var ink = CGRect.null
        if !lines.isEmpty {
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            for (line, origin) in zip(lines, origins) {
                let rect = CTLineGetImageBounds(line, nil)
                if !rect.isEmpty {
                    ink = ink.union(rect.offsetBy(dx: box.minX + origin.x, dy: box.minY + origin.y))
                }
            }
        }
        if ink.isNull {
            // Keep an empty layer selectable without displaying a full-canvas box.
            let x: CGFloat
            switch text.style.alignment {
            case .left: x = box.minX
            case .center: x = box.midX - size / 2
            case .right: x = box.maxX - size
            }
            ink = CGRect(x: x, y: box.midY - size / 2, width: size, height: size)
        }
        let pad = 1 + (text.style.outlined ? size * 0.02 : 0)
        ink = ink.insetBy(dx: -pad, dy: -pad)
        return CGRect(x: ink.minX / CGFloat(w), y: 1 - ink.maxY / CGFloat(h),
                      width: ink.width / CGFloat(w), height: ink.height / CGFloat(h))
    }

    private nonisolated static func textLayout(content: String, fontName: String, fontSize safeFontSize: Double,
                                               color: RGBA, width safeW: Int, height safeH: Int,
                                               style: TextLayerStyle, fontURL: URL?)
        -> (CTFrame, [NSAttributedString.Key: Any]) {
        let ctFont = Self.resolveCTFont(name: fontName, size: CGFloat(safeFontSize), url: fontURL)
        var fill = color
        if style.outlined { fill.a = 1 }
        let cgColor = Self.makeCGColor(fill)

        var alignment: CTTextAlignment
        switch style.alignment {
        case .left: alignment = .left
        case .center: alignment = .center
        case .right: alignment = .right
        }
        let paragraphStyle = withUnsafePointer(to: &alignment) { alignPtr -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: alignPtr
            )
            return withUnsafePointer(to: &setting) { settingPtr in
                CTParagraphStyleCreate(settingPtr, 1)
            }
        }

        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle
        ]
        let attrString = NSAttributedString(string: content, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString as CFAttributedString)

        let padX = CGFloat(safeW) * 0.04
        let maxWidth = max(1.0, CGFloat(safeW) - padX * 2.0)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrString.length),
            nil,
            CGSize(width: maxWidth, height: CGFloat(safeH)),
            nil
        )
        let frameHeight = min(CGFloat(safeH), max(suggested.height + CGFloat(safeFontSize) * 0.35, CGFloat(safeFontSize) * 1.4))
        let available = CGFloat(safeH) - frameHeight
        let inset = min(available / 2, CGFloat(safeH) * 0.08)
        let originY: CGFloat
        switch style.placement {
        case .top: originY = available - inset
        case .center: originY = available / 2
        case .bottom: originY = inset
        }
        let frameRect = CGRect(x: padX, y: originY, width: maxWidth, height: frameHeight)
        let path = CGPath(rect: frameRect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        return (frame, attrs)
    }

    // Reuse shaped runs and original line origins, including fallback fonts and ligatures.
    private nonisolated static func drawAnimated(_ frame: CTFrame, in ctx: CGContext,
                                                size: Double, params: EvaluatedEffectParams) {
        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let box = CTFrameGetPath(frame).boundingBox
        var items: [(CTRun, Int, CGPoint, CGPoint)] = []
        for (line, origin) in zip(lines, origins) {
            let base = CGPoint(x: box.minX + origin.x, y: box.minY + origin.y)
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                for i in 0..<CTRunGetGlyphCount(run) {
                    var pos = CGPoint.zero, advance = CGSize.zero
                    let range = CFRange(location: i, length: 1)
                    CTRunGetPositions(run, range, &pos)
                    CTRunGetAdvances(run, range, &advance)
                    let pivot = CGPoint(x: pos.x + advance.width/2, y: pos.y + size*0.35)
                    items.append((run,i,base,pivot))
                }
            }
        }
        func pct(_ key: String) -> Double { params.double(key)/100 }
        var order = Array(items.indices)
        if params.string("order") == "倒序" { order.reverse() }
        if params.string("order") == "隨機" {
            var seed = UInt64(min(999,max(0,params.double("seed").rounded())))
            for i in order.indices.reversed() where i > 0 {
                seed = seed &* 6364136223846793005 &+ 1
                order.swapAt(i,Int((seed >> 32) % UInt64(i+1)))
            }
        }
        let delay = items.count > 1 ? min(0.95,max(0,pct("delay"))) : 0
        for (rank,index) in order.enumerated() {
            let (run,i,base,pivot) = items[index]
            let start = delay * Double(rank) / Double(max(1,items.count-1))
            let u = min(1,max(0,(pct("progress")-start)/(1-delay)))
            guard u > 0 else { continue }
            let eased = u + u*(1-u)*(pct("easeOut")*u-pct("easeIn")*(1-u))
            let tail = max(0,(eased-0.55)/0.45)
            let rest = (1-eased)*(1-tail) - pct("overshoot")*sin(.pi*tail)*tail
            let scale = max(0.001,1+(pct("scale")-1)*rest)
            let blur = max(0,pct("blur")*size*(1-u))
            let taps = blur > 0.25 ? 7 : 1
            for j in 0..<taps {
                ctx.saveGState()
                ctx.setAlpha(u/Double(taps))
                let theta = Double(j)*Double.pi/3
                let radius = j == 0 ? 0 : blur
                ctx.translateBy(x: base.x+pivot.x+radius*cos(theta),
                                y: base.y+pivot.y-size*pct("lift")*rest+radius*sin(theta))
                ctx.rotate(by: params.double("rotation") * .pi/180 * rest)
                ctx.scaleBy(x: scale,y: scale)
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: -pivot.x,y: -pivot.y)
                CTRunDraw(run,ctx,CFRange(location: i,length: 1))
                ctx.restoreGState()
            }
        }
    }

    /// The editor preview and exported texture use the same Core Text layout.
    nonisolated static func textBitmap(content: String, fontName: String, fontSize safeFontSize: Double,
                                       color: RGBA, width safeW: Int, height safeH: Int,
                                       style: TextLayerStyle, fontURL: URL?, animation: EvaluatedEffectParams? = nil) throws -> CGContext {
        guard let ctx = Self.makeSRGBBitmapContext(width: safeW, height: safeH) else {
            throw LayerTextureError.textureAllocationFailed(width: safeW, height: safeH)
        }
        ctx.clear(CGRect(x: 0, y: 0, width: safeW, height: safeH))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)

        if !content.isEmpty {
            let (frame, attributes) = textLayout(content: content, fontName: fontName, fontSize: safeFontSize,
                                                 color: color, width: safeW, height: safeH, style: style, fontURL: fontURL)
            func draw(_ layout: CTFrame) {
                if let animation {
                    drawAnimated(layout, in: ctx, size: safeFontSize, params: animation)
                } else { CTFrameDraw(layout, ctx) }
            }
            if style.outlined {
                // Variable fonts can have overlapping contours. Draw the stroke behind
                // the full glyph so internal contour edges never cut across the fill.
                var attrs = attributes
                let path = CTFrameGetPath(frame)
                attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = 4.0
                attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = CGColor(gray: 0, alpha: 1)
                let stroke = NSAttributedString(string: content, attributes: attrs)
                let strokeSetter = CTFramesetterCreateWithAttributedString(stroke as CFAttributedString)
                let outline = CTFramesetterCreateFrame(strokeSetter, CFRange(location: 0, length: 0), path, nil)
                // Apply opacity once to the complete subtitle, including the outline.
                if color.a < 1 {
                    ctx.setAlpha(max(0, color.a))
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                ctx.saveGState()
                ctx.setLineJoin(.round)
                draw(outline)
                ctx.restoreGState()
            }
            draw(frame)
            if style.outlined && color.a < 1 { ctx.endTransparencyLayer() }
        }

        return ctx
    }

    /// 從本機檔案載入圖片紋理（ImageIO 解碼並尊重 EXIF 方向，轉為 Linear FP16 Premultiplied Alpha）。
    public func imageTexture(
        assetID: UUID,
        url: URL,
        maxDimension: Int = 4096
    ) throws -> SendableTextureBox {
        let clampedMax = max(16, min(maxDimension, 4096))
        let fingerprint = Self.fileFingerprint(for: url)
        let key = "image_\(assetID.uuidString)_\(clampedMax)_\(fingerprint)"
        if let cached = fetchCache(for: key) {
            return cached
        }

        #if canImport(ImageIO) && canImport(CoreGraphics)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw LayerTextureError.imageLoadFailed("找不到檔案：\(url.lastPathComponent)")
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw LayerTextureError.imageLoadFailed("無法開啟圖片資源：\(url.lastPathComponent)")
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: clampedMax
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw LayerTextureError.imageLoadFailed("無法解碼圖片影格：\(url.lastPathComponent)")
        }

        let w = max(1, cgImage.width)
        let h = max(1, cgImage.height)
        guard let ctx = Self.makeSRGBBitmapContext(width: w, height: h) else {
            throw LayerTextureError.textureAllocationFailed(width: w, height: h)
        }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let tex = try uploadLinearFP16Texture(from: ctx)
        let box = SendableTextureBox(tex)
        storeCache(box, for: key)
        return box
        #else
        throw LayerTextureError.unsupportedPlatform("ImageIO 或 CoreGraphics 不可用")
        #endif
    }

    /// 依 `LayerPayload` 統一分派產生非影片圖層紋理（`video` / `audio` / `null` / `adjustment` / `precomp` 回傳 nil）。
    public func texture(
        for layer: Layer,
        compositionWidth: Int,
        compositionHeight: Int,
        assetURLs: [UUID: URL],
        at time: RationalTime
    ) throws -> SendableTextureBox? {
        switch layer.payload {
        case .solid(let color, let width, let height):
            return try solidTexture(color: color, width: width, height: height)
        case .shape(let kind, let fillColor, let strokeColor, let strokeWidth):
            return try shapeTexture(
                kind: kind,
                fillColor: fillColor,
                strokeColor: strokeColor,
                strokeWidth: strokeWidth,
                width: compositionWidth,
                height: compositionHeight
            )
        case .text(let content, let fontName, let fontSize, let color):
            var source = try textTexture(
                content: content,
                fontName: fontName,
                fontSize: fontSize,
                color: color,
                width: compositionWidth,
                height: compositionHeight,
                style: layer.textStyle ?? .init(),
                fontURL: layer.textStyle?.fontAssetID.flatMap { assetURLs[$0] }
            )
            if let fx = layer.effects.first(where: { $0.effectID == "fx.text_animator" && $0.isEnabled }) {
                let params = EffectRegistry.shared.evaluate(instance: fx, at: time - layer.startTime)
                if params.double("progress") < 100 && fx.effectOpacity.evaluate(at: time - layer.startTime) > 0 {
                    let bitmap = try Self.textBitmap(content: content, fontName: fontName,
                        fontSize: max(4,min(fontSize,800)), color: color,
                        width: source.texture.width, height: source.texture.height, style: layer.textStyle ?? .init(),
                        fontURL: layer.textStyle?.fontAssetID.flatMap { assetURLs[$0] }, animation: params)
                    source.auxiliary[fx.id] = [SendableTextureBox(try uploadLinearFP16Texture(from: bitmap))]
                }
            }
            return source
        case .image(let assetID):
            guard let url = assetURLs[assetID] else { return nil }
            return try imageTexture(assetID: assetID, url: url)
        case .video, .audio, .null, .adjustment, .precomp:
            return nil
        }
    }

    /// 解析 Adobe `.cube` 3D LUT 文字檔為結構化資料。
    public nonisolated static func parseCubeLUT(at url: URL) throws -> ParsedLUT3D {
        let rawText: String
        do {
            rawText = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw LayerTextureError.invalidLUT("無法讀取檔案：\(error.localizedDescription)")
        }

        var dimension: Int?
        var domainMin = SIMD3<Float>(0, 0, 0)
        var domainMax = SIMD3<Float>(1, 1, 1)
        var rgbaData: [Float] = []

        for rawLine in rawText.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = tokens.first else { continue }
            let keyword = first.uppercased()

            switch keyword {
            case "TITLE":
                continue
            case "LUT_1D_SIZE":
                throw LayerTextureError.invalidLUT("目前僅支援 3D .cube LUT（不支援 LUT_1D_SIZE）。")
            case "LUT_3D_SIZE":
                guard tokens.count >= 2, let n = Int(tokens[1]), n >= 2, n <= 65 else {
                    throw LayerTextureError.invalidLUT("LUT_3D_SIZE 無效（須介於 2 到 65）。")
                }
                dimension = n
                rgbaData.reserveCapacity(n * n * n * 4)
            case "DOMAIN_MIN":
                guard tokens.count >= 4,
                      let r = Float(tokens[1]),
                      let g = Float(tokens[2]),
                      let b = Float(tokens[3]) else {
                    throw LayerTextureError.invalidLUT("DOMAIN_MIN 格式無效。")
                }
                domainMin = SIMD3<Float>(r, g, b)
            case "DOMAIN_MAX":
                guard tokens.count >= 4,
                      let r = Float(tokens[1]),
                      let g = Float(tokens[2]),
                      let b = Float(tokens[3]) else {
                    throw LayerTextureError.invalidLUT("DOMAIN_MAX 格式無效。")
                }
                domainMax = SIMD3<Float>(r, g, b)
            default:
                guard tokens.count >= 3,
                      let r = Float(tokens[0]),
                      let g = Float(tokens[1]),
                      let b = Float(tokens[2]),
                      r.isFinite, g.isFinite, b.isFinite else {
                    continue
                }
                rgbaData.append(r)
                rgbaData.append(g)
                rgbaData.append(b)
                rgbaData.append(1.0)
            }
        }

        guard let dim = dimension else {
            throw LayerTextureError.invalidLUT("缺少 LUT_3D_SIZE 標頭。")
        }
        let expectedCount = dim * dim * dim * 4
        guard rgbaData.count == expectedCount else {
            throw LayerTextureError.invalidLUT(
                "資料筆數不符（預期 \(dim * dim * dim) 筆，實得 \(rgbaData.count / 4) 筆）。"
            )
        }
        guard domainMax.x > domainMin.x, domainMax.y > domainMin.y, domainMax.z > domainMin.z else {
            throw LayerTextureError.invalidLUT("DOMAIN_MAX 必須大於 DOMAIN_MIN。")
        }

        return ParsedLUT3D(
            dimension: dim,
            domainMin: domainMin,
            domainMax: domainMax,
            rgbaData: rgbaData
        )
    }

    /// 解析並上傳 `.cube` 3D LUT（回傳 `MTLTexture` 與實際 `DOMAIN_MIN` / `DOMAIN_MAX`），以 assetID 與檔案指紋快取。
    public func lut3DEntry(
        assetID: UUID,
        url: URL
    ) throws -> (texture: SendableTextureBox, domain: LUTDomain) {
        let fingerprint = Self.fileFingerprint(for: url)
        let key = "lut3d_\(assetID.uuidString)_\(fingerprint)"
        if let cached = fetchCache(for: key), let cachedDomain = lutDomains[key] {
            return (cached, cachedDomain)
        }

        let parsed = try Self.parseCubeLUT(at: url)
        let dim = parsed.dimension
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba16Float
        desc.width = dim
        desc.height = dim
        desc.depth = dim
        desc.mipmapLevelCount = 1
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let tex = device.makeTexture(descriptor: desc) else {
            throw LayerTextureError.textureAllocationFailed(width: dim, height: dim)
        }
        tex.label = "LUT3D_\(url.lastPathComponent)"

        var halfData = [UInt16](repeating: 0, count: parsed.rgbaData.count)
        for i in 0..<parsed.rgbaData.count {
            halfData[i] = Self.floatToHalf(parsed.rgbaData[i])
        }

        let bytesPerPixel = 4 * MemoryLayout<UInt16>.stride
        let bytesPerRow = dim * bytesPerPixel
        let bytesPerImage = dim * bytesPerRow
        halfData.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake3D(0, 0, 0, dim, dim, dim),
                mipmapLevel: 0,
                slice: 0,
                withBytes: ptr,
                bytesPerRow: bytesPerRow,
                bytesPerImage: bytesPerImage
            )
        }

        let box = SendableTextureBox(tex)
        let domain = LUTDomain(min: parsed.domainMin, max: parsed.domainMax)
        storeCache(box, for: key)
        lutDomains[key] = domain
        return (box, domain)
    }

    /// 解析並上傳 `.cube` 3D LUT 為 `MTLTexture`（向下相容介面；如需 `DOMAIN_MIN`/`DOMAIN_MAX` 請改用 `lut3DEntry`）。
    public func lut3DTexture(
        assetID: UUID,
        url: URL
    ) throws -> SendableTextureBox {
        try lut3DEntry(assetID: assetID, url: url).texture
    }

    /// 柵格化 `[MaskPath]` 為單通道遮罩紋理（`.r8Unorm`）；若 `masks` 為空則回傳 nil。
    public func maskTexture(
        for masks: [MaskPath],
        width: Int,
        height: Int,
        at time: RationalTime
    ) throws -> SendableTextureBox? {
        guard let tex = try Self.rasterizeMasksTexture(
            device: device,
            masks: masks,
            width: width,
            height: height,
            at: time
        ) else {
            return nil
        }
        return SendableTextureBox(tex)
    }

    /// 清除所有快取紋理。
    public func purgeCaches() {
        cache.removeAll()
        lutDomains.removeAll()
        cacheOrder.removeAll()
    }

    // MARK: - 供 RenderActor 同步呼叫之遮罩柵格化工具

    nonisolated static func rasterizeMasksTexture(
        device: any MTLDevice,
        masks: [MaskPath],
        width: Int,
        height: Int,
        at time: RationalTime,
        scale: Double = 1
    ) throws -> (any MTLTexture)? {
        let masks = masks.filter(\.isEnabled)
        guard !masks.isEmpty else { return nil }
        #if canImport(CoreGraphics)
        let origW = max(1, width)
        let origH = max(1, height)
        let maskW = max(1, Int((Double(origW) * scale).rounded()))
        let maskH = max(1, Int((Double(origH) * scale).rounded()))
        let pixelCount = maskW * maskH

        let initialFill: Float = (masks.first?.mode == .add) ? 0.0 : 1.0
        var accum = [Float](repeating: initialFill, count: pixelCount)
        var scratch = [Float](repeating: 0.0, count: pixelCount)
        var blurTemp = [Float](repeating: 0.0, count: pixelCount)
        var rawBytes = [UInt8](repeating: 0, count: pixelCount)

        let graySpace = CGColorSpaceCreateDeviceGray()

        for mask in masks {
            let evaluatedPath = mask.geometry?.path(at: time, width: Double(origW), height: Double(origH))
                ?? mask.path.evaluate(at: time)
            guard evaluatedPath.vertices.count >= 2 else { continue }

            let opacity = Float(min(max(mask.opacity.evaluate(at: time) / 100.0, 0.0), 1.0))
            let expansion = mask.expansion.evaluate(at: time) * scale
            let featherPx = max(0.0, mask.feather.evaluate(at: time) * scale)

            for i in 0..<pixelCount { rawBytes[i] = 0 }

            let drawn = rawBytes.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress,
                      let ctx = CGContext(
                        data: base,
                        width: maskW,
                        height: maskH,
                        bitsPerComponent: 8,
                        bytesPerRow: maskW,
                        space: graySpace,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue
                      ) else {
                    return false
                }
                ctx.setFillColor(gray: 0.0, alpha: 1.0)
                ctx.fill(CGRect(x: 0, y: 0, width: maskW, height: maskH))
                ctx.translateBy(x: 0, y: CGFloat(maskH))
                ctx.scaleBy(x: 1, y: -1)
                ctx.setAllowsAntialiasing(true)
                ctx.setShouldAntialias(true)

                let cgPath = buildBezierCGPath(
                    evaluatedPath,
                    width: CGFloat(maskW),
                    height: CGFloat(maskH),
                    pixelScale: CGFloat(scale), normalized: mask.geometry != nil
                )
                ctx.addPath(cgPath)
                ctx.setFillColor(gray: 1.0, alpha: 1.0)
                ctx.fillPath()

                if abs(expansion) > 0.25 {
                    ctx.addPath(cgPath)
                    ctx.setLineWidth(CGFloat(abs(expansion) * 2.0))
                    ctx.setLineJoin(.round)
                    ctx.setLineCap(.round)
                    ctx.setStrokeColor(gray: expansion > 0 ? 1.0 : 0.0, alpha: 1.0)
                    ctx.strokePath()
                }
                return true
            }
            guard drawn else { continue }

            let inv255: Float = 1.0 / 255.0
            for i in 0..<pixelCount {
                scratch[i] = Float(rawBytes[i]) * inv255
            }

            if featherPx >= 0.5 {
                applyBoxBlur3Pass(
                    buffer: &scratch,
                    temp: &blurTemp,
                    width: maskW,
                    height: maskH,
                    radiusPx: min(featherPx, 200.0)
                )
            }

            for i in 0..<pixelCount {
                var val = scratch[i]
                if mask.isInverted {
                    val = 1.0 - val
                }
                val *= opacity
                switch mask.mode {
                case .add:
                    accum[i] = min(1.0, accum[i] + val)
                case .subtract:
                    accum[i] = max(0.0, accum[i] - val)
                case .intersect:
                    accum[i] = accum[i] * val
                }
            }
        }

        for i in 0..<pixelCount {
            rawBytes[i] = UInt8(min(max((accum[i] * 255.0).rounded(), 0.0), 255.0))
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: maskW,
            height: maskH,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw LayerTextureError.textureAllocationFailed(width: maskW, height: maskH)
        }
        tex.label = "LayerMask_\(maskW)x\(maskH)"

        rawBytes.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, maskW, maskH),
                mipmapLevel: 0,
                withBytes: ptr,
                bytesPerRow: maskW
            )
        }
        return tex
        #else
        throw LayerTextureError.unsupportedPlatform("CoreGraphics 不可用")
        #endif
    }

    // MARK: - 內部快取管理

    private func fetchCache(for key: String) -> SendableTextureBox? {
        guard let hit = cache[key] else { return nil }
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
            cacheOrder.append(key)
        }
        return hit
    }

    private func storeCache(_ box: SendableTextureBox, for key: String) {
        if cache[key] != nil, let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
        }
        cache[key] = box
        cacheOrder.append(key)
        // Long subtitle sequences can otherwise retain dozens of full-resolution FP16 frames.
        if key.hasPrefix("text_") {
            var textBytes = 0
            for entry in cacheOrder.reversed() where entry.hasPrefix("text_") {
                textBytes += cache[entry]?.texture.allocatedSize ?? 0
                if textBytes > 160 * 1024 * 1024 && entry != key {
                    cache.removeValue(forKey: entry)
                }
            }
            cacheOrder.removeAll { cache[$0] == nil }
        }
        while cacheOrder.count > maxCacheEntries {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
            lutDomains.removeValue(forKey: oldest)
        }
    }

    private func makeShared2DTexture(
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat
    ) throws -> any MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw LayerTextureError.textureAllocationFailed(width: width, height: height)
        }
        return tex
    }

    #if canImport(CoreGraphics)
    private func uploadLinearFP16Texture(from ctx: CGContext) throws -> any MTLTexture {
        let width = ctx.width
        let height = ctx.height
        let bytesPerRow = ctx.bytesPerRow
        guard let basePtr = ctx.data else {
            throw LayerTextureError.textureAllocationFailed(width: width, height: height)
        }

        let tex = try makeShared2DTexture(width: width, height: height, pixelFormat: .rgba16Float)
        let pixelBytes = basePtr.assumingMemoryBound(to: UInt8.self)
        let totalHalfs = width * height * 4
        var fp16 = [UInt16](repeating: 0, count: totalHalfs)

        let inv255: Float = 1.0 / 255.0
        for y in 0..<height {
            let srcRowOffset = y * bytesPerRow
            let dstRowOffset = y * width * 4
            for x in 0..<width {
                let s = srcRowOffset + x * 4
                let a = Float(pixelBytes[s + 3]) * inv255
                let d = dstRowOffset + x * 4
                if a <= 1e-5 {
                    fp16[d] = 0
                    fp16[d + 1] = 0
                    fp16[d + 2] = 0
                    fp16[d + 3] = 0
                    continue
                }
                let rSrgb = min(max((Float(pixelBytes[s]) * inv255) / a, 0.0), 1.0)
                let gSrgb = min(max((Float(pixelBytes[s + 1]) * inv255) / a, 0.0), 1.0)
                let bSrgb = min(max((Float(pixelBytes[s + 2]) * inv255) / a, 0.0), 1.0)

                fp16[d] = Self.floatToHalf(Self.srgbToLinear(rSrgb) * a)
                fp16[d + 1] = Self.floatToHalf(Self.srgbToLinear(gSrgb) * a)
                fp16[d + 2] = Self.floatToHalf(Self.srgbToLinear(bSrgb) * a)
                fp16[d + 3] = Self.floatToHalf(a)
            }
        }

        fp16.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: ptr,
                bytesPerRow: width * 4 * MemoryLayout<UInt16>.stride
            )
        }
        return tex
    }

    private nonisolated static func makeSRGBBitmapContext(width: Int, height: Int) -> CGContext? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private nonisolated static func makeCGColor(_ rgba: RGBA) -> CGColor {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let comps: [CGFloat] = [
            CGFloat(min(max(rgba.r, 0.0), 1.0)),
            CGFloat(min(max(rgba.g, 0.0), 1.0)),
            CGFloat(min(max(rgba.b, 0.0), 1.0)),
            CGFloat(min(max(rgba.a, 0.0), 1.0))
        ]
        return CGColor(colorSpace: colorSpace, components: comps) ?? CGColor(gray: 1.0, alpha: CGFloat(rgba.a))
    }

    private nonisolated static func buildShapeCGPath(
        kind: ShapeKind,
        width: CGFloat,
        height: CGFloat,
        strokeWidth: CGFloat,
        customPath: BezierShapePath?
    ) -> CGPath {
        if kind == .customPath, let customPath, customPath.vertices.count >= 2 {
            return buildBezierCGPath(customPath, width: width, height: height)
        }

        let inset = strokeWidth * 0.5 + 1.0
        let rect = CGRect(x: 0, y: 0, width: width, height: height).insetBy(
            dx: min(inset, width * 0.25),
            dy: min(inset, height * 0.25)
        )
        switch kind {
        case .rectangle:
            return CGPath(rect: rect, transform: nil)
        case .ellipse:
            return CGPath(ellipseIn: rect, transform: nil)
        case .star:
            let path = CGMutablePath()
            let cx = rect.midX
            let cy = rect.midY
            let outerR = min(rect.width, rect.height) * 0.5
            let innerR = outerR * 0.42
            let points = 5
            for i in 0..<(points * 2) {
                let angle = -CGFloat.pi * 0.5 + CGFloat(i) * (CGFloat.pi / CGFloat(points))
                let r = (i % 2 == 0) ? outerR : innerR
                let pt = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
                if i == 0 {
                    path.move(to: pt)
                } else {
                    path.addLine(to: pt)
                }
            }
            path.closeSubpath()
            return path
        case .customPath:
            return CGPath(roundedRect: rect, cornerWidth: rect.width * 0.12, cornerHeight: rect.height * 0.12, transform: nil)
        }
    }

    private nonisolated static func buildBezierCGPath(
        _ shape: BezierShapePath,
        width: CGFloat,
        height: CGFloat,
        pixelScale: CGFloat = 1.0, normalized: Bool = false
    ) -> CGPath {
        let vertices = shape.vertices
        let path = CGMutablePath()
        guard let first = vertices.first else { return path }

        // 若所有頂點皆落在正規化區間，則放大至目標寬高；否則套用 pixelScale 對應降採樣比例
        let isNormalized = normalized || vertices.allSatisfy {
            abs($0.position.x) <= 2.0 && abs($0.position.y) <= 2.0
        }
        let sx: CGFloat = isNormalized ? width : pixelScale
        let sy: CGFloat = isNormalized ? height : pixelScale

        func pt(_ v: Vec2) -> CGPoint {
            CGPoint(x: CGFloat(v.x) * sx, y: CGFloat(v.y) * sy)
        }

        path.move(to: pt(first.position))
        for i in 1..<vertices.count {
            let prev = vertices[i - 1]
            let curr = vertices[i]
            let cp1 = Vec2(x: prev.position.x + prev.outTangent.x, y: prev.position.y + prev.outTangent.y)
            let cp2 = Vec2(x: curr.position.x + curr.inTangent.x, y: curr.position.y + curr.inTangent.y)
            path.addCurve(to: pt(curr.position), control1: pt(cp1), control2: pt(cp2))
        }
        if shape.isClosed, let last = vertices.last {
            let cp1 = Vec2(x: last.position.x + last.outTangent.x, y: last.position.y + last.outTangent.y)
            let cp2 = Vec2(x: first.position.x + first.inTangent.x, y: first.position.y + first.inTangent.y)
            path.addCurve(to: pt(first.position), control1: pt(cp1), control2: pt(cp2))
            path.closeSubpath()
        }
        return path
    }
    #endif

    #if canImport(CoreText)
    private nonisolated static func resolveCTFont(name: String, size: CGFloat, url: URL?) -> CTFont {
        let builtIn = name == "NotoSansTC" || name == "NotoSerifTC"
        let file = url ?? (builtIn ? Bundle.main.url(forResource: name, withExtension: "ttf") : nil)
        if let file, let provider = CGDataProvider(url: file as CFURL), let font = CGFont(provider) {
            // Load directly from the project file so identically named fonts never collide.
            let weights: [NSNumber: NSNumber] = [0x77676874: 600] // OpenType wght
            let attributes = [kCTFontVariationAttribute: weights] as CFDictionary
            let descriptor = builtIn ? CTFontDescriptorCreateWithAttributes(attributes) : nil
            return CTFontCreateWithGraphicsFont(font, size, nil, descriptor)
        }
        if builtIn || url != nil { return CTFontCreateWithName("PingFangTC-Semibold" as CFString, size, nil) }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let candidate = CTFontCreateWithName(trimmed as CFString, size, nil)
            let resolvedName = CTFontCopyPostScriptName(candidate) as String
            if resolvedName.caseInsensitiveCompare(trimmed) == .orderedSame || trimmed.count > 2 {
                return candidate
            }
        }
        return CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
    }
    #endif

    // MARK: - 遮罩貝茲路徑插值與羽化模糊

    private nonisolated static func applyBoxBlur3Pass(
        buffer: inout [Float],
        temp: inout [Float],
        width: Int,
        height: Int,
        radiusPx: Double
    ) {
        let radius = max(1, Int((radiusPx * 0.5).rounded()))
        for _ in 0..<3 {
            // 水平滑動視窗平均
            let invSpan = Float(1.0 / Double(radius * 2 + 1))
            for y in 0..<height {
                let row = y * width
                var sum: Float = buffer[row] * Float(radius + 1)
                for x in 1...radius {
                    sum += buffer[row + min(x, width - 1)]
                }
                for x in 0..<width {
                    temp[row + x] = sum * invSpan
                    let addX = min(x + radius + 1, width - 1)
                    let subX = max(x - radius, 0)
                    sum += buffer[row + addX] - buffer[row + subX]
                }
            }
            // 垂直滑動視窗平均
            for x in 0..<width {
                var sum: Float = temp[x] * Float(radius + 1)
                for y in 1...radius {
                    sum += temp[min(y, height - 1) * width + x]
                }
                for y in 0..<height {
                    buffer[y * width + x] = sum * invSpan
                    let addY = min(y + radius + 1, height - 1)
                    let subY = max(y - radius, 0)
                    sum += temp[addY * width + x] - temp[subY * width + x]
                }
            }
        }
    }

    // MARK: - 色彩與跨架構 IEEE-754 Half 轉換工具

    private nonisolated static func fileFingerprint(for url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return url.lastPathComponent
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)_\(Int64(mod))"
    }

    private nonisolated static func srgbToLinear(_ c: Float) -> Float {
        let clamped = max(c, 0.0)
        if clamped <= 0.04045 {
            return clamped / 12.92
        }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }

    /// 純 Swift IEEE-754 Float32 -> Float16 位元轉換（相容 Intel x86_64 與 ARM64）。
    nonisolated static func floatToHalf(_ value: Float) -> UInt16 {
        let bits = value.bitPattern
        let sign = (bits >> 16) & 0x8000
        let exponent = Int((bits >> 23) & 0xFF) - 127
        let mantissa = bits & 0x007F_FFFF

        if exponent == 128 {
            // Inf / NaN
            return UInt16(sign | 0x7C00 | (mantissa != 0 ? 0x0200 : 0))
        }
        if exponent > 15 {
            // Overflow -> max finite half or Inf
            return UInt16(sign | 0x7C00)
        }
        if exponent >= -14 {
            let halfExp = UInt32(exponent + 15) << 10
            let halfMant = (mantissa + 0x0000_1000) >> 13
            if halfMant == 0x0400 {
                return UInt16(sign | (halfExp + 0x0400))
            }
            return UInt16(sign | halfExp | halfMant)
        }
        if exponent >= -24 {
            let shift = UInt32(-exponent - 14 + 13)
            let subMant = (mantissa | 0x0080_0000) >> shift
            return UInt16(sign | subMant)
        }
        return UInt16(sign)
    }
}
#endif
