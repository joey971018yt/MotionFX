import Foundation

#if canImport(CoreVideo)
@preconcurrency import CoreVideo
#endif

/// 場景硬切鏡（Scene Cut）偵測結果。
public struct SceneCutResult: Sendable, Equatable {
    public let isSceneCut: Bool
    /// 亮度直方圖巴氏距離（Bhattacharyya distance，範圍 0...1）。
    public let histogramDistance: Double
    /// 降採樣灰階平均絕對誤差（SAD，範圍 0...1）。
    public let lumaSAD: Double
    /// 直方圖與 SAD 加權後之綜合差異分數（範圍 0...1）。
    public let combinedScore: Double

    public init(
        isSceneCut: Bool,
        histogramDistance: Double,
        lumaSAD: Double,
        combinedScore: Double
    ) {
        self.isSceneCut = isSceneCut
        self.histogramDistance = min(max(histogramDistance, 0.0), 1.0)
        self.lumaSAD = min(max(lumaSAD, 0.0), 1.0)
        self.combinedScore = min(max(combinedScore, 0.0), 1.0)
    }
}

/// 輕量場景切換偵測器：結合亮度直方圖巴氏距離與降採樣 SAD，防止 RIFE 跨鏡果凍鬼影。
public enum SceneCutDetector {
    public static let defaultThreshold: Double = 0.35
    public static let defaultSampleWidth: Int = 64
    public static let defaultSampleHeight: Int = 36
    public static let defaultHistogramBins: Int = 64
    public static let defaultHistogramWeight: Double = 0.6
    public static let defaultSADWeight: Double = 0.4

    /// 以純 Swift 正規化灰階亮度陣列（值域 0.0...1.0）執行切鏡偵測，利於跨平台單元測試。
    public static func detect(
        previousLuma: [Float],
        currentLuma: [Float],
        threshold: Double = defaultThreshold,
        histogramBins: Int = defaultHistogramBins,
        histogramWeight: Double = defaultHistogramWeight,
        sadWeight: Double = defaultSADWeight
    ) -> SceneCutResult {
        if previousLuma.isEmpty && currentLuma.isEmpty {
            return SceneCutResult(isSceneCut: false, histogramDistance: 0.0, lumaSAD: 0.0, combinedScore: 0.0)
        }
        if previousLuma.isEmpty || currentLuma.isEmpty {
            return SceneCutResult(isSceneCut: true, histogramDistance: 1.0, lumaSAD: 1.0, combinedScore: 1.0)
        }

        let bins = max(4, histogramBins)
        let hist0 = histogram(from: previousLuma, bins: bins)
        let hist1 = histogram(from: currentLuma, bins: bins)
        let histDist = bhattacharyyaDistance(hist0, hist1)
        let sad = meanAbsoluteDifference(previousLuma, currentLuma)

        let weightSum = max(histogramWeight + sadWeight, 1e-9)
        let combined = min(
            max((histDist * histogramWeight + sad * sadWeight) / weightSum, 0.0),
            1.0
        )
        let clampedThreshold = min(max(threshold, 0.0), 1.0)

        return SceneCutResult(
            isSceneCut: combined > clampedThreshold,
            histogramDistance: histDist,
            lumaSAD: sad,
            combinedScore: combined
        )
    }

    /// 計算灰階影像之正規化亮度直方圖（總和為 1.0）。
    public static func histogram(from luma: [Float], bins: Int = defaultHistogramBins) -> [Double] {
        let binCount = max(1, bins)
        var counts = [Double](repeating: 0.0, count: binCount)
        guard !luma.isEmpty else { return counts }

        let maxIndex = Double(binCount - 1)
        for sample in luma {
            let clamped = Double(min(max(sample.isFinite ? sample : 0.0, 0.0), 1.0))
            let index = Int((clamped * maxIndex).rounded(.down))
            counts[min(max(index, 0), binCount - 1)] += 1.0
        }

        let invTotal = 1.0 / Double(luma.count)
        for i in 0..<binCount {
            counts[i] *= invTotal
        }
        return counts
    }

    /// 計算兩個機率分佈之巴氏距離（`sqrt(1 - sum(sqrt(p_i * q_i)))`，範圍 0...1）。
    public static func bhattacharyyaDistance(_ h0: [Double], _ h1: [Double]) -> Double {
        let count = min(h0.count, h1.count)
        guard count > 0 else { return 0.0 }

        var coefficient = 0.0
        for i in 0..<count {
            let product = max(0.0, h0[i]) * max(0.0, h1[i])
            coefficient += product.squareRoot()
        }
        let clampedBC = min(max(coefficient, 0.0), 1.0)
        return (1.0 - clampedBC).squareRoot()
    }

    /// 計算兩個正規化灰階陣列之平均絕對誤差（SAD / N，範圍 0...1）。
    public static func meanAbsoluteDifference(_ luma0: [Float], _ luma1: [Float]) -> Double {
        let count = min(luma0.count, luma1.count)
        guard count > 0 else { return luma0.isEmpty && luma1.isEmpty ? 0.0 : 1.0 }

        var sum = 0.0
        for i in 0..<count {
            let a = Double(min(max(luma0[i].isFinite ? luma0[i] : 0.0, 0.0), 1.0))
            let b = Double(min(max(luma1[i].isFinite ? luma1[i] : 0.0, 0.0), 1.0))
            sum += abs(a - b)
        }
        return min(max(sum / Double(count), 0.0), 1.0)
    }

    /// 將原始灰階平面降採樣至指定寬高（預設 `64×36`），供快速特徵比較。
    public static func downsampleLuma(
        _ luma: [Float],
        sourceWidth: Int,
        sourceHeight: Int,
        targetWidth: Int = defaultSampleWidth,
        targetHeight: Int = defaultSampleHeight
    ) -> [Float] {
        guard sourceWidth > 0, sourceHeight > 0, targetWidth > 0, targetHeight > 0 else {
            return []
        }
        guard luma.count >= sourceWidth * sourceHeight else { return [] }

        var output = [Float](repeating: 0.0, count: targetWidth * targetHeight)
        let scaleX = Double(sourceWidth) / Double(targetWidth)
        let scaleY = Double(sourceHeight) / Double(targetHeight)

        for ty in 0..<targetHeight {
            let sy = min(sourceHeight - 1, max(0, Int((Double(ty) + 0.5) * scaleY)))
            let srcRow = sy * sourceWidth
            let dstRow = ty * targetWidth
            for tx in 0..<targetWidth {
                let sx = min(sourceWidth - 1, max(0, Int((Double(tx) + 0.5) * scaleX)))
                let value = luma[srcRow + sx]
                output[dstRow + tx] = min(max(value.isFinite ? value : 0.0, 0.0), 1.0)
            }
        }
        return output
    }

    #if canImport(CoreVideo)
    /// 比較兩個 `CVPixelBuffer`，自動降採樣至 `64×36` 亮度特徵並判斷是否發生硬切鏡。
    public static func detect(
        previous: CVPixelBuffer,
        current: CVPixelBuffer,
        threshold: Double = defaultThreshold,
        sampleWidth: Int = defaultSampleWidth,
        sampleHeight: Int = defaultSampleHeight,
        histogramBins: Int = defaultHistogramBins,
        histogramWeight: Double = defaultHistogramWeight,
        sadWeight: Double = defaultSADWeight
    ) -> SceneCutResult {
        let prevLuma = extractDownsampledLuma(
            from: previous,
            targetWidth: sampleWidth,
            targetHeight: sampleHeight
        )
        let currLuma = extractDownsampledLuma(
            from: current,
            targetWidth: sampleWidth,
            targetHeight: sampleHeight
        )
        return detect(
            previousLuma: prevLuma,
            currentLuma: currLuma,
            threshold: threshold,
            histogramBins: histogramBins,
            histogramWeight: histogramWeight,
            sadWeight: sadWeight
        )
    }

    /// 從 `CVPixelBuffer` 擷取降採樣正規化亮度（0.0...1.0），支援 YCbCr（8/10-bit）與 BGRA/ARGB。
    public static func extractDownsampledLuma(
        from pixelBuffer: CVPixelBuffer,
        targetWidth: Int = defaultSampleWidth,
        targetHeight: Int = defaultSampleHeight
    ) -> [Float] {
        guard targetWidth > 0, targetHeight > 0 else { return [] }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let outCount = targetWidth * targetHeight
        var output = [Float](repeating: 0.0, count: outCount)

        if CVPixelBufferIsPlanar(pixelBuffer),
           let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) {
            let srcW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let srcH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard srcW > 0, srcH > 0 else { return [] }

            let is10BitBiPlanar = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
            let isVideoRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                || format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange

            let scaleX = Double(srcW) / Double(targetWidth)
            let scaleY = Double(srcH) / Double(targetHeight)

            for ty in 0..<targetHeight {
                let sy = min(srcH - 1, max(0, Int((Double(ty) + 0.5) * scaleY)))
                let rowPtr = yBase.advanced(by: sy * stride)
                let dstRow = ty * targetWidth

                if is10BitBiPlanar {
                    let pixels = rowPtr.assumingMemoryBound(to: UInt16.self)
                    for tx in 0..<targetWidth {
                        let sx = min(srcW - 1, max(0, Int((Double(tx) + 0.5) * scaleX)))
                        // Apple Silicon 10-bit YCbCr 儲存於 UInt16 高 10 位元
                        let y10 = Float(pixels[sx] >> 6)
                        let normalized = isVideoRange ? (y10 - 64.0) / 876.0 : y10 / 1023.0
                        output[dstRow + tx] = min(max(normalized, 0.0), 1.0)
                    }
                } else {
                    let pixels = rowPtr.assumingMemoryBound(to: UInt8.self)
                    for tx in 0..<targetWidth {
                        let sx = min(srcW - 1, max(0, Int((Double(tx) + 0.5) * scaleX)))
                        let y8 = Float(pixels[sx])
                        let normalized = isVideoRange ? (y8 - 16.0) / 219.0 : y8 / 255.0
                        output[dstRow + tx] = min(max(normalized, 0.0), 1.0)
                    }
                }
            }
            return output
        }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return [] }
        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard srcW > 0, srcH > 0 else { return [] }

        let scaleX = Double(srcW) / Double(targetWidth)
        let scaleY = Double(srcH) / Double(targetHeight)

        let isARGB = format == kCVPixelFormatType_32ARGB
        let isRGBA = format == kCVPixelFormatType_32RGBA

        for ty in 0..<targetHeight {
            let sy = min(srcH - 1, max(0, Int((Double(ty) + 0.5) * scaleY)))
            let rowPtr = base.advanced(by: sy * stride).assumingMemoryBound(to: UInt8.self)
            let dstRow = ty * targetWidth

            for tx in 0..<targetWidth {
                let sx = min(srcW - 1, max(0, Int((Double(tx) + 0.5) * scaleX)))
                let offset = sx * 4
                let r: Float
                let g: Float
                let b: Float
                if isARGB {
                    r = Float(rowPtr[offset + 1]) / 255.0
                    g = Float(rowPtr[offset + 2]) / 255.0
                    b = Float(rowPtr[offset + 3]) / 255.0
                } else if isRGBA {
                    r = Float(rowPtr[offset + 0]) / 255.0
                    g = Float(rowPtr[offset + 1]) / 255.0
                    b = Float(rowPtr[offset + 2]) / 255.0
                } else {
                    // 預設以 BGRA 解析（32BGRA）
                    b = Float(rowPtr[offset + 0]) / 255.0
                    g = Float(rowPtr[offset + 1]) / 255.0
                    r = Float(rowPtr[offset + 2]) / 255.0
                }
                // Rec.709 相對亮度係數
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                output[dstRow + tx] = min(max(luma, 0.0), 1.0)
            }
        }
        return output
    }
    #endif
}
