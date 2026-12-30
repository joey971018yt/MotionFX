import Foundation
import EditorCore
import PresetArchive

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// RIFE 模型校驗碼設定結構。
public struct RIFEModelChecksumConfig: Codable, Sendable, Equatable {
    public let sha256: String
    public let sourceDescription: String
    /// 為 true 時表示目前仍為佔位值，驗證階段會改為依實際下載或覆寫值校驗。
    public let isPlaceholder: Bool

    public init(sha256: String, sourceDescription: String, isPlaceholder: Bool) {
        self.sha256 = sha256.lowercased()
        self.sourceDescription = sourceDescription
        self.isPlaceholder = isPlaceholder
    }
}

/// `.mlpackage` 模型套件內的單一遠端檔案規格與校驗資訊。
public struct RIFEModelFileSpec: Codable, Sendable, Equatable {
    public let relativePath: String
    public let url: URL
    public let expectedBytes: Int64
    public let sha256: String

    public init(relativePath: String, url: URL, expectedBytes: Int64, sha256: String) {
        self.relativePath = relativePath
        self.url = url
        self.expectedBytes = expectedBytes
        self.sha256 = sha256.lowercased()
    }
}

/// 支援按需下載的 RIFE Core ML（FP16）模型版本。
public enum RIFEModelVariant: String, CaseIterable, Codable, Sendable, Identifiable {
    case lite = "rife-v4-classic-fp16"
    case standard = "liquid-inbetween-fp16"
    case lite425 = "rife-v4.25-lite-fp16"
    case v426 = "rife-v4.26-fp16"

    static let legacyIDs: [String: Self] = [
        "rife-v4.15-lite-fp16": .lite,
        "rife-v4.6-fp16": .standard
    ]

    public static func resolve(_ id: String) -> Self? {
        Self(rawValue: id) ?? legacyIDs[id]
    }

    public var id: String { rawValue }

    /// 供介面顯示之人類可讀名稱。
    public var displayName: String {
        switch self {
        case .lite:
            return "RIFE v4 Classic"
        case .standard:
            return "LiquidInbetween"
        case .lite425: return "RIFE v4.25 Lite"
        case .v426: return "RIFE v4.26"
        }
    }

    /// 固定 Commit 的 MIT 開源 Core ML FP16 `.mlpackage` 檔案清單（先下載中繼資料，最後下載權重）。
    public var packageFiles: [RIFEModelFileSpec] {
        switch self {
        case .lite:
            let base = "https://huggingface.co/singletonstudio/RIFE-CoreML/resolve/da0950e975f962a56c84fdc45eb0c0dbe9e99dc0/RIFE.mlpackage"
            return [
                RIFEModelFileSpec(
                    relativePath: "Manifest.json",
                    url: URL(string: "\(base)/Manifest.json")!,
                    expectedBytes: 617,
                    sha256: "b79b502a7bbd15e22a48320b3aa09c843296a97864819d1b8ac64d053b3ca1bd"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/model.mlmodel",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/model.mlmodel")!,
                    expectedBytes: 211_300,
                    sha256: "ceace3a5b502618629d9956177113a32c21a78cd4d03a111f02ad70ff7b7b5c5"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/weights/weight.bin",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/weights/weight.bin")!,
                    expectedBytes: 4_585_780,
                    sha256: "4847c4c54157488f95624570034a1e28fb9e0aa76a802ea13e536ae399220ff0"
                )
            ]
        case .standard:
            let base = "https://huggingface.co/jc-builds/LiquidInbetween/resolve/0fb23af370a696afc505e3443cc69cd3ee63cf10/LiquidInbetweenNet.mlpackage"
            return [
                RIFEModelFileSpec(
                    relativePath: "Manifest.json",
                    url: URL(string: "\(base)/Manifest.json")!,
                    expectedBytes: 617,
                    sha256: "96ec596a79f9e1ef1c3df32a053173afbd0ec3bf0297339b55d2a5e6df7eb17a"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/model.mlmodel",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/model.mlmodel")!,
                    expectedBytes: 191_434,
                    sha256: "3e5b28063b63c4a923d7f0aba90a154a32e5876dd6e61018d3ab745e555b07f6"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/weights/weight.bin",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/weights/weight.bin")!,
                    expectedBytes: 8_782_644,
                    sha256: "0a9e61af9ce4ffba98235445b31d9ba552bfa20ae217c281c0982112ead31720"
                )
            ]
        case .lite425:
            let base = "https://raw.githubusercontent.com/joey971018yt/MotionFX/4fddb741792c28b531ea65c205bcfb549f9d94df/Models/RIFE425.mlpackage"
            return [
                RIFEModelFileSpec(
                    relativePath: "Manifest.json",
                    url: URL(string: "\(base)/Manifest.json")!,
                    expectedBytes: 617,
                    sha256: "d259fba3fa59b9d3cbf538159add08e4614f1614fae509926cca8d130a2659b4"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/model.mlmodel",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/model.mlmodel")!,
                    expectedBytes: 211734,
                    sha256: "6d0f0c7017b9035baf6e62f7841924cceb400e6e9519e4155a5755575c1e1b02"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/weights/weight.bin",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/weights/weight.bin")!,
                    expectedBytes: 11245352,
                    sha256: "091b3d978643e3013507a774149769adc116694001a5b147cca5f628285929cc"
                ),
            ]
        case .v426:
            let base = "https://raw.githubusercontent.com/joey971018yt/MotionFX/4fddb741792c28b531ea65c205bcfb549f9d94df/Models/RIFE426.mlpackage"
            return [
                RIFEModelFileSpec(
                    relativePath: "Manifest.json",
                    url: URL(string: "\(base)/Manifest.json")!,
                    expectedBytes: 617,
                    sha256: "f9cf653820dae0f846a2109a73890dd42e6dcf71e4380ed24834f289af4b751a"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/model.mlmodel",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/model.mlmodel")!,
                    expectedBytes: 211761,
                    sha256: "476e914c8bc0279b63443500ab699f0896da85e0d1abdb7e39aaaa45d0f0221f"
                ),
                RIFEModelFileSpec(
                    relativePath: "Data/com.apple.CoreML/weights/weight.bin",
                    url: URL(string: "\(base)/Data/com.apple.CoreML/weights/weight.bin")!,
                    expectedBytes: 11329192,
                    sha256: "1ada1f142eac3d2961820374b31a4b815bd38c37315559cdc5d5c13f68190e87"
                ),
            ]
        }
    }

    /// 預設權重下載網址（保留相容 API；實際下載管線使用 `packageFiles` 完整組裝 `.mlpackage`）。
    public var defaultDownloadURL: URL {
        packageFiles.last!.url
    }

    /// 驗證後的 `.mlpackage` 目錄樹 SHA-256 摘要（與 `computeSHA256(at:)` 規則一致）。
    public var expectedSHA256: RIFEModelChecksumConfig {
        switch self {
        case .lite:
            return RIFEModelChecksumConfig(
                sha256: "e6c929a596f579bb6b3bc21e6b78eb11c8d1c03cfc75479bf56af3fdf0b5b713",
                sourceDescription: "singletonstudio/RIFE-CoreML @ da0950e9 (MIT, Core ML FP16)",
                isPlaceholder: false
            )
        case .standard:
            return RIFEModelChecksumConfig(
                sha256: "595b9ec4cb53f2a24d2e5c912fab9e7b384d1531f39b80196d6ba0c5107c9fe1",
                sourceDescription: "jc-builds/LiquidInbetween @ 0fb23af3 (MIT, Core ML FP16)",
                isPlaceholder: false
            )
        case .lite425:
            return RIFEModelChecksumConfig(
                sha256: "f3ad4671cc7bc4e7e20903757ff65aa2ae6a6263c6178437c6f1c0c8c7926947",
                sourceDescription: "hzwer/Practical-RIFE · \(displayName) · MIT · 4fddb741",
                isPlaceholder: false
            )
        case .v426:
            return RIFEModelChecksumConfig(
                sha256: "ed1f2b6a5c05827ef258e435222d3f230a9f25c42b69bd1dc77591adab8245a6",
                sourceDescription: "hzwer/Practical-RIFE · \(displayName) · MIT · 4fddb741",
                isPlaceholder: false
            )
        }
    }

    /// 預估佔用磁碟空間（bytes）。
    public var approximateSizeBytes: Int64 {
        packageFiles.reduce(0) { $0 + $1.expectedBytes }
    }

    public var recommendedTier: HardwareTier {
        switch self {
        case .lite: return .tierC
        case .standard, .lite425: return .tierB
        case .v426: return .tierA
        }
    }

    /// 儲存在 `ApplicationSupport/MLModels/` 下的套件檔名。
    public var packageFilename: String {
        "\(rawValue).mlpackage"
    }

    /// 由字串安全解析模型變體，若無匹配則回退 `.lite`。
    public static func from(rawOrFallback value: String) -> RIFEModelVariant {
        resolve(value) ?? .lite
    }
}

/// 模型下載與校驗進度快照。
public struct ModelDownloadProgress: Sendable, Equatable {
    public let variant: RIFEModelVariant
    public let bytesWritten: Int64
    public let totalBytes: Int64
    public let fraction: Double
    public let isVerifying: Bool
    public let isComplete: Bool

    public init(
        variant: RIFEModelVariant,
        bytesWritten: Int64,
        totalBytes: Int64,
        fraction: Double,
        isVerifying: Bool = false,
        isComplete: Bool = false
    ) {
        self.variant = variant
        self.bytesWritten = max(0, bytesWritten)
        self.totalBytes = max(0, totalBytes)
        self.fraction = min(max(fraction, 0.0), 1.0)
        self.isVerifying = isVerifying
        self.isComplete = isComplete
    }
}

/// RIFE 模型下載、校驗與檔案管理錯誤。
public enum RIFEModelError: Error, Sendable, Equatable, LocalizedError {
    case invalidURL(String)
    case httpError(statusCode: Int)
    case checksumMismatch(expected: String, actual: String)
    case downloadAlreadyInProgress(RIFEModelVariant)
    case missingDownloadedFile
    case invalidPackageFormat(String)
    case fileSystemError(String)
    case transportError(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "無效的模型下載網址：\(url)"
        case .httpError(let code):
            return "模型下載失敗（HTTP \(code)）"
        case .checksumMismatch(let expected, let actual):
            return "模型完整性校驗失敗（預期 \(expected.prefix(12))…，實際 \(actual.prefix(12))…）"
        case .downloadAlreadyInProgress(let variant):
            return "模型 \(variant.displayName) 正在下載中"
        case .missingDownloadedFile:
            return "找不到已下載的模型暫存檔"
        case .invalidPackageFormat(let message):
            return "無效的模型套件格式：\(message)"
        case .fileSystemError(let message):
            return "模型檔案操作失敗：\(message)"
        case .transportError(let message):
            return "網路傳輸失敗：\(message)"
        case .cancelled:
            return "模型下載已取消"
        }
    }
}

/// 下載結果封裝，供 `URLSession` 代理回傳給 `RIFEModelManager`。
private enum DownloadDelegateEvent: Sendable {
    case progress(bytesWritten: Int64, totalBytes: Int64)
    case finished(stagedFileURL: URL, totalBytes: Int64)
    case failed(RIFEModelError)
}

/// 執行緒安全的 `URLSessionDownloadDelegate` 橋接器，確保暫存檔於回呼結束前搬移且串流必然終止。
private final class ModelDownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let stagingDirectory: URL
    private let variant: RIFEModelVariant
    private let fallbackExpectedBytes: Int64
    private let onEvent: @Sendable (DownloadDelegateEvent) -> Void
    private var hasFinished = false

    init(
        stagingDirectory: URL,
        variant: RIFEModelVariant,
        fallbackExpectedBytes: Int64,
        onEvent: @escaping @Sendable (DownloadDelegateEvent) -> Void
    ) {
        self.stagingDirectory = stagingDirectory
        self.variant = variant
        self.fallbackExpectedBytes = max(fallbackExpectedBytes, 1)
        self.onEvent = onEvent
        super.init()
    }

    private func markFinished() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if hasFinished { return false }
        hasFinished = true
        return true
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let expected = totalBytesExpectedToWrite > 0
            ? totalBytesExpectedToWrite
            : fallbackExpectedBytes
        onEvent(.progress(bytesWritten: totalBytesWritten, totalBytes: expected))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard markFinished() else { return }

        if let http = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            onEvent(.failed(.httpError(statusCode: http.statusCode)))
            return
        }

        let fm = FileManager.default
        let stagedFile = stagingDirectory.appendingPathComponent("\(variant.rawValue)-\(UUID().uuidString).download")
        do {
            try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            if fm.fileExists(atPath: stagedFile.path) {
                try fm.removeItem(at: stagedFile)
            }
            // 必須於代理回呼返回前同步搬移，避免系統立即刪除暫存檔
            try fm.moveItem(at: location, to: stagedFile)
            let attrs = try fm.attributesOfItem(atPath: stagedFile.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            onEvent(.finished(stagedFileURL: stagedFile, totalBytes: size))
        } catch {
            onEvent(.failed(.fileSystemError(error.localizedDescription)))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        guard markFinished() else { return }
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                onEvent(.failed(.cancelled))
            } else {
                onEvent(.failed(.transportError(error.localizedDescription)))
            }
        } else {
            onEvent(.failed(.missingDownloadedFile))
        }
    }
}

/// 管理 RIFE Core ML 模型之按需下載、SHA-256 校驗與 `ApplicationSupport/MLModels/` 原子安裝。
public actor RIFEModelManager {
    public static let shared = RIFEModelManager()

    private static let zipArchiveLimits = ArchiveSecurityLimits(
        maxCompressedBytes: 256 * 1024 * 1024,
        maxUncompressedBytes: 512 * 1024 * 1024,
        maxFileCount: 500,
        maxJSONFileBytes: 20 * 1024 * 1024
    )

    private let modelsDirectory: URL
    private let stagingDirectory: URL
    private let downloadURLOverrides: [RIFEModelVariant: URL]
    private let checksumOverrides: [RIFEModelVariant: String]

    private var activeVariants: Set<RIFEModelVariant> = []
    private var cancelledVariants: Set<RIFEModelVariant> = []
    private var activeTasks: [RIFEModelVariant: URLSessionDownloadTask] = [:]
    private var activeSessions: [RIFEModelVariant: URLSession] = [:]
    private var lastErrors: [RIFEModelVariant: RIFEModelError] = [:]

    public init(
        baseDirectory: URL? = nil,
        downloadURLOverrides: [RIFEModelVariant: URL] = [:],
        checksumOverrides: [RIFEModelVariant: String] = [:]
    ) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            root = appSupport.appendingPathComponent("MLModels", isDirectory: true)
        }
        self.modelsDirectory = root
        self.stagingDirectory = root.appendingPathComponent(".staging", isDirectory: true)
        self.downloadURLOverrides = downloadURLOverrides
        self.checksumOverrides = checksumOverrides.mapValues { $0.lowercased() }
    }

    /// 取得模型根目錄（`ApplicationSupport/MLModels/`）。
    public func modelsDirectoryURL() -> URL {
        modelsDirectory
    }

    private var migratedIDs: [String: String]?
    private var trustedPackages: Set<RIFEModelVariant> = []

    // 2.0.1 and 2.1.0 assigned opposite networks to the same filenames.
    // Identify each package independently. Save aliases before moving anything
    // so an interrupted upgrade can resume without losing project selections.
    public func legacySelections() -> [String: String] {
        if let migratedIDs { return migratedIDs }
        let fm = FileManager.default
        let index = modelsDirectory.appendingPathComponent("legacy-models.json")
        var aliases = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: index))) ?? [:]
        var pending: [(URL, RIFEModelVariant)] = []
        for (id, _) in RIFEModelVariant.legacyIDs {
            let old = modelsDirectory.appendingPathComponent(id + ".mlpackage")
            guard Self.isValidMLPackageDirectory(at: old),
                  let hash = try? Self.computeSHA256(at: old),
                  let actual = [RIFEModelVariant.lite, .standard].first(where: {
                      resolveExpectedSHA256(for: $0, override: nil) == hash
                  }) else { continue }
            aliases[id] = actual.rawValue
            pending.append((old, actual))
        }
        if !pending.isEmpty {
            do {
                try JSONEncoder().encode(aliases).write(to: index, options: .atomic)
                for (old, actual) in pending {
                    let destination = modelsDirectory.appendingPathComponent(actual.packageFilename)
                    if !fm.fileExists(atPath: destination.path) {
                        try fm.moveItem(at: old, to: destination)
                        removeCompiledCache(for: actual)
                    }
                }
            } catch {
                for (_, variant) in pending { lastErrors[variant] = .fileSystemError(error.localizedDescription) }
            }
        }
        migratedIDs = aliases
        return aliases
    }

    private var inventoryLoaded = false

    public func availableVariants() -> Set<RIFEModelVariant> {
        // Installs and removals are serialized by this actor. Avoid touching
        // every package and hashing its directory tree on the playback path.
        if !inventoryLoaded {
            for variant in RIFEModelVariant.allCases { _ = modelURL(for: variant) }
            inventoryLoaded = true
        }
        return trustedPackages
    }

    /// 檢查指定變體是否已完整安裝於本機（必須為包含 `Manifest.json` 的有效 `.mlpackage` 目錄）。
    public func isInstalled(_ variant: RIFEModelVariant) -> Bool {
        modelURL(for: variant) != nil
    }

    /// 回傳已安裝模型的本機路徑；未安裝或結構損毀時回傳 `nil`。
    public func modelURL(for variant: RIFEModelVariant) -> URL? {
        _ = legacySelections()
        let url = modelsDirectory.appendingPathComponent(variant.packageFilename, isDirectory: true)
        if trustedPackages.contains(variant) {
            if FileManager.default.fileExists(atPath: url.path) { return url }
            trustedPackages.remove(variant)
        }
        guard Self.isValidMLPackageDirectory(at: url) else { return nil }
        guard let expected = resolveExpectedSHA256(for: variant, override: nil),
              let actual = try? Self.computeSHA256(at: url) else { return nil }
        guard actual == expected else {
            lastErrors[variant] = .checksumMismatch(expected: expected, actual: actual)
            return nil
        }
        trustedPackages.insert(variant)
        return url
    }

    /// 計算所有已安裝 RIFE 模型佔用之總位元組數。
    public func installedSizeBytes() -> Int64 {
        RIFEModelVariant.allCases.reduce(0) { total, variant in
            total + installedSizeBytes(for: variant)
        }
    }

    /// 計算指定模型變體佔用之位元組數。
    public func installedSizeBytes(for variant: RIFEModelVariant) -> Int64 {
        guard let url = modelURL(for: variant) else { return 0 }
        return Self.computePathSize(at: url)
    }

    /// 取得某變體最近一次下載或校驗發生的錯誤。
    public func lastError(for variant: RIFEModelVariant) -> RIFEModelError? {
        lastErrors[variant]
    }

    /// 取消進行中的模型下載。
    public func cancelDownload(_ variant: RIFEModelVariant) {
        if activeVariants.contains(variant) {
            cancelledVariants.insert(variant)
        }
        activeTasks[variant]?.cancel()
        activeTasks[variant] = nil
        activeSessions[variant]?.invalidateAndCancel()
        activeSessions[variant] = nil
    }

    /// 刪除已安裝的模型、編譯快取與暫存殘檔。
    public func deleteModel(_ variant: RIFEModelVariant) throws {
        _ = legacySelections()
        trustedPackages.remove(variant)
        cancelDownload(variant)
        let fm = FileManager.default
        let targetURL = modelsDirectory.appendingPathComponent(variant.packageFilename, isDirectory: true)
        if fm.fileExists(atPath: targetURL.path) {
            do {
                try fm.removeItem(at: targetURL)
            } catch {
                throw RIFEModelError.fileSystemError(error.localizedDescription)
            }
        }
        removeCompiledCache(for: variant)
        lastErrors[variant] = nil
    }

    /// 對已安裝模型執行 SHA-256 完整性校驗。
    public func verifyModelIntegrity(
        _ variant: RIFEModelVariant,
        expectedSHA256 overrideSHA256: String? = nil
    ) throws -> Bool {
        guard let url = modelURL(for: variant) else { return false }
        let actualHash = try Self.computeSHA256(at: url)
        let resolvedExpected = resolveExpectedSHA256(for: variant, override: overrideSHA256)
        guard let expected = resolvedExpected else {
            return actualHash.count == 64
        }
        return actualHash == expected
    }

    /// 以 `URLSession` 下載模型（預設依 `packageFiles` 組裝 `.mlpackage`，或支援覆寫單一 `.zip` 網址），完成後進行 SHA-256 校驗與原子安裝。
    public func downloadModel(
        _ variant: RIFEModelVariant,
        from overrideURL: URL? = nil,
        expectedSHA256 overrideSHA256: String? = nil
    ) -> AsyncStream<ModelDownloadProgress> {
        let singleFileOverrideURL = overrideURL ?? downloadURLOverrides[variant]
        let expectedHash = resolveExpectedSHA256(for: variant, override: overrideSHA256)
        let stagingDir = self.stagingDirectory

        return AsyncStream { continuation in
            Task {
                await self.startDownloadPipeline(
                    variant: variant,
                    singleFileOverrideURL: singleFileOverrideURL,
                    expectedSHA256: expectedHash,
                    stagingDirectory: stagingDir,
                    continuation: continuation
                )
            }
        }
    }

    /// 供離線匯入或單元測試使用的本機安裝入口（支援 `.mlpackage` 目錄或 STORE-mode `.zip` 封裝，同樣走 SHA-256 校驗與原子寫入）。
    @discardableResult
    public func installLocalModel(
        _ variant: RIFEModelVariant,
        from sourceURL: URL,
        expectedSHA256 overrideSHA256: String? = nil
    ) throws -> URL {
        let fm = FileManager.default
        let tempRoot = stagingDirectory.appendingPathComponent("\(variant.rawValue)-local-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: tempRoot)
        }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            let preparedURL = try Self.prepareInstallablePackage(from: sourceURL, stagingRoot: tempRoot)
            let expectedHash = resolveExpectedSHA256(for: variant, override: overrideSHA256)
            if let expectedHash {
                let preparedHash = try Self.computeSHA256(at: preparedURL)
                let matchedPrepared = (preparedHash == expectedHash)
                let matchedArchive: Bool
                if !matchedPrepared && preparedURL != sourceURL {
                    matchedArchive = (try Self.computeSHA256(at: sourceURL)) == expectedHash
                } else {
                    matchedArchive = false
                }
                guard matchedPrepared || matchedArchive else {
                    let err = RIFEModelError.checksumMismatch(expected: expectedHash, actual: preparedHash)
                    lastErrors[variant] = err
                    throw err
                }
            }
            let installedURL = try atomicInstall(variant: variant, from: preparedURL)
            lastErrors[variant] = nil
            return installedURL
        } catch let modelError as RIFEModelError {
            lastErrors[variant] = modelError
            throw modelError
        } catch {
            let err = RIFEModelError.fileSystemError(error.localizedDescription)
            lastErrors[variant] = err
            throw err
        }
    }

    // MARK: - 內部管線

    private func startDownloadPipeline(
        variant: RIFEModelVariant,
        singleFileOverrideURL: URL?,
        expectedSHA256: String?,
        stagingDirectory: URL,
        continuation: AsyncStream<ModelDownloadProgress>.Continuation
    ) async {
        guard !activeVariants.contains(variant) else {
            lastErrors[variant] = .downloadAlreadyInProgress(variant)
            continuation.finish()
            return
        }

        activeVariants.insert(variant)
        cancelledVariants.remove(variant)
        lastErrors[variant] = nil

        defer {
            cleanupActiveDownload(variant: variant)
            activeVariants.remove(variant)
            cancelledVariants.remove(variant)
        }

        continuation.onTermination = { termination in
            if case .cancelled = termination {
                Task {
                    await self.cancelDownload(variant)
                }
            }
        }

        if let singleFileOverrideURL {
            await runSingleFileDownloadPipeline(
                variant: variant,
                url: singleFileOverrideURL,
                expectedSHA256: expectedSHA256,
                stagingDirectory: stagingDirectory,
                continuation: continuation
            )
        } else {
            await runPackageFilesDownloadPipeline(
                variant: variant,
                expectedSHA256: expectedSHA256,
                stagingDirectory: stagingDirectory,
                continuation: continuation
            )
        }

        continuation.finish()
    }

    private func runSingleFileDownloadPipeline(
        variant: RIFEModelVariant,
        url: URL,
        expectedSHA256: String?,
        stagingDirectory: URL,
        continuation: AsyncStream<ModelDownloadProgress>.Continuation
    ) async {
        let initialTotal = max(variant.approximateSizeBytes, 1)
        continuation.yield(
            ModelDownloadProgress(
                variant: variant,
                bytesWritten: 0,
                totalBytes: initialTotal,
                fraction: 0.0
            )
        )

        let downloadResult = await downloadSingleFile(
            variant: variant,
            url: url,
            fallbackExpectedBytes: initialTotal,
            stagingDirectory: stagingDirectory
        ) { fileWritten, fileTotal in
            let safeTotal = max(fileTotal, max(fileWritten, 1))
            let rawFraction = Double(fileWritten) / Double(safeTotal)
            continuation.yield(
                ModelDownloadProgress(
                    variant: variant,
                    bytesWritten: fileWritten,
                    totalBytes: safeTotal,
                    fraction: min(max(rawFraction * 0.9, 0.0), 0.9)
                )
            )
        }

        let stagedURL: URL
        let finalBytes: Int64
        switch downloadResult {
        case .success(let info):
            stagedURL = info.url
            finalBytes = info.bytes
        case .failure(let error):
            lastErrors[variant] = error
            return
        }

        let fm = FileManager.default
        let extractRoot = stagingDirectory.appendingPathComponent("\(variant.rawValue)-extract-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: stagedURL)
            try? fm.removeItem(at: extractRoot)
        }

        continuation.yield(
            ModelDownloadProgress(
                variant: variant,
                bytesWritten: finalBytes,
                totalBytes: finalBytes,
                fraction: 0.94,
                isVerifying: true,
                isComplete: false
            )
        )

        do {
            try fm.createDirectory(at: extractRoot, withIntermediateDirectories: true)
            let preparedURL = try Self.prepareInstallablePackage(from: stagedURL, stagingRoot: extractRoot)
            if let expectedSHA256 {
                let archiveHash = try Self.computeSHA256(at: stagedURL)
                let matchedArchive = (archiveHash == expectedSHA256)
                let preparedHash = matchedArchive ? archiveHash : (try Self.computeSHA256(at: preparedURL))
                guard matchedArchive || preparedHash == expectedSHA256 else {
                    lastErrors[variant] = .checksumMismatch(expected: expectedSHA256, actual: preparedHash)
                    return
                }
            }

            _ = try atomicInstall(variant: variant, from: preparedURL)
            lastErrors[variant] = nil
            continuation.yield(
                ModelDownloadProgress(
                    variant: variant,
                    bytesWritten: finalBytes,
                    totalBytes: finalBytes,
                    fraction: 1.0,
                    isVerifying: false,
                    isComplete: true
                )
            )
        } catch let modelError as RIFEModelError {
            lastErrors[variant] = modelError
        } catch {
            lastErrors[variant] = .fileSystemError(error.localizedDescription)
        }
    }

    private func runPackageFilesDownloadPipeline(
        variant: RIFEModelVariant,
        expectedSHA256: String?,
        stagingDirectory: URL,
        continuation: AsyncStream<ModelDownloadProgress>.Continuation
    ) async {
        let specs = variant.packageFiles
        let totalExpected = max(specs.reduce(Int64(0)) { $0 + $1.expectedBytes }, 1)

        continuation.yield(
            ModelDownloadProgress(
                variant: variant,
                bytesWritten: 0,
                totalBytes: totalExpected,
                fraction: 0.0
            )
        )

        let fm = FileManager.default
        let stagingBundle = stagingDirectory.appendingPathComponent("\(variant.rawValue)-bundle-\(UUID().uuidString).mlpackage", isDirectory: true)
        defer {
            try? fm.removeItem(at: stagingBundle)
        }

        do {
            try fm.createDirectory(at: stagingBundle, withIntermediateDirectories: true)
        } catch {
            lastErrors[variant] = .fileSystemError(error.localizedDescription)
            return
        }

        var completedBytes: Int64 = 0

        for spec in specs {
            if cancelledVariants.contains(variant) {
                lastErrors[variant] = .cancelled
                return
            }

            do {
                try ZipArchiveCodec.validateSafeRelativePath(spec.relativePath)
            } catch {
                lastErrors[variant] = .invalidPackageFormat("不安全的模型檔案路徑：\(spec.relativePath)")
                return
            }

            let baseBytes = completedBytes
            let result = await downloadSingleFile(
                variant: variant,
                url: spec.url,
                fallbackExpectedBytes: max(spec.expectedBytes, 1),
                stagingDirectory: stagingDirectory
            ) { fileWritten, _ in
                let aggregateWritten = min(baseBytes + fileWritten, totalExpected)
                let fraction = min(max(Double(aggregateWritten) / Double(totalExpected) * 0.92, 0.0), 0.92)
                continuation.yield(
                    ModelDownloadProgress(
                        variant: variant,
                        bytesWritten: aggregateWritten,
                        totalBytes: totalExpected,
                        fraction: fraction
                    )
                )
            }

            let tempFileURL: URL
            let actualBytes: Int64
            switch result {
            case .success(let info):
                tempFileURL = info.url
                actualBytes = info.bytes
            case .failure(let error):
                lastErrors[variant] = cancelledVariants.contains(variant) ? .cancelled : error
                return
            }

            defer {
                try? fm.removeItem(at: tempFileURL)
            }

            do {
                let fileHash = try Self.computeSHA256(at: tempFileURL)
                guard fileHash == spec.sha256 else {
                    lastErrors[variant] = .checksumMismatch(expected: spec.sha256, actual: fileHash)
                    return
                }

                let destFileURL = stagingBundle.appendingPathComponent(spec.relativePath, isDirectory: false)
                try fm.createDirectory(at: destFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destFileURL.path) {
                    try fm.removeItem(at: destFileURL)
                }
                try fm.moveItem(at: tempFileURL, to: destFileURL)
                completedBytes += actualBytes
            } catch let modelError as RIFEModelError {
                lastErrors[variant] = modelError
                return
            } catch {
                lastErrors[variant] = .fileSystemError(error.localizedDescription)
                return
            }
        }

        if cancelledVariants.contains(variant) {
            lastErrors[variant] = .cancelled
            return
        }

        continuation.yield(
            ModelDownloadProgress(
                variant: variant,
                bytesWritten: completedBytes,
                totalBytes: max(totalExpected, completedBytes),
                fraction: 0.94,
                isVerifying: true,
                isComplete: false
            )
        )

        do {
            guard Self.isValidMLPackageDirectory(at: stagingBundle) else {
                lastErrors[variant] = .invalidPackageFormat("下載的模型套件缺少 Manifest.json")
                return
            }
            if let expectedSHA256 {
                let treeHash = try Self.computeSHA256(at: stagingBundle)
                guard treeHash == expectedSHA256 else {
                    lastErrors[variant] = .checksumMismatch(expected: expectedSHA256, actual: treeHash)
                    return
                }
            }

            _ = try atomicInstall(variant: variant, from: stagingBundle)
            lastErrors[variant] = nil
            continuation.yield(
                ModelDownloadProgress(
                    variant: variant,
                    bytesWritten: completedBytes,
                    totalBytes: max(completedBytes, totalExpected),
                    fraction: 1.0,
                    isVerifying: false,
                    isComplete: true
                )
            )
        } catch let modelError as RIFEModelError {
            lastErrors[variant] = modelError
        } catch {
            lastErrors[variant] = .fileSystemError(error.localizedDescription)
        }
    }

    private func downloadSingleFile(
        variant: RIFEModelVariant,
        url: URL,
        fallbackExpectedBytes: Int64,
        stagingDirectory: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async -> Result<(url: URL, bytes: Int64), RIFEModelError> {
        if url.isFileURL {
            // URLSession on Linux does not support file URLs. Stage a private
            // copy so cleanup never removes the original package or archive.
            let target = stagingDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(url.pathExtension)
            do {
                try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: target)
                let bytes = Self.computePathSize(at: target)
                onProgress(bytes, bytes)
                return .success((target, bytes))
            } catch {
                try? FileManager.default.removeItem(at: target)
                return .failure(.fileSystemError(error.localizedDescription))
            }
        }
        #if os(Linux)
        // swift-corelibs-foundation 6.2 can abort during _MultiHandle teardown
        // when a short-lived delegate session is created for each file.
        do {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.setValue("MotionFX/2.0", forHTTPHeaderField: "User-Agent")
            let (file, response) = try await URLSession.shared.download(for: request)
            if cancelledVariants.contains(variant) {
                try? FileManager.default.removeItem(at: file)
                return .failure(.cancelled)
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: file)
                return .failure(.httpError(statusCode: http.statusCode))
            }
            let bytes = Self.computePathSize(at: file)
            onProgress(bytes, bytes)
            return .success((file, bytes))
        } catch {
            return .failure(.transportError(error.localizedDescription))
        }
        #else
        let eventStream = AsyncStream<DownloadDelegateEvent> { eventCont in
            let delegate = ModelDownloadSessionDelegate(
                stagingDirectory: stagingDirectory,
                variant: variant,
                fallbackExpectedBytes: fallbackExpectedBytes
            ) { event in
                eventCont.yield(event)
                switch event {
                case .finished, .failed:
                    eventCont.finish()
                case .progress:
                    break
                }
            }

            let config = URLSessionConfiguration.default
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 300
            #if canImport(Darwin)
            config.waitsForConnectivity = false
            #endif
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.setValue("MotionFX/2.0", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)

            self.registerActiveDownload(variant: variant, session: session, task: task)

            eventCont.onTermination = { termination in
                if case .cancelled = termination {
                    Task {
                        await self.cancelDownload(variant)
                    }
                }
            }

            task.resume()
        }

        var outcome: Result<(url: URL, bytes: Int64), RIFEModelError> = .failure(.missingDownloadedFile)
        for await event in eventStream {
            switch event {
            case .progress(let written, let total):
                onProgress(written, total)
            case .finished(let stagedURL, let total):
                outcome = .success((stagedURL, total))
            case .failed(let error):
                outcome = .failure(error)
            }
        }

        cleanupActiveDownload(variant: variant)
        return outcome
        #endif
    }

    private func registerActiveDownload(
        variant: RIFEModelVariant,
        session: URLSession,
        task: URLSessionDownloadTask
    ) {
        activeSessions[variant] = session
        activeTasks[variant] = task
    }

    private func cleanupActiveDownload(variant: RIFEModelVariant) {
        activeTasks[variant] = nil
        activeSessions[variant]?.finishTasksAndInvalidate()
        activeSessions[variant] = nil
    }

    private func removeCompiledCache(for variant: RIFEModelVariant) {
        let compiledURL = modelsDirectory
            .appendingPathComponent("Compiled", isDirectory: true)
            .appendingPathComponent("\(variant.rawValue).mlmodelc", isDirectory: true)
        if FileManager.default.fileExists(atPath: compiledURL.path) {
            try? FileManager.default.removeItem(at: compiledURL)
        }
    }

    private func resolveExpectedSHA256(
        for variant: RIFEModelVariant,
        override: String?
    ) -> String? {
        if let override, !override.isEmpty {
            return override.lowercased()
        }
        if let configured = checksumOverrides[variant], !configured.isEmpty {
            return configured
        }
        let defaultConfig = variant.expectedSHA256
        return defaultConfig.isPlaceholder ? nil : defaultConfig.sha256
    }

    /// 驗證並將來源目錄或 STORE-mode `.zip` 封裝準備為有效的 `.mlpackage` 目錄。
    private static func prepareInstallablePackage(from sourceURL: URL, stagingRoot: URL) throws -> URL {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw RIFEModelError.missingDownloadedFile
        }

        if isDirectory.boolValue {
            guard isValidMLPackageDirectory(at: sourceURL) else {
                throw RIFEModelError.invalidPackageFormat("缺少 Manifest.json")
            }
            return sourceURL
        }

        let handle = try FileHandle(forReadingFrom: sourceURL)
        let magic = (try? handle.read(upToCount: 4)) ?? Data()
        try? handle.close()
        let zipMagic: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
        guard Array(magic) == zipMagic else {
            throw RIFEModelError.invalidPackageFormat("預期 .mlpackage 目錄或 .zip 封裝檔")
        }

        let data = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let entries: [ZipEntry]
        do {
            entries = try ZipArchiveCodec.decode(data: data, limits: zipArchiveLimits)
        } catch {
            throw RIFEModelError.invalidPackageFormat("\(error)")
        }

        guard !entries.isEmpty else {
            throw RIFEModelError.invalidPackageFormat("壓縮檔內沒有檔案")
        }

        let topComponents = Set(entries.compactMap { $0.path.split(separator: "/").first.map(String.init) })
        let stripPrefix: String?
        if topComponents.count == 1,
           let onlyTop = topComponents.first,
           onlyTop.hasSuffix(".mlpackage"),
           entries.allSatisfy({ $0.path.hasPrefix(onlyTop + "/") }) {
            stripPrefix = onlyTop + "/"
        } else {
            stripPrefix = nil
        }

        let extractedDir = stagingRoot.appendingPathComponent("extracted.mlpackage", isDirectory: true)
        if fm.fileExists(atPath: extractedDir.path) {
            try fm.removeItem(at: extractedDir)
        }
        try fm.createDirectory(at: extractedDir, withIntermediateDirectories: true)

        for entry in entries {
            let relativePath: String
            if let stripPrefix {
                relativePath = String(entry.path.dropFirst(stripPrefix.count))
            } else {
                relativePath = entry.path
            }
            do {
                try ZipArchiveCodec.validateSafeRelativePath(relativePath)
            } catch {
                throw RIFEModelError.invalidPackageFormat("不安全的壓縮檔路徑：\(entry.path)")
            }
            let targetFile = extractedDir.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: targetFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entry.data.write(to: targetFile, options: .atomic)
        }

        guard isValidMLPackageDirectory(at: extractedDir) else {
            throw RIFEModelError.invalidPackageFormat("解壓後缺少 Manifest.json")
        }
        return extractedDir
    }

    private static func isValidMLPackageDirectory(at url: URL) -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        let manifestURL = url.appendingPathComponent("Manifest.json", isDirectory: false)
        var manifestIsDir: ObjCBool = false
        guard fm.fileExists(atPath: manifestURL.path, isDirectory: &manifestIsDir), !manifestIsDir.boolValue else {
            return false
        }
        return computePathSize(at: url) > 0
    }

    /// 先寫入暫存目的地再原子替換 `ApplicationSupport/MLModels/<variant>.mlpackage`，同時清除過期的編譯快取。
    private func atomicInstall(variant: RIFEModelVariant, from sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        } catch {
            throw RIFEModelError.fileSystemError(error.localizedDescription)
        }

        _ = legacySelections()
        let destinationURL = modelsDirectory.appendingPathComponent(variant.packageFilename, isDirectory: true)
        let stagedInstallURL = stagingDirectory.appendingPathComponent("\(variant.rawValue)-install-\(UUID().uuidString)")
        let backupURL = stagingDirectory.appendingPathComponent("\(variant.rawValue)-backup-\(UUID().uuidString)")

        defer {
            try? fm.removeItem(at: stagedInstallURL)
            try? fm.removeItem(at: backupURL)
        }

        do {
            guard Self.isValidMLPackageDirectory(at: sourceURL) else {
                throw RIFEModelError.invalidPackageFormat("安裝來源缺少 Manifest.json")
            }
            if fm.fileExists(atPath: stagedInstallURL.path) {
                try fm.removeItem(at: stagedInstallURL)
            }
            try fm.copyItem(at: sourceURL, to: stagedInstallURL)

            if fm.fileExists(atPath: destinationURL.path) {
                if fm.fileExists(atPath: backupURL.path) {
                    try fm.removeItem(at: backupURL)
                }
                // 使用 replaceItemAt 達成原子替換；失敗時手動移備份並回滾
                do {
                    _ = try fm.replaceItemAt(destinationURL, withItemAt: stagedInstallURL)
                } catch {
                    try fm.moveItem(at: destinationURL, to: backupURL)
                    do {
                        try fm.moveItem(at: stagedInstallURL, to: destinationURL)
                    } catch {
                        try? fm.moveItem(at: backupURL, to: destinationURL)
                        throw error
                    }
                }
            } else {
                try fm.moveItem(at: stagedInstallURL, to: destinationURL)
            }
            removeCompiledCache(for: variant)
            trustedPackages.insert(variant)
            return destinationURL
        } catch let modelError as RIFEModelError {
            throw modelError
        } catch {
            throw RIFEModelError.fileSystemError(error.localizedDescription)
        }
    }

    /// 計算單一檔案或 `.mlpackage` 目錄樹之確定性 SHA-256。
    static func computeSHA256(at url: URL) throws -> String {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw RIFEModelError.missingDownloadedFile
        }
        if !isDirectory.boolValue {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            return ArchiveHasher.sha256Hex(data)
        }

        // 目錄（.mlpackage）依排序後的相對路徑與檔案內容雜湊合併計算總摘要
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw RIFEModelError.fileSystemError("無法遍歷模型目錄")
        }

        var relativeFiles: [(path: String, url: URL)] = []
        let basePath = url.standardizedFileURL.path
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let fullPath = fileURL.standardizedFileURL.path
            let relPath = fullPath.hasPrefix(basePath)
                ? String(fullPath.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                : fileURL.lastPathComponent
            relativeFiles.append((relPath, fileURL))
        }
        relativeFiles.sort { $0.path < $1.path }

        var manifestLines: [String] = []
        manifestLines.reserveCapacity(relativeFiles.count)
        for entry in relativeFiles {
            let data = try Data(contentsOf: entry.url, options: .mappedIfSafe)
            let digest = ArchiveHasher.sha256Hex(data)
            manifestLines.append("\(digest)  \(entry.path)")
        }
        let manifestData = Data((manifestLines.joined(separator: "\n") + "\n").utf8)
        return ArchiveHasher.sha256Hex(manifestData)
    }

    private static func computePathSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true, let fileSize = values?.fileSize {
                total += Int64(fileSize)
            }
        }
        return total
    }
}
