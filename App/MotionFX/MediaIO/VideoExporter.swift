import Foundation
import EditorCore

/// 影片匯出與預烘焙的即時進度快照。
public struct ExportProgress: Sendable, Equatable {
    public let currentFrame: Int
    public let totalFrames: Int
    public let fraction: Double
    public let estimatedRemainingSeconds: Double?
    public let isThermalThrottled: Bool

    public init(
        currentFrame: Int,
        totalFrames: Int,
        fraction: Double,
        estimatedRemainingSeconds: Double? = nil,
        isThermalThrottled: Bool = false
    ) {
        self.currentFrame = currentFrame
        self.totalFrames = totalFrames
        self.fraction = max(0.0, min(1.0, fraction))
        self.estimatedRemainingSeconds = estimatedRemainingSeconds
        self.isThermalThrottled = isThermalThrottled
    }
}

/// 匯出管線錯誤類型。
public enum ExportError: Error, Sendable, LocalizedError {
    case invalidConfiguration(String)
    case writerCreationFailed(String)
    case pixelBufferPoolUnavailable
    case textureCacheUnavailable
    case textureConversionFailed
    case appendFrameFailed(String)
    case finishWritingFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message):
            return "匯出參數無效：\(message)"
        case .writerCreationFailed(let message):
            return "建立 AVAssetWriter 失敗：\(message)"
        case .pixelBufferPoolUnavailable:
            return "無法取得 AVAssetWriter 像素緩衝池。"
        case .textureCacheUnavailable:
            return "無法建立 CVMetalTextureCache。"
        case .textureConversionFailed:
            return "無法將輸出 CVPixelBuffer 映射為 MTLTexture。"
        case .appendFrameFailed(let message):
            return "寫入視訊影格失敗：\(message)"
        case .finishWritingFailed(let message):
            return "完成影片封裝失敗：\(message)"
        case .cancelled:
            return "匯出作業已被取消。"
        }
    }
}

#if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
@preconcurrency import AVFoundation
@preconcurrency import CoreVideo
@preconcurrency import Metal
#if canImport(CoreMedia)
@preconcurrency import CoreMedia
#endif

/// 驅動 RenderActor 進行恆定全解析度離線渲染，並透過 AVAssetWriter 硬體編碼輸出影片。
public actor ExportBakeActor {
    private let renderActor: RenderActor
    private let mediaDecoder: MediaDecodeActor?
    private let device: any MTLDevice
    private let textureCache: CVMetalTextureCache

    private var activeTask: Task<Void, Never>?
    private var activeOutputURL: URL?
    private var lastError: ExportError?

    public init?(
        renderActor: RenderActor,
        mediaDecoder: MediaDecodeActor? = nil,
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    ) {
        guard let device else { return nil }
        var cache: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        guard status == kCVReturnSuccess, let cache else { return nil }
        self.renderActor = renderActor
        self.mediaDecoder = mediaDecoder ?? MediaDecodeActor(device: device)
        self.device = device
        self.textureCache = cache
    }

    /// 取得最近一次匯出作業的錯誤（若成功完成則為 nil）。
    public var recentError: ExportError? {
        lastError
    }

    /// 主動取消目前執行中的匯出或預烘焙任務，並清除未完成的暫存檔案。
    public func cancel() {
        activeTask?.cancel()
        activeTask = nil
        if let url = activeOutputURL {
            Self.removeFileIfExists(at: url)
            activeOutputURL = nil
        }
    }

    /// 逐幀離線渲染合成並輸出影片，回傳進度串流。
    public func export(
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        settings: ExportSettings,
        outputURL: URL
    ) -> AsyncStream<ExportProgress> {
        cancel()
        lastError = nil
        activeOutputURL = outputURL

        return AsyncStream { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                await self.executeExport(
                    composition: composition,
                    assetsByID: assetsByID,
                    assetURLs: assetURLs,
                    settings: settings,
                    outputURL: outputURL,
                    continuation: continuation
                )
            }

            self.activeTask = task
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    // MARK: - 核心匯出流程

    private func executeExport(
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        settings: ExportSettings,
        outputURL: URL,
        continuation: AsyncStream<ExportProgress>.Continuation
    ) async {
        do {
            try await runExportPipeline(
                composition: composition,
                assetsByID: assetsByID,
                assetURLs: assetURLs,
                settings: settings,
                outputURL: outputURL,
                continuation: continuation
            )
        } catch is CancellationError {
            recordFailure(.cancelled, cleanupURL: outputURL)
        } catch let error as ExportError {
            recordFailure(error, cleanupURL: outputURL)
        } catch {
            recordFailure(.finishWritingFailed(error.localizedDescription), cleanupURL: outputURL)
        }
        clearActiveTask()
        continuation.finish()
    }

    private func runExportPipeline(
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        settings: ExportSettings,
        outputURL: URL,
        continuation: AsyncStream<ExportProgress>.Continuation
    ) async throws {
        let width = max(2, settings.width)
        let height = max(2, settings.height)
        let fps = settings.fps.isFinite && settings.fps > 0 ? settings.fps : 60.0
        let durationSeconds = max(0.0, composition.duration.seconds)
        let totalFrames = max(1, Int((durationSeconds * fps).rounded()))
        let fpsTimescale = max(1, Int32((fps * 1000.0).rounded()))

        // AVAssetWriter 無法覆寫既有檔案，開始前先移除目標路徑。
        Self.removeFileIfExists(at: outputURL)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let fileType: AVFileType = {
            if settings.codec == .proRes422 {
                return .mov
            }
            return outputURL.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        }()

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        } catch {
            throw ExportError.writerCreationFailed(error.localizedDescription)
        }

        let videoSettings = Self.makeVideoSettings(
            width: width,
            height: height,
            fps: fps,
            codec: settings.codec,
            bitrateMbps: settings.bitrateMbps,
            colorSpace: settings.colorSpace
        )

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        guard writer.canAdd(videoInput) else {
            throw ExportError.invalidConfiguration("AVAssetWriter 不接受指定的視訊編碼設定。")
        }
        writer.add(videoInput)

        guard writer.startWriting() else {
            let reason = writer.error?.localizedDescription ?? "startWriting() 失敗"
            throw ExportError.writerCreationFailed(reason)
        }
        writer.startSession(atSourceTime: .zero)

        let startWallTime = CFAbsoluteTimeGetCurrent()
        var frameIndex = 0

        do {
            while frameIndex < totalFrames {
                if Task.isCancelled {
                    throw ExportError.cancelled
                }

                // 依系統散熱狀態進行節流冷卻，避免過熱觸發強制降頻或中止。
                let throttleInfo = Self.thermalThrottleParameters()
                if throttleInfo.delayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: throttleInfo.delayNanoseconds)
                    if Task.isCancelled {
                        throw ExportError.cancelled
                    }
                }

                let frameSeconds = Double(frameIndex) / fps
                let rationalTime = RationalTime.fromSeconds(frameSeconds, timescale: RationalTime.defaultTimescale)
                let pts = CMTime(value: Int64(frameIndex) * 1000, timescale: fpsTimescale)

                let sourceTextures = try await decodeActiveTextures(
                    for: composition,
                    at: rationalTime,
                    assetURLs: assetURLs
                )

                // 匯出模式恆定全解析度（previewScale = 1.0, isExporting = true）。
                let snapshot = CompositionSnapshot(
                    composition: composition,
                    assetsByID: assetsByID,
                    evaluationTime: rationalTime,
                    previewScale: 1.0,
                    isExporting: true,
                    upscaler: settings.upscaler
                )

                guard let pool = adaptor.pixelBufferPool else {
                    throw ExportError.pixelBufferPoolUnavailable
                }
                var pixelBufferRef: CVPixelBuffer?
                let poolStatus = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBufferRef)
                guard poolStatus == kCVReturnSuccess, let pixelBuffer = pixelBufferRef else {
                    throw ExportError.appendFrameFailed("配置輸出 CVPixelBuffer 失敗（status: \(poolStatus)）。")
                }

                var cvTextureRef: CVMetalTexture?
                let texStatus = CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault,
                    textureCache,
                    pixelBuffer,
                    nil,
                    .bgra8Unorm,
                    width,
                    height,
                    0,
                    &cvTextureRef
                )
                guard texStatus == kCVReturnSuccess,
                      let cvTexture = cvTextureRef,
                      let destinationTexture = CVMetalTextureGetTexture(cvTexture) else {
                    throw ExportError.textureConversionFailed
                }

                try await renderActor.render(
                    snapshot: snapshot,
                    sourceTextures: sourceTextures,
                    isResetRequired: frameIndex == 0,
                    destination: destinationTexture,
                    colorSpace: settings.colorSpace
                )

                // 保留 cvTexture 直到編碼器準備接收並完成附加，避免 IOSurface 提早回收。
                try await waitUntilReady(videoInput: videoInput, writer: writer)

                // 註：RenderActor.render 目前於 commandBuffer.commit() 後返回；
                // 若後續於 RenderActor 補上 waitUntilCompleted / MTLSharedEvent 介面，
                // 可進一步保證跨佇列零競爭寫入。
                let appended = withExtendedLifetime(cvTexture) {
                    adaptor.append(pixelBuffer, withPresentationTime: pts)
                }
                guard appended else {
                    let message = writer.error?.localizedDescription ?? "append() 回傳 false"
                    throw ExportError.appendFrameFailed(message)
                }

                frameIndex += 1
                let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - startWallTime)
                let avgPerFrame = elapsed / Double(frameIndex)
                let remainingFrames = max(0, totalFrames - frameIndex)
                let eta = remainingFrames > 0 ? avgPerFrame * Double(remainingFrames) : 0.0

                continuation.yield(
                    ExportProgress(
                        currentFrame: frameIndex,
                        totalFrames: totalFrames,
                        fraction: Double(frameIndex) / Double(totalFrames),
                        estimatedRemainingSeconds: eta,
                        isThermalThrottled: throttleInfo.isThrottled
                    )
                )
            }

            videoInput.markAsFinished()
            await writer.finishWriting()

            if writer.status == .cancelled {
                throw ExportError.cancelled
            }
            if writer.status != .completed {
                let message = writer.error?.localizedDescription ?? "未知封裝錯誤"
                throw ExportError.finishWritingFailed(message)
            }

            CVMetalTextureCacheFlush(textureCache, 0)
            activeOutputURL = nil
        } catch {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            CVMetalTextureCacheFlush(textureCache, 0)
            throw error
        }
    }

    private func decodeActiveTextures(
        for composition: Composition,
        at compositionTime: RationalTime,
        assetURLs: [UUID: URL]
    ) async throws -> [UUID: any MTLTexture] {
        guard let mediaDecoder else { return [:] }
        var textures: [UUID: any MTLTexture] = [:]
        let hasSolo = composition.layers.contains { $0.isSolo && $0.isEnabled }

        for layer in composition.layers {
            guard layer.isActive(at: compositionTime) else { continue }
            if hasSolo && !layer.isSolo { continue }

            guard case let .video(assetID, sourceDuration) = layer.payload,
                  let url = assetURLs[assetID] else {
                continue
            }

            let localSeconds = max(0.0, (compositionTime - layer.startTime).seconds)
            let stretchFactor = abs(layer.stretch) > 1e-4 ? layer.stretch : 1.0
            let stretchedSeconds = localSeconds / stretchFactor
            let sourceSeconds = sourceDuration.seconds > 0
                ? min(stretchedSeconds, max(0.0, sourceDuration.seconds - 0.001))
                : stretchedSeconds
            let sourceTime = RationalTime.fromSeconds(sourceSeconds, timescale: RationalTime.defaultTimescale)

            let texture = try await mediaDecoder.decodeTexture(assetID: assetID, url: url, at: sourceTime)
            textures[layer.id] = texture
        }

        return textures
    }

    private func waitUntilReady(videoInput: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        while !videoInput.isReadyForMoreMediaData {
            if Task.isCancelled {
                throw ExportError.cancelled
            }
            if writer.status == .failed {
                let message = writer.error?.localizedDescription ?? "編碼器發生錯誤"
                throw ExportError.appendFrameFailed(message)
            }
            if writer.status == .cancelled {
                throw ExportError.cancelled
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func recordFailure(_ error: ExportError, cleanupURL: URL) {
        lastError = error
        Self.removeFileIfExists(at: cleanupURL)
        if activeOutputURL == cleanupURL {
            activeOutputURL = nil
        }
    }

    private func clearActiveTask() {
        activeTask = nil
    }

    private static func makeVideoSettings(
        width: Int,
        height: Int,
        fps: Double,
        codec: VideoCodecPreset,
        bitrateMbps: Double,
        colorSpace: ColorSpacePreset
    ) -> [String: Any] {
        let colorProperties: [String: String]
        switch colorSpace {
        case .rec709:
            colorProperties = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        case .displayP3:
            colorProperties = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }

        var settings: [String: Any] = [
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colorProperties
        ]

        let targetBitrate = max(1_000_000, Int((bitrateMbps * 1_000_000.0).rounded()))
        let keyFrameInterval = max(1, Int(fps.rounded()))

        switch codec {
        case .h264:
            settings[AVVideoCodecKey] = AVVideoCodecType.h264
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: keyFrameInterval,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        case .hevc:
            settings[AVVideoCodecKey] = AVVideoCodecType.hevc
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: keyFrameInterval
            ]
        case .proRes422:
            settings[AVVideoCodecKey] = AVVideoCodecType.proRes422
        }

        return settings
    }

    private static func thermalThrottleParameters() -> (isThrottled: Bool, delayNanoseconds: UInt64) {
        switch ProcessInfo.processInfo.thermalState {
        case .critical:
            return (true, 400_000_000)
        case .serious:
            return (true, 120_000_000)
        default:
            return (false, 0)
        }
    }

    private static func removeFileIfExists(at url: URL) {
        let manager = FileManager.default
        if manager.fileExists(atPath: url.path) {
            try? manager.removeItem(at: url)
        }
    }
}
#endif
