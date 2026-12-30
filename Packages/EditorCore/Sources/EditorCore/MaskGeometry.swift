import Foundation
import CurveMath

// Both stacks use the same shape, animation and boolean operations.
public typealias EffectMask = MaskPath

public enum MaskShapePreset: String, Codable, Sendable, CaseIterable {
    case rectangle, ellipse, polygon, freeform
}

public struct MaskGeometry: Codable, Sendable, Equatable {
    public var shape: MaskShapePreset
    public var center = AnimatableProperty(staticValue: Vec2(x: 0.5, y: 0.5))
    public var size = AnimatableProperty(staticValue: Vec2(x: 0.55, y: 0.55))
    public var rotation = AnimatableProperty(staticValue: 0.0)
    public var cornerRadius = AnimatableProperty(staticValue: 0.0)
    public var polygonSides = 5
    public var innerRadiusRatio = 1.0
    public var uniformSizeLocked = false
    public var freeformPath: AnimatableProperty<BezierShapePath>?

    public init(shape: MaskShapePreset = .ellipse) { self.shape = shape }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = try c.decodeIfPresent(MaskShapePreset.self, forKey: .shape) ?? shape
        center = try c.decodeIfPresent(AnimatableProperty<Vec2>.self, forKey: .center) ?? center
        size = try c.decodeIfPresent(AnimatableProperty<Vec2>.self, forKey: .size) ?? size
        rotation = try c.decodeIfPresent(AnimatableProperty<Double>.self, forKey: .rotation) ?? rotation
        cornerRadius = try c.decodeIfPresent(AnimatableProperty<Double>.self, forKey: .cornerRadius) ?? cornerRadius
        polygonSides = try c.decodeIfPresent(Int.self, forKey: .polygonSides) ?? polygonSides
        innerRadiusRatio = try c.decodeIfPresent(Double.self, forKey: .innerRadiusRatio) ?? innerRadiusRatio
        uniformSizeLocked = try c.decodeIfPresent(Bool.self, forKey: .uniformSizeLocked) ?? false
        freeformPath = try c.decodeIfPresent(AnimatableProperty<BezierShapePath>.self, forKey: .freeformPath)
    }

    public static let unitBox = BezierShapePath(vertices: [
        .init(position: .zero), .init(position: Vec2(x: 1, y: 0)),
        .init(position: Vec2(x: 1, y: 1)), .init(position: Vec2(x: 0, y: 1))
    ])

    /// Rotate in source pixels so an ellipse stays elliptical on non-square footage.
    public func path(at time: RationalTime, width: Double, height: Double) -> BezierShapePath {
        let c = center.evaluate(at: time), s = size.evaluate(at: time)
        let w = max(0.001, s.x * width), h = max(0.001, s.y * height)
        let angle = rotation.evaluate(at: time) * .pi / 180
        let co = cos(angle), si = sin(angle)
        func rotate(_ x: Double, _ y: Double) -> Vec2 {
            Vec2(x: (x * co - y * si) / max(1, width), y: (x * si + y * co) / max(1, height))
        }
        func vertex(_ x: Double, _ y: Double, _ ix: Double = 0, _ iy: Double = 0,
                    _ ox: Double = 0, _ oy: Double = 0) -> BezierVertex {
            let d = rotate(x - w / 2, y - h / 2)
            return BezierVertex(position: Vec2(x: c.x + d.x, y: c.y + d.y),
                                inTangent: rotate(ix, iy), outTangent: rotate(ox, oy))
        }
        var points: [BezierVertex] = []
        switch shape {
        case .rectangle, .ellipse:
            let r = min(max(0, cornerRadius.evaluate(at: time)), min(w, h) / 2)
            let x = shape == .ellipse ? w / 2 : r, y = shape == .ellipse ? h / 2 : r
            let a = x * 0.5522847498, b = y * 0.5522847498
            points = [vertex(x, 0, -a), vertex(w-x, 0, 0, 0, a),
                      vertex(w, y, 0, -b), vertex(w, h-y, 0, 0, 0, b),
                      vertex(w-x, h, a), vertex(x, h, 0, 0, -a),
                      vertex(0, h-y, 0, b), vertex(0, y, 0, 0, 0, -b)]
        case .polygon:
            let ratio = min(1, max(0.01, innerRadiusRatio))
            let count = min(12, max(3, polygonSides)) * (ratio < 1 ? 2 : 1)
            for i in 0..<count {
                let t = 2 * Double.pi * Double(i) / Double(count)
                let radius = i.isMultiple(of: 2) ? 1 : ratio
                points.append(vertex(w * (1 + radius * sin(t)) / 2, h * (1 - radius * cos(t)) / 2))
            }
        case .freeform:
            let path = freeformPath?.evaluate(at: time) ?? Self.unitBox
            points = path.vertices.map { p in
                vertex(p.position.x * w, p.position.y * h, p.inTangent.x * w, p.inTangent.y * h,
                       p.outTangent.x * w, p.outTangent.y * h)
            }
        }
        return BezierShapePath(vertices: points)
    }
}

public extension EffectInstance {
    func activeMasks(in layer: Layer) -> [MaskPath] {
        guard isEffectMaskEnabled else { return [] }
        return effectMasks.filter(\.isEnabled) + layer.masks.filter { $0.isEnabled && linkedLayerMaskIDs.contains($0.id) }
    }
}

public extension MaskPath {
    var isAnimatedMask: Bool {
        if !feather.keyframes.isEmpty || !opacity.keyframes.isEmpty || !expansion.keyframes.isEmpty { return true }
        guard let g = geometry else { return !path.keyframes.isEmpty }
        return !g.center.keyframes.isEmpty || !g.size.keyframes.isEmpty || !g.rotation.keyframes.isEmpty
            || !g.cornerRadius.keyframes.isEmpty || g.freeformPath?.keyframes.isEmpty == false
    }
}
