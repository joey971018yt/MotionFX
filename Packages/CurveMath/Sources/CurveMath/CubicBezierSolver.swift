import Foundation

/// 正規化三次貝茲曲線（端點固定 P0 = (0, 0), P3 = (1, 1)）。
/// - x 控制點夾限於 [0, 1] 以維持時間單調性。
/// - y 控制點允許超出 [0, 1] 以支援 Overshoot 與 Anticipation 動畫。
public struct CubicBezierCurve: Codable, Sendable, Equatable, Hashable {
    public var p1: Vec2
    public var p2: Vec2

    public init(p1: Vec2, p2: Vec2) {
        self.p1 = Vec2(x: p1.x.clamped(to: 0.0...1.0), y: p1.y)
        self.p2 = Vec2(x: p2.x.clamped(to: 0.0...1.0), y: p2.y)
    }

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.init(p1: Vec2(x: x1, y: y1), p2: Vec2(x: x2, y: y2))
    }

    /// 由前後關鍵幀的 influence 參數建立曲線：
    /// - outInfluence.x：離開起點的水平影響度 [0, 1]
    /// - inInfluence.x：進入終點的水平影響度 [0, 1]（換算 P2.x = 1 - inInfluence.x）
    public static func fromInfluences(outInfluence: Vec2, inInfluence: Vec2) -> CubicBezierCurve {
        CubicBezierCurve(
            x1: outInfluence.x.clamped(to: 0.0...1.0),
            y1: outInfluence.y,
            x2: (1.0 - inInfluence.x).clamped(to: 0.0...1.0),
            y2: inInfluence.y
        )
    }

    // MARK: - 常用預設曲線

    public static let linear = CubicBezierCurve(x1: 0.0, y1: 0.0, x2: 1.0, y2: 1.0)
    public static let easyEase = CubicBezierCurve(x1: 0.33, y1: 0.0, x2: 0.67, y2: 1.0)
    public static let easeIn = CubicBezierCurve(x1: 0.42, y1: 0.0, x2: 1.0, y2: 1.0)
    public static let easeOut = CubicBezierCurve(x1: 0.0, y1: 0.0, x2: 0.58, y2: 1.0)
    public static let fastOutSlowIn = CubicBezierCurve(x1: 0.16, y1: 0.85, x2: 0.30, y2: 1.0)
    public static let expoOut = CubicBezierCurve(x1: 0.16, y1: 1.0, x2: 0.30, y2: 1.0)
    public static let overshoot = CubicBezierCurve(x1: 0.34, y1: 1.56, x2: 0.64, y2: 1.0)
    public static let anticipate = CubicBezierCurve(x1: 0.36, y1: 0.0, x2: 0.66, y2: -0.56)

    // MARK: - 多項式係數與求值

    /// 計算 B_x(u) = 3(1-u)^2 u x1 + 3(1-u) u^2 x2 + u^3
    public func sampleX(_ u: Double) -> Double {
        let cx = 3.0 * p1.x
        let bx = 3.0 * (p2.x - p1.x) - cx
        let ax = 1.0 - cx - bx
        return ((ax * u + bx) * u + cx) * u
    }

    /// 計算 B_y(u)
    public func sampleY(_ u: Double) -> Double {
        let cy = 3.0 * p1.y
        let by = 3.0 * (p2.y - p1.y) - cy
        let ay = 1.0 - cy - by
        return ((ay * u + by) * u + cy) * u
    }

    /// 計算 dB_x / du
    public func sampleDerivativeX(_ u: Double) -> Double {
        let cx = 3.0 * p1.x
        let bx = 3.0 * (p2.x - p1.x) - cx
        let ax = 1.0 - cx - bx
        return (3.0 * ax * u + 2.0 * bx) * u + cx
    }

    /// 計算 dB_y / du
    public func sampleDerivativeY(_ u: Double) -> Double {
        let cy = 3.0 * p1.y
        let by = 3.0 * (p2.y - p1.y) - cy
        let ay = 1.0 - cy - by
        return (3.0 * ay * u + 2.0 * by) * u + cy
    }

    /// 給定正規化時間 x ∈ [0, 1]，求解對應曲線參數 u ∈ [0, 1]。
    /// 優先採用 Newton-Raphson（最多 8 次），遇到平緩切線或越界即退回二分法（24 次）保底。
    public func solveT(forX x: Double) -> Double {
        if x <= 0.0 { return 0.0 }
        if x >= 1.0 { return 1.0 }

        var u = x
        for _ in 0..<8 {
            let currentX = sampleX(u) - x
            if abs(currentX) < 1e-7 {
                return u
            }
            let dX = sampleDerivativeX(u)
            if abs(dX) < 1e-6 {
                break
            }
            let nextU = u - currentX / dX
            if nextU < 0.0 || nextU > 1.0 || !nextU.isFinite {
                break
            }
            u = nextU
        }

        // 二分法保底：對單調函數絕對收斂且無 NaN
        var lo = 0.0
        var hi = 1.0
        u = x
        for _ in 0..<24 {
            let currentX = sampleX(u)
            if abs(currentX - x) < 1e-7 {
                return u
            }
            if currentX < x {
                lo = u
            } else {
                hi = u
            }
            u = 0.5 * (lo + hi)
        }
        return u
    }

    /// 計算正規化輸出進度 y(x)。
    public func evaluate(atX x: Double) -> Double {
        if x <= 0.0 { return 0.0 }
        if x >= 1.0 { return 1.0 }
        let u = solveT(forX: x)
        return sampleY(u)
    }

    /// 計算正規化斜率 dy/dx = (dB_y/du) / (dB_x/du)。
    public func derivativeYOverX(atX x: Double) -> Double {
        let clampedX = x.clamped(to: 0.0...1.0)
        let u = solveT(forX: clampedX)
        let dx = sampleDerivativeX(u)
        let dy = sampleDerivativeY(u)
        if abs(dx) < 1e-6 {
            return dy == 0.0 ? 0.0 : (dy > 0 ? 1e6 : -1e6)
        }
        return dy / dx
    }
}
