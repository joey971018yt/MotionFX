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
    public var previewEnabled: Bool
    public var prebakeCacheKey: String?

    public init(
        mode: FrameInterpolationMode = .frameBlend,
        sceneCutThreshold: Double = 0.35,
        rifeModelVariant: String = "rife-v4.15-lite-fp16",
        previewEnabled: Bool = false,
        prebakeCacheKey: String? = nil
    ) {
        self.mode = mode
        self.sceneCutThreshold = sceneCutThreshold.clamped(to: 0.0...1.0)
        self.rifeModelVariant = rifeModelVariant
        self.previewEnabled = previewEnabled
        self.prebakeCacheKey = prebakeCacheKey
    }
}

public enum ColorSpacePreset: String, Codable, Sendable {
    case rec709
    case displayP3
}

public enum VideoCodecPreset: String, Codable, Sendable {
    case h264
    case hevc
    case proRes422
}

public struct ExportSettings: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var fps: Double
    public var codec: VideoCodecPreset
    public var bitrateMbps: Double
    public var colorSpace: ColorSpacePreset
    public var upscaler: UpscalerConfig

    public init(
        width: Int = 1080,
        height: Int = 1920,
        fps: Double = 60.0,
        codec: VideoCodecPreset = .hevc,
        bitrateMbps: Double = 24.0,
        colorSpace: ColorSpacePreset = .rec709,
        upscaler: UpscalerConfig = UpscalerConfig()
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        self.bitrateMbps = bitrateMbps
        self.colorSpace = colorSpace
        self.upscaler = upscaler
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
