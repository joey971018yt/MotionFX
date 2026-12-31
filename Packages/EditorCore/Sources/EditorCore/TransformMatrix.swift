import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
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

    public func linearTransform(_ vector: Vec2) -> Vec2 {
        Vec2(
            x: m00 * vector.x + m01 * vector.y,
            y: m10 * vector.x + m11 * vector.y
        )
    }

    public func inverted() -> Matrix3x3 {
        let det = m00 * m11 - m01 * m10
        guard abs(det) > 1e-10 else {
            return .identity
        }
        let invDet = 1.0 / det
        let i00 = m11 * invDet
        let i01 = -m01 * invDet
        let i10 = -m10 * invDet
        let i11 = m00 * invDet
        let i02 = -(i00 * m02 + i01 * m12)
        let i12 = -(i10 * m02 + i11 * m12)
        return Matrix3x3(
            i00, i01, i02,
            i10, i11, i12,
            0, 0, 1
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

public struct SubtitleLayout: Sendable, Equatable {
    public let bounds: CGRect
    public let center: Vec2

    public init(bounds: CGRect, width: Int, height: Int, crop: LayerCrop) {
        self.bounds = bounds
        let visible = Self.visibleRect(bounds, crop: crop)
        center = Vec2(x: (visible.midX - 0.5) * Double(width), y: (visible.midY - 0.5) * Double(height))
    }

    static func visibleRect(_ rect: CGRect, crop: LayerCrop) -> CGRect {
        let left = min(max(crop.left, rect.minX), 1 - crop.right)
        let top = min(max(crop.top, rect.minY), 1 - crop.bottom)
        return CGRect(x: left, y: top, width: max(0, min(rect.maxX, 1 - crop.right) - left),
                      height: max(0, min(rect.maxY, 1 - crop.bottom) - top))
    }
}

extension Layer {
    public var followsSubtitleCenter: Bool {
        type == .text && transform.customTextAnchor != true && transform.anchorPoint.keyframes.isEmpty
            && transform.anchorPoint.staticValue == Vec2(x: 0, y: 0)
    }

    public func resolvedAnchor(at localTime: RationalTime) -> Vec2 {
        if followsSubtitleCenter, let layout = subtitleLayout { return layout.center }
        return transform.anchorPoint.evaluate(at: localTime)
    }
}

/// 解析圖層局部矩陣與含 Parenting 階層的世界矩陣（附環狀參照保護）。
public enum LayerTransformResolver {
    public static func localMatrix(for layer: Layer, at compositionTime: RationalTime) -> Matrix3x3 {
        let localTime = compositionTime - layer.startTime
        let pos = layer.transform.evaluatedPosition(at: localTime)
        let anchor = layer.resolvedAnchor(at: localTime)
        let scalePercent = layer.transform.evaluatedScale(at: localTime)
        let rotationDeg = layer.transform.rotation.evaluate(at: localTime)

        let tPos = Matrix3x3.translation(x: pos.x, y: pos.y)
        let tAnchorFwd = Matrix3x3.translation(x: anchor.x, y: anchor.y)
        let tRot = Matrix3x3.rotation(degrees: rotationDeg)
        let tAnchorBack = Matrix3x3.translation(x: -anchor.x, y: -anchor.y)
        let tScale = Matrix3x3.scale(x: scalePercent.x / 100.0, y: scalePercent.y / 100.0)

        // Text shares one pivot for both operations. Other layers still scale at their media center.
        if layer.type == .text {
            return tPos * tAnchorFwd * tRot * tScale * tAnchorBack
        }
        return tPos * tAnchorFwd * tRot * tAnchorBack * tScale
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

    public static func videoSourceSize(_ asset: AssetReference?) -> (width: Int, height: Int)? {
        guard let w = asset?.width, let h = asset?.height, w > 0, h > 0 else { return nil }
        return (w, h)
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
            if let size = videoSourceSize(assetsByID[assetID]) {
                return Vec2(x: Double(size.width), y: Double(size.height))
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

    /// 計算圖層在未套用 transform 前的素材中心點（位於擬合後畫布空間）。
    public static func mediaCenterPivot(
        for layer: Layer,
        in composition: Composition,
        sourceSize: Vec2
    ) -> Vec2 {
        let fit = baseFitParams(for: layer, in: composition, sourceSize: sourceSize)
        if fit.usesAutoFit {
            return Vec2(
                x: fit.offsetX + fit.fittedSize.x * 0.5,
                y: fit.offsetY + fit.fittedSize.y * 0.5
            )
        }
        return Vec2(
            x: max(1.0, sourceSize.x) * 0.5,
            y: max(1.0, sourceSize.y) * 0.5
        )
    }

    /// 計算圖層局部 transform 座標系映射至合成世界座標的父層／中心樞紐矩陣。
    public static func parentContextMatrix(
        for layer: Layer,
        in composition: Composition,
        sourceSize: Vec2,
        at compositionTime: RationalTime
    ) -> Matrix3x3 {
        let pivot = mediaCenterPivot(for: layer, in: composition, sourceSize: sourceSize)
        let tPivot = Matrix3x3.translation(x: pivot.x, y: pivot.y)
        guard let parentID = layer.parentID else {
            return tPivot
        }
        let parentWorld = worldMatrix(for: parentID, in: composition.layers, at: compositionTime)
        return tPivot * parentWorld
    }

    /// 將圖層原始內容像素座標映射至合成世界座標（文字使用字形中心或自訂錨點，影片／圖片自動套用畫布置中擬合）。
    public static func contentToWorldMatrix(
        for layer: Layer,
        in composition: Composition,
        sourceSize: Vec2,
        at compositionTime: RationalTime
    ) -> Matrix3x3 {
        let world = worldMatrix(for: layer.id, in: composition.layers, at: compositionTime)
        let fit = baseFitParams(for: layer, in: composition, sourceSize: sourceSize)
        let baseFit: Matrix3x3
        let pivot: Vec2
        if fit.usesAutoFit {
            baseFit = Matrix3x3.translation(x: fit.offsetX, y: fit.offsetY)
                * Matrix3x3.scale(x: fit.scale, y: fit.scale)
            pivot = Vec2(
                x: fit.offsetX + fit.fittedSize.x * 0.5,
                y: fit.offsetY + fit.fittedSize.y * 0.5
            )
        } else {
            baseFit = .identity
            pivot = Vec2(
                x: max(1.0, sourceSize.x) * 0.5,
                y: max(1.0, sourceSize.y) * 0.5
            )
        }
        return Matrix3x3.translation(x: pivot.x, y: pivot.y)
            * world
            * Matrix3x3.translation(x: -pivot.x, y: -pivot.y)
            * baseFit
    }

    /// 將錨點座標嚴格限制於預覽視窗 `[0, compositionWidth] × [0, compositionHeight]` 範圍內。
    public static func clampedAnchorToComposition(
        _ point: Vec2,
        compositionWidth: Double,
        compositionHeight: Double
    ) -> Vec2 {
        let w = max(1.0, compositionWidth)
        let h = max(1.0, compositionHeight)
        let x = point.x.isFinite ? min(max(point.x, 0.0), w) : w * 0.5
        let y = point.y.isFinite ? min(max(point.y, 0.0), h) : h * 0.5
        return Vec2(x: x, y: y)
    }

    /// 計算圖層目前旋轉錨點在合成世界座標中的位置（旋轉圖層時此座標保持不動）。
    public static func rotationAnchorInWorld(
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = [],
        at compositionTime: RationalTime
    ) -> Vec2 {
        let size = logicalSize(
            for: layer,
            in: composition,
            assetsByID: assetsByID,
            allCompositions: allCompositions
        )
        let localTime = compositionTime - layer.startTime
        let pos = layer.transform.evaluatedPosition(at: localTime)
        let anchor = layer.resolvedAnchor(at: localTime)
        let parentCtx = parentContextMatrix(
            for: layer,
            in: composition,
            sourceSize: size,
            at: compositionTime
        )
        return parentCtx.transformPoint(Vec2(x: pos.x + anchor.x, y: pos.y + anchor.y))
    }

    /// 移動旋轉錨點至指定的合成世界座標（強制限制於預覽視窗範圍內），並補償 `position` 使已旋轉畫面不發生視覺跳動。
    public static func resolveAnchorMove(
        toWorldPoint targetWorldPoint: Vec2,
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = [],
        at compositionTime: RationalTime
    ) -> (anchorPoint: Vec2, position: Vec2) {
        let clampedTarget = clampedAnchorToComposition(
            targetWorldPoint,
            compositionWidth: Double(composition.width),
            compositionHeight: Double(composition.height)
        )
        let size = logicalSize(
            for: layer,
            in: composition,
            assetsByID: assetsByID,
            allCompositions: allCompositions
        )
        let parentCtx = parentContextMatrix(
            for: layer,
            in: composition,
            sourceSize: size,
            at: compositionTime
        )
        let invParentCtx = parentCtx.inverted()
        let aLocal = invParentCtx.transformPoint(clampedTarget)

        let localTime = compositionTime - layer.startTime
        let oldPos = layer.transform.evaluatedPosition(at: localTime)
        let oldAnchor = layer.resolvedAnchor(at: localTime)
        let rotDeg = layer.transform.rotation.evaluate(at: localTime)

        if layer.type == .text {
            // Map the requested pivot through the old transform, then compensate translation.
            let scale = layer.transform.evaluatedScale(at: localTime)
            let delta = Vec2(x: aLocal.x - oldPos.x - oldAnchor.x, y: aLocal.y - oldPos.y - oldAnchor.y)
            let unrotated = Matrix3x3.rotation(degrees: -rotDeg).linearTransform(delta)
            let offset = Vec2(x: abs(scale.x) > 1e-6 ? unrotated.x * 100 / scale.x : 0,
                              y: abs(scale.y) > 1e-6 ? unrotated.y * 100 / scale.y : 0)
            let anchor = Vec2(x: oldAnchor.x + offset.x, y: oldAnchor.y + offset.y)
            let shift = Matrix3x3.rotation(degrees: rotDeg).linearTransform(
                Vec2(x: offset.x * scale.x / 100, y: offset.y * scale.y / 100))
            return (anchor, Vec2(x: oldPos.x + shift.x - offset.x, y: oldPos.y + shift.y - offset.y))
        }

        if abs(rotDeg) < 1e-6 {
            let newAnchor = Vec2(x: aLocal.x - oldPos.x, y: aLocal.y - oldPos.y)
            return (anchorPoint: newAnchor, position: oldPos)
        }

        let rotMat = Matrix3x3.rotation(degrees: rotDeg)
        let rotOldAnchor = rotMat.transformPoint(oldAnchor)
        let centerLocal = Vec2(
            x: oldPos.x + oldAnchor.x - rotOldAnchor.x,
            y: oldPos.y + oldAnchor.y - rotOldAnchor.y
        )
        let invRotMat = Matrix3x3.rotation(degrees: -rotDeg)
        let newAnchor = invRotMat.transformPoint(
            Vec2(x: aLocal.x - centerLocal.x, y: aLocal.y - centerLocal.y)
        )
        let newPos = Vec2(x: aLocal.x - newAnchor.x, y: aLocal.y - newAnchor.y)
        return (anchorPoint: newAnchor, position: newPos)
    }

    /// 取得目前圖層素材的 9 個旋轉錨點磁吸基準點（中心點、四頂點、四條邊中點）。
    public static func mediaAnchorSnapPoints(
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = [],
        at compositionTime: RationalTime
    ) -> [AnchorSnapPoint] {
        let bounds = worldBounds(
            for: layer,
            in: composition,
            assetsByID: assetsByID,
            allCompositions: allCompositions,
            at: compositionTime
        )
        guard bounds.corners.count == 4 else { return [] }
        let c0 = bounds.corners[0]
        let c1 = bounds.corners[1]
        let c2 = bounds.corners[2]
        let c3 = bounds.corners[3]

        let center = Vec2(
            x: (c0.x + c1.x + c2.x + c3.x) * 0.25,
            y: (c0.y + c1.y + c2.y + c3.y) * 0.25
        )
        let topCenter = Vec2(x: (c0.x + c1.x) * 0.5, y: (c0.y + c1.y) * 0.5)
        let rightCenter = Vec2(x: (c1.x + c2.x) * 0.5, y: (c1.y + c2.y) * 0.5)
        let bottomCenter = Vec2(x: (c2.x + c3.x) * 0.5, y: (c2.y + c3.y) * 0.5)
        let leftCenter = Vec2(x: (c3.x + c0.x) * 0.5, y: (c3.y + c0.y) * 0.5)

        return [
            AnchorSnapPoint(kind: .center, position: center),
            AnchorSnapPoint(kind: .topLeft, position: c0),
            AnchorSnapPoint(kind: .topRight, position: c1),
            AnchorSnapPoint(kind: .bottomRight, position: c2),
            AnchorSnapPoint(kind: .bottomLeft, position: c3),
            AnchorSnapPoint(kind: .topCenter, position: topCenter),
            AnchorSnapPoint(kind: .rightCenter, position: rightCenter),
            AnchorSnapPoint(kind: .bottomCenter, position: bottomCenter),
            AnchorSnapPoint(kind: .leftCenter, position: leftCenter)
        ]
    }

    /// 計算圖層在世界（合成畫布）空間中的四角與 AABB（含裁切比例與 Parenting）。
    public static func worldBounds(
        for layer: Layer,
        in composition: Composition,
        assetsByID: [UUID: AssetReference],
        allCompositions: [Composition] = [],
        at compositionTime: RationalTime,
        normalizedContentBounds: CGRect? = nil
    ) -> LayerBounds {
        let size = logicalSize(
            for: layer,
            in: composition,
            assetsByID: assetsByID,
            allCompositions: allCompositions
        )
        let crop = layer.transform.crop
        let rect = normalizedContentBounds ?? layer.subtitleLayout?.bounds ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let visible = SubtitleLayout.visibleRect(rect, crop: crop)
        let x0 = size.x * visible.minX
        let x1 = size.x * visible.maxX
        let y0 = size.y * visible.minY
        let y1 = size.y * visible.maxY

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

/// 旋轉錨點磁吸基準點（素材中心點、四頂點、四條邊中點，共九點）。
public struct AnchorSnapPoint: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, Equatable, Hashable, CaseIterable {
        case center
        case topLeft
        case topRight
        case bottomRight
        case bottomLeft
        case topCenter
        case rightCenter
        case bottomCenter
        case leftCenter

        public var displayName: String {
            switch self {
            case .center: return "素材中心點"
            case .topLeft: return "左上頂點"
            case .topRight: return "右上頂點"
            case .bottomRight: return "右下頂點"
            case .bottomLeft: return "左下頂點"
            case .topCenter: return "上邊中點"
            case .rightCenter: return "右邊中點"
            case .bottomCenter: return "下邊中點"
            case .leftCenter: return "左邊中點"
            }
        }
    }

    public let kind: Kind
    public let position: Vec2

    public init(kind: Kind, position: Vec2) {
        self.kind = kind
        self.position = position
    }
}

/// 旋轉錨點磁吸運算結果（座標必保證位於預覽視窗 `[0, compositionWidth] × [0, compositionHeight]` 內）。
public struct AnchorSnapResult: Sendable, Equatable {
    public let point: Vec2
    public let snappedTarget: AnchorSnapPoint?

    public init(point: Vec2, snappedTarget: AnchorSnapPoint?) {
        self.point = point
        self.snappedTarget = snappedTarget
    }
}

/// 旋轉錨點九點磁吸引擎（僅吸附落於預覽視窗範圍內的基準點，並嚴格夾緊輸出座標）。
public enum AnchorSnapEngine {
    public static func snap2D(
        point: Vec2,
        targets: [AnchorSnapPoint],
        compositionWidth: Double,
        compositionHeight: Double,
        threshold: Double
    ) -> AnchorSnapResult {
        let clampedInput = LayerTransformResolver.clampedAnchorToComposition(
            point,
            compositionWidth: compositionWidth,
            compositionHeight: compositionHeight
        )
        let w = max(1.0, compositionWidth)
        let h = max(1.0, compositionHeight)
        let safeThreshold = max(0.0, threshold)
        let eps = 1e-4

        var bestTarget: AnchorSnapPoint?
        var bestDist = safeThreshold + 1e-9

        for target in targets {
            guard target.position.x >= -eps,
                  target.position.x <= w + eps,
                  target.position.y >= -eps,
                  target.position.y <= h + eps else {
                continue
            }
            let dist = hypot(target.position.x - clampedInput.x, target.position.y - clampedInput.y)
            guard dist <= safeThreshold else { continue }
            let isBetter: Bool
            if abs(dist - bestDist) <= 1e-6 {
                isBetter = (target.kind == .center && bestTarget?.kind != .center)
            } else {
                isBetter = dist < bestDist
            }
            if isBetter {
                bestDist = dist
                bestTarget = target
            }
        }

        if let bestTarget {
            let snappedPoint = LayerTransformResolver.clampedAnchorToComposition(
                bestTarget.position,
                compositionWidth: w,
                compositionHeight: h
            )
            return AnchorSnapResult(
                point: snappedPoint,
                snappedTarget: AnchorSnapPoint(kind: bestTarget.kind, position: snappedPoint)
            )
        }
        return AnchorSnapResult(point: clampedInput, snappedTarget: nil)
    }

    public static func snapAxis(
        currentPoint: Vec2,
        isY: Bool,
        rawValue: Double,
        targets: [AnchorSnapPoint],
        compositionWidth: Double,
        compositionHeight: Double,
        threshold: Double
    ) -> AnchorSnapResult {
        let w = max(1.0, compositionWidth)
        let h = max(1.0, compositionHeight)
        let clampedCurrent = LayerTransformResolver.clampedAnchorToComposition(
            currentPoint,
            compositionWidth: w,
            compositionHeight: h
        )
        let safeRaw = isY
            ? (rawValue.isFinite ? min(max(rawValue, 0.0), h) : clampedCurrent.y)
            : (rawValue.isFinite ? min(max(rawValue, 0.0), w) : clampedCurrent.x)
        let candidate = isY
            ? Vec2(x: clampedCurrent.x, y: safeRaw)
            : Vec2(x: safeRaw, y: clampedCurrent.y)
        let safeThreshold = max(0.0, threshold)
        let otherAxisAffinity = max(1.5, safeThreshold)
        let eps = 1e-4

        var bestTarget: AnchorSnapPoint?
        var bestMatchesOtherAxis = false
        var bestAxisDist = safeThreshold + 1e-9
        var bestOtherDist = Double.greatestFiniteMagnitude

        for target in targets {
            guard target.position.x >= -eps,
                  target.position.x <= w + eps,
                  target.position.y >= -eps,
                  target.position.y <= h + eps else {
                continue
            }
            let axisDist = isY
                ? abs(target.position.y - safeRaw)
                : abs(target.position.x - safeRaw)
            guard axisDist <= safeThreshold else { continue }
            let otherDist = isY
                ? abs(target.position.x - clampedCurrent.x)
                : abs(target.position.y - clampedCurrent.y)
            let matchesOther = otherDist <= otherAxisAffinity

            let isBetter: Bool
            if matchesOther != bestMatchesOtherAxis {
                isBetter = matchesOther
            } else if abs(axisDist - bestAxisDist) <= 1e-6 {
                if abs(otherDist - bestOtherDist) <= 1e-6 {
                    isBetter = (target.kind == .center && bestTarget?.kind != .center)
                } else {
                    isBetter = otherDist < bestOtherDist
                }
            } else {
                isBetter = axisDist < bestAxisDist
            }

            if isBetter {
                bestMatchesOtherAxis = matchesOther
                bestAxisDist = axisDist
                bestOtherDist = otherDist
                bestTarget = target
            }
        }

        guard let bestTarget else {
            return AnchorSnapResult(point: candidate, snappedTarget: nil)
        }

        let snappedPoint = LayerTransformResolver.clampedAnchorToComposition(
            isY
                ? Vec2(x: clampedCurrent.x, y: bestTarget.position.y)
                : Vec2(x: bestTarget.position.x, y: clampedCurrent.y),
            compositionWidth: w,
            compositionHeight: h
        )
        let clampedTargetPos = LayerTransformResolver.clampedAnchorToComposition(
            bestTarget.position,
            compositionWidth: w,
            compositionHeight: h
        )
        let reportedTarget = AnchorSnapPoint(kind: bestTarget.kind, position: clampedTargetPos)
        return AnchorSnapResult(point: snappedPoint, snappedTarget: reportedTarget)
    }
}


