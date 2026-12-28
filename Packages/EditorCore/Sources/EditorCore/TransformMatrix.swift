import Foundation
import CurveMath

/// Row-major 3x3 2D 仿射變換矩陣。
public struct Matrix3x3: Sendable, Equatable {
    public var m00: Double, m01: Double, m02: Double
    public var m10: Double, m11: Double, m12: Double
    public var m20: Double, m21: Double, m22: Double

    public static let identity = Matrix3x3(
        1, 0, 0,
        0, 1, 0,
        0, 0, 1
    )

    public init(
        _ m00: Double, _ m01: Double, _ m02: Double,
        _ m10: Double, _ m11: Double, _ m12: Double,
        _ m20: Double, _ m21: Double, _ m22: Double
    ) {
        self.m00 = m00; self.m01 = m01; self.m02 = m02
        self.m10 = m10; self.m11 = m11; self.m12 = m12
        self.m20 = m20; self.m21 = m21; self.m22 = m22
    }

    public static func translation(x: Double, y: Double) -> Matrix3x3 {
        Matrix3x3(
            1, 0, x,
            0, 1, y,
            0, 0, 1
        )
    }

    public static func scale(x: Double, y: Double) -> Matrix3x3 {
        Matrix3x3(
            x, 0, 0,
            0, y, 0,
            0, 0, 1
        )
    }

    public static func rotation(degrees: Double) -> Matrix3x3 {
        let rad = degrees * .pi / 180.0
        let c = cos(rad)
        let s = sin(rad)
        return Matrix3x3(
            c, -s, 0,
            s,  c, 0,
            0,  0, 1
        )
    }

    public static func * (lhs: Matrix3x3, rhs: Matrix3x3) -> Matrix3x3 {
        Matrix3x3(
            lhs.m00 * rhs.m00 + lhs.m01 * rhs.m10 + lhs.m02 * rhs.m20,
            lhs.m00 * rhs.m01 + lhs.m01 * rhs.m11 + lhs.m02 * rhs.m21,
            lhs.m00 * rhs.m02 + lhs.m01 * rhs.m12 + lhs.m02 * rhs.m22,

            lhs.m10 * rhs.m00 + lhs.m11 * rhs.m10 + lhs.m12 * rhs.m20,
            lhs.m10 * rhs.m01 + lhs.m11 * rhs.m11 + lhs.m12 * rhs.m21,
            lhs.m10 * rhs.m02 + lhs.m11 * rhs.m12 + lhs.m12 * rhs.m22,

            lhs.m20 * rhs.m00 + lhs.m21 * rhs.m10 + lhs.m22 * rhs.m20,
            lhs.m20 * rhs.m01 + lhs.m21 * rhs.m11 + lhs.m22 * rhs.m21,
            lhs.m20 * rhs.m02 + lhs.m21 * rhs.m12 + lhs.m22 * rhs.m22
        )
    }

    public func transformPoint(_ point: Vec2) -> Vec2 {
        Vec2(
            x: m00 * point.x + m01 * point.y + m02,
            y: m10 * point.x + m11 * point.y + m12
        )
    }
}

/// 解析圖層局部矩陣與含 Parenting 階層的世界矩陣（附環狀參照保護）。
public enum LayerTransformResolver {
    public static func localMatrix(for layer: Layer, at compositionTime: RationalTime) -> Matrix3x3 {
        let localTime = compositionTime - layer.startTime
        let pos = layer.transform.evaluatedPosition(at: localTime)
        let anchor = layer.transform.anchorPoint.evaluate(at: localTime)
        let scalePercent = layer.transform.scale.evaluate(at: localTime)
        let rotationDeg = layer.transform.rotation.evaluate(at: localTime)

        let tPos = Matrix3x3.translation(x: pos.x, y: pos.y)
        let tRot = Matrix3x3.rotation(degrees: rotationDeg)
        let tScale = Matrix3x3.scale(x: scalePercent.x / 100.0, y: scalePercent.y / 100.0)
        let tAnchor = Matrix3x3.translation(x: -anchor.x, y: -anchor.y)

        return tPos * tRot * tScale * tAnchor
    }

    public static func worldMatrix(
        for layerID: UUID,
        in layers: [Layer],
        at compositionTime: RationalTime
    ) -> Matrix3x3 {
        let lookup = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0) })
        var visited = Set<UUID>()
        return resolveWorldMatrix(
            layerID: layerID,
            lookup: lookup,
            at: compositionTime,
            visited: &visited
        )
    }

    private static func resolveWorldMatrix(
        layerID: UUID,
        lookup: [UUID: Layer],
        at compositionTime: RationalTime,
        visited: inout Set<UUID>
    ) -> Matrix3x3 {
        guard !visited.contains(layerID), let layer = lookup[layerID] else {
            return .identity
        }
        visited.insert(layerID)
        let local = localMatrix(for: layer, at: compositionTime)
        guard let parentID = layer.parentID else {
            return local
        }
        let parentWorld = resolveWorldMatrix(
            layerID: parentID,
            lookup: lookup,
            at: compositionTime,
            visited: &visited
        )
        return parentWorld * local
    }
}
