import Foundation
import EditorCore

public enum EffectValidationError: Error, Sendable, Equatable {
    case unknownEffectID(String)
    case unknownParameter(effectID: String, parameterKey: String)
    case typeMismatch(effectID: String, parameterKey: String, expected: ParameterType)
}

/// 插件式特效註冊表（Sendable，支援 ID 查詢、別名搜尋與實例驗證）。
public struct EffectRegistry: Sendable {
    public static let shared = EffectRegistry(descriptors: BuiltinEffectCatalog.all)

    public let allDescriptors: [EffectDescriptor]
    private let descriptorsByID: [String: EffectDescriptor]

    public init(descriptors: [EffectDescriptor]) {
        self.allDescriptors = descriptors
        var map: [String: EffectDescriptor] = [:]
        map.reserveCapacity(descriptors.count)
        for descriptor in descriptors {
            map[descriptor.id] = descriptor
        }
        self.descriptorsByID = map
    }

    public func descriptor(for id: String) -> EffectDescriptor? {
        descriptorsByID[id]
    }

    public func descriptors(in category: EffectCategory) -> [EffectDescriptor] {
        allDescriptors.filter { $0.category == category }
    }

    /// 依中文顯示名稱、英文 ID 與別名索引進行模糊搜尋並排序。
    public func search(query: String) -> [EffectDescriptor] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return allDescriptors }

        let scored: [(descriptor: EffectDescriptor, score: Int)] = allDescriptors.compactMap { desc in
            var bestScore = 0
            let name = desc.displayName.lowercased()
            let id = desc.id.lowercased()

            if name == trimmed || id == trimmed {
                bestScore = max(bestScore, 100)
            } else if name.contains(trimmed) {
                bestScore = max(bestScore, 80)
            } else if id.contains(trimmed) {
                bestScore = max(bestScore, 70)
            }

            for alias in desc.searchAliases {
                let lower = alias.lowercased()
                if lower == trimmed {
                    bestScore = max(bestScore, 95)
                } else if lower.hasPrefix(trimmed) {
                    bestScore = max(bestScore, 75)
                } else if lower.contains(trimmed) {
                    bestScore = max(bestScore, 60)
                }
            }

            guard bestScore > 0 else { return nil }
            return (desc, bestScore)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.descriptor.id < rhs.descriptor.id
            }
            .map(\.descriptor)
    }

    /// 建立帶有完整預設參數值的 EffectInstance。
    public func makeDefaultInstance(effectID: String) -> EffectInstance? {
        guard let desc = descriptor(for: effectID) else { return nil }
        var params: [String: AnimatableProperty<PropertyValue>] = [:]
        for p in desc.parameters {
            params[p.key] = AnimatableProperty(staticValue: p.defaultValue)
        }
        return EffectInstance(effectID: desc.id, isEnabled: true, parameters: params)
    }

    /// 驗證特效實例的 ID 與參數型別是否符合註冊規格。
    public func validate(instance: EffectInstance) -> [EffectValidationError] {
        guard let desc = descriptor(for: instance.effectID) else {
            return [.unknownEffectID(instance.effectID)]
        }
        let paramMap = Dictionary(uniqueKeysWithValues: desc.parameters.map { ($0.key, $0) })
        var errors: [EffectValidationError] = []

        for (key, property) in instance.parameters {
            guard let spec = paramMap[key] else {
                errors.append(.unknownParameter(effectID: desc.id, parameterKey: key))
                continue
            }
            if !spec.matchesValueType(property.staticValue) {
                errors.append(.typeMismatch(effectID: desc.id, parameterKey: key, expected: spec.type))
            }
            for kf in property.keyframes where !spec.matchesValueType(kf.value) {
                errors.append(.typeMismatch(effectID: desc.id, parameterKey: key, expected: spec.type))
                break
            }
        }
        return errors
    }

    /// 在指定合成時間對 EffectInstance 進行參數求值。
    public func evaluate(instance: EffectInstance, at layerLocalTime: RationalTime) -> EvaluatedEffectParams {
        var resolved: [String: PropertyValue] = [:]
        if let desc = descriptor(for: instance.effectID) {
            for p in desc.parameters {
                resolved[p.key] = p.defaultValue
            }
        }
        for (key, prop) in instance.parameters {
            resolved[key] = prop.evaluate(at: layerLocalTime)
        }
        return EvaluatedEffectParams(effectID: instance.effectID, values: resolved)
    }
}

/// Search temporarily opens matching sections without overwriting manual expansion.
public struct EffectCatalogExpansion {
    private var expanded = Set<EffectCategory>()
    private var collapsedMatches = Set<EffectCategory>()
    private var searching = false

    public init() {}

    public mutating func searchChanged(_ query: String) {
        searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        collapsedMatches.removeAll()
    }

    public func isExpanded(_ category: EffectCategory) -> Bool {
        searching ? !collapsedMatches.contains(category) : expanded.contains(category)
    }

    public mutating func toggle(_ category: EffectCategory) {
        if searching { collapsedMatches.formSymmetricDifference([category]) }
        else { expanded.formSymmetricDifference([category]) }
    }
}

extension EffectInstance {
    /// Randomize static creative controls only. Keep user timing, keys and A/B links intact.
    public mutating func randomizeImpactControls(_ descriptor: EffectDescriptor) {
        guard descriptor.id == effectID, descriptor.searchAliases.contains("Film Impact") else { return }
        for p in descriptor.parameters {
            guard !["mode","sourceLayer","progress"].contains(p.key),
                  parameters[p.key]?.keyframes.isEmpty != false else { continue }
            if let options = p.enumOptions, let option = options.randomElement() {
                parameters[p.key] = .init(staticValue: .enumIndex(option))
            } else if let lo = p.minValue, let hi = p.maxValue, let baseline = p.defaultValue.doubleValue {
                let span = (hi-lo) * 0.3
                var value = Double.random(in: max(lo,baseline-span)...min(hi,baseline+span))
                if p.key == "seed" { value = Double(Int.random(in: 0...999)) }
                if ["turns","count","interval","bands"].contains(p.key) { value.round() }
                parameters[p.key] = .init(staticValue: .double(value))
            }
        }
    }
}
