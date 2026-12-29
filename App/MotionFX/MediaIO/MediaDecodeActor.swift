import Foundation
import CurveMath
import EditorCore
import PresetArchive

#if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
@preconcurrency import AVFoundation
@preconcurrency import CoreVideo
@preconcurrency import Metal
#if canImport(CoreMedia)
@preconcurrency import CoreMedia
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// 供跨 actor 安全傳遞唯讀 `CVPixelBuffer` 之封裝（避免 Swift 6 Sendable 警告）。
public struct SendablePixelBufferBox: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer

    public init(_ pixelBuffer: CVPixelBuffer) {
        self.pixelBuffer = pixelBuffer
    }
}

/// 媒體解碼錯誤類型。
public enum MediaDecodeError: Error, Sendable, LocalizedError {
    case assetNotReadable
    case noVideoTrack
    case readerCreationFailed(String)
    case textureCacheUnavailable
    case textureConversionFailed
    case frameNotFound(seconds: Double)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .assetNotReadable:
            return "無法讀取影音素材。"
        case .noVideoTrack:
            return "素材中找不到視訊軌。"
        case .readerCreationFailed(let reason):
            return "建立 AVAssetReader 失敗：\(reason)"
        case .textureCacheUnavailable:
            return "無法建立 CVMetalTextureCache。"
        case .textureConversionFailed:
            return "CVPixelBuffer 零拷貝轉換為 MTLTexture 失敗。"
        case .frameNotFound(let seconds):
            return String(format: "找不到時間點 %.3f 秒對應的影格。", seconds)
        case .cancelled:
            return "影格解碼請求已被取消。"
        }
    }
}

/// 共用時間重映射與預烘焙快取金鑰解析器（對齊 `VelocityEditorView` 以合成時間座標求值）。
enum TimeRemapResolver {
    static func clipTimeRange(for layer: Layer) -> TimeRange {
        let duration = layer.outPoint > layer.inPoint
            ? (layer.outPoint - layer.inPoint)
            : .zero
        return TimeRange(start: layer.inPoint, duration: duration)
    }

    static func cacheKey(for layer: Layer, assetID: UUID) -> String {
        let variant = RIFEModelVariant.from(rawOrFallback: layer.frameInterpolation.rifeModelVariant)
        return BakeCacheManager.makeCacheKey(
            assetID: assetID,
            timeRange: clipTimeRange(for: layer),
            timeRemap: layer.timeRemap,
            mode: layer.frameInterpolation.mode,
            variant: variant,
            sceneCutThreshold: layer.frameInterpolation.sceneCutThreshold,
            isReversed: layer.isReversed
        )
    }

    static func sampleRequest(
        for layer: Layer,
        at compositionTime: RationalTime,
        sourceFPS: Double,
        sourceDuration: Double
    ) -> FrameSampleRequest {
        let safeFPS = sourceFPS.isFinite && sourceFPS > 1e-3 ? sourceFPS : 30.0
        let safeDuration = max(0.0, sourceDuration.isFinite ? sourceDuration : 0.0)
        let maxSourceTime = safeDuration > (1.0 / safeFPS)
            ? max(0.0, safeDuration - 1.0 / safeFPS)
            : max(0.0, safeDuration)
        let totalFrames = max(1, Int(ceil(max(safeDuration, 1.0 / safeFPS) * safeFPS)))
        let maxIndex = totalFrames - 1

        let effectiveCompTime: RationalTime
        if layer.isReversed {
            let startSec = layer.inPoint.seconds
            let endSec = max(startSec, layer.outPoint.seconds)
            let reflected = (startSec + endSec - compositionTime.seconds).clamped(to: startSec...endSec)
            effectiveCompTime = RationalTime.fromSeconds(reflected, timescale: RationalTime.defaultTimescale)
        } else {
            effectiveCompTime = compositionTime
        }

        let finalize: (FrameSampleRequest) -> FrameSampleRequest = { req in
            guard layer.isReversed else { return req }
            return FrameSampleRequest(
                sourceTime: req.sourceTime,
                sourceFrameIndex0: req.sourceFrameIndex0,
                sourceFrameIndex1: req.sourceFrameIndex1,
                fractionT: req.fractionT,
                instantSpeed: -req.instantSpeed
            )
        }

        if let remap = layer.timeRemap {
            switch remap.mode {
            case .speedRamp where !remap.speedPoints.isEmpty:
                let controlPoints = remap.speedPoints.map { pt in
                    SpeedControlPoint(
                        outputTime: pt.outputTime.seconds,
                        speed: pt.speed,
                        outInfluence: pt.outInfluence,
                        inInfluence: pt.inInfluence
                    )
                }
                let integrator = VelocityIntegrator(
                    controlPoints: controlPoints,
                    initialSourceTime: 0.0,
                    samplesPerSegment: 128
                )
                let req = integrator.sampleRequest(
                    atOutputTime: effectiveCompTime.seconds,
                    sourceFPS: safeFPS,
                    sourceDuration: maxSourceTime
                )
                return finalize(req)

            case .keyframeMap:
                let rawMapped = remap.sourceTimeKeyframes.evaluate(at: effectiveCompTime)
                let clampedSource = rawMapped.clamped(to: 0.0...maxSourceTime)
                let dt = 1.0 / max(safeFPS, 1.0)
                let prev = remap.sourceTimeKeyframes.evaluate(at: RationalTime.fromSeconds(effectiveCompTime.seconds - dt))
                let next = remap.sourceTimeKeyframes.evaluate(at: RationalTime.fromSeconds(effectiveCompTime.seconds + dt))
                let instantSpeed = (next - prev) / (2.0 * dt)
                return finalize(
                    buildRequest(
                        sourceTime: clampedSource,
                        sourceFPS: safeFPS,
                        maxIndex: maxIndex,
                        instantSpeed: instantSpeed
                    )
                )

            case .disabled, .speedRamp:
                break
            }
        }

        let localSeconds = max(0.0, (effectiveCompTime - layer.startTime).seconds)
        let stretchFactor = abs(layer.stretch) > 1e-4 ? layer.stretch : 1.0
        let rawSource: Double
        if stretchFactor < 0 {
            rawSource = maxSourceTime + localSeconds / stretchFactor
        } else {
            rawSource = localSeconds / stretchFactor
        }
        let clampedSource = maxSourceTime > 0
            ? rawSource.clamped(to: 0.0...maxSourceTime)
            : max(0.0, rawSource)
        return finalize(
            buildRequest(
                sourceTime: clampedSource,
                sourceFPS: safeFPS,
                maxIndex: maxIndex,
                instantSpeed: 1.0 / stretchFactor
            )
        )
    }

    private static func buildRequest(
        sourceTime: Double,
        sourceFPS: Double,
        maxIndex: Int,
        instantSpeed: Double
    ) -> FrameSampleRequest {
        let exactFrame = (sourceTime * sourceFPS).clamped(to: 0.0...Double(maxIndex))
        let index0 = min(Int(floor(exactFrame)), maxIndex)
        let index1 = min(index0 + 1, maxIndex)
        let fraction = Float((exactFrame - Double(index0)).clamped(to: 0.0...1.0))
        return FrameSampleRequest(
            sourceTime: sourceTime,
            sourceFrameIndex0: index0,
            sourceFrameIndex1: index1,
            fractionT: index0 == index1 ? 0.0 : fraction,
            instantSpeed: instantSpeed
        )
    }
}

/// 負責 AVURLAsset / AVAssetReader 視訊解碼、CVMetalTextureCache 零拷貝轉換與 LRU 影格快取。
public actor MediaDecodeActor {
    /// 以 1/600 秒量化時間戳（可整除 24/25/30/50/60/120 fps）。
    private static let bucketTimescale: Int32 = 600
    /// 連續播放允許直接沿用既有 Reader 前進的最大時間跳躍（秒）。
    private static let maxSequentialJumpSeconds: Double = 0.75

    private struct FrameCacheKey: Hashable, Sendable {
        let assetID: UUID
        let bucket: Int64
    }

    private final class CachedFrame {
        let key: FrameCacheKey
        /// 必須保留 CVMetalTexture 強參考，否則底層 IOSurface 紋理可能提前失效。
        let cvTexture: CVMetalTexture
        let pixelBuffer: CVPixelBuffer
        let texture: any MTLTexture
        let byteSize: Int64

        init(
            key: FrameCacheKey,
            cvTexture: CVMetalTexture,
            pixelBuffer: CVPixelBuffer,
            texture: any MTLTexture,
            byteSize: Int64
        ) {
            self.key = key
            self.cvTexture = cvTexture
            self.pixelBuffer = pixelBuffer
            self.texture = texture
            self.byteSize = byteSize
        }
    }

    private final class AssetEntry {
        let url: URL
        let asset: AVURLAsset
        var videoTrack: AVAssetTrack?
        var durationSeconds: Double?
        var fps: Double?
        var width: Int?
        var height: Int?

        init(url: URL, asset: AVURLAsset) {
            self.url = url
            self.asset = asset
        }
    }

    private final class ReaderSession {
        let reader: AVAssetReader
        let output: AVAssetReaderTrackOutput
        var lastTimestampSeconds: Double

        init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, initialTimeSeconds: Double) {
            self.reader = reader
            self.output = output
            self.lastTimestampSeconds = initialTimeSeconds
        }

        func cancel() {
            reader.cancelReading()
        }
    }

    private let device: any MTLDevice
    private let textureCache: CVMetalTextureCache
    private let maxCachedFrames: Int
    private let maxCachedBytes: Int64

    private var frameCache: [FrameCacheKey: CachedFrame] = [:]
    private var lruOrder: [FrameCacheKey] = []
    private var cachedBytes: Int64 = 0

    private var assets: [UUID: AssetEntry] = [:]
    private var readers: [UUID: ReaderSession] = [:]
    /// 供拖曳時間軸取消過期解碼請求的世代計數器。
    private var generations: [UUID: UInt64] = [:]
    /// 追蹤原始素材 ID 與衍生預烘焙快取虛擬 ID 之關聯，方便同步取消。
    private var rawToBakedAssetIDs: [UUID: Set<UUID>] = [:]

    /// 初始化媒體解碼執行者，可自訂 LRU 快取影格數與記憶體上限。
    public init?(
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
        maxCachedFrames: Int = 60,
        maxCachedBytes: Int64 = 256 * 1024 * 1024
    ) {
        guard let device else { return nil }
        var cache: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        guard status == kCVReturnSuccess, let cache else { return nil }
        self.device = device
        self.textureCache = cache
        self.maxCachedFrames = max(1, maxCachedFrames)
        self.maxCachedBytes = max(16 * 1024 * 1024, maxCachedBytes)
    }

    /// 當前 LRU 快取的影格數量。
    public var currentCachedFrameCount: Int {
        frameCache.count
    }

    /// 當前 LRU 快取估算佔用位元組數。
    public var currentCachedByteSize: Int64 {
        cachedBytes
    }

    /// 取得並快取視訊軌的 FPS、時長與旋轉修正後解析度。
    public func videoMetadata(
        assetID: UUID,
        url: URL
    ) async throws -> (fps: Double, durationSeconds: Double, width: Int, height: Int) {
        let token = generations[assetID, default: 0]
        try ensureActive(assetID: assetID, token: token)

        let entry = assetEntry(for: assetID, url: url)
        let track = try await loadVideoTrack(for: entry, assetID: assetID, token: token)
        let durationSeconds = try await loadDurationSeconds(for: entry, assetID: assetID, token: token)

        let fps: Double
        let width: Int
        let height: Int
        if let cachedFPS = entry.fps, let cachedW = entry.width, let cachedH = entry.height {
            fps = cachedFPS
            width = cachedW
            height = cachedH
        } else {
            let (naturalSize, preferredTransform, nominalRate) = try await track.load(
                .naturalSize,
                .preferredTransform,
                .nominalFrameRate
            )
            try ensureActive(assetID: assetID, token: token)
            #if canImport(CoreGraphics)
            let transformed = naturalSize.applying(preferredTransform)
            width = max(2, Int(abs(transformed.width).rounded()))
            height = max(2, Int(abs(transformed.height).rounded()))
            #else
            _ = preferredTransform
            width = max(2, Int(abs(naturalSize.width).rounded()))
            height = max(2, Int(abs(naturalSize.height).rounded()))
            #endif
            let rawFPS = Double(nominalRate)
            fps = rawFPS.isFinite && rawFPS > 0 ? rawFPS : 30.0
            entry.fps = fps
            entry.width = width
            entry.height = height
        }

        return (fps: fps, durationSeconds: durationSeconds, width: width, height: height)
    }

    /// 依圖層 `TimeRemapTrack` 與 `BakeCacheManager` 智慧解碼：
    /// 優先讀取已烘焙 `.mov` 快取，否則以 `VelocityIntegrator` / 關鍵幀精準映射來源時間。
    public func decodeTexture(
        for layer: Layer,
        assetID: UUID,
        url: URL,
        at compositionTime: RationalTime,
        sourceDuration: RationalTime,
        bakeCache: BakeCacheManager? = nil
    ) async throws -> SendableTextureBox {
        let token = generations[assetID, default: 0]
        try ensureActive(assetID: assetID, token: token)

        if let bakeCache {
            let explicitKey = layer.frameInterpolation.prebakeCacheKey
            let derivedKey = TimeRemapResolver.cacheKey(for: layer, assetID: assetID)
            let candidateKeys: [String]
            if let explicitKey, !explicitKey.isEmpty, explicitKey != derivedKey {
                candidateKeys = [explicitKey, derivedKey]
            } else {
                candidateKeys = [derivedKey]
            }

            let bakedLocalSeconds = max(0.0, (compositionTime - layer.inPoint).seconds)
            let bakedTime = RationalTime.fromSeconds(bakedLocalSeconds, timescale: RationalTime.defaultTimescale)

            for key in candidateKeys {
                if let cachedURL = await bakeCache.cachedURL(for: key) {
                    try ensureActive(assetID: assetID, token: token)
                    let virtualID = Self.virtualBakedAssetID(assetID: assetID, cacheKey: key)
                    rawToBakedAssetIDs[assetID, default: []].insert(virtualID)
                    do {
                        return try await decodeTexture(assetID: virtualID, url: cachedURL, at: bakedTime)
                    } catch MediaDecodeError.cancelled {
                        throw MediaDecodeError.cancelled
                    } catch is CancellationError {
                        throw MediaDecodeError.cancelled
                    } catch {
                        // 快取檔損壞或無法讀取時安全回退至原始素材解碼。
                        continue
                    }
                }
            }
        }

        let meta = try? await videoMetadata(assetID: assetID, url: url)
        try ensureActive(assetID: assetID, token: token)
        let sourceFPS = meta?.fps ?? 30.0
        let resolvedDuration = sourceDuration.seconds > 0 ? sourceDuration.seconds : (meta?.durationSeconds ?? 0.0)
        let sample = TimeRemapResolver.sampleRequest(
            for: layer,
            at: compositionTime,
            sourceFPS: sourceFPS,
            sourceDuration: resolvedDuration
        )
        let sourceTime = RationalTime.fromSeconds(sample.sourceTime, timescale: RationalTime.defaultTimescale)
        return try await decodeTexture(assetID: assetID, url: url, at: sourceTime)
    }

    /// 解碼指定時間點的視訊影格，並以 CVMetalTextureCache 零拷貝方式回傳 MTLTexture。
    public func decodeTexture(
        assetID: UUID,
        url: URL,
        at time: RationalTime
    ) async throws -> SendableTextureBox {
        let cachedFrame = try await fetchOrDecodeFrame(assetID: assetID, url: url, at: time)
        return SendableTextureBox(cachedFrame.texture)
    }

    /// 解碼指定時間點的 `CVPixelBuffer`（共用心臟 LRU 快取，供 RIFE / FrameBlend 補幀使用）。
    public func decodePixelBuffer(
        assetID: UUID,
        url: URL,
        at time: RationalTime
    ) async throws -> SendablePixelBufferBox {
        let cachedFrame = try await fetchOrDecodeFrame(assetID: assetID, url: url, at: time)
        return SendablePixelBufferBox(cachedFrame.pixelBuffer)
    }

    /// 取消指定素材（含其衍生預烘焙快取）所有尚未完成的解碼請求。
    public func cancelPending(for assetID: UUID) {
        generations[assetID, default: 0] &+= 1
        if let session = readers.removeValue(forKey: assetID) {
            session.cancel()
        }
        if let virtualIDs = rawToBakedAssetIDs[assetID] {
            for virtualID in virtualIDs {
                generations[virtualID, default: 0] &+= 1
                if let session = readers.removeValue(forKey: virtualID) {
                    session.cancel()
                }
            }
        }
    }

    /// 清除所有 LRU 影格快取、AVAssetReader 並沖洗 CVMetalTextureCache。
    public func purgeCaches() {
        for session in readers.values {
            session.cancel()
        }
        readers.removeAll()
        rawToBakedAssetIDs.removeAll()
        frameCache.removeAll()
        lruOrder.removeAll()
        cachedBytes = 0
        assets.removeAll()
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    // MARK: - 私有輔助方法

    private func fetchOrDecodeFrame(
        assetID: UUID,
        url: URL,
        at time: RationalTime
    ) async throws -> CachedFrame {
        let token = generations[assetID, default: 0]
        try ensureActive(assetID: assetID, token: token)

        let clampedSeconds = max(0.0, time.seconds)
        let bucket = Self.quantize(seconds: clampedSeconds)
        let key = FrameCacheKey(assetID: assetID, bucket: bucket)

        if let hit = frameCache[key] {
            touchLRU(key)
            return hit
        }

        let entry = assetEntry(for: assetID, url: url)
        let track = try await loadVideoTrack(for: entry, assetID: assetID, token: token)
        let durationSeconds = try await loadDurationSeconds(for: entry, assetID: assetID, token: token)

        let safeTargetSeconds = durationSeconds > 0
            ? min(clampedSeconds, max(0.0, durationSeconds - 0.001))
            : clampedSeconds

        let sampleBuffer = try nextSampleBuffer(
            assetID: assetID,
            asset: entry.asset,
            track: track,
            targetSeconds: safeTargetSeconds,
            durationSeconds: durationSeconds
        )
        try ensureActive(assetID: assetID, token: token)

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            throw MediaDecodeError.frameNotFound(seconds: safeTargetSeconds)
        }

        let cachedFrame = try makeZeroCopyTexture(from: pixelBuffer, key: key)
        storeInCache(cachedFrame)
        return cachedFrame
    }

    private func loadVideoTrack(
        for entry: AssetEntry,
        assetID: UUID,
        token: UInt64
    ) async throws -> AVAssetTrack {
        if let existing = entry.videoTrack {
            return existing
        }
        let loadedTracks = try await entry.asset.loadTracks(withMediaType: .video)
        try ensureActive(assetID: assetID, token: token)
        guard let first = loadedTracks.first else {
            throw MediaDecodeError.noVideoTrack
        }
        entry.videoTrack = first
        return first
    }

    private func loadDurationSeconds(
        for entry: AssetEntry,
        assetID: UUID,
        token: UInt64
    ) async throws -> Double {
        if let cachedDuration = entry.durationSeconds {
            return cachedDuration
        }
        let cmDuration = try await entry.asset.load(.duration)
        try ensureActive(assetID: assetID, token: token)
        let secs = cmDuration.seconds.isFinite ? max(0.0, cmDuration.seconds) : 0.0
        entry.durationSeconds = secs
        return secs
    }

    private func ensureActive(assetID: UUID, token: UInt64) throws {
        if Task.isCancelled || generations[assetID, default: 0] != token {
            throw MediaDecodeError.cancelled
        }
    }

    private func assetEntry(for assetID: UUID, url: URL) -> AssetEntry {
        if let existing = assets[assetID], existing.url == url {
            return existing
        }
        // URL 變更時關閉舊的 Reader 並移除該素材的過期快取。
        if let oldReader = readers.removeValue(forKey: assetID) {
            oldReader.cancel()
        }
        evictEntries(for: assetID)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let entry = AssetEntry(url: url, asset: asset)
        assets[assetID] = entry
        return entry
    }

    private func nextSampleBuffer(
        assetID: UUID,
        asset: AVURLAsset,
        track: AVAssetTrack,
        targetSeconds: Double,
        durationSeconds: Double
    ) throws -> CMSampleBuffer {
        let session: ReaderSession
        if let existing = readers[assetID],
           existing.reader.status == .reading,
           targetSeconds >= existing.lastTimestampSeconds - 0.002,
           targetSeconds - existing.lastTimestampSeconds <= Self.maxSequentialJumpSeconds {
            session = existing
        } else {
            readers[assetID]?.cancel()
            session = try createReaderSession(
                asset: asset,
                track: track,
                startSeconds: targetSeconds,
                durationSeconds: durationSeconds
            )
            readers[assetID] = session
        }

        var lastBuffer: CMSampleBuffer?
        let tolerance = 1.0 / Double(Self.bucketTimescale)

        while let buffer = session.output.copyNextSampleBuffer() {
            let ptsSeconds = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            if ptsSeconds.isFinite {
                session.lastTimestampSeconds = ptsSeconds
            }
            lastBuffer = buffer
            if ptsSeconds + tolerance >= targetSeconds {
                return buffer
            }
        }

        if let fallback = lastBuffer {
            return fallback
        }

        // 若原本 Reader 已抵達結尾或失敗，重新建立一次讀取器以確保可重複取幀。
        readers[assetID]?.cancel()
        let retrySession = try createReaderSession(
            asset: asset,
            track: track,
            startSeconds: targetSeconds,
            durationSeconds: durationSeconds
        )
        readers[assetID] = retrySession
        if let retryBuffer = retrySession.output.copyNextSampleBuffer() {
            let ptsSeconds = CMSampleBufferGetPresentationTimeStamp(retryBuffer).seconds
            if ptsSeconds.isFinite {
                retrySession.lastTimestampSeconds = ptsSeconds
            }
            return retryBuffer
        }

        // 倒放或取樣時間逼近影片結尾時，往前回退 0.5 秒重新讀取並回傳視窗內最後一幀。
        let fallbackStart = max(0.0, targetSeconds - 0.5)
        if fallbackStart < targetSeconds - 0.001 {
            readers[assetID]?.cancel()
            let backSession = try createReaderSession(
                asset: asset,
                track: track,
                startSeconds: fallbackStart,
                durationSeconds: durationSeconds
            )
            readers[assetID] = backSession
            var backLast: CMSampleBuffer?
            while let buffer = backSession.output.copyNextSampleBuffer() {
                let ptsSeconds = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                if ptsSeconds.isFinite {
                    backSession.lastTimestampSeconds = ptsSeconds
                }
                backLast = buffer
                if ptsSeconds + tolerance >= targetSeconds {
                    return buffer
                }
            }
            if let backLast {
                return backLast
            }
        }

        let errMsg = readers[assetID]?.reader.error?.localizedDescription ?? "無可用影格"
        throw MediaDecodeError.readerCreationFailed(errMsg)
    }

    private func createReaderSession(
        asset: AVURLAsset,
        track: AVAssetTrack,
        startSeconds: Double,
        durationSeconds: Double
    ) throws -> ReaderSession {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw MediaDecodeError.readerCreationFailed(error.localizedDescription)
        }

        let startTime = CMTime(seconds: max(0.0, startSeconds), preferredTimescale: 600)
        if durationSeconds > 0 {
            let remaining = max(0.05, durationSeconds - max(0.0, startSeconds))
            let duration = CMTime(seconds: remaining, preferredTimescale: 600)
            reader.timeRange = CMTimeRange(start: startTime, duration: duration)
        } else {
            reader.timeRange = CMTimeRange(start: startTime, duration: .positiveInfinity)
        }

        // 要求 IOSurface 相容的 32BGRA 緩衝區以達成零拷貝 GPU 共享。
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false

        guard reader.canAdd(output) else {
            throw MediaDecodeError.readerCreationFailed("AVAssetReader 無法加入視訊輸出。")
        }
        reader.add(output)

        guard reader.startReading() else {
            let message = reader.error?.localizedDescription ?? "startReading() 回傳 false"
            throw MediaDecodeError.readerCreationFailed(message)
        }

        return ReaderSession(reader: reader, output: output, initialTimeSeconds: startSeconds)
    }

    private func makeZeroCopyTexture(from pixelBuffer: CVPixelBuffer, key: FrameCacheKey) throws -> CachedFrame {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else {
            throw MediaDecodeError.textureConversionFailed
        }

        let pixelFormatType = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let metalFormat: MTLPixelFormat
        let bytesPerPixel: Int64
        switch pixelFormatType {
        case kCVPixelFormatType_64RGBAHalf:
            metalFormat = .rgba16Float
            bytesPerPixel = 8
        default:
            metalFormat = .bgra8Unorm_srgb
            bytesPerPixel = 4
        }

        var cvTextureRef: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            metalFormat,
            width,
            height,
            0,
            &cvTextureRef
        )
        guard status == kCVReturnSuccess,
              let cvTexture = cvTextureRef,
              let metalTexture = CVMetalTextureGetTexture(cvTexture) else {
            throw MediaDecodeError.textureConversionFailed
        }

        let byteSize = Int64(width) * Int64(height) * bytesPerPixel
        return CachedFrame(
            key: key,
            cvTexture: cvTexture,
            pixelBuffer: pixelBuffer,
            texture: metalTexture,
            byteSize: byteSize
        )
    }

    private func touchLRU(_ key: FrameCacheKey) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    private func storeInCache(_ entry: CachedFrame) {
        if let old = frameCache.removeValue(forKey: entry.key) {
            cachedBytes -= old.byteSize
            if let idx = lruOrder.firstIndex(of: entry.key) {
                lruOrder.remove(at: idx)
            }
        }

        frameCache[entry.key] = entry
        lruOrder.append(entry.key)
        cachedBytes += entry.byteSize

        while !lruOrder.isEmpty && (lruOrder.count > maxCachedFrames || cachedBytes > maxCachedBytes) {
            let oldestKey = lruOrder.removeFirst()
            if let removed = frameCache.removeValue(forKey: oldestKey) {
                cachedBytes -= removed.byteSize
            }
        }
    }

    private func evictEntries(for assetID: UUID) {
        lruOrder.removeAll { key in
            guard key.assetID == assetID else { return false }
            if let removed = frameCache.removeValue(forKey: key) {
                cachedBytes -= removed.byteSize
            }
            return true
        }
    }

    private static func quantize(seconds: Double) -> Int64 {
        Int64((seconds * Double(bucketTimescale)).rounded())
    }

    private static func virtualBakedAssetID(assetID: UUID, cacheKey: String) -> UUID {
        let hex = ArchiveHasher.sha256Hex(Data("baked:\(assetID.uuidString.lowercased()):\(cacheKey)".utf8))
        let chars = Array(hex.prefix(32))
        guard chars.count == 32 else { return assetID }
        let formatted = [
            String(chars[0..<8]),
            String(chars[8..<12]),
            String(chars[12..<16]),
            String(chars[16..<20]),
            String(chars[20..<32])
        ].joined(separator: "-")
        return UUID(uuidString: formatted) ?? assetID
    }
}
#endif
