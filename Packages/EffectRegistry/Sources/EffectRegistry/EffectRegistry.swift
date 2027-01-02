import Foundation
import EditorCore

public enum EffectValidationError: Error, Sendable, Equatable {
    case unknownEffectID(String)
    case unknownParameter(effectID: String, parameterKey: String)
    case typeMismatch(effectID: String, parameterKey: String, expected: ParameterType)
}

/// Search references only. Projects always store the native effect ID.
public enum EffectFamily: String, CaseIterable, Sendable {
    case continuum = "BCC · Continuum"
    case sapphire = "Sapphire · 藍寶石"
    case ae = "After Effects 內建"
    case revision = "RE:Vision Effects"
    case magic = "Magic Bullet"
    case universe = "Universe"
    case vfx = "Red Giant VFX"
    case glow = "Deep Glow"
    case impact = "Film Impact"

    fileprivate var terms: [String] {
        switch self {
        case .continuum: ["bcc", "continuum", "borisfx", "borisfxcontinuum", "boriscontinuumcomplete"]
        case .sapphire: ["sapphire", "藍寶石", "蓝宝石", "borisfx", "borisfxsapphire"]
        case .ae: ["ae", "aftereffects", "ae內建"]
        case .revision: ["revision", "revisioneffects"]
        case .magic: ["magicbullet", "redgiant", "紅巨人", "红巨人"]
        case .universe: ["universe", "redgiant", "uni", "紅巨人", "红巨人"]
        case .vfx: ["vfx", "vfxsuite", "redgiant", "redgiantvfx", "紅巨人", "红巨人", "knoll"]
        case .glow: ["deepglow"]
        case .impact: ["filmimpact", "fi"]
        }
    }
}

public struct EffectReference: Sendable {
    public let family: EffectFamily
    public let name: String
    fileprivate let keys: [String]

    fileprivate static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    fileprivate init(_ family: EffectFamily, _ name: String, _ desc: EffectDescriptor) {
        self.family = family
        self.name = name
        let title = Self.normalize(name)
        var short = title
        if family == .sapphire && name.hasPrefix("S_") { short.removeFirst() }
        if family == .continuum && title.hasPrefix("bcc") { short.removeFirst(3) }
        if family == .universe && title.hasPrefix("universe") { short.removeFirst(8) }
        if family == .vfx && title.hasPrefix("vfx") { short.removeFirst(3) }
        if family == .magic && title.hasPrefix("magicbullet") { short.removeFirst(11) }
        // Match a family followed by the native title or a localized nickname,
        // without assigning another family's English plugin names to this group.
        let localized = desc.searchAliases.filter { alias in
            alias.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }
        var names = [short, title, Self.normalize(desc.displayName)] + localized.map(Self.normalize)
        if family == .sapphire {
            for alias in desc.searchAliases where alias.hasPrefix("S_") {
                let key = Self.normalize(alias)
                names += [key, String(key.dropFirst())]
            }
        }
        let variants = Set(names)
        var terms = [title, short] + family.terms
        for prefix in family.terms {
            terms += variants.map { prefix + $0 }
        }
        keys = terms
    }

    fileprivate func score(_ key: String) -> Int {
        guard !key.isEmpty else { return 0 }
        if keys.contains(key) { return 94 }
        if key.count > 1 && keys.contains(where: { $0.hasPrefix(key) }) { return 74 }
        if key.count > 2 && keys.prefix(2).contains(where: { $0.contains(key) }) { return 59 }
        return 0
    }

    // Curated visual counterparts, not a claim of preset or parameter compatibility.
    private static let names: [EffectFamily: [String: String]] = [
        .continuum: [
            "stylize.posterize": "BCC Posterize",
            "fx.micro_contrast_sharpen": "BCC Unsharp Mask", "fx.color_wheels": "BCC 3 Way Color Grade",
            "blur.gaussian": "BCC Gaussian Blur", "blur.directional": "BCC Directional Blur",
            "distort.spherize": "BCC Bulge", "distort.wave_warp": "BCC Wave",
            "fx.light_sweep": "BCC Light Sweep", "fx.deep_bloom": "BCC Glow",
            "fx.pro_diffusion": "BCC+ Diffusion", "blur.zoom_radial": "BCC Z-Blur"
        ],
        .sapphire: [
            "distort.vortex": "S_WarpVortex", "stylize.emboss": "S_Emboss", "stylize.glow_edges": "S_GlowEdges",
            "fx.motion_curve_blur": "S_BlurMoCurves", "fx.multi_octave_shake": "S_Shake",
            "fx.chromatic_warp": "S_WarpChroma", "fx.prism_glow": "S_Glow / S_UltraGlow",
            "fx.exposure_flicker": "S_Flicker", "fx.star_glint": "S_Glint",
            "fx.volumetric_rays": "S_Rays", "fx.crt_scanlines": "S_ScanLines"
        ],
        .ae: [
            "distort.kaleidoscope": "CC Kaleida", "distort.mirror": "Mirror", "distort.vortex": "Twirl",
            "stylize.emboss": "Emboss", "stylize.posterize": "Posterize",
            "distort.turbulent_displace": "Turbulent Displace", "distort.motion_tile": "Motion Tile",
            "distort.optics_compensation": "Optics Compensation", "distort.transform": "Transform",
            "blur.gaussian": "Gaussian Blur", "blur.directional": "Directional Blur",
            "blur.zoom_radial": "CC Radial Fast Blur", "blur.unsharp_mask": "Unsharp Mask",
            "color.exposure": "Exposure", "color.hsl": "Hue/Saturation", "color.levels": "Levels",
            "color.tint": "Tint", "color.tritone": "Tritone", "stylize.invert": "Invert",
            "generate.fill": "Fill", "distort.wave_warp": "Wave Warp", "distort.spherize": "Bulge",
            "stylize.mosaic": "Mosaic", "stylize.find_edges": "Find Edges", "stylize.threshold": "Threshold",
            "key.chroma": "Keylight", "key.color_mask": "Color Range", "key.luma": "Luma Key",
            "fx.echo": "Echo", "fx.light_sweep": "CC Light Sweep", "fx.text_animator": "Text Animator"
        ],
        .revision: ["fx.pixel_motion_blur": "ReelSmart Motion Blur (RSMB)", "time.optical_flow_retime": "Twixtor"],
        .magic: [
            "fx.color_wheels": "Magic Bullet Looks",
            "fx.film_halation": "Halation",
            "fx.cinema_mojo": "Magic Bullet Mojo II",
            "fx.film_emulation": "Magic Bullet Film",
            "fx.skin_retouch": "Magic Bullet Cosmo II",
            "fx.film_renoiser": "Magic Bullet Renoiser",
            "fx.colorista_grade": "Magic Bullet Colorista",
            "fx.vintage_misfire": "Magic Bullet Misfire"
        ],
        .universe: [
            "fx.digital_glitch": "Universe Glitch",
            "fx.vhs_tape": "Universe VHS",
            "fx.uni_ecto": "Universe Ecto",
            "fx.uni_holomatrix": "Universe Holomatrix II",
            "fx.uni_retrograde": "Universe Retrograde",
            "fx.uni_prism_displacement": "Universe Prism Displacement",
            "fx.uni_chromatic_aberration": "Universe Chromatic Aberration",
            "fx.uni_finisher": "Universe Finisher"
        ],
        .vfx: [
            "fx.optical_glow": "VFX Optical Glow",
            "fx.chromatic_displacement": "VFX Chromatic Displacement",
            "fx.lens_flare": "VFX Real Lens Flares",
            "fx.planar_reflection": "VFX Reflection",
            "fx.drop_shadow_3d": "VFX Shadow",
            "fx.heat_distortion": "VFX Heat Wave"
        ],
        .glow: ["fx.deep_bloom": "Deep Glow"]
    ]

    fileprivate static func references(_ desc: EffectDescriptor) -> [Self] {
        EffectFamily.allCases.compactMap { family in
            if family == .impact, desc.searchAliases.contains("Film Impact"), let name = desc.searchAliases.first {
                return Self(family, name, desc)
            }
            return names[family]?[desc.id].map { Self(family, $0, desc) }
        }
    }
}

/// 插件式特效註冊表（Sendable，支援 ID 查詢、別名搜尋與實例驗證）。
public struct EffectRegistry: Sendable {
    public static let shared = EffectRegistry(descriptors: BuiltinEffectCatalog.all)

    public let allDescriptors: [EffectDescriptor]
    private let referencesByID: [String: [EffectReference]]
    private let descriptorsByID: [String: EffectDescriptor]

    public init(descriptors: [EffectDescriptor]) {
        self.allDescriptors = descriptors
        var map: [String: EffectDescriptor] = [:]
        map.reserveCapacity(descriptors.count)
        for descriptor in descriptors {
            map[descriptor.id] = descriptor
        }
        self.descriptorsByID = map
        self.referencesByID = map.mapValues(EffectReference.references)
    }

    public func references(for id: String, query: String = "") -> [EffectReference] {
        let refs = referencesByID[id] ?? []
        let key = EffectReference.normalize(query)
        if key.isEmpty { return refs }
        let matches = refs.filter { $0.score(key) > 0 }
        return matches.isEmpty ? refs : matches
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

        let key = EffectReference.normalize(trimmed)
        let scored: [(descriptor: EffectDescriptor, score: Int)] = allDescriptors.compactMap { desc in
            var bestScore = referencesByID[desc.id]?.map { $0.score(key) }.max() ?? 0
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

/// The stack opens the selected item initially, then follows explicit taps even for a single effect.
public struct EffectStackExpansion {
    private var opened = Set<UUID>()
    public init() {}

    public mutating func reset(effects: [EffectInstance], selected: UUID?) {
        opened.removeAll()
        if let selected, effects.contains(where: { $0.id == selected }) {
            opened.insert(selected)
        } else if let first = effects.first {
            opened.insert(first.id)
        }
    }

    public func isExpanded(_ id: UUID) -> Bool { opened.contains(id) }
    public mutating func open(_ id: UUID) { opened.insert(id) }
    public mutating func close(_ id: UUID) { opened.remove(id) }
    public mutating func toggle(_ id: UUID) -> Bool {
        opened.formSymmetricDifference([id])
        return opened.contains(id)
    }
}

/// Search temporarily opens matching sections without overwriting manual expansion.
public typealias EffectCatalogExpansion = EffectGroupExpansion<EffectCategory>

public struct EffectGroupExpansion<Group: Hashable> {
    private var expanded = Set<Group>()
    private var collapsedMatches = Set<Group>()
    private var searching = false

    public init() {}

    public mutating func searchChanged(_ query: String) {
        searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        collapsedMatches.removeAll()
    }

    public func isExpanded(_ category: Group) -> Bool {
        searching ? !collapsedMatches.contains(category) : expanded.contains(category)
    }

    public mutating func toggle(_ category: Group) {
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
