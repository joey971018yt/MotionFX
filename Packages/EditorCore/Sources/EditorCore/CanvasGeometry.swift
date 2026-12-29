import Foundation

/// 畫布像素尺寸與影片編碼對齊限制。
public enum CanvasDimensionLimits {
    public static let minDimension: Int = 64
    public static let maxDimension: Int = 7680

    /// 夾取至 `64...7680` 並對齊至最接近的偶數像素（確保 H.264 / HEVC / ProRes 編碼相容且不超出上限）。
    public static func sanitized(_ value: Int) -> Int {
        let clamped = Swift.min(Swift.max(value, minDimension), maxDimension)
        let rounded = ((clamped + 1) / 2) * 2
        return Swift.min(Swift.max(rounded, minDimension), maxDimension)
    }
}

/// 畫布比例定義與任意比例／解析度換算工具。
public struct CanvasAspectRatio: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let widthRatio: Double
    public let heightRatio: Double
    public let label: String
    public let subtitle: String

    public init(
        id: String,
        widthRatio: Double,
        heightRatio: Double,
        label: String,
        subtitle: String = ""
    ) {
        self.id = id
        self.widthRatio = Swift.max(widthRatio, 1e-4)
        self.heightRatio = Swift.max(heightRatio, 1e-4)
        self.label = label
        self.subtitle = subtitle
    }

    public var numericRatio: Double {
        widthRatio / Swift.max(heightRatio, 1e-6)
    }

    public static let commonPresets: [CanvasAspectRatio] = [
        CanvasAspectRatio(id: "9:16", widthRatio: 9, heightRatio: 16, label: "9:16", subtitle: "豎版短影音"),
        CanvasAspectRatio(id: "16:9", widthRatio: 16, heightRatio: 9, label: "16:9", subtitle: "橫版寬螢幕"),
        CanvasAspectRatio(id: "1:1", widthRatio: 1, heightRatio: 1, label: "1:1", subtitle: "正方形"),
        CanvasAspectRatio(id: "4:5", widthRatio: 4, heightRatio: 5, label: "4:5", subtitle: "IG 直式"),
        CanvasAspectRatio(id: "3:4", widthRatio: 3, heightRatio: 4, label: "3:4", subtitle: "經典直式"),
        CanvasAspectRatio(id: "4:3", widthRatio: 4, heightRatio: 3, label: "4:3", subtitle: "經典橫式"),
        CanvasAspectRatio(id: "21:9", widthRatio: 21, heightRatio: 9, label: "21:9", subtitle: "電影寬銀幕"),
        CanvasAspectRatio(id: "2.39:1", widthRatio: 2.39, heightRatio: 1, label: "2.39:1", subtitle: "超寬銀幕")
    ]

    private static let knownDisplayLabels: [(ratio: Double, label: String)] = [
        (9.0 / 16.0, "9:16"),
        (16.0 / 9.0, "16:9"),
        (1.0, "1:1"),
        (4.0 / 5.0, "4:5"),
        (5.0 / 4.0, "5:4"),
        (3.0 / 4.0, "3:4"),
        (4.0 / 3.0, "4:3"),
        (2.0 / 3.0, "2:3"),
        (3.0 / 2.0, "3:2"),
        (21.0 / 9.0, "21:9"),
        (64.0 / 27.0, "21:9"),
        (9.0 / 21.0, "9:21"),
        (2.39, "2.39:1"),
        (2.35, "2.35:1")
    ]

    public static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = abs(a)
        var y = abs(b)
        while y != 0 {
            let r = x % y
            x = y
            y = r
        }
        return Swift.max(x, 1)
    }

    /// 依像素寬高產生易讀比例標籤；標準比例採容差 `0.015` 對應，其餘顯示最簡整數比或小數比。
    public static func displayRatioLabel(width: Int, height: Int) -> String {
        let w = Swift.max(width, 1)
        let h = Swift.max(height, 1)
        let ratio = Double(w) / Double(h)

        var bestMatch: (diff: Double, label: String)?
        for candidate in knownDisplayLabels {
            let diff = abs(ratio - candidate.ratio) / candidate.ratio
            if diff <= 0.015 {
                if let current = bestMatch {
                    if diff < current.diff {
                        bestMatch = (diff, candidate.label)
                    }
                } else {
                    bestMatch = (diff, candidate.label)
                }
            }
        }
        if let bestMatch {
            return bestMatch.label
        }

        let divisor = gcd(w, h)
        let rw = w / divisor
        let rh = h / divisor
        if rw <= 32 && rh <= 32 {
            return "\(rw):\(rh)"
        }

        if w >= h {
            return String(format: "%.2f:1", ratio)
        }
        return String(format: "1:%.2f", 1.0 / ratio)
    }

    /// 判斷目前畫布像素尺寸是否符合此比例（相對誤差 ≤ 1.5%）。
    public func matches(width: Int, height: Int, tolerance: Double = 0.015) -> Bool {
        let w = Double(Swift.max(width, 1))
        let h = Double(Swift.max(height, 1))
        let actual = w / h
        let target = numericRatio
        return abs(actual - target) / Swift.max(target, 1e-6) <= tolerance
    }

    /// 依指定比例計算符合 `64...7680` 且偶數對齊的像素尺寸。
    /// 可傳入 `anchorWidth` 或 `anchorHeight` 鎖定單邊，未傳入則以 `baseShortEdge` 作為短邊基準。
    public static func dimensionsFitting(
        ratioWidth: Double,
        ratioHeight: Double,
        anchorWidth: Int? = nil,
        anchorHeight: Int? = nil,
        baseShortEdge: Int = 1080
    ) -> (width: Int, height: Int) {
        let safeRW = ratioWidth.isFinite && ratioWidth > 0 ? ratioWidth : 1.0
        let safeRH = ratioHeight.isFinite && ratioHeight > 0 ? ratioHeight : 1.0
        let ratio = safeRW / safeRH

        var rawW: Double
        var rawH: Double

        if let anchorWidth, anchorWidth > 0 {
            rawW = Double(anchorWidth)
            rawH = rawW / ratio
        } else if let anchorHeight, anchorHeight > 0 {
            rawH = Double(anchorHeight)
            rawW = rawH * ratio
        } else {
            let shortEdge = Double(Swift.max(CanvasDimensionLimits.minDimension, baseShortEdge))
            if ratio >= 1.0 {
                rawH = shortEdge
                rawW = shortEdge * ratio
            } else {
                rawW = shortEdge
                rawH = shortEdge / ratio
            }
        }

        let maxD = Double(CanvasDimensionLimits.maxDimension)
        let minD = Double(CanvasDimensionLimits.minDimension)

        let longest = Swift.max(rawW, rawH)
        if longest > maxD {
            let factor = maxD / longest
            rawW *= factor
            rawH *= factor
        }

        let shortest = Swift.min(rawW, rawH)
        if shortest < minD {
            let factor = minD / Swift.max(shortest, 1e-6)
            rawW *= factor
            rawH *= factor
            // 若等比放大後長邊超過上限，再做一次上限保護。
            let newLongest = Swift.max(rawW, rawH)
            if newLongest > maxD {
                let clampFactor = maxD / newLongest
                rawW *= clampFactor
                rawH *= clampFactor
            }
        }

        return (
            CanvasDimensionLimits.sanitized(Int(rawW.rounded())),
            CanvasDimensionLimits.sanitized(Int(rawH.rounded()))
        )
    }

    /// 維持目前長寬比，將短邊等比縮放至 `targetShortEdge`（如 `720`/`1080`/`1440`/`2160`），自動上限保護與偶數對齊。
    public static func scaledDimensions(
        width: Int,
        height: Int,
        targetShortEdge: Int
    ) -> (width: Int, height: Int) {
        let safeW = Double(Swift.max(width, 1))
        let safeH = Double(Swift.max(height, 1))
        let safeTarget = Swift.min(
            Swift.max(targetShortEdge, CanvasDimensionLimits.minDimension),
            CanvasDimensionLimits.maxDimension
        )
        return dimensionsFitting(
            ratioWidth: safeW,
            ratioHeight: safeH,
            baseShortEdge: safeTarget
        )
    }
}
