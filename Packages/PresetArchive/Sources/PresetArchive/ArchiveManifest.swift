import Foundation
import EditorCore

public enum ArchivePackageType: String, Codable, Sendable {
    case preset
    case project
}

public enum PresetDurationMode: String, Codable, Sendable {
    case stretchToClip
    case preserveTiming
}

public enum PresetAnchor: String, Codable, Sendable {
    case clipStart
    case playhead
}

public struct ArchiveManifest: Codable, Sendable, Equatable {
    public static let expectedFormat = "motionfx-archive"

    public var format: String
    public var packageType: ArchivePackageType
    public var schemaVersion: Int
    public var minAppVersion: String
    public var minOSVersion: String
    public var id: UUID
    public var name: String
    public var author: String
    public var description: String
    public var tags: [String]
    public var requiredEffects: [String]
    public var optionalModules: [String]
    public var createdAt: Date
    public var payloadFile: String
    public var previewImage: String?
    public var previewVideo: String?

    public init(
        format: String = ArchiveManifest.expectedFormat,
        packageType: ArchivePackageType,
        schemaVersion: Int = Project.currentSchemaVersion,
        minAppVersion: String = "1.0.0",
        minOSVersion: String = "26.0",
        id: UUID = UUID(),
        name: String,
        author: String = "",
        description: String = "",
        tags: [String] = [],
        requiredEffects: [String] = [],
        optionalModules: [String] = [],
        createdAt: Date = Date(),
        payloadFile: String,
        previewImage: String? = nil,
        previewVideo: String? = nil
    ) {
        self.format = format
        self.packageType = packageType
        self.schemaVersion = schemaVersion
        self.minAppVersion = minAppVersion
        self.minOSVersion = minOSVersion
        self.id = id
        self.name = name
        self.author = author
        self.description = description
        self.tags = tags
        self.requiredEffects = requiredEffects
        self.optionalModules = optionalModules
        self.createdAt = createdAt
        self.payloadFile = payloadFile
        self.previewImage = previewImage
        self.previewVideo = previewVideo
    }
}

public struct PresetPayload: Codable, Sendable, Equatable {
    public var presetVersion: Int
    public var targetMode: String
    public var durationMode: PresetDurationMode
    public var referenceDuration: RationalTime
    public var anchor: PresetAnchor
    public var effects: [EffectInstance]
    public var luts: [String]
    public var fonts: [String]

    public init(
        presetVersion: Int = 1,
        targetMode: String = "adjustmentOrClip",
        durationMode: PresetDurationMode = .stretchToClip,
        referenceDuration: RationalTime = .fromSeconds(1.0),
        anchor: PresetAnchor = .clipStart,
        effects: [EffectInstance],
        luts: [String] = [],
        fonts: [String] = []
    ) {
        self.presetVersion = presetVersion
        self.targetMode = targetMode
        self.durationMode = durationMode
        self.referenceDuration = referenceDuration
        self.anchor = anchor
        self.effects = effects
        self.luts = luts
        self.fonts = fonts
    }
}

public enum ArchiveWarning: Sendable, Equatable {
    case unknownEffectPreserved(String)
    case optionalModuleMissing(String)
    case missingAsset(String)
}

public struct ArchiveValidationReport: Sendable, Equatable {
    public let manifest: ArchiveManifest
    public let extractedFileCount: Int
    public let totalUncompressedBytes: Int64
    public let warnings: [ArchiveWarning]

    public init(
        manifest: ArchiveManifest,
        extractedFileCount: Int,
        totalUncompressedBytes: Int64,
        warnings: [ArchiveWarning]
    ) {
        self.manifest = manifest
        self.extractedFileCount = extractedFileCount
        self.totalUncompressedBytes = totalUncompressedBytes
        self.warnings = warnings
    }
}

public enum ArchiveError: Error, Sendable, Equatable {
    case invalidArchiveFormat(String)
    case unsupportedCompressionMethod(UInt16)
    case crcMismatch(filename: String)
    case zipSlipDetected(filename: String)
    case symlinkRejected(filename: String)
    case archiveTooLarge(bytes: Int64, limit: Int64)
    case tooManyFiles(count: Int, limit: Int)
    case jsonTooLarge(filename: String, bytes: Int64, limit: Int64)
    case missingRequiredFile(String)
    case invalidManifest(String)
    case checksumMismatch(filename: String)
    case checksumMissingEntry(filename: String)
    case ioFailure(String)
}

public struct ArchiveSecurityLimits: Sendable, Equatable {
    public var maxCompressedBytes: Int64
    public var maxUncompressedBytes: Int64
    public var maxFileCount: Int
    public var maxJSONFileBytes: Int64

    public static let presetDefault = ArchiveSecurityLimits(
        maxCompressedBytes: 100 * 1024 * 1024,
        maxUncompressedBytes: 250 * 1024 * 1024,
        maxFileCount: 200,
        maxJSONFileBytes: 20 * 1024 * 1024
    )

    public static let projectDefault = ArchiveSecurityLimits(
        maxCompressedBytes: 8 * 1024 * 1024 * 1024,
        maxUncompressedBytes: 12 * 1024 * 1024 * 1024,
        maxFileCount: 2000,
        maxJSONFileBytes: 20 * 1024 * 1024
    )

    public init(
        maxCompressedBytes: Int64,
        maxUncompressedBytes: Int64,
        maxFileCount: Int,
        maxJSONFileBytes: Int64
    ) {
        self.maxCompressedBytes = maxCompressedBytes
        self.maxUncompressedBytes = maxUncompressedBytes
        self.maxFileCount = maxFileCount
        self.maxJSONFileBytes = maxJSONFileBytes
    }
}
