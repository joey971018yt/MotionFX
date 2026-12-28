import Foundation
import EditorCore
import EffectRegistry

public struct PresetApplyResult: Sendable, Equatable {
    public let appliedEffectCount: Int
    public let warnings: [ArchiveWarning]

    public init(appliedEffectCount: Int, warnings: [ArchiveWarning]) {
        self.appliedEffectCount = appliedEffectCount
        self.warnings = warnings
    }
}

/// 將解壓驗證後的 PresetPayload 套用至目標 Layer（支援相對時間拉伸與播放頭錨定）。
public enum PresetApplier {
    @discardableResult
    public static func apply(
        preset: PresetPayload,
        to layer: inout Layer,
        playheadTime: RationalTime? = nil,
        registry: EffectRegistry = .shared
    ) -> PresetApplyResult {
        let clipDurationSeconds = max(layer.outPoint.seconds - layer.inPoint.seconds, 1e-4)
        let refDurationSeconds = max(preset.referenceDuration.seconds, 1e-4)
        let timeScaleFactor: Double = {
            switch preset.durationMode {
            case .stretchToClip:
                return clipDurationSeconds / refDurationSeconds
            case .preserveTiming:
                return 1.0
            }
        }()

        let baseOffsetSeconds: Double = {
            switch preset.anchor {
            case .clipStart:
                return max(0.0, layer.inPoint.seconds - layer.startTime.seconds)
            case .playhead:
                let target = playheadTime ?? layer.inPoint
                return max(0.0, target.seconds - layer.startTime.seconds)
            }
        }()

        var warnings: [ArchiveWarning] = []
        var appended: [EffectInstance] = []
        appended.reserveCapacity(preset.effects.count)

        for fx in preset.effects {
            if registry.descriptor(for: fx.effectID) == nil {
                warnings.append(.unknownEffectPreserved(fx.effectID))
            }

            var remappedParams: [String: AnimatableProperty<PropertyValue>] = [:]
            for (key, prop) in fx.parameters {
                let shiftedKeyframes = prop.keyframes.map { kf -> Keyframe<PropertyValue> in
                    let newSeconds = baseOffsetSeconds + kf.time.seconds * timeScaleFactor
                    return Keyframe(
                        id: UUID(),
                        time: RationalTime.fromSeconds(newSeconds),
                        value: kf.value,
                        interpolation: kf.interpolation,
                        handleLock: kf.handleLock,
                        inInfluence: kf.inInfluence,
                        outInfluence: kf.outInfluence
                    )
                }
                remappedParams[key] = AnimatableProperty(
                    staticValue: prop.staticValue,
                    keyframes: shiftedKeyframes,
                    modifier: prop.modifier
                )
            }

            appended.append(
                EffectInstance(
                    id: UUID(),
                    effectID: fx.effectID,
                    displayName: fx.displayName,
                    isEnabled: fx.isEnabled,
                    parameters: remappedParams
                )
            )
        }

        layer.effects.append(contentsOf: appended)
        return PresetApplyResult(appliedEffectCount: appended.count, warnings: warnings)
    }
}
