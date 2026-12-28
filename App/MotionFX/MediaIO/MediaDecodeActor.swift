import Foundation
import EditorCore

#if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
@preconcurrency import AVFoundation
@preconcurrency import CoreVideo
@preconcurrency import Metal
#if canImport(CoreMedia)
@preconcurrency import CoreMedia
#endif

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
        let texture: any MTLTexture
        let byteSize: Int64

        init(key: FrameCacheKey, cvTexture: CVMetalTexture, texture: any MTLTexture, byteSize: Int64) {
            self.key = key
            self.cvTexture = cvTexture
            self.texture = texture
            self.byteSize = byteSize
        }
    }

    private final class AssetEntry {
        let url: URL
        let asset: AVURLAsset
        var videoTrack: AVAssetTrack?
        var durationSeconds: Double?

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

    /// 解碼指定時間點的視訊影格，並以 CVMetalTextureCache 零拷貝方式回傳 MTLTexture。
    public func decodeTexture(
        assetID: UUID,
        url: URL,
        at time: RationalTime
    ) async throws -> SendableTextureBox {
        let token = generations[assetID, default: 0]
        try ensureActive(assetID: assetID, token: token)

        let clampedSeconds = max(0.0, time.seconds)
        let bucket = Self.quantize(seconds: clampedSeconds)
        let key = FrameCacheKey(assetID: assetID, bucket: bucket)

        if let hit = frameCache[key] {
            touchLRU(key)
            return SendableTextureBox(hit.texture)
        }

        let entry = assetEntry(for: assetID, url: url)
        let track: AVAssetTrack
        if let existing = entry.videoTrack {
            track = existing
        } else {
            let loadedTracks = try await entry.asset.loadTracks(withMediaType: .video)
            try ensureActive(assetID: assetID, token: token)
            guard let first = loadedTracks.first else {
                throw MediaDecodeError.noVideoTrack
            }
            entry.videoTrack = first
            track = first
        }

        let durationSeconds: Double
        if let cachedDuration = entry.durationSeconds {
            durationSeconds = cachedDuration
        } else {
            let cmDuration = try await entry.asset.load(.duration)
            try ensureActive(assetID: assetID, token: token)
            let secs = cmDuration.seconds.isFinite ? max(0.0, cmDuration.seconds) : 0.0
            entry.durationSeconds = secs
            durationSeconds = secs
        }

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
        return SendableTextureBox(cachedFrame.texture)
    }

    /// 取消指定素材所有尚未完成的解碼請求（例如使用者快速拖曳時間軸）。
    public func cancelPending(for assetID: UUID) {
        generations[assetID, default: 0] &+= 1
        if let session = readers.removeValue(forKey: assetID) {
            session.cancel()
        }
    }

    /// 清除所有 LRU 影格快取、AVAssetReader 並沖洗 CVMetalTextureCache。
    public func purgeCaches() {
        for session in readers.values {
            session.cancel()
        }
        readers.removeAll()
        frameCache.removeAll()
        lruOrder.removeAll()
        cachedBytes = 0
        assets.removeAll()
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    // MARK: - 私有輔助方法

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
        guard let retryBuffer = retrySession.output.copyNextSampleBuffer() else {
            let errMsg = retrySession.reader.error?.localizedDescription ?? "無可用影格"
            throw MediaDecodeError.readerCreationFailed(errMsg)
        }
        let ptsSeconds = CMSampleBufferGetPresentationTimeStamp(retryBuffer).seconds
        if ptsSeconds.isFinite {
            retrySession.lastTimestampSeconds = ptsSeconds
        }
        return retryBuffer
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
            metalFormat = .bgra8Unorm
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
        return CachedFrame(key: key, cvTexture: cvTexture, texture: metalTexture, byteSize: byteSize)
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
}
#endif
