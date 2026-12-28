import Foundation
import CurveMath

public enum LayerType: String, Codable, Sendable {
    case video, image, solid, shape, text, audio, null, adjustment, precomp
}

public enum BlendMode: String, Codable, Sendable, CaseIterable {
    case normal, add, screen, multiply, overlay, softLight, hardLight
    case lighten, darken, difference, exclusion, colorDodge, colorBurn
}

public struct TransformState: Codable, Sendable, Equatable {
    /// 為 true 時，Position 改讀 positionX / positionY，方便分別繪製 X/Y 速度曲線。
    public var separateDimensions: Bool
    public var position: AnimatableProperty<Vec2>
    public var positionX: AnimatableProperty<Double>
    public var positionY: AnimatableProperty<Double>
    public var anchorPoint: AnimatableProperty<Vec2>
    /// 縮放百分比（預設 100%, 100%）
    public var scale: AnimatableProperty<Vec2>
    public var uniformScaleLocked: Bool
    /// 旋轉角度（Degrees）
    public var rotation: AnimatableProperty<Double>
    /// 不透明度（0...100）
    public var opacity: AnimatableProperty<Double>
    public var shutterAngleOverride: Double?

    public init(
        separateDimensions: Bool = false,
        position: AnimatableProperty<Vec2> = AnimatableProperty(staticValue: Vec2(x: 0, y: 0)),
        positionX: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0),
        positionY: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0),
        anchorPoint: AnimatableProperty<Vec2> = AnimatableProperty(staticValue: Vec2(x: 0, y: 0)),
        scale: AnimatableProperty<Vec2> = AnimatableProperty(staticValue: Vec2(x: 100, y: 100)),
        uniformScaleLocked: Bool = true,
        rotation: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0),
        opacity: AnimatableProperty<Double> = AnimatableProperty(staticValue: 100),
        shutterAngleOverride: Double? = nil
    ) {
        self.separateDimensions = separateDimensions
        self.position = position
        self.positionX = positionX
        self.positionY = positionY
        self.anchorPoint = anchorPoint
        self.scale = scale
        self.uniformScaleLocked = uniformScaleLocked
        self.rotation = rotation
        self.opacity = opacity
        self.shutterAngleOverride = shutterAngleOverride
    }

    public func evaluatedPosition(at time: RationalTime) -> Vec2 {
        if separateDimensions {
            return Vec2(x: positionX.evaluate(at: time), y: positionY.evaluate(at: time))
        }
        return position.evaluate(at: time)
    }

    /// 切換 X/Y 分離時自動同步既有關鍵幀，避免遺失動畫。
    public mutating func setSeparateDimensions(_ separate: Bool) {
        guard separate != separateDimensions else { return }
        if separate {
            positionX = AnimatableProperty(
                staticValue: position.staticValue.x,
                keyframes: position.keyframes.map {
                    Keyframe(
                        id: UUID(),
                        time: $0.time,
                        value: $0.value.x,
                        interpolation: $0.interpolation,
                        handleLock: $0.handleLock,
                        inInfluence: $0.inInfluence,
                        outInfluence: $0.outInfluence
                    )
                }
            )
            positionY = AnimatableProperty(
                staticValue: position.staticValue.y,
                keyframes: position.keyframes.map {
                    Keyframe(
                        id: UUID(),
                        time: $0.time,
                        value: $0.value.y,
                        interpolation: $0.interpolation,
                        handleLock: $0.handleLock,
                        inInfluence: $0.inInfluence,
                        outInfluence: $0.outInfluence
                    )
                }
            )
        } else {
            let allTimes = Set(positionX.keyframes.map(\.time) + positionY.keyframes.map(\.time)).sorted()
            let merged = allTimes.map { t in
                Keyframe(
                    time: t,
                    value: Vec2(x: positionX.evaluate(at: t), y: positionY.evaluate(at: t))
                )
            }
            position = AnimatableProperty(
                staticValue: Vec2(x: positionX.staticValue, y: positionY.staticValue),
                keyframes: merged
            )
        }
        separateDimensions = separate
    }
}

public enum TimeRemapMode: String, Codable, Sendable {
    case disabled
    case speedRamp
    case keyframeMap
}

public struct SpeedPoint: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var outputTime: RationalTime
    public var speed: Double
    public var inInfluence: Vec2
    public var outInfluence: Vec2

    public init(
        id: UUID = UUID(),
        outputTime: RationalTime,
        speed: Double,
        inInfluence: Vec2 = Vec2(x: 0.33, y: 1.0),
        outInfluence: Vec2 = Vec2(x: 0.33, y: 0.0)
    ) {
        self.id = id
        self.outputTime = outputTime
        self.speed = speed
        self.inInfluence = inInfluence
        self.outInfluence = outInfluence
    }
}

public struct TimeRemapTrack: Codable, Sendable, Equatable {
    public var mode: TimeRemapMode
    public var speedPoints: [SpeedPoint]
    public var sourceTimeKeyframes: AnimatableProperty<Double>

    public init(
        mode: TimeRemapMode = .disabled,
        speedPoints: [SpeedPoint] = [],
        sourceTimeKeyframes: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0.0)
    ) {
        self.mode = mode
        self.speedPoints = speedPoints.sorted { $0.outputTime < $1.outputTime }
        self.sourceTimeKeyframes = sourceTimeKeyframes
    }
}

public enum MaskBlendMode: String, Codable, Sendable {
    case add, subtract, intersect
}

public struct MaskPath: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var mode: MaskBlendMode
    public var isInverted: Bool
    public var feather: AnimatableProperty<Double>
    public var opacity: AnimatableProperty<Double>
    public var expansion: AnimatableProperty<Double>
    public var path: AnimatableProperty<BezierShapePath>

    public init(
        id: UUID = UUID(),
        name: String = "遮罩 1",
        mode: MaskBlendMode = .add,
        isInverted: Bool = false,
        feather: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0.0),
        opacity: AnimatableProperty<Double> = AnimatableProperty(staticValue: 100.0),
        expansion: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0.0),
        path: AnimatableProperty<BezierShapePath>
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.isInverted = isInverted
        self.feather = feather
        self.opacity = opacity
        self.expansion = expansion
        self.path = path
    }
}

public struct EffectInstance: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var effectID: String
    public var displayName: String?
    public var isEnabled: Bool
    public var parameters: [String: AnimatableProperty<PropertyValue>]

    public init(
        id: UUID = UUID(),
        effectID: String,
        displayName: String? = nil,
        isEnabled: Bool = true,
        parameters: [String: AnimatableProperty<PropertyValue>] = [:]
    ) {
        self.id = id
        self.effectID = effectID
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.parameters = parameters
    }
}

public enum ShapeKind: String, Codable, Sendable {
    case rectangle, ellipse, star, customPath
}

public enum LayerPayload: Codable, Sendable, Equatable {
    case video(assetID: UUID, sourceDuration: RationalTime)
    case image(assetID: UUID)
    case solid(color: RGBA, width: Int, height: Int)
    case shape(kind: ShapeKind, fillColor: RGBA, strokeColor: RGBA, strokeWidth: Double)
    case text(content: String, fontName: String, fontSize: Double, color: RGBA)
    case audio(assetID: UUID, volumeDB: Double)
    case null
    case adjustment
    case precomp(compositionID: UUID)
}

public struct Layer: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var type: LayerType
    public var parentID: UUID?
    public var inPoint: RationalTime
    public var outPoint: RationalTime
    public var startTime: RationalTime
    public var stretch: Double
    public var blendMode: BlendMode
    public var isEnabled: Bool
    public var isLocked: Bool
    public var isSolo: Bool
    public var isMotionBlurEnabled: Bool
    public var transform: TransformState
    public var timeRemap: TimeRemapTrack?
    public var frameInterpolation: FrameInterpolationConfig
    public var masks: [MaskPath]
    public var effects: [EffectInstance]
    public var payload: LayerPayload

    public init(
        id: UUID = UUID(),
        name: String,
        type: LayerType,
        parentID: UUID? = nil,
        inPoint: RationalTime = .zero,
        outPoint: RationalTime = .fromSeconds(5.0),
        startTime: RationalTime = .zero,
        stretch: Double = 1.0,
        blendMode: BlendMode = .normal,
        isEnabled: Bool = true,
        isLocked: Bool = false,
        isSolo: Bool = false,
        isMotionBlurEnabled: Bool = false,
        transform: TransformState = TransformState(),
        timeRemap: TimeRemapTrack? = nil,
        frameInterpolation: FrameInterpolationConfig = FrameInterpolationConfig(),
        masks: [MaskPath] = [],
        effects: [EffectInstance] = [],
        payload: LayerPayload
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.parentID = parentID
        self.inPoint = inPoint
        self.outPoint = outPoint
        self.startTime = startTime
        self.stretch = stretch
        self.blendMode = blendMode
        self.isEnabled = isEnabled
        self.isLocked = isLocked
        self.isSolo = isSolo
        self.isMotionBlurEnabled = isMotionBlurEnabled
        self.transform = transform
        self.timeRemap = timeRemap
        self.frameInterpolation = frameInterpolation
        self.masks = masks
        self.effects = effects
        self.payload = payload
    }

    public func isActive(at compositionTime: RationalTime) -> Bool {
        isEnabled && compositionTime >= inPoint && compositionTime < outPoint
    }
}
