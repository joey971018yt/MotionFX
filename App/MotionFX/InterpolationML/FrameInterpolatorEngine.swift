import Foundation
import EditorCore
import CurveMath
import PresetArchive
#if canImport(Accelerate)
import Accelerate
#endif

#if canImport(CoreVideo)
@preconcurrency import CoreVideo
#endif

#if canImport(CoreML)
@preconcurrency import CoreML
#endif

#if canImport(Metal)
import Metal
#endif

#if canImport(MetalFX)
import MetalFX
#endif

#if canImport(AVFoundation)
import AVFoundation
#endif

/// 預烘焙快取內容雜湊輸入參數。
public struct BakeCacheKeyInput: Sendable, Equatable {
    public let assetID: UUID
    public let timeRange: TimeRange
    public let timeRemap: TimeRemapTrack?
    public let mode: FrameInterpolationMode
    public let variant: RIFEModelVariant
    public let sceneCutThreshold: Double
    public let isReversed: Bool
    public let stretch: Double
    public let startTime: RationalTime

    public init(
        assetID: UUID,
        timeRange: TimeRange,
        timeRemap: TimeRemapTrack? = nil,
        mode: FrameInterpolationMode,
        variant: RIFEModelVariant,
        sceneCutThreshold: Double = SceneCutDetector.defaultThreshold,
        isReversed: Bool = false,
        stretch: Double = 1,
        startTime: RationalTime = .zero
    ) {
        self.assetID = assetID
        self.timeRange = timeRange
        self.timeRemap = timeRemap
        self.mode = mode
        self.variant = variant
        self.sceneCutThreshold = sceneCutThreshold
        self.isReversed = isReversed
        self.stretch = stretch
        self.startTime = startTime
    }

    /// 以 `ArchiveHasher.sha256Hex` 計算確定性內容雜湊（含資產 ID、時間範圍、變速曲線、插補模式、模型變體、切鏡門檻與倒放狀態）。
    public func computeHash() -> String {
        let remapCanonical: String
        if let timeRemap {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let encoded = try? encoder.encode(timeRemap) {
                remapCanonical = ArchiveHasher.sha256Hex(encoded)
            } else {
                remapCanonical = "mode:\(timeRemap.mode.rawValue)"
            }
        } else {
            remapCanonical = "none"
        }

        let startNorm = timeRange.start.normalized()
        let durNorm = timeRange.duration.normalized()
        let thresholdFormatted = String(format: "%.4f", min(max(sceneCutThreshold, 0.0), 1.0))

        // Old professional bakes may contain a frozen frame for a negative ramp.
        let version = timeRemap?.mode == .speedRamp && timeRemap?.isSimple == false ? "signed-v2:" : ""
        let payload = [
            "asset=\(assetID.uuidString.lowercased())",
            "start=\(startNorm.value)/\(startNorm.timescale)",
            "dur=\(durNorm.value)/\(durNorm.timescale)",
            "remap=\(version)\(remapCanonical)",
            "mode=\(mode.rawValue)",
            "variant=\(variant.rawValue)",
            "threshold=\(thresholdFormatted)",
            "stretch=\(stretch.bitPattern)",
            "origin=\(startTime.seconds.bitPattern)",
            "rev=\(isReversed ? 1 : 0)"
        ].joined(separator: "|")

        return ArchiveHasher.sha256Hex(Data(payload.utf8))
    }
}

/// 預烘焙快取管理錯誤。
public enum BakeCacheError: Error, Sendable, LocalizedError {
    case invalidCacheKey(String)
    case sourceFileMissing(String)
    case fileSystemError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCacheKey(let key):
            return "無效的預烘焙快取金鑰：\(key)"
        case .sourceFileMissing(let path):
            return "找不到待註冊的預烘焙檔案：\(path)"
        case .fileSystemError(let message):
            return "預烘焙快取讀寫失敗：\(message)"
        }
    }
}

/// 管理 `Caches/BakedClips/<hash>.mov` 預烘焙片段快取。
public actor BakeCacheManager {
    public static let shared = BakeCacheManager()

    private let cacheDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.cacheDirectory = baseDirectory
        } else {
            let caches = FileManager.default.urls(
                for: .cachesDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = caches.appendingPathComponent("BakedClips", isDirectory: true)
        }
    }

    /// 計算內容雜湊字串。
    public nonisolated static func makeCacheKey(
        assetID: UUID,
        timeRange: TimeRange,
        timeRemap: TimeRemapTrack?,
        mode: FrameInterpolationMode,
        variant: RIFEModelVariant,
        sceneCutThreshold: Double = SceneCutDetector.defaultThreshold,
        isReversed: Bool = false,
        stretch: Double = 1,
        startTime: RationalTime = .zero
    ) -> String {
        BakeCacheKeyInput(
            assetID: assetID,
            timeRange: timeRange,
            timeRemap: timeRemap,
            mode: mode,
            variant: variant,
            sceneCutThreshold: sceneCutThreshold,
            isReversed: isReversed, stretch: stretch, startTime: startTime
        ).computeHash()
    }

    /// 取得快取根目錄 URL。
    public func cacheDirectoryURL() -> URL {
        cacheDirectory
    }

    /// 回傳指定金鑰對應的快取檔案目的地（不保證已存在）。
    public func destinationURL(for key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(Self.sanitizeKey(key)).mov")
    }

    /// 若快取檔案存在且大小大於零，回傳其本機 URL；否則回傳 `nil`。
    public func cachedURL(for key: String) -> URL? {
        let safeKey = Self.sanitizeKey(key)
        guard !safeKey.isEmpty else { return nil }
        let url = cacheDirectory.appendingPathComponent("\(safeKey).mov")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return size > 0 ? url : nil
    }

    /// 將已輸出的預烘焙影片原子註冊至 `Caches/BakedClips/<hash>.mov`。
    @discardableResult
    public func registerCache(key: String, fileURL: URL) throws -> URL {
        let safeKey = Self.sanitizeKey(key)
        guard !safeKey.isEmpty else {
            throw BakeCacheError.invalidCacheKey(key)
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            throw BakeCacheError.sourceFileMissing(fileURL.path)
        }
        do {
            try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            let destination = cacheDirectory.appendingPathComponent("\(safeKey).mov")
            if fileURL.standardizedFileURL == destination.standardizedFileURL {
                return destination
            }

            let tempURL = cacheDirectory.appendingPathComponent("\(safeKey)-\(UUID().uuidString).tmp.mov")
            defer {
                try? fm.removeItem(at: tempURL)
            }
            try fm.copyItem(at: fileURL, to: tempURL)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destination)
            }
            return destination
        } catch let cacheError as BakeCacheError {
            throw cacheError
        } catch {
            throw BakeCacheError.fileSystemError(error.localizedDescription)
        }
    }

    /// 計算所有已快取 `.mov` 檔案佔用之總位元組數。
    public func totalCacheBytes() -> Int64 {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// 移除單一快取項目。
    public func removeCache(for key: String) throws {
        let safeKey = Self.sanitizeKey(key)
        guard !safeKey.isEmpty else { return }
        let url = cacheDirectory.appendingPathComponent("\(safeKey).mov")
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                throw BakeCacheError.fileSystemError(error.localizedDescription)
            }
        }
    }

    /// 清除所有預烘焙快取檔案。
    public func purgeAll() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: cacheDirectory.path) else { return }
        do {
            let items = try fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)
            for item in items {
                try fm.removeItem(at: item)
            }
        } catch {
            throw BakeCacheError.fileSystemError(error.localizedDescription)
        }
    }

    private static func sanitizeKey(_ key: String) -> String {
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF_-")
        return String(key.unicodeScalars.filter { allowed.contains($0) }).lowercased()
    }
}

/// 影格插補錯誤型別。
public enum InterpolationError: Error, Sendable, LocalizedError {
    case modelNotInstalled(RIFEModelVariant)
    case modelLoadFailed(String)
    case unsupportedPixelFormat(String)
    case pixelBufferCreationFailed
    case inferenceFailed(String)
    case metalFXUnavailable
    case missingMotionVectors

    public var errorDescription: String? {
        switch self {
        case .modelNotInstalled(let variant):
            return "尚未安裝 RIFE 模型：\(variant.displayName)"
        case .modelLoadFailed(let message):
            return "RIFE 模型載入失敗：\(message)"
        case .unsupportedPixelFormat(let format):
            return "不支援的像素格式：\(format)"
        case .pixelBufferCreationFailed:
            return "無法配置插補輸出影格緩衝區"
        case .inferenceFailed(let message):
            return "RIFE 推論失敗：\(message)"
        case .metalFXUnavailable:
            return "目前裝置或系統版本不支援 MetalFX 固定 2x 補幀"
        case .missingMotionVectors:
            return "MetalFX 補幀需要有效的運動向量紋理"
        }
    }
}

/// 高解析度分階推論尺寸決策結果。
public struct InferenceResolutionPlan: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let isDownscaled: Bool
    public let tier: HardwareTier

    public init(width: Int, height: Int, isDownscaled: Bool, tier: HardwareTier) {
        self.width = max(1, width)
        self.height = max(1, height)
        self.isDownscaled = isDownscaled
        self.tier = tier
    }
}

/// 影格插補執行診斷資訊。
public struct InterpolationDiagnostics: Sendable, Equatable {
    public let requestedMode: FrameInterpolationMode
    public let effectiveMode: FrameInterpolationMode
    public let sceneCutResult: SceneCutResult?
    public let inferencePlan: InferenceResolutionPlan?

    public init(
        requestedMode: FrameInterpolationMode,
        effectiveMode: FrameInterpolationMode,
        sceneCutResult: SceneCutResult? = nil,
        inferencePlan: InferenceResolutionPlan? = nil
    ) {
        self.requestedMode = requestedMode
        self.effectiveMode = effectiveMode
        self.sceneCutResult = sceneCutResult
        self.inferencePlan = inferencePlan
    }
}

#if canImport(CoreVideo)
/// `CVPixelBuffer` 插補結果，同時攜帶切鏡與降階診斷資訊。
public struct PixelBufferInterpolationResult: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let diagnostics: InterpolationDiagnostics

    public init(pixelBuffer: CVPixelBuffer, diagnostics: InterpolationDiagnostics) {
        self.pixelBuffer = pixelBuffer
        self.diagnostics = diagnostics
    }
}
#endif

/// 純 Swift 灰階影格插補結果（供跨平台單元測試與診斷驗證）。
public struct LumaInterpolationResult: Sendable, Equatable {
    public let luma: [Float]
    public let diagnostics: InterpolationDiagnostics

    public init(luma: [Float], diagnostics: InterpolationDiagnostics) {
        self.luma = luma
        self.diagnostics = diagnostics
    }
}

/// RIFE / MetalFX 2x / FrameBlend / Nearest 統一影格插補引擎。
public actor FrameInterpolatorEngine {
    public static let shared = FrameInterpolatorEngine()

    private let modelManager: RIFEModelManager
    private let bakeCache: BakeCacheManager
    private let hardwareTier: HardwareTier

    #if canImport(CoreML)
    private var loadedModel: MLModel?
    private var resizedInputs: [(source: CVPixelBuffer, scaled: CVPixelBuffer)] = []

    private func scaledInput(_ frame: CVPixelBuffer, width: Int, height: Int) throws -> CVPixelBuffer {
        if CVPixelBufferGetWidth(frame) == width && CVPixelBufferGetHeight(frame) == height { return frame }
        if let hit = resizedInputs.first(where: {
            $0.source === frame && CVPixelBufferGetWidth($0.scaled) == width && CVPixelBufferGetHeight($0.scaled) == height
        }) { return hit.scaled }
        let scaled = try Self.resizeBilinear(frame, toWidth: width, height: height)
        if resizedInputs.count >= 2 { resizedInputs.removeFirst() }
        resizedInputs.append((frame, scaled))
        return scaled
    }
    private var loadedVariant: RIFEModelVariant?
    private var loadedModelModifiedDate: Date?
    #endif

    public init(
        modelManager: RIFEModelManager = .shared,
        bakeCache: BakeCacheManager = .shared,
        hardwareTier: HardwareTier = FrameInterpolatorEngine.detectHardwareTier()
    ) {
        self.modelManager = modelManager
        self.bakeCache = bakeCache
        self.hardwareTier = hardwareTier
    }

    /// 依裝置記憶體與處理器核心數估算硬體分級。
    public nonisolated static func detectHardwareTier() -> HardwareTier {
        let memoryGB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        if memoryGB >= 7.5 {
            return .tierA
        } else if memoryGB >= 5.5 {
            return .tierB
        } else {
            return .tierC
        }
    }

    /// 高解析度防 OOM 分階保護策略：
    /// - Tier A 處理 < 1440p 時維持原解析度推論；≥ 1440p 降採樣至 1080p 上限。
    /// - Tier B 強制上限 1080p；Tier C 強制上限 720p。
    /// - 寬高向下對齊 32 像素倍數，符合 RIFE 金字塔網路輸入要求。
    public nonisolated static func resolveInferenceSize(
        width: Int,
        height: Int,
        tier: HardwareTier
    ) -> InferenceResolutionPlan {
        let safeW = max(32, width)
        let safeH = max(32, height)
        let isPortrait = safeH > safeW
        let longEdge = max(safeW, safeH)
        let shortEdge = min(safeW, safeH)

        let maxShortEdge: Int
        let needsCap: Bool
        switch tier {
        case .tierA:
            maxShortEdge = 1080
            needsCap = shortEdge >= 1440 || longEdge >= 2560
        case .tierB:
            maxShortEdge = 1080
            needsCap = shortEdge > 1080 || longEdge > 1920
        case .tierC:
            maxShortEdge = 720
            needsCap = shortEdge > 720 || longEdge > 1280
        }

        if !needsCap {
            let alignedW = alignToMultiple(safeW, multiple: 32)
            let alignedH = alignToMultiple(safeH, multiple: 32)
            return InferenceResolutionPlan(
                width: alignedW,
                height: alignedH,
                isDownscaled: false,
                tier: tier
            )
        }

        let scale = Double(maxShortEdge) / Double(max(1, shortEdge))
        let scaledW = alignToMultiple(Int((Double(safeW) * scale).rounded()), multiple: 32)
        let scaledH = alignToMultiple(Int((Double(safeH) * scale).rounded()), multiple: 32)
        let finalW = isPortrait ? min(scaledW, scaledH) : max(scaledW, scaledH)
        let finalH = isPortrait ? max(scaledW, scaledH) : min(scaledW, scaledH)

        return InferenceResolutionPlan(
            width: max(32, finalW),
            height: max(32, finalH),
            isDownscaled: true,
            tier: tier
        )
    }

    /// 檢查目前執行環境是否支援 MetalFX 固定 2x 補幀。
    public nonisolated static var isMetalFX2xAvailable: Bool {
        #if canImport(MetalFX)
        if #available(iOS 26.0, macOS 26.0, *) {
            return true
        }
        #endif
        return false
    }

    /// 取得目前配置的硬體等級。
    public func currentHardwareTier() -> HardwareTier {
        hardwareTier
    }

    /// 查詢對應變體之預烘焙快取路徑。
    public func cachedBakedClipURL(for input: BakeCacheKeyInput) async -> URL? {
        await bakeCache.cachedURL(for: input.computeHash())
    }

    /// 預載入指定 RIFE Core ML 模型（優先啟用 ANE + Metal GPU）。
    public func preloadModel(_ variant: RIFEModelVariant) async throws {
        #if canImport(CoreML)
        _ = try await ensureModelLoaded(variant)
        #else
        throw InterpolationError.modelLoadFailed("目前平台不支援 CoreML")
        #endif
    }

    /// 釋放記憶體中的 Core ML 模型實例。
    public func unloadModels() {
        #if canImport(CoreML)
        resizedInputs.removeAll()
        loadedModel = nil
        loadedVariant = nil
        loadedModelModifiedDate = nil
        #endif
    }

    /// 清除指定變體（或全部）的記憶體模型快取，供刪除或重裝模型後強制重載。
    public func invalidateLoadedModel(_ variant: RIFEModelVariant? = nil) {
        #if canImport(CoreML)
        if variant == nil || loadedVariant == variant {
            loadedModel = nil
            loadedVariant = nil
            loadedModelModifiedDate = nil
        }
        #endif
    }

    /// 回傳目前駐留記憶體之模型變體。
    public func currentLoadedVariant() -> RIFEModelVariant? {
        #if canImport(CoreML)
        return loadedVariant
        #else
        return nil
        #endif
    }

    /// 純 Swift 灰階插補入口，供無 CoreVideo/CoreML 環境驗證插補策略與切鏡防護邏輯。
    public func interpolateLuma(
        previous: [Float],
        current: [Float],
        fractionT: Double,
        config: FrameInterpolationConfig
    ) -> LumaInterpolationResult {
        let t = min(max(fractionT, 0.0), 1.0)
        if config.mode == .nearest || t <= 1e-6 || t >= 1.0 - 1e-6 {
            let chosen = t < 0.5 ? previous : current
            return LumaInterpolationResult(
                luma: chosen,
                diagnostics: InterpolationDiagnostics(
                    requestedMode: config.mode,
                    effectiveMode: .nearest
                )
            )
        }

        if config.mode == .rife || config.mode == .metalFX2x {
            let cut = SceneCutDetector.detect(
                previousLuma: previous,
                currentLuma: current,
                threshold: config.sceneCutThreshold
            )
            if cut.isSceneCut {
                return LumaInterpolationResult(
                    luma: t < 0.5 ? previous : current,
                    diagnostics: InterpolationDiagnostics(
                        requestedMode: config.mode,
                        effectiveMode: .nearest,
                        sceneCutResult: cut
                    )
                )
            }
            // 純 Swift 路徑無硬體推論資源，安全退回線性混合
            let blended = Self.blendLumaArrays(previous, current, t: Float(t))
            return LumaInterpolationResult(
                luma: blended,
                diagnostics: InterpolationDiagnostics(
                    requestedMode: config.mode,
                    effectiveMode: .frameBlend,
                    sceneCutResult: cut
                )
            )
        }

        let blended = Self.blendLumaArrays(previous, current, t: Float(t))
        return LumaInterpolationResult(
            luma: blended,
            diagnostics: InterpolationDiagnostics(
                requestedMode: config.mode,
                effectiveMode: .frameBlend
            )
        )
    }

    #if canImport(CoreVideo)
    public func modelPolicy() async -> RIFEPolicy {
        await modelManager.policy()
    }

    /// 對相鄰兩張影格進行插補，匯出失敗時將錯誤傳回呼叫端。
    public func interpolate(
        frame0: CVPixelBuffer,
        frame1: CVPixelBuffer,
        fractionT: Double,
        config: FrameInterpolationConfig,
        use: RIFEUse = .export, previewLongEdge: Int = 896
    ) async throws -> PixelBufferInterpolationResult {
        let t = min(max(fractionT, 0.0), 1.0)
        if t <= 1e-6 {
            return PixelBufferInterpolationResult(
                pixelBuffer: frame0,
                diagnostics: InterpolationDiagnostics(requestedMode: config.mode, effectiveMode: .nearest)
            )
        }
        if t >= 1.0 - 1e-6 {
            return PixelBufferInterpolationResult(
                pixelBuffer: frame1,
                diagnostics: InterpolationDiagnostics(requestedMode: config.mode, effectiveMode: .nearest)
            )
        }

        if HDRFrames.isLinear(frame0), config.mode != .nearest {
            if config.mode == .frameBlend {
                return PixelBufferInterpolationResult(pixelBuffer: try HDRFrames.blend(frame0, frame1, fraction: t),
                    diagnostics: InterpolationDiagnostics(requestedMode: .frameBlend, effectiveMode: .frameBlend))
            }
            let proxy = try await interpolate(frame0: HDRFrames.convert(frame0, proxy: true),
                frame1: HDRFrames.convert(frame1, proxy: true), fractionT: t, config: config,
                use: use, previewLongEdge: previewLongEdge)
            let restored = proxy.diagnostics.effectiveMode == .nearest
                ? (t < 0.5 ? frame0 : frame1) : try HDRFrames.convert(proxy.pixelBuffer, fromProxy: true)
            return PixelBufferInterpolationResult(pixelBuffer: restored, diagnostics: proxy.diagnostics)
        }
        switch config.mode {
        case .nearest:
            return PixelBufferInterpolationResult(
                pixelBuffer: t < 0.5 ? frame0 : frame1,
                diagnostics: InterpolationDiagnostics(requestedMode: .nearest, effectiveMode: .nearest)
            )

        case .frameBlend:
            let blended = try Self.blendPixelBuffers(frame0: frame0, frame1: frame1, fractionT: t)
            return PixelBufferInterpolationResult(
                pixelBuffer: blended,
                diagnostics: InterpolationDiagnostics(requestedMode: .frameBlend, effectiveMode: .frameBlend)
            )

        case .rife:
            return try await interpolateWithRIFE(
                frame0: frame0,
                frame1: frame1,
                fractionT: t,
                config: config, use: use, previewLongEdge: previewLongEdge
            )

        case .metalFX2x:
            // MetalFX Frame Interpolator 為固定 2x 中點補幀，且需於 GPU CommandBuffer 上執行；
            // 若呼叫端走 CVPixelBuffer 路徑則先做切鏡保護並回退影格混合。
            let cut = SceneCutDetector.detect(
                previous: frame0,
                current: frame1,
                threshold: config.sceneCutThreshold
            )
            if cut.isSceneCut {
                return PixelBufferInterpolationResult(
                    pixelBuffer: t < 0.5 ? frame0 : frame1,
                    diagnostics: InterpolationDiagnostics(
                        requestedMode: .metalFX2x,
                        effectiveMode: .nearest,
                        sceneCutResult: cut
                    )
                )
            }
            let blended = try Self.blendPixelBuffers(frame0: frame0, frame1: frame1, fractionT: t)
            return PixelBufferInterpolationResult(
                pixelBuffer: blended,
                diagnostics: InterpolationDiagnostics(
                    requestedMode: .metalFX2x,
                    effectiveMode: .frameBlend,
                    sceneCutResult: cut
                )
            )
        }
    }

    private func interpolateWithRIFE(
        frame0: CVPixelBuffer,
        frame1: CVPixelBuffer,
        fractionT: Double,
        config: FrameInterpolationConfig,
        use: RIFEUse, previewLongEdge: Int
    ) async throws -> PixelBufferInterpolationResult {
        // 推論前必跑場景硬切鏡偵測，跨鏡頭直接回傳原幀以消除果凍鬼影
        let cutResult = SceneCutDetector.detect(
            previous: frame0,
            current: frame1,
            threshold: config.sceneCutThreshold
        )
        if cutResult.isSceneCut {
            return PixelBufferInterpolationResult(
                pixelBuffer: fractionT < 0.5 ? frame0 : frame1,
                diagnostics: InterpolationDiagnostics(
                    requestedMode: .rife,
                    effectiveMode: .nearest,
                    sceneCutResult: cutResult
                )
            )
        }

        let srcW = CVPixelBufferGetWidth(frame0)
        let srcH = CVPixelBufferGetHeight(frame0)
        #if canImport(CoreML)
        try Task.checkCancellation()
        let selection = config.rifeModelVariant
        let variant: RIFEModelVariant
        if let pinned = RIFEModelVariant(rawValue: selection) {
            variant = pinned
        } else if let resolved = await modelManager.policy().selected(selection, for: use) {
            variant = resolved
        } else {
            throw InterpolationError.modelLoadFailed("請先到模型管理下載 AI 補幀模型，或重新選擇模型。")
        }
        if ProcessInfo.processInfo.thermalState == .critical {
            throw InterpolationError.inferenceFailed("裝置溫度過高，請待冷卻後再試。")
        }
        let fast = config.fastRIFE ?? true
        let maxEdge = use == .preview ? min(previewLongEdge, fast ? 640 : 1280) : (fast ? 896 : 1920)
        let size = RIFEPolicy.dimensions(for: variant, width: srcW, height: srcH, maxLongEdge: maxEdge)
        let plan = size.map {
            InferenceResolutionPlan(width: $0.width, height: $0.height,
                                    isDownscaled: $0.width < srcW || $0.height < srcH, tier: hardwareTier)
        } ?? Self.resolveInferenceSize(width: srcW, height: srcH, tier: hardwareTier)
        let model = try await ensureModelLoaded(variant)
        try Task.checkCancellation()
        let buffer = try await runRIFEInference(
            model: model, frame0: frame0, frame1: frame1, fractionT: fractionT,
            fallbackWidth: plan.width, fallbackHeight: plan.height, usePlannedSize: size != nil
        )
        let resized = CVPixelBufferGetWidth(buffer) != srcW || CVPixelBufferGetHeight(buffer) != srcH
        let result = resized ? try Self.resizeBilinear(buffer, toWidth: srcW, height: srcH) : buffer
        return PixelBufferInterpolationResult(
            pixelBuffer: result,
            diagnostics: InterpolationDiagnostics(requestedMode: .rife, effectiveMode: .rife,
                                                  sceneCutResult: cutResult, inferencePlan: plan)
        )
        #else
        throw InterpolationError.modelLoadFailed("此裝置無法使用 Core ML")
        #endif
    }
    #endif

    #if canImport(Metal) && canImport(MetalFX)
    /// 以 iOS 26 `MTLFXFrameInterpolator` 封裝固定 2x（`t = 0.5`）GPU 補幀介面。
    /// 呼叫端需提供由前級光流估算產生的 `motionTexture` 與平鋪預設 `depthTexture`。
    @available(iOS 26.0, macOS 26.0, *)
    public func encodeMetalFX2x(
        device: any MTLDevice,
        commandBuffer: any MTLCommandBuffer,
        previousColor: any MTLTexture,
        currentColor: any MTLTexture,
        motionVectors: any MTLTexture,
        depthTexture: any MTLTexture,
        outputColor: any MTLTexture,
        deltaTimeSeconds: Float = 1.0 / 30.0,
        resetHistory: Bool
    ) throws {
        guard MTLFXFrameInterpolatorDescriptor.supportsDevice(device) else {
            throw InterpolationError.metalFXUnavailable
        }

        let descriptor = MTLFXFrameInterpolatorDescriptor()
        descriptor.inputWidth = currentColor.width
        descriptor.inputHeight = currentColor.height
        descriptor.outputWidth = outputColor.width
        descriptor.outputHeight = outputColor.height
        descriptor.colorTextureFormat = currentColor.pixelFormat
        descriptor.outputTextureFormat = outputColor.pixelFormat
        descriptor.motionTextureFormat = motionVectors.pixelFormat
        descriptor.depthTextureFormat = depthTexture.pixelFormat

        guard let interpolator = descriptor.makeFrameInterpolator(device: device) else {
            throw InterpolationError.metalFXUnavailable
        }

        interpolator.colorTexture = currentColor
        interpolator.prevColorTexture = previousColor
        interpolator.motionTexture = motionVectors
        interpolator.depthTexture = depthTexture
        interpolator.outputTexture = outputColor
        interpolator.jitterOffsetX = 0.0
        interpolator.jitterOffsetY = 0.0
        interpolator.motionVectorScaleX = 1.0
        interpolator.motionVectorScaleY = 1.0
        interpolator.deltaTime = max(1e-4, deltaTimeSeconds)
        interpolator.nearPlane = 0.1
        interpolator.farPlane = 1000.0
        interpolator.fieldOfView = 60.0
        interpolator.aspectRatio = Float(max(1, currentColor.width)) / Float(max(1, currentColor.height))
        interpolator.isDepthReversed = false
        interpolator.shouldResetHistory = resetHistory
        interpolator.encode(commandBuffer: commandBuffer)
    }
    #endif

    // MARK: - Core ML 輔助方法

    #if canImport(CoreML)
    private enum RIFEMidpointSchema {
        case image(firstKey: String, secondKey: String, width: Int, height: Int)
        case multiArray(firstKey: String, secondKey: String, width: Int, height: Int, dataType: MLMultiArrayDataType)
    }

    private func ensureModelLoaded(_ variant: RIFEModelVariant) async throws -> MLModel {
        guard let packageURL = await modelManager.modelURL(for: variant) else {
            loadedModel = nil
            loadedVariant = nil
            loadedModelModifiedDate = nil
            throw InterpolationError.modelNotInstalled(variant)
        }

        let currentModDate = Self.packageModificationDate(at: packageURL)
        if let loadedModel,
           loadedVariant == variant,
           loadedModelModifiedDate == currentModDate {
            return loadedModel
        }

        let compiledURL: URL
        if packageURL.pathExtension == "mlmodelc" {
            compiledURL = packageURL
        } else {
            let cacheRoot = await modelManager.modelsDirectoryURL()
                .appendingPathComponent("Compiled", isDirectory: true)
            let cachedCompiledURL = cacheRoot.appendingPathComponent("\(variant.rawValue).mlmodelc", isDirectory: true)
            let fm = FileManager.default
            let cachedModDate = Self.fileModificationDate(at: cachedCompiledURL)
            let cacheIsFresh: Bool
            if fm.fileExists(atPath: cachedCompiledURL.path) {
                if let pkgDate = currentModDate, let cmpDate = cachedModDate {
                    cacheIsFresh = cmpDate >= pkgDate
                } else {
                    cacheIsFresh = true
                }
            } else {
                cacheIsFresh = false
            }

            if cacheIsFresh {
                compiledURL = cachedCompiledURL
            } else {
                do {
                    try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
                    let tempCompiled = try await MLModel.compileModel(at: packageURL)
                    if fm.fileExists(atPath: cachedCompiledURL.path) {
                        try fm.removeItem(at: cachedCompiledURL)
                    }
                    try fm.moveItem(at: tempCompiled, to: cachedCompiledURL)
                    compiledURL = cachedCompiledURL
                } catch {
                    throw InterpolationError.modelLoadFailed(error.localizedDescription)
                }
            }
        }

        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        configuration.allowLowPrecisionAccumulationOnGPU = true

        do {
            let model = try MLModel(contentsOf: compiledURL, configuration: configuration)
            self.loadedModel = model
            self.loadedVariant = variant
            self.loadedModelModifiedDate = currentModDate
            return model
        } catch {
            throw InterpolationError.modelLoadFailed(error.localizedDescription)
        }
    }

    private func runRIFEInference(
        model: MLModel,
        frame0: CVPixelBuffer,
        frame1: CVPixelBuffer,
        fractionT: Double,
        fallbackWidth: Int,
        fallbackHeight: Int,
        usePlannedSize: Bool
    ) async throws -> CVPixelBuffer {
        let descriptions = model.modelDescription.inputDescriptionsByName
        let imageKeys = descriptions
            .filter { $0.value.type == .image }
            .map(\.key)
            .sorted()

        let srcW = CVPixelBufferGetWidth(frame0)
        let srcH = CVPixelBufferGetHeight(frame0)
        let clampedT = min(max(fractionT, 0.0), 1.0)

        if imageKeys.count >= 2 {
            let (firstKey, secondKey) = Self.pickFrameKeys(from: imageKeys)
            let constraint = descriptions[firstKey]?.imageConstraint
            let targetW = !usePlannedSize && (constraint?.pixelsWide ?? 0) > 0 ? constraint!.pixelsWide : fallbackWidth
            let targetH = !usePlannedSize && (constraint?.pixelsHigh ?? 0) > 0 ? constraint!.pixelsHigh : fallbackHeight

            let input0 = try scaledInput(frame0, width: targetW, height: targetH)
            let input1 = try scaledInput(frame1, width: targetW, height: targetH)

            if let timeEntry = Self.findTimestepInput(in: descriptions, excluding: [firstKey, secondKey]) {
                var dict: [String: Any] = [
                    firstKey: input0,
                    secondKey: input1
                ]
                dict[timeEntry.key] = try Self.makeTimestepFeatureValue(
                    for: timeEntry.value,
                    fractionT: clampedT
                )
                let provider = try MLDictionaryFeatureProvider(dictionary: dict)
                let output = try await model.prediction(from: provider)
                return try extractOutputPixelBuffer(from: output, width: targetW, height: targetH)
            } else {
                let schema = RIFEMidpointSchema.image(
                    firstKey: firstKey,
                    secondKey: secondKey,
                    width: targetW,
                    height: targetH
                )
                return try await inferRecursiveMidpoint(
                    model: model,
                    schema: schema,
                    low: input0,
                    high: input1,
                    lowT: 0.0,
                    highT: 1.0,
                    targetT: clampedT,
                    depth: 0,
                    maxDepth: 3
                )
            }
        }

        let tensorKeys = descriptions
            .filter { _, desc in
                desc.type == .multiArray && (desc.multiArrayConstraint?.shape.count ?? 0) >= 3
            }
            .map(\.key)
            .sorted()

        guard tensorKeys.count >= 2 else {
            throw InterpolationError.inferenceFailed("模型輸入格式不支援：\(descriptions.keys.sorted())")
        }

        let (firstKey, secondKey) = Self.pickFrameKeys(from: tensorKeys)
        let firstDesc = descriptions[firstKey]
        let (targetH, targetW) = Self.resolveCHWInputShape(
            from: firstDesc?.multiArrayConstraint,
            sourceWidth: srcW,
            sourceHeight: srcH,
            fallbackHeight: fallbackHeight,
            fallbackWidth: fallbackWidth
        )
        let arrayDataType: MLMultiArrayDataType = firstDesc?.multiArrayConstraint?.dataType == .float16
            ? .float16
            : .float32

        let input0 = (srcW != targetW || srcH != targetH || CVPixelBufferGetPixelFormatType(frame0) != kCVPixelFormatType_32BGRA)
            ? try Self.resizeBilinear(frame0, toWidth: targetW, height: targetH)
            : frame0
        let input1 = (srcW != targetW || srcH != targetH || CVPixelBufferGetPixelFormatType(frame1) != kCVPixelFormatType_32BGRA)
            ? try Self.resizeBilinear(frame1, toWidth: targetW, height: targetH)
            : frame1

        if let timeEntry = Self.findTimestepInput(in: descriptions, excluding: [firstKey, secondKey]) {
            var dict: [String: Any] = [
                firstKey: try Self.pixelBufferToCHWMultiArray(input0, height: targetH, width: targetW, dataType: arrayDataType),
                secondKey: try Self.pixelBufferToCHWMultiArray(input1, height: targetH, width: targetW, dataType: arrayDataType)
            ]
            dict[timeEntry.key] = try Self.makeTimestepFeatureValue(
                for: timeEntry.value,
                fractionT: clampedT
            )
            let provider = try MLDictionaryFeatureProvider(dictionary: dict)
            let output = try await model.prediction(from: provider)
            return try extractOutputPixelBuffer(from: output, width: targetW, height: targetH)
        } else {
            let schema = RIFEMidpointSchema.multiArray(
                firstKey: firstKey,
                secondKey: secondKey,
                width: targetW,
                height: targetH,
                dataType: arrayDataType
            )
            return try await inferRecursiveMidpoint(
                model: model,
                schema: schema,
                low: input0,
                high: input1,
                lowT: 0.0,
                highT: 1.0,
                targetT: clampedT,
                depth: 0,
                maxDepth: 3
            )
        }
    }

    private func inferRecursiveMidpoint(
        model: MLModel,
        schema: RIFEMidpointSchema,
        low: CVPixelBuffer,
        high: CVPixelBuffer,
        lowT: Double,
        highT: Double,
        targetT: Double,
        depth: Int,
        maxDepth: Int
    ) async throws -> CVPixelBuffer {
        if targetT <= lowT + 1e-3 { return low }
        if targetT >= highT - 1e-3 { return high }

        let mid = try await predictMidpoint(model: model, schema: schema, frame0: low, frame1: high)
        let midT = (lowT + highT) * 0.5
        if abs(targetT - midT) < 0.04 || depth >= maxDepth {
            return mid
        }
        if targetT < midT {
            return try await inferRecursiveMidpoint(
                model: model,
                schema: schema,
                low: low,
                high: mid,
                lowT: lowT,
                highT: midT,
                targetT: targetT,
                depth: depth + 1,
                maxDepth: maxDepth
            )
        } else {
            return try await inferRecursiveMidpoint(
                model: model,
                schema: schema,
                low: mid,
                high: high,
                lowT: midT,
                highT: highT,
                targetT: targetT,
                depth: depth + 1,
                maxDepth: maxDepth
            )
        }
    }

    private func predictMidpoint(
        model: MLModel,
        schema: RIFEMidpointSchema,
        frame0: CVPixelBuffer,
        frame1: CVPixelBuffer
    ) async throws -> CVPixelBuffer {
        let dict: [String: Any]
        let width: Int
        let height: Int
        switch schema {
        case .image(let firstKey, let secondKey, let w, let h):
            dict = [firstKey: frame0, secondKey: frame1]
            width = w
            height = h
        case .multiArray(let firstKey, let secondKey, let w, let h, let dataType):
            dict = [
                firstKey: try Self.pixelBufferToCHWMultiArray(frame0, height: h, width: w, dataType: dataType),
                secondKey: try Self.pixelBufferToCHWMultiArray(frame1, height: h, width: w, dataType: dataType)
            ]
            width = w
            height = h
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: dict)
        let output = try await model.prediction(from: provider)
        return try extractOutputPixelBuffer(from: output, width: width, height: height)
    }

    private nonisolated static func pickFrameKeys(from sortedKeys: [String]) -> (first: String, second: String) {
        let firstKey = sortedKeys.first(where: { key in
            let lower = key.lowercased()
            return lower.contains("first") || lower.contains("0") || lower.contains("prev")
        }) ?? sortedKeys[0]
        let secondKey = sortedKeys.first(where: { $0 != firstKey }) ?? sortedKeys[1]
        return (firstKey, secondKey)
    }

    private nonisolated static func findTimestepInput(
        in descriptions: [String: MLFeatureDescription],
        excluding excludedKeys: Set<String>
    ) -> (key: String, value: MLFeatureDescription)? {
        descriptions.first(where: { key, _ in
            guard !excludedKeys.contains(key) else { return false }
            let lower = key.lowercased()
            return lower == "t" || lower.contains("time") || lower.contains("alpha")
        })
    }

    private nonisolated static func makeTimestepFeatureValue(
        for description: MLFeatureDescription,
        fractionT: Double
    ) throws -> Any {
        if description.type == .double {
            return fractionT
        }
        let constraint = description.multiArrayConstraint
        let dataType: MLMultiArrayDataType = constraint?.dataType == .float16 ? .float16 : .float32
        let rawShape = constraint?.shape.map { max(1, $0.intValue) } ?? []
        let shape = rawShape.isEmpty ? [1] : rawShape
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: dataType)
        array[0] = NSNumber(value: Float(fractionT))
        return array
    }

    private nonisolated static func resolveCHWInputShape(
        from constraint: MLMultiArrayConstraint?,
        sourceWidth: Int,
        sourceHeight: Int,
        fallbackHeight: Int,
        fallbackWidth: Int
    ) -> (height: Int, width: Int) {
        guard let constraint else {
            return (fallbackHeight, fallbackWidth)
        }
        let srcIsLandscape = sourceWidth >= sourceHeight
        let srcAspect = Double(max(1, sourceWidth)) / Double(max(1, sourceHeight))

        let enumerated4D: [(h: Int, w: Int)] = constraint.shapeConstraint.enumeratedShapes.compactMap { shape in
            guard shape.count == 4 else { return nil }
            let h = shape[2].intValue
            let w = shape[3].intValue
            return (h > 0 && w > 0) ? (h, w) : nil
        }

        if !enumerated4D.isEmpty {
            let sameOrientation = enumerated4D.filter { ($0.w >= $0.h) == srcIsLandscape }
            let candidates = sameOrientation.isEmpty ? enumerated4D : sameOrientation
            if let best = candidates.min(by: { lhs, rhs in
                let lhsAspect = Double(lhs.w) / Double(lhs.h)
                let rhsAspect = Double(rhs.w) / Double(rhs.h)
                return abs(lhsAspect - srcAspect) < abs(rhsAspect - srcAspect)
            }) {
                return (height: best.h, width: best.w)
            }
        }

        let defaultShape = constraint.shape.map(\.intValue)
        if defaultShape.count == 4, defaultShape[2] > 0, defaultShape[3] > 0 {
            return (defaultShape[2], defaultShape[3])
        }
        if defaultShape.count == 3, defaultShape[1] > 0, defaultShape[2] > 0 {
            return (defaultShape[1], defaultShape[2])
        }
        return (fallbackHeight, fallbackWidth)
    }

    private nonisolated static func packageModificationDate(at packageURL: URL) -> Date? {
        let manifestURL = packageURL.appendingPathComponent("Manifest.json", isDirectory: false)
        return fileModificationDate(at: manifestURL) ?? fileModificationDate(at: packageURL)
    }

    private nonisolated static func fileModificationDate(at url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate
    }

    private func extractOutputPixelBuffer(
        from provider: any MLFeatureProvider,
        width: Int,
        height: Int
    ) throws -> CVPixelBuffer {
        for name in provider.featureNames {
            guard let feature = provider.featureValue(for: name) else { continue }
            if let imageBuffer = feature.imageBufferValue {
                return imageBuffer
            }
        }
        for name in provider.featureNames {
            guard let feature = provider.featureValue(for: name),
                  let array = feature.multiArrayValue else { continue }
            return try Self.pixelBuffer(from: array, width: width, height: height)
        }
        throw InterpolationError.inferenceFailed("模型未輸出有效之影像特徵")
    }

    nonisolated static func pixelBufferToCHWMultiArray(
        _ buffer: CVPixelBuffer,
        height: Int,
        width: Int,
        dataType: MLMultiArrayDataType = .float32
    ) throws -> MLMultiArray {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard format == kCVPixelFormatType_32BGRA else {
            throw InterpolationError.unsupportedPixelFormat("CHW 張量轉換僅支援 32BGRA（收到 \(format)）")
        }
        let array = try MLMultiArray(
            shape: [1, 3, NSNumber(value: height), NSNumber(value: width)],
            dataType: dataType
        )
        let strides = array.strides.map(\.intValue)
        guard strides.count == 4 else {
            throw InterpolationError.inferenceFailed("無效的輸入張量步幅：\(strides)")
        }
        let cStride = strides[1]
        let hStride = strides[2]
        let wStride = strides[3]

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw InterpolationError.pixelBufferCreationFailed
        }
        let rowStride = CVPixelBufferGetBytesPerRow(buffer)
        let inv255: Float = 1.0 / 255.0

        for y in 0..<height {
            let rowPtr = base.advanced(by: y * rowStride).assumingMemoryBound(to: UInt8.self)
            let yOffset = y * hStride
            for x in 0..<width {
                let px = x * 4
                let b = Float(rowPtr[px + 0]) * inv255
                let g = Float(rowPtr[px + 1]) * inv255
                let r = Float(rowPtr[px + 2]) * inv255
                let xOffset = x * wStride
                writeNormalizedFloat(r, to: array, index: 0 * cStride + yOffset + xOffset)
                writeNormalizedFloat(g, to: array, index: 1 * cStride + yOffset + xOffset)
                writeNormalizedFloat(b, to: array, index: 2 * cStride + yOffset + xOffset)
            }
        }
        return array
    }

    nonisolated static func pixelBuffer(
        from array: MLMultiArray,
        width: Int,
        height: Int
    ) throws -> CVPixelBuffer {
        let buffer = try makeBGRAPixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw InterpolationError.pixelBufferCreationFailed
        }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let shape = array.shape.map(\.intValue)
        let strides = array.strides.map(\.intValue)

        // 支援常見 CHW（[3, H, W] 或 [1, 3, H, W]）輸出排列
        let offsetShift = shape.count == 4 ? 1 : 0
        guard shape.count >= 3,
              shape.count > offsetShift + 2,
              strides.count == shape.count else {
            throw InterpolationError.inferenceFailed("不支援的輸出張量維度：\(shape)")
        }

        let cStride = strides[offsetShift]
        let hStride = strides[offsetShift + 1]
        let wStride = strides[offsetShift + 2]

        for y in 0..<height {
            let rowPtr = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let rVal = readNormalizedFloat(from: array, index: 0 * cStride + y * hStride + x * wStride)
                let gVal = readNormalizedFloat(from: array, index: 1 * cStride + y * hStride + x * wStride)
                let bVal = readNormalizedFloat(from: array, index: 2 * cStride + y * hStride + x * wStride)
                let px = x * 4
                rowPtr[px + 0] = UInt8((min(max(bVal, 0.0), 1.0) * 255.0).rounded())
                rowPtr[px + 1] = UInt8((min(max(gVal, 0.0), 1.0) * 255.0).rounded())
                rowPtr[px + 2] = UInt8((min(max(rVal, 0.0), 1.0) * 255.0).rounded())
                rowPtr[px + 3] = 255
            }
        }
        return buffer
    }

    private nonisolated static func writeNormalizedFloat(_ value: Float, to array: MLMultiArray, index: Int) {
        switch array.dataType {
        case .float32:
            array.dataPointer.assumingMemoryBound(to: Float.self)[index] = value
        case .double:
            array.dataPointer.assumingMemoryBound(to: Double.self)[index] = Double(value)
        case .float16:
            #if arch(arm64)
            array.dataPointer.assumingMemoryBound(to: Float16.self)[index] = Float16(value)
            #else
            array[index] = NSNumber(value: value)
            #endif
        default:
            array[index] = NSNumber(value: value)
        }
    }

    private nonisolated static func readNormalizedFloat(from array: MLMultiArray, index: Int) -> Float {
        switch array.dataType {
        case .float32:
            return array.dataPointer.assumingMemoryBound(to: Float.self)[index]
        case .double:
            return Float(array.dataPointer.assumingMemoryBound(to: Double.self)[index])
        case .float16:
            #if arch(arm64)
            return Float(array.dataPointer.assumingMemoryBound(to: Float16.self)[index])
            #else
            return array[index].floatValue
            #endif
        default:
            return array[index].floatValue
        }
    }
    #endif

    // MARK: - 像素緩衝區線性混合與縮放

    #if canImport(CoreVideo)
    private static func makeBGRAPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            max(1, width),
            max(1, height),
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let created = buffer else {
            throw InterpolationError.pixelBufferCreationFailed
        }
        return created
    }

    private static func blendPixelBuffers(
        frame0: CVPixelBuffer,
        frame1: CVPixelBuffer,
        fractionT: Double
    ) throws -> CVPixelBuffer {
        let f0 = CVPixelBufferGetPixelFormatType(frame0)
        let f1 = CVPixelBufferGetPixelFormatType(frame1)
        let width = min(CVPixelBufferGetWidth(frame0), CVPixelBufferGetWidth(frame1))
        let height = min(CVPixelBufferGetHeight(frame0), CVPixelBufferGetHeight(frame1))
        guard width > 0, height > 0 else {
            throw InterpolationError.pixelBufferCreationFailed
        }

        // 目前直接支援 32BGRA 快速混合；其他格式先轉換後混合
        guard f0 == kCVPixelFormatType_32BGRA && f1 == kCVPixelFormatType_32BGRA else {
            throw InterpolationError.unsupportedPixelFormat("需要 32BGRA（收到 \(f0) / \(f1)）")
        }

        let output = try makeBGRAPixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(frame0, .readOnly)
        CVPixelBufferLockBaseAddress(frame1, .readOnly)
        CVPixelBufferLockBaseAddress(output, [])
        defer {
            CVPixelBufferUnlockBaseAddress(output, [])
            CVPixelBufferUnlockBaseAddress(frame1, .readOnly)
            CVPixelBufferUnlockBaseAddress(frame0, .readOnly)
        }

        guard let base0 = CVPixelBufferGetBaseAddress(frame0),
              let base1 = CVPixelBufferGetBaseAddress(frame1),
              let baseOut = CVPixelBufferGetBaseAddress(output) else {
            throw InterpolationError.pixelBufferCreationFailed
        }

        let stride0 = CVPixelBufferGetBytesPerRow(frame0)
        let stride1 = CVPixelBufferGetBytesPerRow(frame1)
        let strideOut = CVPixelBufferGetBytesPerRow(output)
        let w1 = Float(min(max(fractionT, 0.0), 1.0))
        let w0 = 1.0 - w1
        let rowBytes = width * 4

        for y in 0..<height {
            let p0 = base0.advanced(by: y * stride0).assumingMemoryBound(to: UInt8.self)
            let p1 = base1.advanced(by: y * stride1).assumingMemoryBound(to: UInt8.self)
            let out = baseOut.advanced(by: y * strideOut).assumingMemoryBound(to: UInt8.self)
            for i in 0..<rowBytes {
                let blended = Float(p0[i]) * w0 + Float(p1[i]) * w1
                out[i] = UInt8(min(max(blended.rounded(), 0.0), 255.0))
            }
        }
        return output
    }

    private static func resizeBilinear(
        _ source: CVPixelBuffer,
        toWidth targetW: Int,
        height targetH: Int
    ) throws -> CVPixelBuffer {
        let format = CVPixelBufferGetPixelFormatType(source)
        guard format == kCVPixelFormatType_32BGRA else {
            throw InterpolationError.unsupportedPixelFormat("雙線性縮放僅支援 32BGRA（收到 \(format)）")
        }

        let srcW = CVPixelBufferGetWidth(source)
        let srcH = CVPixelBufferGetHeight(source)
        let output = try makeBGRAPixelBuffer(width: targetW, height: targetH)

        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(output, [])
        defer {
            CVPixelBufferUnlockBaseAddress(output, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }

        guard let srcBase = CVPixelBufferGetBaseAddress(source),
              let dstBase = CVPixelBufferGetBaseAddress(output) else {
            throw InterpolationError.pixelBufferCreationFailed
        }

        let srcStride = CVPixelBufferGetBytesPerRow(source)
        let dstStride = CVPixelBufferGetBytesPerRow(output)
        #if canImport(Accelerate)
        var input = vImage_Buffer(data: srcBase, height: vImagePixelCount(srcH),
                                  width: vImagePixelCount(srcW), rowBytes: srcStride)
        var destination = vImage_Buffer(data: dstBase, height: vImagePixelCount(targetH),
                                        width: vImagePixelCount(targetW), rowBytes: dstStride)
        if vImageScale_ARGB8888(&input, &destination, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError {
            return output
        }
        #endif
        let scaleX = Double(max(1, srcW - 1)) / Double(max(1, targetW - 1))
        let scaleY = Double(max(1, srcH - 1)) / Double(max(1, targetH - 1))

        for ty in 0..<targetH {
            let fy = Double(ty) * scaleY
            let y0 = Int(fy.rounded(.down))
            let y1 = min(srcH - 1, y0 + 1)
            let wy = Float(fy - Double(y0))
            let row0 = srcBase.advanced(by: y0 * srcStride).assumingMemoryBound(to: UInt8.self)
            let row1 = srcBase.advanced(by: y1 * srcStride).assumingMemoryBound(to: UInt8.self)
            let dstRow = dstBase.advanced(by: ty * dstStride).assumingMemoryBound(to: UInt8.self)

            for tx in 0..<targetW {
                let fx = Double(tx) * scaleX
                let x0 = Int(fx.rounded(.down))
                let x1 = min(srcW - 1, x0 + 1)
                let wx = Float(fx - Double(x0))

                let idx00 = x0 * 4
                let idx10 = x1 * 4
                let dstIdx = tx * 4

                for c in 0..<4 {
                    let v00 = Float(row0[idx00 + c])
                    let v10 = Float(row0[idx10 + c])
                    let v01 = Float(row1[idx00 + c])
                    let v11 = Float(row1[idx10 + c])
                    let top = v00 + (v10 - v00) * wx
                    let bottom = v01 + (v11 - v01) * wx
                    let final = top + (bottom - top) * wy
                    dstRow[dstIdx + c] = UInt8(min(max(final.rounded(), 0.0), 255.0))
                }
            }
        }
        return output
    }
    #endif

    // MARK: - 數學輔助

    private nonisolated static func blendLumaArrays(_ a: [Float], _ b: [Float], t: Float) -> [Float] {
        let count = min(a.count, b.count)
        guard count > 0 else { return a.isEmpty ? b : a }
        let w1 = min(max(t, 0.0), 1.0)
        let w0 = 1.0 - w1
        var out = [Float](repeating: 0.0, count: count)
        for i in 0..<count {
            out[i] = a[i] * w0 + b[i] * w1
        }
        return out
    }

    private nonisolated static func alignToMultiple(_ value: Int, multiple: Int) -> Int {
        let m = max(1, multiple)
        return max(m, (value / m) * m)
    }
}
