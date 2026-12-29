import Foundation
import CurveMath

public extension Project {
    @discardableResult
    mutating func createCompoundClip(selected ids: Set<UUID>) -> UUID? {
        guard let index = compositions.firstIndex(where: { $0.id == activeCompositionID }) else { return nil }
        let parent = compositions[index]
        var selected = parent.layers.filter { ids.contains($0.id) }
        guard selected.count >= 2, selected.count == ids.count,
              let insert = parent.layers.firstIndex(where: { ids.contains($0.id) }),
              let start = selected.map(\.inPoint).min(), let end = selected.map(\.outPoint).max() else { return nil }
        var n = 1
        while compositions.contains(where: { $0.name == "複合片段 \(n)" }) { n += 1 }
        for i in selected.indices {
            selected[i].shiftClip(by: .zero - start)
            if let id = selected[i].parentID, !ids.contains(id) { selected[i].parentID = nil }
        }
        let child = Composition(name: "複合片段 \(n)", width: parent.width, height: parent.height,
            fps: parent.fps, duration: max(.fromSeconds(1 / max(1, parent.fps)), end - start),
            backgroundColor: .clear, isMotionBlurEnabled: parent.isMotionBlurEnabled,
            shutterAngle: parent.shutterAngle, previewSamplesPerFrame: parent.previewSamplesPerFrame,
            exportSamplesPerFrame: parent.exportSamplesPerFrame, layers: selected)
        let wrapper = Layer(name: child.name, type: .precomp, inPoint: start, outPoint: end,
                            startTime: start, payload: .precomp(compositionID: child.id))
        var kept = parent.layers.filter { !ids.contains($0.id) }
        for i in kept.indices {
            if let id = kept[i].parentID, ids.contains(id) { kept[i].parentID = nil }
        }
        kept.insert(wrapper, at: insert)
        compositions[index].layers = kept
        compositions.append(child)
        return wrapper.id
    }
}

/// Each occurrence of a nested composition has its own time mapping. Only
/// ancestors of this occurrence are excluded, so repeated children still mix.
public struct AudioLayerPath: Sendable {
    public let layer: Layer
    public let assetID: UUID
    public let volumeDB: Double
    public let parents: [ClipTimeMap]

    public func localTime(at seconds: Double) -> Double? {
        var t = seconds
        for parent in parents {
            guard t >= parent.start && t < parent.end else { return nil }
            t = parent.childSeconds(at: t)
        }
        return t >= layer.inPoint.seconds && t < layer.outPoint.seconds ? t : nil
    }

    public static func collect(_ root: Composition, in compositions: [Composition]) -> [AudioLayerPath] {
        var result: [AudioLayerPath] = []
        func visit(_ comp: Composition, parents: [ClipTimeMap], visited: Set<UUID>) {
            guard parents.count <= 4, !visited.contains(comp.id) else { return }
            let solo = comp.layers.contains { $0.isEnabled && $0.isSolo }
            for layer in comp.layers where layer.isEnabled && (!solo || layer.isSolo) && layer.outPoint > layer.inPoint {
                switch layer.payload {
                case let .audio(id, volume):
                    result.append(Self(layer: layer, assetID: id, volumeDB: volume, parents: parents))
                case let .video(id, _):
                    result.append(Self(layer: layer, assetID: id, volumeDB: 0, parents: parents))
                case let .precomp(id):
                    if let child = compositions.first(where: { $0.id == id }) {
                        let map = ClipTimeMap(layer, duration: child.duration.seconds)
                        visit(child, parents: parents + [map], visited: visited.union([comp.id]))
                    }
                default: break
                }
            }
        }
        visit(root, parents: [], visited: [])
        return result
    }
}
