import Foundation
import EditorCore
import PresetArchive

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// RIFE 模型校驗碼佔位設定結構，便於後續注入正式簽章的 SHA-256。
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

/// 支援按需下載的 RIFE Core ML（FP16）模型版本。
public enum RIFEModelVariant: String, CaseIterable, Codable, Sendable, Identifiable {
    case lite = "rife-v4.15-lite-fp16"
    case standard = "rife-v4.6-fp16"

    public var id: String { rawValue }

    /// 供介面顯示之人類可讀名稱。
    public var displayName: String {
        switch self {
        case .lite:
            return "RIFE v4.15 Lite (FP16)"
        case .standard:
            return "RIFE v4.6 Standard (FP16)"
        }
    }

    /// 佔位下載網址；正式上架時可透過 `RIFEModelManager` 的覆寫參數替換。
    public var defaultDownloadURL: URL {
        switch self {
        case .lite:
            return URL(string: "https://models.motionfx.app/rife/rife-v4.15-lite-fp16.mlpackage.bin")!
        case .standard:
            return URL(string: "https://models.motionfx.app/rife/rife-v4.6-fp16.mlpackage.bin")!
        }
    }

    /// 預期 SHA-256 佔位設定（待正式模型權重發布後填入實值）。
    public var expectedSHA256: RIFEModelChecksumConfig {
        switch self {
        case .lite:
            return RIFEModelChecksumConfig(
                sha256: String(repeating: "0", count: 64),
                sourceDescription: "rife-v4.15-lite-fp16 placeholder checksum",
                isPlaceholder: true
            )
        case .standard:
            return RIFEModelChecksumConfig(
                sha256: String(repeating: "0", count: 64),
                sourceDescription: "rife-v4.6-fp16 placeholder checksum",
                isPlaceholder: true
            )
        }
    }

    /// 預估佔用磁碟空間（bytes）。
    public var approximateSizeBytes: Int64 {
        switch self {
        case .lite:
            return 28 * 1024 * 1024 // 約 28 MB
        case .standard:
            return 64 * 1024 * 1024 // 約 64 MB
        }
    }

    /// 建議執行的最低硬體等級。
    public var recommendedTier: HardwareTier {
        switch self {
        case .lite:
            return .tierB
        case .standard:
            return .tierA
        }
    }

    /// 儲存在 `ApplicationSupport/MLModels/` 下的套件檔名。
    public var packageFilename: String {
        "\(rawValue).mlpackage"
    }

    /// 由字串安全解析模型變體，若無匹配則回退 `.lite`。
    public static func from(rawOrFallback value: String) -> RIFEModelVariant {
        RIFEModelVariant(rawValue: value) ?? .lite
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

/// 執行緒安全的 `URLSessionDownloadDelegate` 橋接器，確保暫存檔於回呼結束前搬移。
private final class ModelDownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let stagingDirectory: URL
    private let variant: RIFEModelVariant
    private let onEvent: @Sendable (DownloadDelegateEvent) -> Void
    private var hasFinished = false

    init(
        stagingDirectory: URL,
        variant: RIFEModelVariant,
        onEvent: @escaping @Sendable (DownloadDelegateEvent) -> Void
    ) {
        self.stagingDirectory = stagingDirectory
        self.variant = variant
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
            : variant.approximateSizeBytes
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
        guard let error, markFinished() else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            onEvent(.failed(.cancelled))
        } else {
            onEvent(.failed(.transportError(error.localizedDescription)))
        }
    }
}

/// 管理 RIFE Core ML 模型之按需下載、SHA-256 校驗與 `ApplicationSupport/MLModels/` 原子安裝。
public actor RIFEModelManager {
    public static let shared = RIFEModelManager()

    private let modelsDirectory: URL
    private let stagingDirectory: URL
    private let downloadURLOverrides: [RIFEModelVariant: URL]
    private let checksumOverrides: [RIFEModelVariant: String]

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

    /// 檢查指定變體是否已完整安裝於本機。
    public func isInstalled(_ variant: RIFEModelVariant) -> Bool {
        modelURL(for: variant) != nil
    }

    /// 回傳已安裝模型的本機路徑；未安裝時回傳 `nil`。
    public func modelURL(for variant: RIFEModelVariant) -> URL? {
        let url = modelsDirectory.appendingPathComponent(variant.packageFilename, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return nil
        }
        let size = Self.computePathSize(at: url)
        return size > 0 ? url : nil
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
        activeTasks[variant]?.cancel()
        activeTasks[variant] = nil
        activeSessions[variant]?.invalidateAndCancel()
        activeSessions[variant] = nil
    }

    /// 刪除已安裝的模型與暫存殘檔。
    public func deleteModel(_ variant: RIFEModelVariant) throws {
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
        let compiledURL = modelsDirectory
            .appendingPathComponent("Compiled", isDirectory: true)
            .appendingPathComponent("\(variant.rawValue).mlmodelc", isDirectory: true)
        if fm.fileExists(atPath: compiledURL.path) {
            try? fm.removeItem(at: compiledURL)
        }
        lastErrors[variant] = nil
    }

    /// 對已安裝模型執行 SHA-256 完整性校驗。
    /// 若設定仍為佔位值且未提供覆寫雜湊，仍會完成雜湊計算並確認檔案可讀取。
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

    /// 以 `URLSession` 下載模型、回傳進度串流，完成後進行 SHA-256 校驗與原子安裝。
    public func downloadModel(
        _ variant: RIFEModelVariant,
        from overrideURL: URL? = nil,
        expectedSHA256 overrideSHA256: String? = nil
    ) -> AsyncStream<ModelDownloadProgress> {
        let resolvedURL = overrideURL ?? downloadURLOverrides[variant] ?? variant.defaultDownloadURL
        let expectedHash = resolveExpectedSHA256(for: variant, override: overrideSHA256)
        let stagingDir = self.stagingDirectory

        return AsyncStream { continuation in
            Task {
                await self.startDownloadPipeline(
                    variant: variant,
                    url: resolvedURL,
                    expectedSHA256: expectedHash,
                    stagingDirectory: stagingDir,
                    continuation: continuation
                )
            }
        }
    }

    /// 供離線匯入或單元測試使用的本機安裝入口（同樣走 SHA-256 校驗與原子寫入）。
    @discardableResult
    public func installLocalModel(
        _ variant: RIFEModelVariant,
        from sourceURL: URL,
        expectedSHA256 overrideSHA256: String? = nil
    ) throws -> URL {
        let expectedHash = resolveExpectedSHA256(for: variant, override: overrideSHA256)
        let actualHash = try Self.computeSHA256(at: sourceURL)
        if let expectedHash, actualHash != expectedHash {
            let err = RIFEModelError.checksumMismatch(expected: expectedHash, actual: actualHash)
            lastErrors[variant] = err
            throw err
        }
        let installedURL = try atomicInstall(variant: variant, from: sourceURL)
        lastErrors[variant] = nil
        return installedURL
    }

    // MARK: - 內部管線

    private func startDownloadPipeline(
        variant: RIFEModelVariant,
        url: URL,
        expectedSHA256: String?,
        stagingDirectory: URL,
        continuation: AsyncStream<ModelDownloadProgress>.Continuation
    ) async {
        guard activeTasks[variant] == nil else {
            lastErrors[variant] = .downloadAlreadyInProgress(variant)
            continuation.finish()
            return
        }

        lastErrors[variant] = nil
        let initialTotal = variant.approximateSizeBytes
        continuation.yield(
            ModelDownloadProgress(
                variant: variant,
                bytesWritten: 0,
                totalBytes: initialTotal,
                fraction: 0.0
            )
        )

        let eventStream = AsyncStream<DownloadDelegateEvent> { eventCont in
            let delegate = ModelDownloadSessionDelegate(
                stagingDirectory: stagingDirectory,
                variant: variant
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
            #if canImport(Darwin)
            config.waitsForConnectivity = true
            #endif
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            let task = session.downloadTask(with: url)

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

        continuation.onTermination = { termination in
            if case .cancelled = termination {
                Task {
                    await self.cancelDownload(variant)
                }
            }
        }

        var stagedFileURL: URL?
        var finalBytes: Int64 = 0

        for await event in eventStream {
            switch event {
            case .progress(let written, let total):
                let safeTotal = max(total, max(written, 1))
                // 下載階段佔 0.0...0.9，保留 0.9...1.0 給校驗與原子安裝
                let rawFraction = Double(written) / Double(safeTotal)
                continuation.yield(
                    ModelDownloadProgress(
                        variant: variant,
                        bytesWritten: written,
                        totalBytes: safeTotal,
                        fraction: min(max(rawFraction * 0.9, 0.0), 0.9)
                    )
                )
            case .finished(let url, let total):
                stagedFileURL = url
                finalBytes = total
            case .failed(let error):
                lastErrors[variant] = error
                cleanupActiveDownload(variant: variant)
                continuation.finish()
                return
            }
        }

        cleanupActiveDownload(variant: variant)

        guard let stagedURL = stagedFileURL else {
            lastErrors[variant] = .missingDownloadedFile
            continuation.finish()
            return
        }

        defer {
            try? FileManager.default.removeItem(at: stagedURL)
        }

        // SHA-256 完整性校驗階段
        continuation.yield(
            ModelDownloadProgress(
                variant: variant,
                bytesWritten: finalBytes,
                totalBytes: finalBytes,
                fraction: 0.92,
                isVerifying: true,
                isComplete: false
            )
        )

        do {
            let actualHash = try Self.computeSHA256(at: stagedURL)
            if let expectedSHA256, actualHash != expectedSHA256 {
                let err = RIFEModelError.checksumMismatch(expected: expectedSHA256, actual: actualHash)
                lastErrors[variant] = err
                continuation.finish()
                return
            }

            _ = try atomicInstall(variant: variant, from: stagedURL)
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

        continuation.finish()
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

    /// 先寫入暫存目的地再原子替換 `ApplicationSupport/MLModels/<variant>.mlpackage`，避免中斷留下損毀檔案。
    private func atomicInstall(variant: RIFEModelVariant, from sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        } catch {
            throw RIFEModelError.fileSystemError(error.localizedDescription)
        }

        let destinationURL = modelsDirectory.appendingPathComponent(variant.packageFilename, isDirectory: true)
        let stagedInstallURL = stagingDirectory.appendingPathComponent("\(variant.rawValue)-install-\(UUID().uuidString)")
        let backupURL = stagingDirectory.appendingPathComponent("\(variant.rawValue)-backup-\(UUID().uuidString)")

        defer {
            try? fm.removeItem(at: stagedInstallURL)
            try? fm.removeItem(at: backupURL)
        }

        do {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
                throw RIFEModelError.missingDownloadedFile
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
            return destinationURL
        } catch let modelError as RIFEModelError {
            throw modelError
        } catch {
            throw RIFEModelError.fileSystemError(error.localizedDescription)
        }
    }

    /// 計算單一檔案或 `.mlpackage` 目錄樹之確定性 SHA-256。
    private static func computeSHA256(at url: URL) throws -> String {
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
