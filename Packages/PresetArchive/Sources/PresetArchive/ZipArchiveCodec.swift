import Foundation
import EditorCore
import EffectRegistry

public struct ZipEntry: Sendable, Equatable {
    public let path: String
    public let data: Data
    public let externalAttributes: UInt32

    public init(path: String, data: Data, externalAttributes: UInt32 = 0o100644 << 16) {
        self.path = path
        self.data = data
        self.externalAttributes = externalAttributes
    }

    public var isSymlink: Bool {
        let unixType = (externalAttributes >> 16) & 0o170000
        return unixType == 0o120000
    }
}

/// 純 Swift ZIP 編解碼器（STORE 模式，零第三方相依；完整支援 Local File Header / Central Directory / EOCD 與 CRC-32）。
public enum ZipArchiveCodec {
    private static let localHeaderSignature: UInt32 = 0x04034b50
    private static let centralHeaderSignature: UInt32 = 0x02014b50
    private static let endOfCentralDirSignature: UInt32 = 0x06054b50
    private static let versionMadeByUnix: UInt16 = (3 << 8) | 20
    private static let versionNeeded: UInt16 = 20
    private static let compressionStore: UInt16 = 0
    private static let utf8Flag: UInt16 = 0x0800

    public static func encode(entries: [ZipEntry]) throws -> Data {
        var output = Data()
        var centralDirectory = Data()

        for entry in entries.sorted(by: { $0.path < $1.path }) {
            let nameData = Data(entry.path.utf8)
            let crc = ArchiveHasher.crc32(entry.data)
            let localOffset = UInt32(output.count)
            let size = UInt32(entry.data.count)

            // Local File Header
            appendUInt32(&output, localHeaderSignature)
            appendUInt16(&output, versionNeeded)
            appendUInt16(&output, utf8Flag)
            appendUInt16(&output, compressionStore)
            appendUInt16(&output, 0) // modTime
            appendUInt16(&output, 0x0021) // modDate
            appendUInt32(&output, crc)
            appendUInt32(&output, size)
            appendUInt32(&output, size)
            appendUInt16(&output, UInt16(nameData.count))
            appendUInt16(&output, 0) // extra length
            output.append(nameData)
            output.append(entry.data)

            // Central Directory Header
            appendUInt32(&centralDirectory, centralHeaderSignature)
            appendUInt16(&centralDirectory, versionMadeByUnix)
            appendUInt16(&centralDirectory, versionNeeded)
            appendUInt16(&centralDirectory, utf8Flag)
            appendUInt16(&centralDirectory, compressionStore)
            appendUInt16(&centralDirectory, 0)
            appendUInt16(&centralDirectory, 0x0021)
            appendUInt32(&centralDirectory, crc)
            appendUInt32(&centralDirectory, size)
            appendUInt32(&centralDirectory, size)
            appendUInt16(&centralDirectory, UInt16(nameData.count))
            appendUInt16(&centralDirectory, 0) // extra
            appendUInt16(&centralDirectory, 0) // comment
            appendUInt16(&centralDirectory, 0) // disk
            appendUInt16(&centralDirectory, 0) // internal attrs
            appendUInt32(&centralDirectory, entry.externalAttributes)
            appendUInt32(&centralDirectory, localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(output.count)
        let cdSize = UInt32(centralDirectory.count)
        output.append(centralDirectory)

        // End of Central Directory Record
        appendUInt32(&output, endOfCentralDirSignature)
        appendUInt16(&output, 0)
        appendUInt16(&output, 0)
        appendUInt16(&output, UInt16(entries.count))
        appendUInt16(&output, UInt16(entries.count))
        appendUInt32(&output, cdSize)
        appendUInt32(&output, cdOffset)
        appendUInt16(&output, 0) // comment length

        return output
    }

    public static func decode(data: Data, limits: ArchiveSecurityLimits) throws -> [ZipEntry] {
        guard Int64(data.count) <= limits.maxCompressedBytes else {
            throw ArchiveError.archiveTooLarge(bytes: Int64(data.count), limit: limits.maxCompressedBytes)
        }
        guard data.count >= 22 else {
            throw ArchiveError.invalidArchiveFormat("Archive smaller than EOCD record")
        }

        guard let eocdOffset = findEOCD(in: data) else {
            throw ArchiveError.invalidArchiveFormat("End of central directory signature not found")
        }

        let entryCount = Int(readUInt16(data, at: eocdOffset + 10))
        guard entryCount <= limits.maxFileCount else {
            throw ArchiveError.tooManyFiles(count: entryCount, limit: limits.maxFileCount)
        }

        let cdOffset = Int(readUInt32(data, at: eocdOffset + 16))
        guard cdOffset >= 0 && cdOffset <= eocdOffset else {
            throw ArchiveError.invalidArchiveFormat("Invalid central directory offset")
        }

        var cursor = cdOffset
        var entries: [ZipEntry] = []
        entries.reserveCapacity(entryCount)
        var totalUncompressed: Int64 = 0

        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count else {
                throw ArchiveError.invalidArchiveFormat("Truncated central directory header")
            }
            guard readUInt32(data, at: cursor) == centralHeaderSignature else {
                throw ArchiveError.invalidArchiveFormat("Invalid central directory header signature")
            }

            let method = readUInt16(data, at: cursor + 10)
            let expectedCRC = readUInt32(data, at: cursor + 16)
            let compressedSize = Int(readUInt32(data, at: cursor + 20))
            let uncompressedSize = Int(readUInt32(data, at: cursor + 24))
            let nameLength = Int(readUInt16(data, at: cursor + 28))
            let extraLength = Int(readUInt16(data, at: cursor + 30))
            let commentLength = Int(readUInt16(data, at: cursor + 32))
            let externalAttrs = readUInt32(data, at: cursor + 38)
            let localHeaderOffset = Int(readUInt32(data, at: cursor + 42))

            guard cursor + 46 + nameLength + extraLength + commentLength <= data.count else {
                throw ArchiveError.invalidArchiveFormat("Central directory entry out of bounds")
            }

            let nameRange = (cursor + 46)..<(cursor + 46 + nameLength)
            guard let filename = String(data: data.subdata(in: nameRange), encoding: .utf8) else {
                throw ArchiveError.invalidArchiveFormat("Invalid UTF-8 entry filename")
            }
            cursor += 46 + nameLength + extraLength + commentLength

            // Zip Slip & Symlink 防護
            try validateSafeRelativePath(filename)
            let candidate = ZipEntry(path: filename, data: Data(), externalAttributes: externalAttrs)
            if candidate.isSymlink {
                throw ArchiveError.symlinkRejected(filename: filename)
            }

            guard method == compressionStore else {
                throw ArchiveError.unsupportedCompressionMethod(method)
            }

            totalUncompressed += Int64(uncompressedSize)
            guard totalUncompressed <= limits.maxUncompressedBytes else {
                throw ArchiveError.archiveTooLarge(bytes: totalUncompressed, limit: limits.maxUncompressedBytes)
            }

            if filename.lowercased().hasSuffix(".json") && Int64(uncompressedSize) > limits.maxJSONFileBytes {
                throw ArchiveError.jsonTooLarge(
                    filename: filename,
                    bytes: Int64(uncompressedSize),
                    limit: limits.maxJSONFileBytes
                )
            }

            guard localHeaderOffset + 30 <= data.count,
                  readUInt32(data, at: localHeaderOffset) == localHeaderSignature else {
                throw ArchiveError.invalidArchiveFormat("Invalid local file header for \(filename)")
            }

            let localNameLen = Int(readUInt16(data, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(data, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize

            guard payloadStart >= 0 && payloadEnd <= data.count && compressedSize == uncompressedSize else {
                throw ArchiveError.invalidArchiveFormat("Corrupted payload bounds for \(filename)")
            }

            let payload = data.subdata(in: payloadStart..<payloadEnd)
            let actualCRC = ArchiveHasher.crc32(payload)
            guard actualCRC == expectedCRC else {
                throw ArchiveError.crcMismatch(filename: filename)
            }

            entries.append(ZipEntry(path: filename, data: payload, externalAttributes: externalAttrs))
        }

        return entries
    }

    public static func validateSafeRelativePath(_ path: String) throws {
        guard !path.isEmpty else {
            throw ArchiveError.zipSlipDetected(filename: path)
        }
        if path.hasPrefix("/") || path.hasPrefix("\\") || path.contains("\\") || path.contains("\0") {
            throw ArchiveError.zipSlipDetected(filename: path)
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg == ".." || seg == "." || seg.isEmpty {
                throw ArchiveError.zipSlipDetected(filename: path)
            }
        }
    }

    private static func findEOCD(in data: Data) -> Int? {
        let minOffset = max(0, data.count - 65_557)
        var offset = data.count - 22
        while offset >= minOffset {
            if readUInt32(data, at: offset) == endOfCentralDirSignature {
                return offset
            }
            offset -= 1
        }
        return nil
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        let b0 = UInt16(data[data.startIndex + offset])
        let b1 = UInt16(data[data.startIndex + offset + 1])
        return b0 | (b1 << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.startIndex + offset])
        let b1 = UInt32(data[data.startIndex + offset + 1])
        let b2 = UInt32(data[data.startIndex + offset + 2])
        let b3 = UInt32(data[data.startIndex + offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}

/// 打包 `.mfxpreset.zip` 與 `.mfxproj.zip`，自動產生 manifest.json 與 checksums.sha256。
public enum ZipPackager {
    public static func packagePreset(
        manifest: ArchiveManifest,
        payload: PresetPayload,
        extras: [String: Data] = [:]
    ) throws -> Data {
        var m = manifest
        m.packageType = .preset
        m.payloadFile = "preset.json"
        m.requiredEffects = Array(Set(payload.effects.map(\.effectID))).sorted()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var files: [String: Data] = extras
        files["manifest.json"] = try encoder.encode(m)
        files["preset.json"] = try encoder.encode(payload)
        files["checksums.sha256"] = ArchiveHasher.formatChecksumsFile(entries: files)

        let entries = files.map { ZipEntry(path: $0.key, data: $0.value) }
        return try ZipArchiveCodec.encode(entries: entries)
    }

    public static func packageProject(
        manifest: ArchiveManifest,
        project: Project,
        assets: [String: Data] = [:]
    ) throws -> Data {
        var m = manifest
        m.packageType = .project
        m.payloadFile = "project.json"

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var files: [String: Data] = assets
        files["manifest.json"] = try encoder.encode(m)
        files["project.json"] = try SchemaMigrator.encodeProject(project, prettyPrinted: true)
        files["checksums.sha256"] = ArchiveHasher.formatChecksumsFile(entries: files)

        let entries = files.map { ZipEntry(path: $0.key, data: $0.value) }
        return try ZipArchiveCodec.encode(entries: entries)
    }
}

/// 安全解包與完整性驗證器（含 Zip Slip / Zip Bomb / SHA-256 校驗 / 隔離暫存目錄原子寫入）。
public enum SafeZipExtractor {
    public static func extractAndValidatePreset(
        zipData: Data,
        registry: EffectRegistry = .shared,
        limits: ArchiveSecurityLimits = .presetDefault,
        availableOptionalModules: Set<String> = []
    ) throws -> (payload: PresetPayload, files: [String: Data], report: ArchiveValidationReport) {
        let (files, manifest, totalBytes) = try extractAndVerifyCommon(
            zipData: zipData,
            expectedType: .preset,
            limits: limits
        )

        guard let payloadData = files[manifest.payloadFile] else {
            throw ArchiveError.missingRequiredFile(manifest.payloadFile)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(PresetPayload.self, from: payloadData)

        var warnings: [ArchiveWarning] = []
        for fx in payload.effects where registry.descriptor(for: fx.effectID) == nil {
            warnings.append(.unknownEffectPreserved(fx.effectID))
        }
        for mod in manifest.optionalModules where !availableOptionalModules.contains(mod) {
            warnings.append(.optionalModuleMissing(mod))
        }
        for lutPath in payload.luts where files[lutPath] == nil {
            warnings.append(.missingAsset(lutPath))
        }

        let report = ArchiveValidationReport(
            manifest: manifest,
            extractedFileCount: files.count,
            totalUncompressedBytes: totalBytes,
            warnings: warnings
        )
        return (payload, files, report)
    }

    public static func extractAndValidateProject(
        zipData: Data,
        registry: EffectRegistry = .shared,
        limits: ArchiveSecurityLimits = .projectDefault,
        availableOptionalModules: Set<String> = []
    ) throws -> (project: Project, files: [String: Data], report: ArchiveValidationReport) {
        let (files, manifest, totalBytes) = try extractAndVerifyCommon(
            zipData: zipData,
            expectedType: .project,
            limits: limits
        )

        guard let projectData = files[manifest.payloadFile] else {
            throw ArchiveError.missingRequiredFile(manifest.payloadFile)
        }
        let (project, _) = try SchemaMigrator.migrateIfNeeded(projectData: projectData)

        var warnings: [ArchiveWarning] = []
        for comp in project.compositions {
            for layer in comp.layers {
                for fx in layer.effects where registry.descriptor(for: fx.effectID) == nil {
                    warnings.append(.unknownEffectPreserved(fx.effectID))
                }
            }
        }
        for mod in manifest.optionalModules where !availableOptionalModules.contains(mod) {
            warnings.append(.optionalModuleMissing(mod))
        }
        for asset in project.assets where files[asset.relativePath] == nil {
            warnings.append(.missingAsset(asset.relativePath))
        }

        let report = ArchiveValidationReport(
            manifest: manifest,
            extractedFileCount: files.count,
            totalUncompressedBytes: totalBytes,
            warnings: warnings
        )
        return (project, files, report)
    }

    /// 隔離暫存目錄解壓驗證通過後才原子移動至目標資料夾，防止半殘檔污染 Sandbox。
    public static func extractToDirectoryAtomically(
        zipData: Data,
        destinationURL: URL,
        limits: ArchiveSecurityLimits = .projectDefault
    ) throws {
        let entries = try ZipArchiveCodec.decode(data: zipData, limits: limits)
        let fileManager = FileManager.default
        let stagingRoot = fileManager.temporaryDirectory
            .appendingPathComponent("motionfx-import-\(UUID().uuidString)", isDirectory: true)

        defer {
            try? fileManager.removeItem(at: stagingRoot)
        }

        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let canonicalRoot = stagingRoot.standardizedFileURL.path + "/"

        var fileMap: [String: Data] = [:]
        for entry in entries {
            let targetURL = stagingRoot.appendingPathComponent(entry.path).standardizedFileURL
            guard targetURL.path.hasPrefix(canonicalRoot) else {
                throw ArchiveError.zipSlipDetected(filename: entry.path)
            }
            try fileManager.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try entry.data.write(to: targetURL, options: .atomic)
            fileMap[entry.path] = entry.data
        }

        try verifyChecksums(files: fileMap)

        let parent = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: stagingRoot, to: destinationURL)
    }

    private static func extractAndVerifyCommon(
        zipData: Data,
        expectedType: ArchivePackageType,
        limits: ArchiveSecurityLimits
    ) throws -> (files: [String: Data], manifest: ArchiveManifest, totalBytes: Int64) {
        let entries = try ZipArchiveCodec.decode(data: zipData, limits: limits)
        var files: [String: Data] = [:]
        var totalBytes: Int64 = 0

        for entry in entries {
            files[entry.path] = entry.data
            totalBytes += Int64(entry.data.count)
        }

        try verifyChecksums(files: files)

        guard let manifestData = files["manifest.json"] else {
            throw ArchiveError.missingRequiredFile("manifest.json")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(ArchiveManifest.self, from: manifestData)

        guard manifest.format == ArchiveManifest.expectedFormat else {
            throw ArchiveError.invalidManifest("Unsupported format: \(manifest.format)")
        }
        guard manifest.packageType == expectedType else {
            throw ArchiveError.invalidManifest("Expected \(expectedType.rawValue), found \(manifest.packageType.rawValue)")
        }

        return (files, manifest, totalBytes)
    }

    private static func verifyChecksums(files: [String: Data]) throws {
        guard let checksumData = files["checksums.sha256"] else {
            throw ArchiveError.missingRequiredFile("checksums.sha256")
        }
        let recorded = ArchiveHasher.parseChecksumsFile(checksumData)

        for (path, data) in files where path != "checksums.sha256" {
            guard let expectedHash = recorded[path] else {
                throw ArchiveError.checksumMissingEntry(filename: path)
            }
            let actualHash = ArchiveHasher.sha256Hex(data)
            guard actualHash == expectedHash else {
                throw ArchiveError.checksumMismatch(filename: path)
            }
        }
    }
}
