import Foundation
import EditorCore
import CurveMath

struct MaskSelection: Equatable {
    let effectID: UUID?
    let id: UUID

    func mask(in layer: Layer) -> MaskPath? {
        if let effectID {
            return layer.effects.first { $0.id == effectID }?.effectMasks.first { $0.id == id }
        }
        return layer.masks.first { $0.id == id }
    }

    func update(_ layer: inout Layer, _ body: (inout MaskPath) -> Void) {
        if let effectID {
            guard let e = layer.effects.firstIndex(where: { $0.id == effectID }),
                  let m = layer.effects[e].effectMasks.firstIndex(where: { $0.id == id }) else { return }
            body(&layer.effects[e].effectMasks[m])
        } else if let i = layer.masks.firstIndex(where: { $0.id == id }) {
            body(&layer.masks[i])
        }
    }
}

extension AnimatableProperty {
    mutating func writeMaskValue(_ value: T, at time: RationalTime) {
        staticValue = value
        guard !keyframes.isEmpty else { return }
        if let i = keyframes.firstIndex(where: { $0.time == time }) {
            keyframes[i].value = value
        } else {
            upsertKeyframe(Keyframe(time: time, value: value))
        }
    }

    mutating func toggleMaskKey(_ value: T, at time: RationalTime) {
        if let i = keyframes.firstIndex(where: { $0.time == time }) {
            staticValue = keyframes.remove(at: i).value
        } else {
            upsertKeyframe(Keyframe(time: time, value: value))
        }
    }
}

struct ColorPickerTarget: Equatable {
    let layerID: UUID
    let effectID: UUID
    let key: String
}

public struct CanvasSampleRequest: Sendable {
    let id = UUID()
    let target: ColorPickerTarget
    let uv: Vec2
    let commit: Bool
    let localTime: RationalTime
    let deliver: @MainActor @Sendable (UUID, [RGBA]) -> Void
}
