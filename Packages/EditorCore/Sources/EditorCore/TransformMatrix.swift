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

/// 影片／圖片圖層對應至合成畫布的基準自適應擬合參數。
public struct LayerBaseFit: Sendable, Equatable {
    public let scale: Double
    public let offsetX: Double
    public let offsetY: Double
    public let fittedSize: Vec2
    public let usesAutoFit: Bool

    public init(
        scale: Double,
        offsetX: Double,
        offsetY: Double,
        fittedSize: Vec2,
        usesAutoFit: Bool
    ) {
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.fittedSize = fittedSize
        self.usesAutoFit = usesAutoFit
    }
}

/// 解析圖層局部矩陣與含 Parenting 階層的世界矩陣（附環狀參照保護）。
public enum LayerTransformResolver {
    public static func localMatrix(for layer: Layer, at compositionTime: RationalTime) -> Matrix3x3 {
        let localTime = compositionTime - layer.startTime
        let pos = layer.transform.evaluatedPosition(at: localTime)
        let anchor = layer.transform.anchorPoint.evaluate(at: localTime)
        let scalePercent = layer.transform.evaluatedScale(at: localTime)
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

    /// 計算圖層在局部座標中的原始邏輯尺寸（像素），供選取框、吸附與貼合畫布使用。
    public static func logicalSize(
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = []
    ) -> Vec2 {
        let compFallback = Vec2(x: Double(max(1, composition.width)), y: Double(max(1, composition.height)))
        switch layer.payload {
        case .solid(_, let width, let height):
            return Vec2(x: Double(max(1, width)), y: Double(max(1, height)))
        case .video(let assetID, _):
            if let asset = assetsByID[assetID], let w = asset.width, let h = asset.height, w > 0, h > 0 {
                return Vec2(x: Double(w), y: Double(h))
            }
            return compFallback
        case .image(let assetID):
            if let asset = assetsByID[assetID], let w = asset.width, let h = asset.height, w > 0, h > 0 {
                let maxDim = 4096.0
                let dw = Double(w)
                let dh = Double(h)
                let largest = max(dw, dh)
                if largest > maxDim {
                    let ratio = maxDim / largest
                    return Vec2(x: max(1.0, (dw * ratio).rounded()), y: max(1.0, (dh * ratio).rounded()))
                }
                return Vec2(x: dw, y: dh)
            }
            return compFallback
        case .precomp(let compID):
            if let subComp = allCompositions.first(where: { $0.id == compID }) {
                return Vec2(x: Double(max(1, subComp.width)), y: Double(max(1, subComp.height)))
            }
            return compFallback
        case .shape, .text, .adjustment, .null, .audio:
            return compFallback
        }
    }

    /// 計算影片／圖片圖層對應至合成畫布的自適應擬合參數（非影片／圖片圖層維持原始像素座標）。
    public static func baseFitParams(
        for layer: Layer,
        in composition: Composition,
        sourceSize: Vec2
    ) -> LayerBaseFit {
        guard layer.type == .video || layer.type == .image else {
            return LayerBaseFit(
                scale: 1.0,
                offsetX: 0.0,
                offsetY: 0.0,
                fittedSize: sourceSize,
                usesAutoFit: false
            )
        }
        let srcW = max(1.0, sourceSize.x)
        let srcH = max(1.0, sourceSize.y)
        let compW = Double(max(1, composition.width))
        let compH = Double(max(1, composition.height))
        let srcAspect = srcW / srcH
        let compAspect = compW / compH
        let fitScale: Double
        if abs(srcAspect - compAspect) / max(compAspect, 1e-6) <= 0.015 {
            fitScale = max(compW / srcW, compH / srcH)
        } else {
            fitScale = min(compW / srcW, compH / srcH)
        }
        let fittedW = srcW * fitScale
        let fittedH = srcH * fitScale
        let offsetX = (compW - fittedW) * 0.5
        let offsetY = (compH - fittedH) * 0.5
        return LayerBaseFit(
            scale: fitScale,
            offsetX: offsetX,
            offsetY: offsetY,
            fittedSize: Vec2(x: fittedW, y: fittedH),
            usesAutoFit: true
        )
    }

    /// 取得套用基準自適應擬合後的圖層尺寸（像素），供貼合／填滿畫布換算縮放百分比使用。
    public static func baseFittedSize(
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = []
    ) -> Vec2 {
        let sourceSize = logicalSize(
            for: layer,
            in: composition,
            assetsByID: assetsByID,
            allCompositions: allCompositions
        )
        return baseFitParams(for: layer, in: composition, sourceSize: sourceSize).fittedSize
    }

    /// 將圖層原始內容像素座標映射至合成世界座標（影片／圖片自動套用畫布置中擬合並以畫布中心為縮放旋轉樞紐）。
    public static func contentToWorldMatrix(
        for layer: Layer,
        in composition: Composition,
        sourceSize: Vec2,
        at compositionTime: RationalTime
    ) -> Matrix3x3 {
        let world = worldMatrix(for: layer.id, in: composition.layers, at: compositionTime)
        let fit = baseFitParams(for: layer, in: composition, sourceSize: sourceSize)
        guard fit.usesAutoFit else {
            return world
        }
        let baseFit = Matrix3x3.translation(x: fit.offsetX, y: fit.offsetY)
            * Matrix3x3.scale(x: fit.scale, y: fit.scale)
        let pivotX = Double(max(1, composition.width)) * 0.5
        let pivotY = Double(max(1, composition.height)) * 0.5
        return Matrix3x3.translation(x: pivotX, y: pivotY)
            * world
            * Matrix3x3.translation(x: -pivotX, y: -pivotY)
            * baseFit
    }

    /// 計算圖層在世界（合成畫布）空間中的四角與 AABB（含裁切比例與 Parenting）。
    public static func worldBounds(
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = [],
        at compositionTime: RationalTime
    ) -> LayerBounds {
        let size = logicalSize(
            for: layer,
            in: composition,
            assetsByID: assetsByID,
            allCompositions: allCompositions
        )
        let crop = layer.transform.crop
        let x0 = size.x * crop.left
        let x1 = size.x * max(crop.left, 1.0 - crop.right)
        let y0 = size.y * crop.top
        let y1 = size.y * max(crop.top, 1.0 - crop.bottom)

        let world = contentToWorldMatrix(
            for: layer,
            in: composition,
            sourceSize: size,
            at: compositionTime
        )
        let localCorners = [
            Vec2(x: x0, y: y0),
            Vec2(x: x1, y: y0),
            Vec2(x: x1, y: y1),
            Vec2(x: x0, y: y1)
        ]
        let transformed = localCorners.map { world.transformPoint($0) }
        let xs = transformed.map(\.x)
        let ys = transformed.map(\.y)
        return LayerBounds(
            minX: xs.min() ?? 0,
            maxX: xs.max() ?? 0,
            minY: ys.min() ?? 0,
            maxY: ys.max() ?? 0,
            corners: transformed
        )
    }

    /// 將畫布世界座標的位移向量轉換為圖層局部 `position` 的位移量（正確處理父層旋轉／縮放）。
    public static func worldDeltaToLocalDelta(
        _ worldDelta: Vec2,
        for layer: Layer,
        in layers: [Layer],
        at compositionTime: RationalTime
    ) -> Vec2 {
        guard let parentID = layer.parentID else {
            return worldDelta
        }
        let parentWorld = worldMatrix(for: parentID, in: layers, at: compositionTime)
        let det = parentWorld.m00 * parentWorld.m11 - parentWorld.m01 * parentWorld.m10
        guard abs(det) > 1e-8 else {
            return worldDelta
        }
        let invDet = 1.0 / det
        return Vec2(
            x: (parentWorld.m11 * worldDelta.x - parentWorld.m01 * worldDelta.y) * invDet,
            y: (-parentWorld.m10 * worldDelta.x + parentWorld.m00 * worldDelta.y) * invDet
        )
    }
}

/// 圖層在世界空間中的真實四角與軸對齊包圍盒（AABB）。
public struct LayerBounds: Sendable, Equatable {
    public let minX: Double
    public let maxX: Double
    public let minY: Double
    public let maxY: Double
    public let corners: [Vec2]

    public var centerX: Double { (minX + maxX) * 0.5 }
    public var centerY: Double { (minY + maxY) * 0.5 }
    public var width: Double { max(0, maxX - minX) }
    public var height: Double { max(0, maxY - minY) }

    public init(minX: Double, maxX: Double, minY: Double, maxY: Double, corners: [Vec2]) {
        self.minX = minX
        self.maxX = maxX
        self.minY = minY
        self.maxY = maxY
        self.corners = corners
    }
}

/// 監視窗口辨識吸附輔助參考線。
public struct ViewportSnapGuide: Sendable, Equatable, Hashable {
    public enum Axis: String, Sendable, Equatable, Hashable {
        case vertical
        case horizontal
    }

    public enum Kind: String, Sendable, Equatable, Hashable {
        case leftEdge
        case centerX
        case rightEdge
        case topEdge
        case centerY
        case bottomEdge
    }

    public let axis: Axis
    public let kind: Kind
    public let position: Double

    public init(axis: Axis, kind: Kind, position: Double) {
        self.axis = axis
        self.kind = kind
        self.position = position
    }
}

/// 吸附運算結果：應施加的世界座標修正量與目前命中的輔助線。
public struct ViewportSnapResult: Sendable, Equatable {
    public let deltaX: Double
    public let deltaY: Double
    public let activeGuides: [ViewportSnapGuide]

    public init(deltaX: Double, deltaY: Double, activeGuides: [ViewportSnapGuide]) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.activeGuides = activeGuides
    }
}

/// 監視窗口 6 條基準線（四邊 + 水平/垂直中心線）自動磁吸引擎。
public enum ViewportSnapEngine {
    public static func snap(
        bounds: LayerBounds,
        compositionWidth: Double,
        compositionHeight: Double,
        threshold: Double
    ) -> ViewportSnapResult {
        let safeThreshold = max(0.0, threshold)
        let w = max(1.0, compositionWidth)
        let h = max(1.0, compositionHeight)

        let vTargets: [(ViewportSnapGuide.Kind, Double)] = [
            (.leftEdge, 0.0),
            (.centerX, w * 0.5),
            (.rightEdge, w)
        ]
        let vEdges = [bounds.minX, bounds.centerX, bounds.maxX]

        var bestDX = 0.0
        var bestVDist = safeThreshold + 1e-9
        var snappedV = false
        for (_, targetX) in vTargets {
            for edgeX in vEdges {
                let d = targetX - edgeX
                let ad = abs(d)
                if ad <= safeThreshold && ad < bestVDist {
                    bestVDist = ad
                    bestDX = d
                    snappedV = true
                }
            }
        }

        let hTargets: [(ViewportSnapGuide.Kind, Double)] = [
            (.topEdge, 0.0),
            (.centerY, h * 0.5),
            (.bottomEdge, h)
        ]
        let hEdges = [bounds.minY, bounds.centerY, bounds.maxY]

        var bestDY = 0.0
        var bestHDist = safeThreshold + 1e-9
        var snappedH = false
        for (_, targetY) in hTargets {
            for edgeY in hEdges {
                let d = targetY - edgeY
                let ad = abs(d)
                if ad <= safeThreshold && ad < bestHDist {
                    bestHDist = ad
                    bestDY = d
                    snappedH = true
                }
            }
        }

        var guides: [ViewportSnapGuide] = []
        let matchEps = 0.75
        if snappedV {
            let shiftedVEdges = vEdges.map { $0 + bestDX }
            for (kind, targetX) in vTargets {
                if shiftedVEdges.contains(where: { abs($0 - targetX) <= matchEps }) {
                    guides.append(ViewportSnapGuide(axis: .vertical, kind: kind, position: targetX))
                }
            }
        }
        if snappedH {
            let shiftedHEdges = hEdges.map { $0 + bestDY }
            for (kind, targetY) in hTargets {
                if shiftedHEdges.contains(where: { abs($0 - targetY) <= matchEps }) {
                    guides.append(ViewportSnapGuide(axis: .horizontal, kind: kind, position: targetY))
                }
            }
        }

        return ViewportSnapResult(deltaX: bestDX, deltaY: bestDY, activeGuides: guides)
    }
}

