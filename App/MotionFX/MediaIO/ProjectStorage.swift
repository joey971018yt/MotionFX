import Foundation
import CurveMath
import EditorCore
import EffectRegistry
import PresetArchive

#if canImport(AVFoundation)
@preconcurrency import AVFoundation
#endif

#if canImport(CoreGraphics)
import CoreGraphics
#endif

#if canImport(ImageIO)
import ImageIO
#endif

/// 專案持久化與素材匯入錯誤類型。
public enum ProjectStorageError: Error, Sendable, LocalizedError {
    case invalidSourceFile(String)
    case securityScopeAccessDenied(String)
    case assetCopyFailed(String)
    case projectSaveFailed(String)
    case projectDeleteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSourceFile(let message):
            return "來源素材無效：\(message)"
        case .securityScopeAccessDenied(let path):
            return "無法取得檔案存取權限：\(path)"
        case .assetCopyFailed(let message):
            return "複製素材失敗：\(message)"
        case .projectSaveFailed(let message):
            return "儲存專案失敗：\(message)"
        case .projectDeleteFailed(let message):
            return "刪除專案失敗：\(message)"
        }
    }
}

/// 負責專案 JSON 原子持久化（含 `SchemaMigrator` 版本遷移）、安全素材匯入與內建預設讀取。
public actor ProjectStorage {
    public static let shared = ProjectStorage()

    private let baseDirectory: URL
    private let projectsDirectory: URL
    private let assetsDirectory: URL
    private let bundledPresetsURL: URL?

    public init(baseDirectory: URL? = nil, bundle: Bundle = .main) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            root = appSupport.appendingPathComponent("MotionFX", isDirectory: true)
        }

        self.baseDirectory = root
        self.projectsDirectory = root.appendingPathComponent("Projects", isDirectory: true)
        self.assetsDirectory = root.appendingPathComponent("Assets", isDirectory: true)
        self.bundledPresetsURL =
            bundle.url(forResource: "sample-presets", withExtension: "json")
            ?? bundle.url(
                forResource: "sample-presets",
                withExtension: "json",
                subdirectory: "BuiltinPresets"
            )
    }

    /// 專案 JSON 儲存根目錄（`ApplicationSupport/MotionFX/Projects/`）。
    public nonisolated func projectsDirectoryURL() -> URL {
        projectsDirectory
    }

    /// 指定專案之素材儲存目錄（`ApplicationSupport/MotionFX/Assets/<projectID>/`）。
    public nonisolated func assetsDirectoryURL(for projectID: UUID) -> URL {
        assetsDirectory.appendingPathComponent(projectID.uuidString.lowercased(), isDirectory: true)
    }

    /// 讀取所有本機專案 JSON（經 `SchemaMigrator` 遷移），依 `updatedAt` 由新到舊排序。
    public func loadAllProjects() async -> [Project] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: projectsDirectory.path) else {
            return []
        }

        guard let urls = try? fm.contentsOfDirectory(
            at: projectsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var loaded: [Project] = []
        loaded.reserveCapacity(urls.count)

        for url in urls where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url) else { continue }
            guard let result = try? SchemaMigrator.migrateIfNeeded(projectData: data) else {
                continue
            }
            loaded.append(result.project)
        }

        return loaded.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.name < rhs.name
        }
    }

    /// 透過 `SchemaMigrator` 編碼並原子寫入 `ApplicationSupport/MotionFX/Projects/<uuid>.json`。
    public func saveProject(_ project: Project) async throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: projectsDirectory, withIntermediateDirectories: true)
            let data = try SchemaMigrator.encodeProject(project, prettyPrinted: true)
            let destination = projectFileURL(for: project.id)
            try data.write(to: destination, options: [.atomic])
        } catch {
            throw ProjectStorageError.projectSaveFailed(error.localizedDescription)
        }
    }

    /// 刪除指定專案 JSON 及其專屬素材目錄。
    public func deleteProject(id: UUID) async throws {
        let fm = FileManager.default
        let lowerURL = projectFileURL(for: id)
        let upperURL = projectsDirectory.appendingPathComponent("\(id.uuidString).json")
        let lowerAssets = assetsDirectoryURL(for: id)
        let upperAssets = assetsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)

        do {
            for target in [lowerURL, upperURL, lowerAssets, upperAssets] {
                if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
            }
        } catch {
            throw ProjectStorageError.projectDeleteFailed(error.localizedDescription)
        }
    }

    /// 安全存取 security-scoped 來源檔案、拷貝至專案素材目錄並偵測影音／圖片中繼資料。
    public func importAssetFile(
        from sourceURL: URL,
        kind: AssetKind,
        projectID: UUID
    ) async throws -> (AssetReference, URL) {
        guard sourceURL.isFileURL else {
            throw ProjectStorageError.invalidSourceFile("非本機檔案 URL：\(sourceURL.absoluteString)")
        }

        #if canImport(Darwin)
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        #endif

        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw ProjectStorageError.invalidSourceFile("找不到檔案：\(sourceURL.lastPathComponent)")
        }
        guard fm.isReadableFile(atPath: sourceURL.path) else {
            throw ProjectStorageError.securityScopeAccessDenied(sourceURL.lastPathComponent)
        }

        let targetDir = assetsDirectoryURL(for: projectID)
        let assetID = UUID()
        let ext = Self.sanitizedExtension(from: sourceURL, fallbackFor: kind)
        let storedFilename = ext.isEmpty
            ? assetID.uuidString.lowercased()
            : "\(assetID.uuidString.lowercased()).\(ext)"
        let destinationURL = targetDir.appendingPathComponent(storedFilename)
        let tempURL = targetDir.appendingPathComponent(".\(storedFilename)-\(UUID().uuidString).tmp")

        let fileSizeBytes: Int64
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            defer {
                try? fm.removeItem(at: tempURL)
            }
            try fm.copyItem(at: sourceURL, to: tempURL)
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destinationURL)
            }
            let values = try destinationURL.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize {
                fileSizeBytes = Int64(size)
            } else {
                let attrs = try fm.attributesOfItem(atPath: destinationURL.path)
                fileSizeBytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            }
        } catch let storageError as ProjectStorageError {
            throw storageError
        } catch {
            throw ProjectStorageError.assetCopyFailed(error.localizedDescription)
        }

        if kind == .font {
            guard ["ttf", "otf"].contains(sourceURL.pathExtension.lowercased()),
                  let provider = CGDataProvider(url: destinationURL as CFURL),
                  let font = CGFont(provider), font.numberOfGlyphs > 0 else {
                try? fm.removeItem(at: destinationURL)
                throw ProjectStorageError.invalidSourceFile("請選擇有效的 TTF 或 OTF 字體檔。")
            }
        }
        let metadata = await Self.inspectMetadata(at: destinationURL, kind: kind)
        let originalFilename = sourceURL.lastPathComponent.isEmpty ? storedFilename : sourceURL.lastPathComponent
        let asset = AssetReference(
            id: assetID,
            kind: kind,
            originalFilename: originalFilename,
            relativePath: "media/\(storedFilename)",
            duration: metadata.duration,
            width: metadata.width,
            height: metadata.height,
            fps: metadata.fps,
            fileSizeBytes: fileSizeBytes
        )
        return (asset, destinationURL)
    }

    /// 解析專案素材在磁碟上的實際 URL（防範路徑穿越，支援平坦或 `media/` 相對路徑）。
    public nonisolated func resolveAssetURL(for asset: AssetReference, projectID: UUID) -> URL {
        let fm = FileManager.default
        let lowerDir = assetsDirectoryURL(for: projectID)
        let upperDir = assetsDirectory.appendingPathComponent(projectID.uuidString, isDirectory: true)
        let projectDir = fm.fileExists(atPath: lowerDir.path) || !fm.fileExists(atPath: upperDir.path)
            ? lowerDir
            : upperDir

        let safeComponents = asset.relativePath
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }

        let filename = safeComponents.last ?? "\(asset.id.uuidString.lowercased())"
        let flatCandidate = projectDir.appendingPathComponent(filename)
        if fm.fileExists(atPath: flatCandidate.path) {
            return flatCandidate
        }

        if safeComponents.count > 1 {
            var nested = projectDir
            for component in safeComponents {
                nested.appendPathComponent(component)
            }
            if fm.fileExists(atPath: nested.path) {
                return nested
            }
        }

        return flatCandidate
    }

    /// 讀取 Bundled `sample-presets.json` 並轉換為 `(ArchiveManifest, PresetPayload)` 陣列。
    public nonisolated func loadBundledPresets() -> [(manifest: ArchiveManifest, payload: PresetPayload)] {
        guard let url = bundledPresetsURL,
              let data = try? Data(contentsOf: url) else {
            return []
        }
        return Self.decodeBundledPresets(from: data)
    }

    /// 將 `sample-presets.json` 原始資料解析為 `(ArchiveManifest, PresetPayload)`（純函式，便於測試）。
    public nonisolated static func decodeBundledPresets(
        from data: Data
    ) -> [(manifest: ArchiveManifest, payload: PresetPayload)] {
        let decoder = JSONDecoder()
        guard let document = try? decoder.decode(BuiltinPresetsDocument.self, from: data) else {
            return []
        }

        return document.presets.map { entry in
            var requiredEffects: [String] = []
            var seenEffects = Set<String>()

            let effects: [EffectInstance] = entry.effects.map { rawEffect in
                if seenEffects.insert(rawEffect.effectID).inserted {
                    requiredEffects.append(rawEffect.effectID)
                }

                let descriptor = EffectRegistry.shared.descriptor(for: rawEffect.effectID)
                let rawParams = rawEffect.parameters ?? [:]
                let rawKeyframes = rawEffect.keyframes ?? [:]
                let allKeys = Set(rawParams.keys).union(rawKeyframes.keys).sorted()

                var paramMap: [String: AnimatableProperty<PropertyValue>] = [:]
                paramMap.reserveCapacity(allKeys.count)

                for key in allKeys {
                    let paramDescriptor = descriptor?.parameters.first(where: { $0.key == key })
                    let kfEntries = rawKeyframes[key] ?? []
                    let mappedKeyframes: [Keyframe<PropertyValue>] = kfEntries.compactMap { kf in
                        guard let value = kf.value.toPropertyValue(expectedType: paramDescriptor?.type) else {
                            return nil
                        }
                        let interpolation = KeyframeInterpolation(rawValue: kf.interpolation ?? "bezier") ?? .bezier
                        let outInf = kf.outInfluence.map { Vec2(x: $0.x, y: $0.y) } ?? Vec2(x: 0.33, y: 0.0)
                        let inInf = kf.inInfluence.map { Vec2(x: $0.x, y: $0.y) } ?? Vec2(x: 0.33, y: 1.0)
                        return Keyframe(
                            time: RationalTime.fromSeconds(kf.time),
                            value: value,
                            interpolation: interpolation,
                            inInfluence: inInf,
                            outInfluence: outInf
                        )
                    }

                    let staticVal: PropertyValue
                    if let rawValue = rawParams[key],
                       let converted = rawValue.toPropertyValue(expectedType: paramDescriptor?.type) {
                        staticVal = converted
                    } else if let firstKF = mappedKeyframes.first?.value {
                        staticVal = firstKF
                    } else if let fallback = paramDescriptor?.defaultValue {
                        staticVal = fallback
                    } else {
                        continue
                    }

                    paramMap[key] = AnimatableProperty(
                        staticValue: staticVal,
                        keyframes: mappedKeyframes
                    )
                }

                return EffectInstance(
                    effectID: rawEffect.effectID,
                    displayName: rawEffect.displayName,
                    isEnabled: rawEffect.isEnabled ?? true,
                    parameters: paramMap
                )
            }

            let manifest = ArchiveManifest(
                format: ArchiveManifest.expectedFormat,
                packageType: .preset,
                schemaVersion: document.schemaVersion,
                id: deterministicUUID(from: entry.id),
                name: entry.name,
                author: entry.author ?? "MotionFX Studio",
                description: entry.description ?? "",
                tags: entry.tags ?? [],
                requiredEffects: requiredEffects,
                payloadFile: "preset.json"
            )

            let durationMode = PresetDurationMode(rawValue: entry.durationMode ?? "stretchToClip") ?? .stretchToClip
            let anchor = PresetAnchor(rawValue: entry.anchor ?? "clipStart") ?? .clipStart
            let refSeconds = entry.referenceDurationSeconds ?? 1.0

            let payload = PresetPayload(
                presetVersion: document.schemaVersion,
                durationMode: durationMode,
                referenceDuration: RationalTime.fromSeconds(max(0.05, refSeconds)),
                anchor: anchor,
                effects: effects
            )

            return (manifest: manifest, payload: payload)
        }
    }

    // MARK: - 私有輔助方法

    private nonisolated func projectFileURL(for id: UUID) -> URL {
        projectsDirectory.appendingPathComponent("\(id.uuidString.lowercased()).json")
    }

    private struct AssetMetadata: Sendable {
        var duration: RationalTime?
        var width: Int?
        var height: Int?
        var fps: Double?
    }

    private static func inspectMetadata(at url: URL, kind: AssetKind) async -> AssetMetadata {
        switch kind {
        case .video:
            return await inspectVideoMetadata(at: url)
        case .image:
            return inspectImageMetadata(at: url)
        case .audio:
            return await inspectAudioMetadata(at: url)
        case .font, .lut:
            return AssetMetadata()
        }
    }

    private static func inspectVideoMetadata(at url: URL) async -> AssetMetadata {
        #if canImport(AVFoundation)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var result = AssetMetadata()

        if let cmDuration = try? await asset.load(.duration) {
            let seconds = cmDuration.seconds
            if seconds.isFinite && seconds > 0 {
                result.duration = RationalTime.fromSeconds(seconds)
            }
        }

        if let tracks = try? await asset.loadTracks(withMediaType: .video),
           let track = tracks.first {
            if let (naturalSize, preferredTransform, nominalRate) = try? await track.load(
                .naturalSize,
                .preferredTransform,
                .nominalFrameRate
            ) {
                #if canImport(CoreGraphics)
                let transformed = naturalSize.applying(preferredTransform)
                let w = Int(abs(transformed.width).rounded())
                let h = Int(abs(transformed.height).rounded())
                #else
                _ = preferredTransform
                let w = Int(abs(naturalSize.width).rounded())
                let h = Int(abs(naturalSize.height).rounded())
                #endif
                if w > 0 && h > 0 {
                    result.width = w
                    result.height = h
                }
                let fps = Double(nominalRate)
                if fps.isFinite && fps > 0 {
                    result.fps = fps
                }
            }
        }

        return result
        #else
        _ = url
        return AssetMetadata()
        #endif
    }

    private static func inspectAudioMetadata(at url: URL) async -> AssetMetadata {
        #if canImport(AVFoundation)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let cmDuration = try? await asset.load(.duration) else {
            return AssetMetadata()
        }
        let seconds = cmDuration.seconds
        guard seconds.isFinite && seconds > 0 else {
            return AssetMetadata()
        }
        return AssetMetadata(duration: RationalTime.fromSeconds(seconds))
        #else
        _ = url
        return AssetMetadata()
        #endif
    }

    private static func inspectImageMetadata(at url: URL) -> AssetMetadata {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return AssetMetadata()
        }
        let rawWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        let rawHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        guard var width = rawWidth, var height = rawHeight, width > 0, height > 0 else {
            return AssetMetadata()
        }
        // EXIF 方向 5–8 代表旋轉 90°/270°，需對調寬高。
        if let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
           (5...8).contains(orientation) {
            swap(&width, &height)
        }
        return AssetMetadata(width: width, height: height)
        #else
        _ = url
        return AssetMetadata()
        #endif
    }

    private static func sanitizedExtension(from url: URL, fallbackFor kind: AssetKind) -> String {
        let raw = url.pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if !raw.isEmpty {
            return String(raw.prefix(16))
        }
        switch kind {
        case .video: return "mp4"
        case .image: return "png"
        case .audio: return "m4a"
        case .font: return "ttf"
        case .lut: return "cube"
        }
    }

    private nonisolated static func deterministicUUID(from identifier: String) -> UUID {
        let hex = ArchiveHasher.sha256Hex(Data(identifier.utf8))
        let chars = Array(hex.prefix(32))
        guard chars.count == 32 else { return UUID() }
        let formatted = [
            String(chars[0..<8]),
            String(chars[8..<12]),
            String(chars[12..<16]),
            String(chars[16..<20]),
            String(chars[20..<32])
        ].joined(separator: "-")
        return UUID(uuidString: formatted) ?? UUID()
    }
}

// MARK: - Bundled sample-presets.json 解碼結構

private struct BuiltinPresetsDocument: Decodable {
    let format: String
    let schemaVersion: Int
    let presets: [BuiltinPresetEntry]
}

private struct BuiltinPresetEntry: Decodable {
    let id: String
    let name: String
    let author: String?
    let category: String?
    let description: String?
    let tags: [String]?
    let durationMode: String?
    let referenceDurationSeconds: Double?
    let anchor: String?
    let effects: [BuiltinPresetEffect]
}

private struct BuiltinPresetEffect: Decodable {
    let effectID: String
    let displayName: String?
    let isEnabled: Bool?
    let parameters: [String: BuiltinJSONValue]?
    let keyframes: [String: [BuiltinKeyframeEntry]]?
}

private struct BuiltinKeyframeEntry: Decodable {
    let time: Double
    let value: BuiltinJSONValue
    let interpolation: String?
    let outInfluence: BuiltinVec2?
    let inInfluence: BuiltinVec2?
}

private struct BuiltinVec2: Decodable {
    let x: Double
    let y: Double
}

private enum BuiltinJSONValue: Decodable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case vec2(Vec2)
    case vec3(Vec3)
    case color(RGBA)

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let b = try? single.decode(Bool.self) {
                self = .bool(b)
                return
            }
            if let n = try? single.decode(Double.self) {
                self = .number(n)
                return
            }
            if let s = try? single.decode(String.self) {
                self = .string(s)
                return
            }
        }

        let container = try decoder.container(keyedBy: DynamicKey.self)
        func decodeDouble(_ key: String) -> Double? {
            guard let codingKey = DynamicKey(stringValue: key) else { return nil }
            return try? container.decode(Double.self, forKey: codingKey)
        }

        if let r = decodeDouble("r"), let g = decodeDouble("g"), let b = decodeDouble("b") {
            self = .color(RGBA(r: r, g: g, b: b, a: decodeDouble("a") ?? 1.0))
            return
        }
        if let x = decodeDouble("x"), let y = decodeDouble("y"), let z = decodeDouble("z") {
            self = .vec3(Vec3(x: x, y: y, z: z))
            return
        }
        if let x = decodeDouble("x"), let y = decodeDouble("y") {
            self = .vec2(Vec2(x: x, y: y))
            return
        }

        throw DecodingError.dataCorrupted(
            DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "不支援的預設參數 JSON 值"
            )
        )
    }

    func toPropertyValue(expectedType: ParameterType?) -> PropertyValue? {
        switch self {
        case .bool(let v):
            return .bool(v)
        case .number(let v):
            return .double(v)
        case .string(let s):
            if expectedType == .resource {
                return .resourceRef(s)
            }
            return .enumIndex(s)
        case .vec2(let v):
            return .vec2(v)
        case .vec3(let v):
            return .vec3(v)
        case .color(let c):
            return .color(c)
        }
    }
}
