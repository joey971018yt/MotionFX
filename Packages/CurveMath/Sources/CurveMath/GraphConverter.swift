import Foundation

/// Speed Graph 左右端點手把參數（AE 風格 Influence + 瞬時速度）。
public struct SpeedGraphHandles: Codable, Sendable, Equatable, Hashable {
    /// 起點影響度（0.01...1.0）
    public var outInfluence: Double
    /// 起點離開瞬時速度（單位：value / second）
    public var outSpeed: Double
    /// 終點影響度（0.01...1.0）
    public var inInfluence: Double
    /// 終點進入瞬時速度（單位：value / second）
    public var inSpeed: Double

    public init(
        outInfluence: Double,
        outSpeed: Double,
        inInfluence: Double,
        inSpeed: Double
    ) {
        self.outInfluence = outInfluence.clamped(to: 0.01...1.0)
        self.outSpeed = outSpeed
        self.inInfluence = inInfluence.clamped(to: 0.01...1.0)
        self.inSpeed = inSpeed
    }
}

/// Value Graph 與 Speed Graph 雙向轉換工具。
public enum GraphConverter {
    private static let epsilon: Double = 1e-6

    /// 計算指定正規化時間位置 x ∈ [0, 1] 的瞬時速度 dv/dt。
    public static func instantSpeed(
        deltaValue: Double,
        deltaTime: Double,
        curve: CubicBezierCurve,
        atNormalizedX x: Double
    ) -> Double {
        guard abs(deltaTime) > epsilon, abs(deltaValue) > epsilon else {
            return 0.0
        }
        return (deltaValue / deltaTime) * curve.derivativeYOverX(atX: x)
    }

    /// 取樣 Speed Graph 折線點供 UI 繪製。
    public static func sampleSpeedProfile(
        deltaValue: Double,
        deltaTime: Double,
        curve: CubicBezierCurve,
        sampleCount: Int = 64
    ) -> [Vec2] {
        let count = max(sampleCount, 2)
        guard abs(deltaTime) > epsilon else { return [] }
        return (0...count).map { index in
            let x = Double(index) / Double(count)
            let speed = instantSpeed(
                deltaValue: deltaValue,
                deltaTime: deltaTime,
                curve: curve,
                atNormalizedX: x
            )
            return Vec2(x: x * deltaTime, y: speed)
        }
    }

    /// 由 Speed Graph 手把（Influence + Speed）轉換回正規化三次貝茲曲線。
    /// 當 |deltaValue| < 1e-6 時安全回傳 linear，避免除以零。
    public static func bezierCurve(
        fromSpeedHandles handles: SpeedGraphHandles,
        deltaValue: Double,
        deltaTime: Double
    ) -> CubicBezierCurve {
        guard abs(deltaValue) > epsilon, abs(deltaTime) > epsilon else {
            return .linear
        }
        let i0 = handles.outInfluence.clamped(to: 0.01...1.0)
        let i1 = handles.inInfluence.clamped(to: 0.01...1.0)
        let factor = deltaTime / deltaValue

        let p1y = handles.outSpeed * factor * i0
        let p2y = 1.0 - handles.inSpeed * factor * i1

        return CubicBezierCurve(
            p1: Vec2(x: i0, y: p1y),
            p2: Vec2(x: 1.0 - i1, y: p2y)
        )
    }

    /// 由正規化三次貝茲曲線反推 Speed Graph 手把參數。
    public static func speedHandles(
        from curve: CubicBezierCurve,
        deltaValue: Double,
        deltaTime: Double
    ) -> SpeedGraphHandles {
        let i0 = curve.p1.x.clamped(to: 0.01...1.0)
        let i1 = (1.0 - curve.p2.x).clamped(to: 0.01...1.0)

        guard abs(deltaValue) > epsilon, abs(deltaTime) > epsilon else {
            return SpeedGraphHandles(
                outInfluence: i0,
                outSpeed: 0.0,
                inInfluence: i1,
                inSpeed: 0.0
            )
        }

        let invFactor = deltaValue / deltaTime
        let s0 = (curve.p1.y / i0) * invFactor
        let s1 = ((1.0 - curve.p2.y) / i1) * invFactor

        return SpeedGraphHandles(
            outInfluence: i0,
            outSpeed: s0,
            inInfluence: i1,
            inSpeed: s1
        )
    }
}
