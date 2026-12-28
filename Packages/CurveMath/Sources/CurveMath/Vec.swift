import Foundation

/// 2D 雙精度向量，用於位置、錨點、縮放與貝茲控制點。
public struct Vec2: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public static let zero = Vec2(x: 0, y: 0)
    public static let one = Vec2(x: 1, y: 1)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    public static func * (lhs: Vec2, rhs: Double) -> Vec2 {
        Vec2(x: lhs.x * rhs, y: lhs.y * rhs)
    }

    public static func * (lhs: Double, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs * rhs.x, y: lhs * rhs.y)
    }

    public static func / (lhs: Vec2, rhs: Double) -> Vec2 {
        Vec2(x: lhs.x / rhs, y: lhs.y / rhs)
    }

    public func lerp(to target: Vec2, t: Double) -> Vec2 {
        Vec2(
            x: x + (target.x - x) * t,
            y: y + (target.y - y) * t
        )
    }

    public func clamped(minX: Double, maxX: Double, minY: Double, maxY: Double) -> Vec2 {
        Vec2(
            x: min(max(x, minX), maxX),
            y: min(max(y, minY), maxY)
        )
    }

    public func isApproximatelyEqual(to other: Vec2, tolerance: Double = 1e-6) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
    }
}

/// 3D 雙精度向量，用於色輪偏移、3D 參數與方向控制。
public struct Vec3: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var z: Double

    public static let zero = Vec3(x: 0, y: 0, z: 0)
    public static let one = Vec3(x: 1, y: 1, z: 1)

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static func + (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(x: lhs.x + rhs.x, y: lhs.y + rhs.y, z: lhs.z + rhs.z)
    }

    public static func - (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z)
    }

    public static func * (lhs: Vec3, rhs: Double) -> Vec3 {
        Vec3(x: lhs.x * rhs, y: lhs.y * rhs, z: lhs.z * rhs)
    }

    public func lerp(to target: Vec3, t: Double) -> Vec3 {
        Vec3(
            x: x + (target.x - x) * t,
            y: y + (target.y - y) * t,
            z: z + (target.z - z) * t
        )
    }
}

/// 線性空間 RGBA 色彩（支援 HDR 值 > 1.0）。
public struct RGBA: Codable, Sendable, Equatable, Hashable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
    public static let black = RGBA(r: 0, g: 0, b: 0, a: 1)
    public static let white = RGBA(r: 1, g: 1, b: 1, a: 1)

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public func lerp(to target: RGBA, t: Double) -> RGBA {
        RGBA(
            r: r + (target.r - r) * t,
            g: g + (target.g - g) * t,
            b: b + (target.b - b) * t,
            a: a + (target.a - a) * t
        )
    }
}

public extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }

    func lerp(to target: Double, t: Double) -> Double {
        self + (target - self) * t
    }
}
