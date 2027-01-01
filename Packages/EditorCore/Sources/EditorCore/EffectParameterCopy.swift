import Foundation
import CurveMath

public extension Layer {
    /// The inspector reads from the top of the stack. Rendering still reads from the bottom.
    var inspectorEffects: ReversedCollection<[EffectInstance]> { effects.reversed() }

    enum PanelMove: Sendable {
        case up, down
        public var renderOffset: Int { self == .up ? 1 : -1 }
    }

    func canMovePanel(at index: Int, _ direction: PanelMove) -> Bool {
        guard effects.indices.contains(index), !effects[index].usesSourceFrames else { return false }
        let neighbor = index + direction.renderOffset
        return effects.indices.contains(neighbor) && !effects[neighbor].usesSourceFrames
    }
}

/// A value snapshot. Mask geometry and linked layer IDs belong to the destination.
public struct EffectParameterCopy: Sendable {
    private let source: EffectInstance
    private let localIn: RationalTime
    public var effectID: String { source.effectID }
    public var displayName: String? { source.displayName }

    public init(effect: EffectInstance, layer: Layer) {
        source = EffectInstance(effectID: effect.effectID, displayName: effect.displayName,
                                parameters: effect.parameters, effectOpacity: effect.effectOpacity)
        localIn = layer.inPoint - layer.startTime
    }

    public func canPaste(on layer: Layer, replacing id: UUID? = nil) -> Bool {
        guard !layer.isLocked, layer.type != .audio, layer.type != .null,
              !source.hasAutomaticProgress || layer.canTransition else { return false }
        if let id {
            return layer.effects.contains { $0.id == id && $0.effectID == effectID }
        }
        return source.canAttachSource(to: layer)
    }

    @discardableResult
    public func paste(on layer: inout Layer, replacing id: UUID? = nil) -> UUID? {
        guard canPaste(on: layer, replacing: id) else { return nil }
        let delta = (layer.inPoint - layer.startTime) - localIn
        let index = id.flatMap { id in layer.effects.firstIndex { $0.id == id } }
        var target = index.map { layer.effects[$0] } ??
            EffectInstance(effectID: effectID, displayName: displayName)
        target.parameters = source.parameters.mapValues { $0.copied(shiftingBy: delta) }
        target.effectOpacity = source.effectOpacity.copied(shiftingBy: delta)
        if let index {
            layer.effects[index] = target
        } else if target.usesSourceFrames {
            layer.effects.insert(target, at: 0)
        } else {
            layer.effects.append(target)
        }
        return target.id
    }
}

private extension AnimatableProperty {
    func copied(shiftingBy delta: RationalTime) -> Self {
        let frames = keyframes.map {
            Keyframe(time: $0.time + delta, value: $0.value, interpolation: $0.interpolation,
                     handleLock: $0.handleLock, inInfluence: $0.inInfluence, outInfluence: $0.outInfluence)
        }
        return Self(staticValue: staticValue, keyframes: frames, modifier: modifier)
    }
}
