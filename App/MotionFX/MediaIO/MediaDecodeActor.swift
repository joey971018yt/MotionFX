import Foundation
import CoreImage
#if os(iOS)
import os
#endif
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
        let fast = layer.frameInterpolation.fastRIFE ?? true
        let prefix = layer.frameInterpolation.mode == .rife ? (fast ? "f3-" : "a3-") : ""
        return prefix + BakeCacheManager.makeCacheKey(
            assetID: assetID,
            timeRange: clipTimeRange(for: layer),
            timeRemap: layer.timeRemap,
            mode: layer.frameInterpolation.mode,
            variant: variant,
            sceneCutThreshold: layer.frameInterpolation.sceneCutThreshold,
            isReversed: layer.isReversed, stretch: layer.stretch, startTime: layer.startTime
        )
    }

    static func sampleRequest(
        for layer: Layer,
        at compositionTime: RationalTime,
        sourceFPS: Double,
        sourceDuration: Double
    ) -> FrameSampleRequest {
        let rate = sourceFPS.isFinite && sourceFPS > 0 ? sourceFPS : 30
        let last = max(0, sourceDuration - 1 / rate)
        return ClipTimeMap(layer, duration: last).sample(at: compositionTime.seconds, fps: rate)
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
        var chromaBinding: CVMetalTexture?
        var coefficients = SIMD4<Float>.zero
        var decoderStatus = "系統自動"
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
        var hdr = false
        var nativeFormat: CMFormatDescription?
        var decoder: PreferredDecoder?
        var systemFallback = false
        var preferBGRA = false
        var videoTrack: AVAssetTrack?
        var videoBounds: ClosedRange<Double>?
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

    private var mode = VideoAcceleration.current
    private var prefetch: [UUID: Task<Void,Never>] = [:]
    private var lastRequest: [UUID: Double] = [:]
    private var previewBusy = false
    private var previewBudget = PreviewBudget()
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
    func isHDR(_ assetID: UUID) -> Bool { assets[assetID]?.hdr == true }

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
        bakeCache: BakeCacheManager? = nil,
        playbackFPS: Double? = nil
    ) async throws -> SendableTextureBox {
        let token = generations[assetID, default: 0]
        try ensureActive(assetID: assetID, token: token)

        let policy = layer.frameInterpolation.mode == .rife ? await RIFEModelManager.shared.policy() : nil
        let layer = policy?.resolved(layer, for: .preview) ?? layer
        if let bakeCache, policy == nil || RIFEModelVariant(rawValue: layer.frameInterpolation.rifeModelVariant) != nil {
            // A stored key from an older project may predate trim and stretch hashing.
            let key = TimeRemapResolver.cacheKey(for: layer, assetID: assetID)
            let bakedLocalSeconds = max(0.0, (compositionTime - layer.inPoint).seconds)
            let bakedTime = RationalTime.fromSeconds(bakedLocalSeconds, timescale: RationalTime.defaultTimescale)

            if let cachedURL = await bakeCache.cachedURL(for: key) {
                try ensureActive(assetID: assetID, token: token)
                let virtualID = Self.virtualBakedAssetID(assetID: assetID, cacheKey: key)
                rawToBakedAssetIDs[assetID, default: []].insert(virtualID)
                do {
                    let result = try await decodeTexture(assetID: virtualID, url: cachedURL, at: bakedTime)
                    if let playbackFPS { scheduleReadAhead(virtualID, url: cachedURL, time: bakedTime, fps: playbackFPS) }
                    return result
                } catch MediaDecodeError.cancelled {
                    throw MediaDecodeError.cancelled
                } catch is CancellationError {
                    throw MediaDecodeError.cancelled
                } catch {
                    // 快取檔損壞或無法讀取時安全回退至原始素材解碼。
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
        if let policy, layer.frameInterpolation.previewEnabled,
           let variant = RIFEModelVariant(rawValue: layer.frameInterpolation.rifeModelVariant),
           policy.installed.contains(variant), !previewBusy,
           ProcessInfo.processInfo.thermalState != .critical,
           sample.sourceFrameIndex0 != sample.sourceFrameIndex1,
           sample.fractionT > 0.0001, sample.fractionT < 0.9999 {
            let budget = 1000 / max(1, playbackFPS ?? 30)
            let edge = policy.constrained || policy.tier == .tierC ? 640 : previewBudget.longEdge
            if let texture = await livePreview(assetID: assetID, url: url, sample: sample,
                                               fps: sourceFPS, config: layer.frameInterpolation,
                                               edge: edge, budget: budget, playing: playbackFPS != nil) {
                try ensureActive(assetID: assetID, token: token)
                return texture
            }
        }
        try ensureActive(assetID: assetID, token: token)
        let sourceTime = RationalTime.fromSeconds(sample.nearestSourceTime(fps: sourceFPS))
        let result = try await decodeTexture(assetID: assetID, url: url, at: sourceTime)
        if let playbackFPS, !layer.effects.contains(where: { $0.isEnabled && $0.effectID == "fx.echo" }) {
            let nextTime = compositionTime + .fromSeconds(1 / max(1, playbackFPS))
            if layer.isActive(at: nextTime) {
                let next = TimeRemapResolver.sampleRequest(for: layer, at: nextTime, sourceFPS: sourceFPS,
                    sourceDuration: resolvedDuration).nearestSourceTime(fps: sourceFPS)
                scheduleReadAhead(assetID, url: url, time: sourceTime, fps: sourceFPS, next: next)
            }
        }
        return result
    }

    func stopReadAhead() {
        for job in prefetch.values { job.cancel() }
        prefetch.removeAll()
        lastRequest.removeAll()
    }

    private func scheduleReadAhead(_ id: UUID, url: URL, time: RationalTime, fps: Double, next: Double? = nil) {
        prefetch.removeValue(forKey: id)?.cancel()
        let previous = lastRequest.updateValue(time.seconds, forKey: id)
        let target = next ?? time.seconds + 1/max(1,fps)
        guard let previous, abs(previous-time.seconds) < 0.2, target.isFinite, target >= 0,
              abs(target-time.seconds) < 0.15, abs(target-time.seconds) > 0.001,
              (UserDefaults.standard.object(forKey: VideoAcceleration.prefetchKey) as? Bool) != false,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
              frameCache[FrameCacheKey(assetID: id,bucket: Self.quantize(seconds: target))] == nil else { return }
        #if os(iOS)
        guard os_proc_available_memory() > 400 * 1024 * 1024 else { return }
        #endif
        prefetch[id] = Task(priority: .utility) { [weak self] in
            guard !Task.isCancelled else { return }
            _ = try? await self?.decodeTexture(assetID: id,url: url,at: .fromSeconds(target))
        }
    }

    /// At most one prediction in flight. The playback deadline releases the
    /// canvas without waiting for an uninterruptible Core ML prediction.
    private func livePreview(assetID: UUID, url: URL, sample: FrameSampleRequest,
                             fps: Double, config: FrameInterpolationConfig,
                             edge: Int, budget: Double, playing: Bool) async -> SendableTextureBox? {
        previewBusy = true
        let (stream, sink) = AsyncStream<SendableTextureBox>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = generations[assetID, default: 0]
        let worker = Task {
            let start = ProcessInfo.processInfo.systemUptime
            defer {
                previewBusy = false
                sink.finish()
            }
            do {
                let first = try await decodePixelBuffer(assetID: assetID, url: url,
                    at: .fromSeconds(Double(sample.sourceFrameIndex0) / fps))
                let second = try await decodePixelBuffer(assetID: assetID, url: url,
                    at: .fromSeconds(Double(sample.sourceFrameIndex1) / fps))
                try ensureActive(assetID: assetID, token: token)
                let output = try await FrameInterpolatorEngine.shared.interpolate(
                    frame0: first.pixelBuffer, frame1: second.pixelBuffer,
                    fractionT: Double(sample.fractionT), config: config,
                    use: .preview, previewLongEdge: edge)
                let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                previewBudget.record(milliseconds: elapsed, budget: budget)
                try ensureActive(assetID: assetID, token: token)
                let key = FrameCacheKey(assetID: assetID, bucket: Self.quantize(seconds: sample.sourceTime))
                let frame = try makeZeroCopyTexture(from: output.pixelBuffer, key: key)
                sink.yield(SendableTextureBox(frame.texture, retaining: frame))
            } catch {
                // A failed preview falls back to the source. Exports propagate errors.
                previewBudget.record(milliseconds: budget * 2, budget: budget)
            }
        }
        let deadline = Task {
            try await Task.sleep(for: .milliseconds(playing ? min(40, budget) : 1500))
            sink.finish()
        }
        defer {
            deadline.cancel()
            // Let a cold model finish compiling after a missed deadline.
            // previewBusy prevents another prediction from queuing behind it.
            if Task.isCancelled { worker.cancel() }
        }
        for await texture in stream { return texture }
        return nil
    }

    /// 解碼指定時間點的視訊影格，並以 CVMetalTextureCache 零拷貝方式回傳 MTLTexture。
    public func decodeTexture(
        assetID: UUID,
        url: URL,
        at time: RationalTime
    ) async throws -> SendableTextureBox {
        let cachedFrame = try await fetchOrDecodeFrame(assetID: assetID, url: url, at: time)
        // A cache eviction or memory warning can occur between decode and GPU completion.
        var box = SendableTextureBox(cachedFrame.texture, retaining: cachedFrame)
        if let uv = cachedFrame.chromaBinding {
            box.chroma = CVMetalTextureGetTexture(uv)
            box.yuvCoefficients = cachedFrame.coefficients
        }
        box.decoderStatus = cachedFrame.decoderStatus
        return box
    }

    /// 解碼指定時間點的 `CVPixelBuffer`（共用心臟 LRU 快取，供 RIFE / FrameBlend 補幀使用）。
    public func decodePixelBuffer(
        assetID: UUID,
        url: URL,
        at time: RationalTime
    ) async throws -> SendablePixelBufferBox {
        let cachedFrame = try await fetchOrDecodeFrame(assetID: assetID, url: url, at: time)
        if cachedFrame.chromaBinding != nil {
            return SendablePixelBufferBox(try Self.bgra(cachedFrame.pixelBuffer))
        }
        return SendablePixelBufferBox(cachedFrame.pixelBuffer)
    }

    private static func bgra(_ pixel: CVPixelBuffer) throws -> CVPixelBuffer {
        let dest = try HDRFrames.allocate(CVPixelBufferGetWidth(pixel), CVPixelBufferGetHeight(pixel), proxy: true)
        let image = CIImage(cvPixelBuffer: pixel)
        HDRFrames.context.render(image, to: dest, bounds: image.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return dest
    }

    /// 取消指定素材（含其衍生預烘焙快取）所有尚未完成的解碼請求。
    public func cancelPending(for assetID: UUID) {
        prefetch.removeValue(forKey: assetID)?.cancel()
        lastRequest[assetID] = nil
        assets[assetID]?.decoder = nil
        generations[assetID, default: 0] &+= 1
        if let session = readers.removeValue(forKey: assetID) {
            session.cancel()
        }
        if let virtualIDs = rawToBakedAssetIDs[assetID] {
            for virtualID in virtualIDs {
                prefetch.removeValue(forKey: virtualID)?.cancel()
                lastRequest[virtualID] = nil
                assets[virtualID]?.decoder = nil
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
        trimFrameCache()
        assets.removeAll()
    }

    // Do not cancel readers shared with an active export on a preview memory warning.
    public func trimFrameCache() {
        stopReadAhead()
        for entry in assets.values { entry.decoder = nil }
        frameCache.removeAll()
        lruOrder.removeAll()
        cachedBytes = 0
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

        let setting = VideoAcceleration.current
        if mode != setting { purgeCaches(); mode = setting }
        let entry = assetEntry(for: assetID, url: url)
        let track = try await loadVideoTrack(for: entry, assetID: assetID, token: token)
        let durationSeconds = try await loadDurationSeconds(for: entry, assetID: assetID, token: token)

        // A movie can contain audio after the last picture. Keep the movie's
        // timeline intact, but hold the last video frame for those requests.
        let requested = max(0, time.seconds)
        let safeTargetSeconds: Double
        if let bounds = entry.videoBounds {
            safeTargetSeconds = min(bounds.upperBound, max(bounds.lowerBound, requested))
        } else {
            safeTargetSeconds = durationSeconds > 0 ? min(requested, max(0, durationSeconds - 0.001)) : requested
        }
        let key = FrameCacheKey(assetID: assetID, bucket: Self.quantize(seconds: safeTargetSeconds))
        if let hit = frameCache[key] {
            touchLRU(key)
            return hit
        }

        var decoded: CVPixelBuffer?
        var status = mode == .automatic ? "系統自動" : "系統回退"
        if mode != .automatic, !entry.systemFallback, let format = entry.nativeFormat {
            if let old = entry.decoder, safeTargetSeconds <= old.last + 0.001 || safeTargetSeconds - old.last > Self.maxSequentialJumpSeconds {
                entry.decoder = nil
            }
            if entry.decoder == nil {
                entry.decoder = PreferredDecoder(asset: entry.asset, track: track, format: format,
                    start: safeTargetSeconds, mode: mode, pixelFormat: Self.pixelFormat(entry))
            }
            decoded = entry.decoder?.frame(at: safeTargetSeconds)
            try ensureActive(assetID: assetID, token: token)
            if decoded != nil { status = entry.decoder?.status ?? "未回報" }
            else { entry.decoder = nil; entry.systemFallback = true }
        }
        func systemFrame() throws -> CVPixelBuffer {
            let sample = try nextSampleBuffer(assetID: assetID, asset: entry.asset, track: track,
                targetSeconds: safeTargetSeconds, durationSeconds: durationSeconds)
            guard let image = CMSampleBufferGetImageBuffer(sample) else {
                throw MediaDecodeError.frameNotFound(seconds: safeTargetSeconds)
            }
            return image
        }
        if decoded == nil {
            do { decoded = try systemFrame() }
            catch where !entry.hdr && !entry.preferBGRA && entry.nativeFormat != nil {
                entry.preferBGRA = true
                readers.removeValue(forKey: assetID)?.cancel()
                decoded = try systemFrame()
            }
        }
        try ensureActive(assetID: assetID, token: token)
        guard let pixelBuffer = decoded else { throw MediaDecodeError.frameNotFound(seconds: safeTargetSeconds) }
        let working = entry.hdr ? try HDRFrames.convert(pixelBuffer) : pixelBuffer
        let cachedFrame: CachedFrame
        do { cachedFrame = try makeZeroCopyTexture(from: working, key: key) }
        catch where CVPixelBufferGetPlaneCount(working) == 2 {
            cachedFrame = try makeZeroCopyTexture(from: Self.bgra(working), key: key)
        }
        cachedFrame.decoderStatus = status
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
        // Track ranges can include empty edits. Only sample between the first
        // and last nonempty edits, in the asset's presentation time coordinates.
        if let range = try? await first.load(.timeRange) {
            let segments = (try? await first.load(.segments)) ?? []
            let start = segments.first(where: { !$0.isEmpty })?.timeMapping.target.start ?? range.start
            let end = segments.last(where: { !$0.isEmpty })?.timeMapping.target.end ?? range.end
            if start.seconds.isFinite, end.seconds.isFinite, end.seconds > max(0, start.seconds) {
                let lower = max(0, start.seconds)
                // Reads use a 600 Hz timebase. Stay inside the half-open range after rounding.
                entry.videoBounds = lower...max(lower, end.seconds - 1 / Double(Self.bucketTimescale))
            }
        }
        try ensureActive(assetID: assetID, token: token)
        if let formats = try? await first.load(.formatDescriptions) {
            if formats.count == 1, let format = formats.first,
               [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC].contains(CMFormatDescriptionGetMediaSubType(format)) {
                entry.nativeFormat = format
            }
            entry.hdr = formats.contains { format in
                let value = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
                return value == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String ||
                    value == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String
            }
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

    private static func pixelFormat(_ entry: AssetEntry) -> OSType {
        if entry.hdr { return kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange }
        return entry.nativeFormat != nil && !entry.preferBGRA
            ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_32BGRA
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

        let format = assets.values.first { $0.asset === asset }.map(Self.pixelFormat) ?? kCVPixelFormatType_32BGRA
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: format,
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
        if pixelFormatType == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
            pixelFormatType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            func plane(_ index: Int, _ format: MTLPixelFormat) throws -> CVMetalTexture {
                var result: CVMetalTexture?
                guard CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, pixelBuffer, nil, format,
                    CVPixelBufferGetWidthOfPlane(pixelBuffer,index), CVPixelBufferGetHeightOfPlane(pixelBuffer,index),
                    index, &result) == kCVReturnSuccess, let result, CVMetalTextureGetTexture(result) != nil else {
                    throw MediaDecodeError.textureConversionFailed
                }
                return result
            }
            let y = try plane(0,.r8Unorm), uv = try plane(1,.rg8Unorm)
            guard let texture = CVMetalTextureGetTexture(y) else { throw MediaDecodeError.textureConversionFailed }
            let frame = CachedFrame(key: key,cvTexture: y,pixelBuffer: pixelBuffer,texture: texture,
                                    byteSize: Int64(CVPixelBufferGetDataSize(pixelBuffer)))
            frame.chromaBinding = uv
            let matrix = CVBufferCopyAttachment(pixelBuffer,kCVImageBufferYCbCrMatrixKey,nil) as? String
            let sd = matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String || (matrix == nil && height <= 576)
            let wide = matrix == kCVImageBufferYCbCrMatrix_ITU_R_2020 as String
            frame.coefficients = SIMD4(sd ? 0.299 : (wide ? 0.2627 : 0.2126),
                                       sd ? 0.114 : (wide ? 0.0593 : 0.0722),
                                       pixelFormatType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 1 : 0, 0)
            return frame
        }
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

        // Avoid holding an entire decoder pool of IOSurfaces during playback.
        if entry.chromaBinding != nil {
            let keys = lruOrder.filter { $0.assetID == entry.key.assetID }
            for key in keys.dropLast(7) {
                if let removed = frameCache.removeValue(forKey: key) { cachedBytes -= removed.byteSize }
                lruOrder.removeAll { $0 == key }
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
