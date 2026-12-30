import Foundation
import CurveMath

public enum KeyframeInterpolation: String, Codable, Sendable {
    case linear
    case bezier
    case hold
}

public enum HandleLockMode: String, Codable, Sendable {
    case smooth
    case autoSmooth
    case broken
}

public enum LoopType: String, Codable, Sendable {
    case cycle
    case pingPong
    case offset
}

public enum FrequencyBand: String, Codable, Sendable {
    case bass
    case mid
    case treble
    case full
}

public enum ExpressionModifier: Codable, Sendable, Equatable, Hashable {
    case wiggle(frequency: Double, amplitude: Double, octaves: Int, seed: Int)
    case loopOut(type: LoopType, numKeyframes: Int)
    case audioReact(
        audioLayerID: UUID,
        band: FrequencyBand,
        sensitivity: Double,
        smoothing: Double,
        minValue: Double,
        maxValue: Double
    )
}

public struct BezierVertex: Codable, Sendable, Equatable, Hashable {
    public var position: Vec2
    public var inTangent: Vec2
    public var outTangent: Vec2

    public init(position: Vec2, inTangent: Vec2 = .zero, outTangent: Vec2 = .zero) {
        self.position = position
        self.inTangent = inTangent
        self.outTangent = outTangent
    }
}

public struct BezierShapePath: Codable, Sendable, Equatable, Hashable {
    public var vertices: [BezierVertex]
    public var isClosed: Bool

    public init(vertices: [BezierVertex], isClosed: Bool = true) {
        self.vertices = vertices
        self.isClosed = isClosed
    }
}

/// 統一泛型參數值（供 EffectInstance 與動態屬性序列化使用）。
public enum PropertyValue: Codable, Sendable, Equatable, Hashable {
    case double(Double)
    case vec2(Vec2)
    case vec3(Vec3)
    case color(RGBA)
    case bool(Bool)
    case enumIndex(String)
    case path(BezierShapePath)
    case resourceRef(String)

    public var doubleValue: Double? {
        if case .double(let v) = self { return v }
        return nil
    }

    public var vec2Value: Vec2? {
        if case .vec2(let v) = self { return v }
        return nil
    }

    public var colorValue: RGBA? {
        if case .color(let v) = self { return v }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var enumValue: String? {
        if case .enumIndex(let v) = self { return v }
        return nil
    }
}

public struct Keyframe<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var time: RationalTime
    public var value: T
    public var interpolation: KeyframeInterpolation
    public var handleLock: HandleLockMode
    /// 前一段進入當前幀的控制點（x ∈ [0, 1]）
    public var inInfluence: Vec2
    /// 當前幀離開往下一段的控制點（x ∈ [0, 1]）
    public var outInfluence: Vec2

    public init(
        id: UUID = UUID(),
        time: RationalTime,
        value: T,
        interpolation: KeyframeInterpolation = .bezier,
        handleLock: HandleLockMode = .smooth,
        inInfluence: Vec2 = Vec2(x: 0.33, y: 1.0),
        outInfluence: Vec2 = Vec2(x: 0.33, y: 0.0)
    ) {
        self.id = id
        self.time = time
        self.value = value
        self.interpolation = interpolation
        self.handleLock = handleLock
        self.inInfluence = inInfluence
        self.outInfluence = outInfluence
    }
}

public struct AnimatableProperty<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var staticValue: T
    public var keyframes: [Keyframe<T>]
    public var modifier: ExpressionModifier?

    public init(
        staticValue: T,
        keyframes: [Keyframe<T>] = [],
        modifier: ExpressionModifier? = nil
    ) {
        self.staticValue = staticValue
        self.keyframes = keyframes.sorted { $0.time < $1.time }
        self.modifier = modifier
    }

    public mutating func upsertKeyframe(_ keyframe: Keyframe<T>) {
        if let idx = keyframes.firstIndex(where: { $0.id == keyframe.id || $0.time == keyframe.time }) {
            keyframes[idx] = keyframe
        } else {
            keyframes.append(keyframe)
        }
        keyframes.sort { $0.time < $1.time }
    }

    public mutating func removeKeyframe(id: UUID) {
        keyframes.removeAll { $0.id == id }
    }

    fileprivate func bracket(at time: RationalTime) -> (k0: Keyframe<T>, k1: Keyframe<T>, progress: Double)? {
        guard keyframes.count >= 2 else { return nil }
        guard let first = keyframes.first, let last = keyframes.last else { return nil }
        if time <= first.time || time >= last.time { return nil }

        for i in 0..<(keyframes.count - 1) {
            let k0 = keyframes[i]
            let k1 = keyframes[i + 1]
            if time >= k0.time && time <= k1.time {
                let dt = max(k1.time.seconds - k0.time.seconds, 1e-9)
                let rawX = ((time.seconds - k0.time.seconds) / dt).clamped(to: 0.0...1.0)
                let progress: Double
                switch k0.interpolation {
                case .hold:
                    progress = 0.0
                case .linear:
                    progress = rawX
                case .bezier:
                    let curve = CubicBezierCurve.fromInfluences(
                        outInfluence: k0.outInfluence,
                        inInfluence: k1.inInfluence
                    )
                    progress = curve.evaluate(atX: rawX)
                }
                return (k0, k1, progress)
            }
        }
        return nil
    }
}

public extension AnimatableProperty where T == Double {
    func evaluate(at time: RationalTime) -> Double {
        guard let first = keyframes.first else { return staticValue }
        if time <= first.time { return first.value }
        if let last = keyframes.last, time >= last.time { return last.value }
        guard let (k0, k1, t) = bracket(at: time) else { return first.value }
        return k0.value.lerp(to: k1.value, t: t)
    }
}

public extension AnimatableProperty where T == Vec2 {
    func evaluate(at time: RationalTime) -> Vec2 {
        guard let first = keyframes.first else { return staticValue }
        if time <= first.time { return first.value }
        if let last = keyframes.last, time >= last.time { return last.value }
        guard let (k0, k1, t) = bracket(at: time) else { return first.value }
        return k0.value.lerp(to: k1.value, t: t)
    }
}

public extension AnimatableProperty where T == RGBA {
    func evaluate(at time: RationalTime) -> RGBA {
        guard let first = keyframes.first else { return staticValue }
        if time <= first.time { return first.value }
        if let last = keyframes.last, time >= last.time { return last.value }
        guard let (k0, k1, t) = bracket(at: time) else { return first.value }
        return k0.value.lerp(to: k1.value, t: t)
    }
}

public extension AnimatableProperty where T == PropertyValue {
    func evaluate(at time: RationalTime) -> PropertyValue {
        guard let first = keyframes.first else { return staticValue }
        if time <= first.time { return first.value }
        if let last = keyframes.last, time >= last.time { return last.value }
        guard let (k0, k1, t) = bracket(at: time) else { return first.value }

        switch (k0.value, k1.value) {
        case (.double(let a), .double(let b)):
            return .double(a.lerp(to: b, t: t))
        case (.vec2(let a), .vec2(let b)):
            return .vec2(a.lerp(to: b, t: t))
        case (.vec3(let a), .vec3(let b)):
            return .vec3(a.lerp(to: b, t: t))
        case (.color(let a), .color(let b)):
            return .color(a.lerp(to: b, t: t))
        default:
            return t < 1.0 ? k0.value : k1.value
        }
    }
}

public extension AnimatableProperty where T == BezierShapePath {
    func evaluate(at time: RationalTime) -> BezierShapePath {
        guard let first = keyframes.first else { return staticValue }
        if time <= first.time { return first.value }
        if let last = keyframes.last, time >= last.time { return last.value }
        guard let (a, b, t) = bracket(at: time) else { return first.value }
        guard a.value.vertices.count == b.value.vertices.count else { return t < 0.5 ? a.value : b.value }
        return BezierShapePath(vertices: zip(a.value.vertices, b.value.vertices).map { p, q in
            BezierVertex(position: p.position.lerp(to: q.position, t: t),
                         inTangent: p.inTangent.lerp(to: q.inTangent, t: t),
                         outTangent: p.outTangent.lerp(to: q.outTangent, t: t))
        }, isClosed: a.value.isClosed)
    }
}
