import Foundation
import CurveMath

public enum HardwareTier: String, Codable, Sendable, Comparable {
    case tierC // A13–A14
    case tierB // A15–A16, M1
    case tierA // A17 Pro+, M2+

    private var rank: Int {
        switch self {
        case .tierC: return 0
        case .tierB: return 1
        case .tierA: return 2
        }
    }

    public static func < (lhs: HardwareTier, rhs: HardwareTier) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum UpscalerEngineType: String, Codable, Sendable, CaseIterable {
    case none
    case amdFSR1
    case metalFXSpatial
    case metalFXTemporal
}

public struct UpscalerConfig: Codable, Sendable, Equatable {
    public var engine: UpscalerEngineType
    public var targetScale: Double
    public var rcasSharpness: Double
    public var metalFXColorMode: String
    public var sceneResetThreshold: Double
    public var splitCompareEnabled: Bool
    public var splitComparePosition: Double

    public init(
        engine: UpscalerEngineType = .none,
        targetScale: Double = 1.0,
        rcasSharpness: Double = 0.5,
        metalFXColorMode: String = "perceptual",
        sceneResetThreshold: Double = 0.35,
        splitCompareEnabled: Bool = false,
        splitComparePosition: Double = 0.5
    ) {
        self.engine = engine
        self.targetScale = targetScale
        self.rcasSharpness = rcasSharpness.clamped(to: 0.0...1.0)
        self.metalFXColorMode = metalFXColorMode
        self.sceneResetThreshold = sceneResetThreshold.clamped(to: 0.0...1.0)
        self.splitCompareEnabled = splitCompareEnabled
        self.splitComparePosition = splitComparePosition.clamped(to: 0.0...1.0)
    }
}

public enum FrameInterpolationMode: String, Codable, Sendable, CaseIterable {
    case nearest
    case frameBlend
    case rife
    case metalFX2x
}

public struct FrameInterpolationConfig: Codable, Sendable, Equatable {
    public var mode: FrameInterpolationMode
    public var sceneCutThreshold: Double
    public var rifeModelVariant: String
    public var rifePreviewVariant: String?
    public var fastRIFE: Bool?
    public var previewEnabled: Bool
    public var prebakeCacheKey: String?

    public init(
        mode: FrameInterpolationMode = .frameBlend,
        sceneCutThreshold: Double = 0.35,
        rifeModelVariant: String = "auto",
        rifePreviewVariant: String? = "auto",
        previewEnabled: Bool = true,
        prebakeCacheKey: String? = nil
    ) {
        self.mode = mode
        self.sceneCutThreshold = sceneCutThreshold.clamped(to: 0.0...1.0)
        self.rifeModelVariant = rifeModelVariant
        self.rifePreviewVariant = rifePreviewVariant
        self.previewEnabled = previewEnabled
        self.prebakeCacheKey = prebakeCacheKey
    }
}

public enum ColorSpacePreset: String, Codable, Sendable {
    case rec709
    case displayP3
    case hdrHLG
}

public enum VideoCodecPreset: String, Codable, Sendable {
    case h264
    case hevc
    case proRes422

    public static let mp4Codecs: [VideoCodecPreset] = [.h264, .hevc]

    public var displayName: String {
        switch self {
        case .h264: return "H.264 (AVC)"
        case .hevc: return "HEVC (H.265)"
        case .proRes422: return "ProRes 422"
        }
    }

    public var normalizedForMP4: VideoCodecPreset {
        self == .h264 ? .h264 : .hevc
    }
}

public enum VideoBitrateMode: String, Codable, Sendable, CaseIterable {
    case recommended
    case custom
}

public enum AudioBitratePreset: Int, Codable, Sendable, CaseIterable {
    case kbps128 = 128
    case kbps192 = 192
    case kbps256 = 256
    case kbps320 = 320

    public var bitsPerSecond: Int {
        rawValue * 1_000
    }

    public var displayLabel: String {
        "AAC \(rawValue) kbps"
    }
}

public struct ExportSettings: Codable, Sendable, Equatable {
    public static let minVideoBitrateKbps = 500
    public static let maxVideoBitrateKbps = 100_000

    public var width: Int
    public var height: Int
    public var fps: Double
    public var codec: VideoCodecPreset
    public var bitrateMbps: Double
    public var bitrateMode: VideoBitrateMode
    public var customBitrateKbps: Int
    public var audioBitrate: AudioBitratePreset
    public var colorSpace: ColorSpacePreset
    public var upscaler: UpscalerConfig

    public init(
        width: Int = 1080,
        height: Int = 1920,
        fps: Double = 60.0,
        codec: VideoCodecPreset = .hevc,
        bitrateMbps: Double = 24.0,
        bitrateMode: VideoBitrateMode = .recommended,
        customBitrateKbps: Int? = nil,
        audioBitrate: AudioBitratePreset = .kbps256,
        colorSpace: ColorSpacePreset = .rec709,
        upscaler: UpscalerConfig = UpscalerConfig()
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        let resolvedKbps: Int
        if let customBitrateKbps {
            resolvedKbps = min(max(customBitrateKbps, Self.minVideoBitrateKbps), Self.maxVideoBitrateKbps)
        } else {
            let fromMbps = Int((bitrateMbps * 1000.0).rounded())
            resolvedKbps = min(max(fromMbps, Self.minVideoBitrateKbps), Self.maxVideoBitrateKbps)
        }
        self.customBitrateKbps = resolvedKbps
        self.bitrateMbps = Double(resolvedKbps) / 1000.0
        self.bitrateMode = bitrateMode
        self.audioBitrate = audioBitrate
        self.colorSpace = colorSpace
        self.upscaler = upscaler
    }

    public static func recommendedBitrateKbps(
        width: Int,
        height: Int,
        fps: Double,
        codec: VideoCodecPreset
    ) -> Int {
        let pixelRatio = Double(max(1, width) * max(1, height)) / (1920.0 * 1080.0)
        let fpsFactor = pow(max(1.0, fps) / 30.0, 0.7)
        let baseKbps = (codec.normalizedForMP4 == .h264) ? 16_000.0 : 12_000.0
        let raw = baseKbps * pixelRatio * fpsFactor
        let rounded = Int((raw / 500.0).rounded()) * 500
        return min(max(rounded, 1_000), Self.maxVideoBitrateKbps)
    }

    public var effectiveVideoBitrateKbps: Int {
        switch bitrateMode {
        case .recommended:
            return Self.recommendedBitrateKbps(width: width, height: height, fps: fps, codec: codec)
        case .custom:
            return min(max(customBitrateKbps, Self.minVideoBitrateKbps), Self.maxVideoBitrateKbps)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case width
        case height
        case fps
        case codec
        case bitrateMbps
        case bitrateMode
        case customBitrateKbps
        case audioBitrate
        case colorSpace
        case upscaler
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let width = try container.decode(Int.self, forKey: .width)
        let height = try container.decode(Int.self, forKey: .height)
        let fps = try container.decode(Double.self, forKey: .fps)
        let codec = try container.decode(VideoCodecPreset.self, forKey: .codec)
        let bitrateMbps = try container.decodeIfPresent(Double.self, forKey: .bitrateMbps) ?? 24.0
        let bitrateMode = try container.decodeIfPresent(VideoBitrateMode.self, forKey: .bitrateMode) ?? .recommended
        let rawCustomKbps = try container.decodeIfPresent(Int.self, forKey: .customBitrateKbps)
            ?? Int((bitrateMbps * 1000.0).rounded())
        let audioBitrate = try container.decodeIfPresent(AudioBitratePreset.self, forKey: .audioBitrate) ?? .kbps256
        let colorSpace = try container.decode(ColorSpacePreset.self, forKey: .colorSpace)
        let upscaler = try container.decode(UpscalerConfig.self, forKey: .upscaler)
        self.init(
            width: width,
            height: height,
            fps: fps,
            codec: codec,
            bitrateMbps: bitrateMbps,
            bitrateMode: bitrateMode,
            customBitrateKbps: rawCustomKbps,
            audioBitrate: audioBitrate,
            colorSpace: colorSpace,
            upscaler: upscaler
        )
    }
}

public enum AssetKind: String, Codable, Sendable {
    case video, image, audio, font, lut
}

public struct AssetReference: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var kind: AssetKind
    public var originalFilename: String
    /// 專案封裝內的相對路徑（例如 "media/<id>.mp4"）
    public var relativePath: String
    public var duration: RationalTime?
    public var width: Int?
    public var height: Int?
    public var fps: Double?
    public var fileSizeBytes: Int64

    public init(
        id: UUID = UUID(),
        kind: AssetKind,
        originalFilename: String,
        relativePath: String,
        duration: RationalTime? = nil,
        width: Int? = nil,
        height: Int? = nil,
        fps: Double? = nil,
        fileSizeBytes: Int64 = 0
    ) {
        self.id = id
        self.kind = kind
        self.originalFilename = originalFilename
        self.relativePath = relativePath
        self.duration = duration
        self.width = width
        self.height = height
        self.fps = fps
        self.fileSizeBytes = fileSizeBytes
    }
}

public struct SavedCurvePreset: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var curve: CubicBezierCurve

    public init(id: UUID = UUID(), name: String, curve: CubicBezierCurve) {
        self.id = id
        self.name = name
        self.curve = curve
    }
}

/// Number by import order, independently of layer order, without modifying project data.
public struct TimelineMediaNames: Sendable {
    private var names: [UUID: (source: String, label: String)] = [:]

    public init(assets: [AssetReference]) {
        var videos = 0
        var audio = 0
        for asset in assets {
            let label: String
            switch asset.kind {
            case .video:
                videos += 1
                label = "影片 \(videos)"
            case .audio:
                audio += 1
                label = "音訊 \(audio)"
            default: continue
            }
            let source = (asset.originalFilename as NSString).deletingPathExtension
            names[asset.id] = (source, label)
        }
    }

    public func displayName(for layer: Layer) -> String {
        let id: UUID
        let fallback: String
        switch layer.payload {
        case .video(let assetID, _): id = assetID; fallback = "影片圖層"
        case .audio(let assetID, _): id = assetID; fallback = "音訊軌"
        default: return layer.name
        }
        guard let entry = names[id] else { return layer.name }
        let original = entry.source.isEmpty ? fallback : entry.source
        guard layer.name.hasPrefix(original) else { return layer.name }
        // Document.splitLayer appends this suffix on each split. Preserve custom names.
        let suffix = layer.name.dropFirst(original.count)
        var rest = suffix
        while rest.hasPrefix(" (2)") { rest = rest.dropFirst(4) }
        return rest.isEmpty ? entry.label + suffix : layer.name
    }
}

public struct Composition: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var width: Int
    public var height: Int
    public var fps: Double
    public var duration: RationalTime
    public var backgroundColor: RGBA
    public var isMotionBlurEnabled: Bool
    public var shutterAngle: Double
    public var previewSamplesPerFrame: Int
    public var exportSamplesPerFrame: Int
    public var layers: [Layer]

    public init(
        id: UUID = UUID(),
        name: String = "主合成",
        width: Int = 1080,
        height: Int = 1920,
        fps: Double = 60.0,
        duration: RationalTime = .fromSeconds(10.0),
        backgroundColor: RGBA = .black,
        isMotionBlurEnabled: Bool = true,
        shutterAngle: Double = 180.0,
        previewSamplesPerFrame: Int = 6,
        exportSamplesPerFrame: Int = 16,
        layers: [Layer] = []
    ) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.fps = fps
        self.duration = duration
        self.backgroundColor = backgroundColor
        self.isMotionBlurEnabled = isMotionBlurEnabled
        self.shutterAngle = shutterAngle.clamped(to: 0.0...720.0)
        self.previewSamplesPerFrame = max(1, previewSamplesPerFrame)
        self.exportSamplesPerFrame = max(1, exportSamplesPerFrame)
        self.layers = layers
    }
}

public struct Project: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = 1

    public let id: UUID
    public var name: String
    public var schemaVersion: Int
    public var appVersion: String
    public var createdAt: Date
    public var updatedAt: Date
    public var assets: [AssetReference]
    public var beatMarkers: [BeatMarker]
    public var savedCurves: [SavedCurvePreset]
    public var globalExportSettings: ExportSettings
    public var compositions: [Composition]
    public var activeCompositionID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        schemaVersion: Int = Project.currentSchemaVersion,
        appVersion: String = "1.0.0",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        assets: [AssetReference] = [],
        beatMarkers: [BeatMarker] = [],
        savedCurves: [SavedCurvePreset] = [],
        globalExportSettings: ExportSettings = ExportSettings(),
        compositions: [Composition] = [Composition()],
        activeCompositionID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.schemaVersion = schemaVersion
        self.appVersion = appVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.assets = assets
        self.beatMarkers = beatMarkers
        self.savedCurves = savedCurves
        self.globalExportSettings = globalExportSettings
        self.compositions = compositions
        self.activeCompositionID = activeCompositionID ?? compositions.first?.id
    }
}

/// 傳遞給 RenderActor 的不可變渲染快照。
public struct CompositionSnapshot: Sendable, Equatable {
    public let composition: Composition
    public let assetsByID: [UUID: AssetReference]
    public let evaluationTime: RationalTime
    public let previewScale: Double
    public let isExporting: Bool
    public let upscaler: UpscalerConfig

    public init(
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        evaluationTime: RationalTime,
        previewScale: Double = 1.0,
        isExporting: Bool = false,
        upscaler: UpscalerConfig = UpscalerConfig()
    ) {
        self.composition = composition
        self.assetsByID = assetsByID
        self.evaluationTime = evaluationTime
        self.previewScale = previewScale
        self.isExporting = isExporting
        self.upscaler = upscaler
    }
}
