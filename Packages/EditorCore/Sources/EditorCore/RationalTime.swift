import Foundation

/// 高精度有理數時間（預設 timescale = 60000，可整除 24/25/30/50/60/120 fps）。
public struct RationalTime: Codable, Sendable, Equatable, Hashable, Comparable {
    public static let defaultTimescale: Int32 = 60_000
    public static let zero = RationalTime(value: 0, timescale: defaultTimescale)

    public var value: Int64
    public var timescale: Int32

    public init(value: Int64, timescale: Int32 = RationalTime.defaultTimescale) {
        precondition(timescale > 0, "RationalTime timescale must be positive")
        self.value = value
        self.timescale = timescale
    }

    public static func fromSeconds(_ seconds: Double, timescale: Int32 = RationalTime.defaultTimescale) -> RationalTime {
        let clampedScale = max(1, timescale)
        let scaled = (seconds * Double(clampedScale)).rounded()
        return RationalTime(value: Int64(scaled), timescale: clampedScale)
    }

    public var seconds: Double {
        Double(value) / Double(timescale)
    }

    public func normalized() -> RationalTime {
        guard value != 0 else { return RationalTime(value: 0, timescale: 1) }
        let g = Self.gcd(abs(value), Int64(timescale))
        return RationalTime(value: value / g, timescale: Int32(Int64(timescale) / g))
    }

    public func converted(to newTimescale: Int32) -> RationalTime {
        guard newTimescale != timescale else { return self }
        let scaled = (Double(value) * Double(newTimescale) / Double(timescale)).rounded()
        return RationalTime(value: Int64(scaled), timescale: newTimescale)
    }

    public static func < (lhs: RationalTime, rhs: RationalTime) -> Bool {
        if lhs.timescale == rhs.timescale {
            return lhs.value < rhs.value
        }
        return lhs.seconds < rhs.seconds
    }

    public static func == (lhs: RationalTime, rhs: RationalTime) -> Bool {
        if lhs.timescale == rhs.timescale {
            return lhs.value == rhs.value
        }
        let a = lhs.normalized()
        let b = rhs.normalized()
        return a.value == b.value && a.timescale == b.timescale
    }

    public func hash(into hasher: inout Hasher) {
        let norm = normalized()
        hasher.combine(norm.value)
        hasher.combine(norm.timescale)
    }

    public static func + (lhs: RationalTime, rhs: RationalTime) -> RationalTime {
        let targetScale = max(lhs.timescale, rhs.timescale)
        let a = lhs.converted(to: targetScale)
        let b = rhs.converted(to: targetScale)
        return RationalTime(value: a.value + b.value, timescale: targetScale)
    }

    public static func - (lhs: RationalTime, rhs: RationalTime) -> RationalTime {
        let targetScale = max(lhs.timescale, rhs.timescale)
        let a = lhs.converted(to: targetScale)
        let b = rhs.converted(to: targetScale)
        return RationalTime(value: a.value - b.value, timescale: targetScale)
    }

    private static func gcd(_ a: Int64, _ b: Int64) -> Int64 {
        var x = a
        var y = b
        while y != 0 {
            let r = x % y
            x = y
            y = r
        }
        return max(1, x)
    }
}

public struct TimeRange: Codable, Sendable, Equatable, Hashable {
    public var start: RationalTime
    public var duration: RationalTime

    public init(start: RationalTime, duration: RationalTime) {
        self.start = start
        self.duration = duration
    }

    public var end: RationalTime {
        start + duration
    }

    public func contains(_ time: RationalTime) -> Bool {
        time >= start && time < end
    }
}

public struct BeatMarker: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var time: RationalTime
    public var label: String?
    public var isAutoDetected: Bool
    public var colorHex: String
    public var sourceLayerID: UUID?

    public init(
        id: UUID = UUID(),
        time: RationalTime,
        label: String? = nil,
        isAutoDetected: Bool = false,
        colorHex: String = "#FF453A",
        sourceLayerID: UUID? = nil
    ) {
        self.id = id
        self.time = time
        self.label = label
        self.isAutoDetected = isAutoDetected
        self.colorHex = colorHex
        self.sourceLayerID = sourceLayerID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case time
        case label
        case isAutoDetected
        case colorHex
        case sourceLayerID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.time = try container.decode(RationalTime.self, forKey: .time)
        self.label = try container.decodeIfPresent(String.self, forKey: .label)
        self.isAutoDetected = try container.decodeIfPresent(Bool.self, forKey: .isAutoDetected) ?? false
        self.colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#FF453A"
        self.sourceLayerID = try container.decodeIfPresent(UUID.self, forKey: .sourceLayerID)
    }
}
