import Foundation
import EditorCore

public enum EffectCategory: String, Codable, Sendable, CaseIterable {
    case transition
    case distort
    case blur
    case color
    case stylize
    case generate
    case keying
    case upscale
    case time
}

public enum ParameterType: String, Codable, Sendable {
    case float
    case angle
    case vec2
    case vec3
    case color
    case bool
    case enumChoice
    case resource
}

public struct ParameterDescriptor: Codable, Sendable, Equatable {
    public let key: String
    public let displayName: String
    public let type: ParameterType
    public let defaultValue: PropertyValue
    public let minValue: Double?
    public let maxValue: Double?
    public let enumOptions: [String]?
    public let unitLabel: String?
    public let isAnimatable: Bool

    public init(
        key: String,
        displayName: String,
        type: ParameterType,
        defaultValue: PropertyValue,
        minValue: Double? = nil,
        maxValue: Double? = nil,
        enumOptions: [String]? = nil,
        unitLabel: String? = nil,
        isAnimatable: Bool = true
    ) {
        self.key = key
        self.displayName = displayName
        self.type = type
        self.defaultValue = defaultValue
        self.minValue = minValue
        self.maxValue = maxValue
        self.enumOptions = enumOptions
        self.unitLabel = unitLabel
        self.isAnimatable = isAnimatable
    }

    public func matchesValueType(_ value: PropertyValue) -> Bool {
        switch (type, value) {
        case (.float, .double), (.angle, .double),
             (.vec2, .vec2), (.vec3, .vec3),
             (.color, .color), (.bool, .bool),
             (.enumChoice, .enumIndex), (.resource, .resourceRef):
            return true
        default:
            return false
        }
    }
}

public struct EffectDescriptor: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let category: EffectCategory
    public let displayName: String
    public let searchAliases: [String]
    public let minTier: HardwareTier
    public let milestone: String
    public let parameters: [ParameterDescriptor]

    public init(
        id: String,
        category: EffectCategory,
        displayName: String,
        searchAliases: [String] = [],
        minTier: HardwareTier = .tierC,
        milestone: String = "M3",
        parameters: [ParameterDescriptor]
    ) {
        self.id = id
        self.category = category
        self.displayName = displayName
        self.searchAliases = searchAliases
        self.minTier = minTier
        self.milestone = milestone
        self.parameters = parameters
    }
}

/// 單一影格求值後的特效參數集合，傳遞給 MetalEffectKernel 使用。
public struct EvaluatedEffectParams: Sendable, Equatable {
    public let effectID: String
    public let values: [String: PropertyValue]

    public init(effectID: String, values: [String: PropertyValue]) {
        self.effectID = effectID
        self.values = values
    }

    public func double(_ key: String, default fallback: Double = 0.0) -> Double {
        values[key]?.doubleValue ?? fallback
    }

    public func bool(_ key: String, default fallback: Bool = false) -> Bool {
        values[key]?.boolValue ?? fallback
    }

    public func string(_ key: String, default fallback: String = "") -> String {
        values[key]?.enumValue ?? fallback
    }
}

/// One track interval for 0…1, then one per power of ten. Mirror around zero.
public struct EffectSliderScale: Sendable {
    private let range: ClosedRange<Double>
    private let lower: Double
    private let upper: Double

    public init(_ range: ClosedRange<Double>) {
        self.range = range
        lower = Self.coordinate(range.lowerBound)
        upper = Self.coordinate(range.upperBound)
    }

    private static func coordinate(_ value: Double) -> Double {
        guard abs(value) > 1 else { return value }
        let magnitude = 1 + log10(abs(value))
        return value < 0 ? -magnitude : magnitude
    }

    public func position(of value: Double) -> Double {
        guard upper > lower else { return 0 }
        let clamped = min(range.upperBound, max(range.lowerBound, value))
        return (Self.coordinate(clamped) - lower) / (upper - lower)
    }

    public func value(at position: Double) -> Double {
        if position <= 0 { return range.lowerBound }
        if position >= 1 { return range.upperBound }
        let coordinate = lower + position * (upper - lower)
        if abs(coordinate) <= 1 { return coordinate }
        let magnitude = pow(10.0, abs(coordinate) - 1)
        return coordinate < 0 ? -magnitude : magnitude
    }

    public func adjusted(_ origin: Double, by fraction: Double) -> Double {
        if fraction == 0 { return min(range.upperBound, max(range.lowerBound, origin)) }
        return value(at: position(of: origin) + fraction)
    }

    /// Include partial outer intervals when bounds are not powers of ten.
    public var tickPositions: [Double] {
        guard upper > lower else { return [0] }
        let interior = stride(from: floor(lower) + 1, to: upper, by: 1).map {
            ($0 - lower) / (upper - lower)
        }
        return [0] + interior + [1]
    }
}
