import Foundation
import EditorCore
#if canImport(Metal)
import Metal
#endif

public enum RIFEUse: Sendable, Equatable {
    case preview, export
}

/// Recommendations never override a pinned layer. Only installed networks
/// participate in automatic selection. Export takes one immutable snapshot.
public struct RIFEPolicy: Sendable {
    public let tier: HardwareTier
    public let constrained: Bool
    public let installed: Set<RIFEModelVariant>
    public let aliases: [String: String]

    public init(tier: HardwareTier, constrained: Bool, installed: Set<RIFEModelVariant>,
                aliases: [String: String] = [:]) {
        self.tier = tier
        self.constrained = constrained
        self.installed = installed
        self.aliases = aliases
    }

    public static func current(installed: Set<RIFEModelVariant>, aliases: [String: String] = [:]) -> Self {
        #if os(iOS) || os(macOS)
        let info = ProcessInfo.processInfo
        let thermal = info.thermalState
        let constrained = info.isLowPowerModeEnabled || thermal == .serious || thermal == .critical
        #else
        let constrained = false
        #endif
        var tier = FrameInterpolatorEngine.detectHardwareTier()
        #if canImport(Metal)
        if let gpu = MTLCreateSystemDefaultDevice(), !gpu.supportsFamily(.apple7) { tier = .tierC }
        #endif
        return Self(tier: tier, constrained: constrained,
                    installed: installed, aliases: aliases)
    }

    public func ranking(for use: RIFEUse) -> [RIFEModelVariant] {
        if use == .preview {
            return constrained || tier == .tierC
                ? [.lite, .standard, .lite425, .v426]
                : [.lite425, .standard, .lite, .v426]
        }
        switch tier {
        case .tierA: return [.v426, .lite425, .lite, .standard]
        case .tierB: return [.lite425, .v426, .lite, .standard]
        case .tierC: return [.lite, .standard, .lite425, .v426]
        }
    }

    public func selected(_ id: String, for use: RIFEUse) -> RIFEModelVariant? {
        if id == "auto" { return ranking(for: use).first(where: installed.contains) }
        return RIFEModelVariant.resolve(aliases[id] ?? id)
    }

    func resolved(_ layer: Layer, for use: RIFEUse) -> Layer {
        guard layer.frameInterpolation.mode == .rife else { return layer }
        var copy = layer
        let cfg = layer.frameInterpolation
        let id = use == .preview ? (cfg.rifePreviewVariant ?? cfg.rifeModelVariant) : cfg.rifeModelVariant
        copy.frameInterpolation.rifeModelVariant = selected(id, for: use)?.rawValue ?? id
        return copy
    }

    func exportSnapshot(_ composition: Composition) -> Composition {
        var copy = composition
        copy.layers = composition.layers.map { resolved($0, for: .export) }
        return copy
    }

    static func dimensions(for model: RIFEModelVariant, width: Int, height: Int,
                           maxLongEdge: Int) -> (width: Int, height: Int)? {
        guard model == .lite425 || model == .v426 else { return nil }
        if Double(max(width, height)) < 1.25 * Double(min(width, height)) {
            return (512, 512)
        }
        let limit = min(maxLongEdge, max(width, height))
        let pair: (Int, Int)
        if model == .v426 && limit > 1280 && maxLongEdge >= 1920 { pair = (1920, 1088) }
        else if limit > 896 && maxLongEdge >= 1280 { pair = (1280, 768) }
        else if limit > 640 && maxLongEdge >= 896 { pair = (896, 512) }
        else { pair = (640, 384) }
        return width >= height ? pair : (pair.1, pair.0)
    }
}

extension RIFEModelManager {
    public func policy() -> RIFEPolicy {
        .current(installed: availableVariants(), aliases: legacySelections())
    }
}

/// Bounds the work admitted to the interactive renderer. Require sustained
/// headroom before increasing quality, but respond quickly to missed deadlines.
struct PreviewBudget {
    private(set) var longEdge = 896
    private var misses = 0
    private var fast = 0

    mutating func record(milliseconds: Double, budget: Double) {
        misses = milliseconds > budget ? misses + 1 : 0
        fast = milliseconds < budget * 0.65 ? fast + 1 : 0
        if misses >= 2 {
            longEdge = longEdge > 896 ? 896 : 640
            misses = 0
        } else if fast >= 24 {
            longEdge = longEdge < 896 ? 896 : 1280
            fast = 0
        }
    }
}
