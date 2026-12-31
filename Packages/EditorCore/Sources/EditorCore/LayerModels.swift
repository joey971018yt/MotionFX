import Foundation
import CurveMath

public enum LayerType: String, Codable, Sendable {
    case video, image, solid, shape, text, audio, null, adjustment, precomp
}

public enum BlendMode: String, Codable, Sendable, CaseIterable {
    case normal, add, screen, multiply, overlay, softLight, hardLight
    case lighten, darken, difference, exclusion, colorDodge, colorBurn
}

/// 圖層四邊裁切比例（0.0 ~ 0.95）。
public struct LayerCrop: Codable, Sendable, Equatable {
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double

    public static let zero = LayerCrop()

    public var isZero: Bool {
        top <= 1e-6 && bottom <= 1e-6 && left <= 1e-6 && right <= 1e-6
    }

    public init(
        top: Double = 0.0,
        bottom: Double = 0.0,
        left: Double = 0.0,
        right: Double = 0.0
    ) {
        self.top = top.clamped(to: 0.0...0.95)
        self.bottom = bottom.clamped(to: 0.0...0.95)
        self.left = left.clamped(to: 0.0...0.95)
        self.right = right.clamped(to: 0.0...0.95)
    }

    private enum CodingKeys: String, CodingKey {
        case top, bottom, left, right
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let t = try container.decodeIfPresent(Double.self, forKey: .top) ?? 0.0
        let b = try container.decodeIfPresent(Double.self, forKey: .bottom) ?? 0.0
        let l = try container.decodeIfPresent(Double.self, forKey: .left) ?? 0.0
        let r = try container.decodeIfPresent(Double.self, forKey: .right) ?? 0.0
        self.init(top: t, bottom: b, left: l, right: r)
    }
}

public struct TransformState: Codable, Sendable, Equatable {
    /// 為 true 時，Position 改讀 positionX / positionY，方便分別繪製 X/Y 速度曲線。
    public var separateDimensions: Bool
    public var position: AnimatableProperty<Vec2>
    public var positionX: AnimatableProperty<Double>
    public var positionY: AnimatableProperty<Double>
    /// 自訂旋轉錨點相對於素材中心點的偏移量（文字預設跟隨可見字形中心）。
    public var anchorPoint: AnimatableProperty<Vec2>
    /// Distinguish an explicitly chosen (0, 0) from an untouched legacy text anchor.
    public var customTextAnchor: Bool?
    /// 為 true 時，Scale 改讀 scaleX / scaleY，方便分別調整與繪製 X/Y 縮放速度曲線。
    public var separateScaleDimensions: Bool
    /// 縮放百分比（預設 100%, 100%）
    public var scale: AnimatableProperty<Vec2>
    public var scaleX: AnimatableProperty<Double>
    public var scaleY: AnimatableProperty<Double>
    public var uniformScaleLocked: Bool
    /// 旋轉角度（Degrees）
    public var rotation: AnimatableProperty<Double>
    /// 不透明度（0...100）
    public var opacity: AnimatableProperty<Double>
    public var shutterAngleOverride: Double?
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var crop: LayerCrop

    public init(
        separateDimensions: Bool = false,
        position: AnimatableProperty<Vec2> = AnimatableProperty(staticValue: Vec2(x: 0, y: 0)),
        positionX: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0),
        positionY: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0),
        anchorPoint: AnimatableProperty<Vec2> = AnimatableProperty(staticValue: Vec2(x: 0, y: 0)),
        separateScaleDimensions: Bool = false,
        scale: AnimatableProperty<Vec2> = AnimatableProperty(staticValue: Vec2(x: 100, y: 100)),
        scaleX: AnimatableProperty<Double> = AnimatableProperty(staticValue: 100),
        scaleY: AnimatableProperty<Double> = AnimatableProperty(staticValue: 100),
        uniformScaleLocked: Bool = true,
        rotation: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0),
        opacity: AnimatableProperty<Double> = AnimatableProperty(staticValue: 100),
        shutterAngleOverride: Double? = nil,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        crop: LayerCrop = .zero
    ) {
        self.separateDimensions = separateDimensions
        self.position = position
        self.positionX = positionX
        self.positionY = positionY
        self.anchorPoint = anchorPoint
        self.separateScaleDimensions = separateScaleDimensions
        self.scale = scale
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.uniformScaleLocked = uniformScaleLocked
        self.rotation = rotation
        self.opacity = opacity
        self.shutterAngleOverride = shutterAngleOverride
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.crop = crop
    }

    private enum CodingKeys: String, CodingKey {
        case separateDimensions
        case position
        case positionX
        case positionY
        case anchorPoint, customTextAnchor
        case separateScaleDimensions
        case scale
        case scaleX
        case scaleY
        case uniformScaleLocked
        case rotation
        case opacity
        case shutterAngleOverride
        case flipHorizontal
        case flipVertical
        case crop
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.separateDimensions = try container.decode(Bool.self, forKey: .separateDimensions)
        self.position = try container.decode(AnimatableProperty<Vec2>.self, forKey: .position)
        self.positionX = try container.decode(AnimatableProperty<Double>.self, forKey: .positionX)
        self.positionY = try container.decode(AnimatableProperty<Double>.self, forKey: .positionY)
        self.customTextAnchor = try container.decodeIfPresent(Bool.self, forKey: .customTextAnchor)
        self.anchorPoint = try container.decode(AnimatableProperty<Vec2>.self, forKey: .anchorPoint)
        let decodedScale = try container.decode(AnimatableProperty<Vec2>.self, forKey: .scale)
        self.scale = decodedScale
        self.separateScaleDimensions = try container.decodeIfPresent(Bool.self, forKey: .separateScaleDimensions) ?? false
        self.scaleX = try container.decodeIfPresent(AnimatableProperty<Double>.self, forKey: .scaleX)
            ?? AnimatableProperty(staticValue: decodedScale.staticValue.x)
        self.scaleY = try container.decodeIfPresent(AnimatableProperty<Double>.self, forKey: .scaleY)
            ?? AnimatableProperty(staticValue: decodedScale.staticValue.y)
        self.uniformScaleLocked = try container.decode(Bool.self, forKey: .uniformScaleLocked)
        self.rotation = try container.decode(AnimatableProperty<Double>.self, forKey: .rotation)
        self.opacity = try container.decode(AnimatableProperty<Double>.self, forKey: .opacity)
        self.shutterAngleOverride = try container.decodeIfPresent(Double.self, forKey: .shutterAngleOverride)
        self.flipHorizontal = try container.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        self.flipVertical = try container.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        self.crop = try container.decodeIfPresent(LayerCrop.self, forKey: .crop) ?? .zero
    }

    public func evaluatedPosition(at time: RationalTime) -> Vec2 {
        if separateDimensions {
            return Vec2(x: positionX.evaluate(at: time), y: positionY.evaluate(at: time))
        }
        return position.evaluate(at: time)
    }

    public func evaluatedScale(at time: RationalTime) -> Vec2 {
        if separateScaleDimensions {
            return Vec2(x: scaleX.evaluate(at: time), y: scaleY.evaluate(at: time))
        }
        return scale.evaluate(at: time)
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

    /// 切換縮放 X/Y 分離時自動同步既有關鍵幀，避免遺失動畫。
    public mutating func setSeparateScaleDimensions(_ separate: Bool) {
        guard separate != separateScaleDimensions else { return }
        if separate {
            scaleX = AnimatableProperty(
                staticValue: scale.staticValue.x,
                keyframes: scale.keyframes.map {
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
            scaleY = AnimatableProperty(
                staticValue: scale.staticValue.y,
                keyframes: scale.keyframes.map {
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
            uniformScaleLocked = false
        } else {
            let xByTime = Dictionary(scaleX.keyframes.map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
            let yByTime = Dictionary(scaleY.keyframes.map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
            let allTimes = Set(scaleX.keyframes.map(\.time) + scaleY.keyframes.map(\.time)).sorted()
            let merged = allTimes.map { t -> Keyframe<Vec2> in
                let source = xByTime[t] ?? yByTime[t]
                return Keyframe(
                    time: t,
                    value: Vec2(x: scaleX.evaluate(at: t), y: scaleY.evaluate(at: t)),
                    interpolation: source?.interpolation ?? .bezier,
                    handleLock: source?.handleLock ?? .smooth,
                    inInfluence: source?.inInfluence ?? Vec2(x: 0.33, y: 1.0),
                    outInfluence: source?.outInfluence ?? Vec2(x: 0.33, y: 0.0)
                )
            }
            scale = AnimatableProperty(
                staticValue: Vec2(x: scaleX.staticValue, y: scaleY.staticValue),
                keyframes: merged
            )
        }
        separateScaleDimensions = separate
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
    public var handleLock: HandleLockMode = .smooth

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
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  outputTime: try c.decode(RationalTime.self, forKey: .outputTime),
                  speed: try c.decode(Double.self, forKey: .speed),
                  inInfluence: try c.decode(Vec2.self, forKey: .inInfluence),
                  outInfluence: try c.decode(Vec2.self, forKey: .outInfluence))
        handleLock = try c.decodeIfPresent(HandleLockMode.self, forKey: .handleLock) ?? .smooth
    }
}

public enum CurveSpeedStyle: String, Codable, Sendable, CaseIterable {
    case simpleCapCut, proAE
}

public struct SimpleSpeedPoint: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var normalizedTime: Double
    public var speed: Double

    public init(id: UUID = UUID(), normalizedTime: Double, speed: Double) {
        self.id = id
        self.normalizedTime = normalizedTime.clamped(to: 0...1)
        self.speed = speed.clamped(to: 0.1...10)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
                  normalizedTime: try c.decodeIfPresent(Double.self, forKey: .normalizedTime) ?? 0,
                  speed: try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1)
    }
}

public struct TimeRemapTrack: Codable, Sendable, Equatable {
    public var curveStyle: CurveSpeedStyle
    public var simplePresetID: String?
    public var simplePoints: [SimpleSpeedPoint]
    public var logarithmicSimpleSpeed = true
    public var usesProGraphScale = true
    // Source seconds, independent of output duration and the parked linear stretch.
    public var sourceHead: Double?
    public var sourceSpan: Double?
    public var savedMode: TimeRemapMode?
    public var mode: TimeRemapMode
    public var speedPoints: [SpeedPoint]
    public var sourceTimeKeyframes: AnimatableProperty<Double>

    public init(
        mode: TimeRemapMode = .disabled,
        speedPoints: [SpeedPoint] = [],
        sourceTimeKeyframes: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0.0),
        curveStyle: CurveSpeedStyle? = nil,
        simplePresetID: String? = nil,
        simplePoints: [SimpleSpeedPoint] = []
    ) {
        self.curveStyle = curveStyle ?? (speedPoints.isEmpty && mode != .keyframeMap ? .simpleCapCut : .proAE)
        self.simplePresetID = simplePresetID
        self.simplePoints = simplePoints
        self.mode = mode
        self.speedPoints = speedPoints.sorted { $0.outputTime < $1.outputTime }
        self.sourceTimeKeyframes = sourceTimeKeyframes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(mode: try c.decodeIfPresent(TimeRemapMode.self, forKey: .mode) ?? .disabled,
                  speedPoints: try c.decodeIfPresent([SpeedPoint].self, forKey: .speedPoints) ?? [],
                  sourceTimeKeyframes: try c.decodeIfPresent(AnimatableProperty<Double>.self, forKey: .sourceTimeKeyframes) ?? .init(staticValue: 0),
                  curveStyle: try c.decodeIfPresent(CurveSpeedStyle.self, forKey: .curveStyle) ?? .proAE,
                  simplePresetID: try c.decodeIfPresent(String.self, forKey: .simplePresetID),
                  simplePoints: try c.decodeIfPresent([SimpleSpeedPoint].self, forKey: .simplePoints) ?? [])
        // Older projects retain their original timing until the simple curve is edited.
        logarithmicSimpleSpeed = try c.decodeIfPresent(Bool.self, forKey: .logarithmicSimpleSpeed) ?? simplePoints.isEmpty
        usesProGraphScale = try c.decodeIfPresent(Bool.self, forKey: .usesProGraphScale) ?? speedPoints.isEmpty
        sourceHead = try c.decodeIfPresent(Double.self, forKey: .sourceHead)
        sourceSpan = try c.decodeIfPresent(Double.self, forKey: .sourceSpan)
        savedMode = try c.decodeIfPresent(TimeRemapMode.self, forKey: .savedMode)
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
    public var isEnabled: Bool
    public var geometry: MaskGeometry?

    public init(
        id: UUID = UUID(),
        name: String = "遮罩 1",
        mode: MaskBlendMode = .add,
        isInverted: Bool = false,
        feather: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0.0),
        opacity: AnimatableProperty<Double> = AnimatableProperty(staticValue: 100.0),
        expansion: AnimatableProperty<Double> = AnimatableProperty(staticValue: 0.0),
        path: AnimatableProperty<BezierShapePath> = .init(staticValue: .init(vertices: [])),
        isEnabled: Bool = true,
        geometry: MaskGeometry? = nil
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.isInverted = isInverted
        self.feather = feather
        self.opacity = opacity
        self.expansion = expansion
        self.path = path
        self.isEnabled = isEnabled
        self.geometry = geometry
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        mode = try c.decode(MaskBlendMode.self, forKey: .mode)
        isInverted = try c.decode(Bool.self, forKey: .isInverted)
        feather = try c.decode(AnimatableProperty<Double>.self, forKey: .feather)
        opacity = try c.decode(AnimatableProperty<Double>.self, forKey: .opacity)
        expansion = try c.decode(AnimatableProperty<Double>.self, forKey: .expansion)
        path = try c.decode(AnimatableProperty<BezierShapePath>.self, forKey: .path)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        geometry = try c.decodeIfPresent(MaskGeometry.self, forKey: .geometry)
    }
}

extension EffectInstance {
    public var usesSourceFrames: Bool { effectID == "fx.text_animator" || effectID == "fx.echo" }
    public var hasAutomaticProgress: Bool {
        effectID.hasPrefix("transition.") || effectID == "fx.text_animator" || effectID == "fx.light_sweep"
    }
    public func canAttachSource(to layer: Layer?) -> Bool {
        guard usesSourceFrames else { return true }
        guard let layer, layer.type == (effectID == "fx.echo" ? .video : .text) else { return false }
        return !layer.effects.contains { $0.effectID == effectID }
    }
}

public struct EffectInstance: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var effectID: String
    public var displayName: String?
    public var isEnabled: Bool
    public var parameters: [String: AnimatableProperty<PropertyValue>]
    public var isEffectMaskEnabled: Bool
    public var effectMasks: [EffectMask]
    public var effectOpacity: AnimatableProperty<Double>
    public var linkedLayerMaskIDs: [UUID]

    public init(
        id: UUID = UUID(),
        effectID: String,
        displayName: String? = nil,
        isEnabled: Bool = true,
        parameters: [String: AnimatableProperty<PropertyValue>] = [:],
        isEffectMaskEnabled: Bool = false,
        effectMasks: [EffectMask] = [],
        effectOpacity: AnimatableProperty<Double> = .init(staticValue: 100),
        linkedLayerMaskIDs: [UUID] = []
    ) {
        self.id = id
        self.effectID = effectID
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.parameters = parameters
        self.isEffectMaskEnabled = isEffectMaskEnabled
        self.effectMasks = effectMasks
        self.effectOpacity = effectOpacity
        self.linkedLayerMaskIDs = linkedLayerMaskIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        effectID = try c.decode(String.self, forKey: .effectID)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        parameters = try c.decode([String: AnimatableProperty<PropertyValue>].self, forKey: .parameters)
        isEffectMaskEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEffectMaskEnabled) ?? false
        effectMasks = try c.decodeIfPresent([EffectMask].self, forKey: .effectMasks) ?? []
        effectOpacity = try c.decodeIfPresent(AnimatableProperty<Double>.self, forKey: .effectOpacity) ?? .init(staticValue: 100)
        linkedLayerMaskIDs = try c.decodeIfPresent([UUID].self, forKey: .linkedLayerMaskIDs) ?? []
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

/// Optional layout for text layers. Older projects keep their centered, unoutlined layout.
public struct TextLayerStyle: Codable, Sendable, Equatable {
    public enum Placement: String, Codable, Sendable { case top, center, bottom }
    public enum Alignment: String, Codable, Sendable { case left, center, right }
    public var alignment: Alignment
    public var placement: Placement
    public var outlined: Bool
    public var fontAssetID: UUID?

    public init(placement: Placement = .center, outlined: Bool = false, fontAssetID: UUID? = nil,
                alignment: Alignment = .center) {
        self.alignment = alignment
        self.placement = placement
        self.outlined = outlined
        self.fontAssetID = fontAssetID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alignment = try c.decodeIfPresent(Alignment.self, forKey: .alignment) ?? .center
        placement = try c.decodeIfPresent(Placement.self, forKey: .placement) ?? .center
        outlined = try c.decodeIfPresent(Bool.self, forKey: .outlined) ?? false
        fontAssetID = try c.decodeIfPresent(UUID.self, forKey: .fontAssetID)
    }
}

/// Editable text properties independent of timing, effects and transforms.
public struct TextLayerValues: Equatable, Sendable {
    public var content: String
    public var fontName: String
    public var size: Double
    public var color: RGBA
    public var style: TextLayerStyle

    public init?(_ layer: Layer) {
        guard case let .text(content, fontName, size, color) = layer.payload else { return nil }
        self.content = content
        self.fontName = fontName
        self.size = size
        self.color = color
        style = layer.textStyle ?? .init()
    }

    public func apply(to layer: inout Layer) {
        guard layer.type == .text, !layer.isLocked, size.isFinite else { return }
        if case let .text(previous, _, _, _) = layer.payload, previous != content {
            let label = content.trimmingCharacters(in: .whitespacesAndNewlines)
            layer.name = label.isEmpty ? "文字" : String(label.prefix(32)).replacingOccurrences(of: "\n", with: " ")
        }
        layer.payload = .text(content: content, fontName: fontName, fontSize: min(800, max(4, size)), color: color)
        layer.textStyle = style
    }
}

extension Layer {
    public var canTransition: Bool { type != .adjustment && type != .audio && type != .null }

    public func transitionProgress(from start: RationalTime, to end: RationalTime) -> AnimatableProperty<PropertyValue> {
        .init(staticValue: .double(100), keyframes: [
            Keyframe(time: start - startTime, value: .double(0), interpolation: .bezier),
            Keyframe(time: end - startTime, value: .double(100), interpolation: .bezier)
        ])
    }

    public static func subtitle(in comp: Composition, at time: RationalTime) -> Layer {
        let duration = RationalTime.fromSeconds(3)
        let start = time < comp.duration ? max(.zero, time) : max(.zero, comp.duration - duration)
        let size = min(800, max(12, (Double(min(comp.width, comp.height)) * 0.06).rounded()))
        return Layer(name: "文字", type: .text, inPoint: start, outPoint: min(comp.duration, start + duration),
                     startTime: start, payload: .text(content: "文字", fontName: "NotoSansTC", fontSize: size, color: .white),
                     textStyle: .init(placement: .bottom, outlined: true))
    }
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
    public var textStyle: TextLayerStyle?
    /// Derived from the current font and composition. Never persist layout in a project.
    public var subtitleLayout: SubtitleLayout?
    public var payload: LayerPayload
    public var isReversed: Bool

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
        payload: LayerPayload,
        textStyle: TextLayerStyle? = nil,
        isReversed: Bool = false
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
        self.textStyle = textStyle
        self.isReversed = isReversed
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case type
        case parentID
        case inPoint
        case outPoint
        case startTime
        case stretch
        case blendMode
        case isEnabled
        case isLocked
        case isSolo
        case isMotionBlurEnabled
        case transform
        case timeRemap
        case frameInterpolation
        case masks
        case effects
        case textStyle
        case payload
        case isReversed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.type = try container.decode(LayerType.self, forKey: .type)
        self.parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        self.inPoint = try container.decode(RationalTime.self, forKey: .inPoint)
        self.outPoint = try container.decode(RationalTime.self, forKey: .outPoint)
        self.startTime = try container.decode(RationalTime.self, forKey: .startTime)
        self.stretch = try container.decode(Double.self, forKey: .stretch)
        self.blendMode = try container.decode(BlendMode.self, forKey: .blendMode)
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        self.isLocked = try container.decode(Bool.self, forKey: .isLocked)
        self.isSolo = try container.decode(Bool.self, forKey: .isSolo)
        self.isMotionBlurEnabled = try container.decode(Bool.self, forKey: .isMotionBlurEnabled)
        self.transform = try container.decode(TransformState.self, forKey: .transform)
        self.timeRemap = try container.decodeIfPresent(TimeRemapTrack.self, forKey: .timeRemap)
        self.frameInterpolation = try container.decode(FrameInterpolationConfig.self, forKey: .frameInterpolation)
        self.masks = try container.decode([MaskPath].self, forKey: .masks)
        self.effects = try container.decode([EffectInstance].self, forKey: .effects)
        self.textStyle = try container.decodeIfPresent(TextLayerStyle.self, forKey: .textStyle)
        self.payload = try container.decode(LayerPayload.self, forKey: .payload)
        self.isReversed = try container.decodeIfPresent(Bool.self, forKey: .isReversed) ?? false
    }

    public func isActive(at compositionTime: RationalTime) -> Bool {
        isEnabled && compositionTime >= inPoint && compositionTime < outPoint
    }
}
