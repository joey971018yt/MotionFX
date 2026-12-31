import Foundation
import CurveMath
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
    case frameProcessingFailed(frame: Int, total: Int, phase: String, reason: String)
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
        case let .frameProcessingFailed(frame, total, phase, reason):
            return "第 \(frame) / \(total) 幀在\(phase)時失敗：\(reason)"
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
import Accelerate
@preconcurrency import AVFoundation
@preconcurrency import CoreVideo
@preconcurrency import Metal
#if canImport(CoreMedia)
@preconcurrency import CoreMedia
#endif

/// 驅動 RenderActor、LayerTextureGenerator、TimeRemapTrack 與 FrameInterpolatorEngine 進行離線渲染匯出與預烘焙。
public actor ExportBakeActor {
    private let renderActor: RenderActor
    private let mediaDecoder: MediaDecodeActor
    private let interpolator: FrameInterpolatorEngine
    private let bakeCache: BakeCacheManager
    private let textureGenerator: LayerTextureGenerator?
    private let device: any MTLDevice
    private let textureCache: CVMetalTextureCache

    private var activeTask: Task<Void, Never>?
    private var activeExportRunID: UUID?
    private var activeOutputURL: URL?
    private var activeBakeTasks: [UUID: Task<Void, Never>] = [:]
    private var activeBakeRunIDs: [UUID: UUID] = [:]
    private var activeBakeURLs: [UUID: URL] = [:]
    private var bakedCacheKeys: [UUID: String] = [:]
    private var lastError: ExportError?

    public init?(
        renderActor: RenderActor,
        mediaDecoder: MediaDecodeActor? = nil,
        interpolator: FrameInterpolatorEngine = .shared,
        bakeCache: BakeCacheManager = .shared,
        textureGenerator: LayerTextureGenerator? = nil,
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    ) {
        guard let device else { return nil }
        let resolvedDecoder = mediaDecoder ?? MediaDecodeActor(device: device)
        guard let resolvedDecoder else { return nil }
        var cache: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        guard status == kCVReturnSuccess, let cache else { return nil }

        self.renderActor = renderActor
        self.mediaDecoder = resolvedDecoder
        self.interpolator = interpolator
        self.bakeCache = bakeCache
        self.textureGenerator = textureGenerator ?? LayerTextureGenerator(device: device)
        self.device = device
        self.textureCache = cache
    }

    /// 取得最近一次匯出或預烘焙作業的錯誤（若成功完成則為 nil）。
    public var recentError: ExportError? {
        lastError
    }

    /// 取得指定圖層最近一次成功寫入 `BakeCacheManager` 的快取金鑰。
    public func lastBakedCacheKey(for layerID: UUID) -> String? {
        bakedCacheKeys[layerID]
    }

    /// 主動取消目前執行中的匯出與所有預烘焙任務，並清除未完成的暫存檔案。
    public func cancel() {
        cancelExportOnly()

        for task in activeBakeTasks.values {
            task.cancel()
        }
        activeBakeTasks.removeAll()
        activeBakeRunIDs.removeAll()
        for url in activeBakeURLs.values {
            Self.removeFileIfExists(at: url)
        }
        activeBakeURLs.removeAll()
    }

    /// 取消單一圖層進行中的預烘焙作業並清除未完成暫存檔。
    public func cancelPrebake(for layerID: UUID) {
        activeBakeTasks[layerID]?.cancel()
        activeBakeTasks.removeValue(forKey: layerID)
        activeBakeRunIDs.removeValue(forKey: layerID)
        if let url = activeBakeURLs.removeValue(forKey: layerID) {
            Self.removeFileIfExists(at: url)
        }
    }

    /// 逐幀離線渲染合成並輸出影片（支援 TimeRemapTrack、FrameInterpolatorEngine、BakeCache 與非影片圖層紋理）。
    public func export(
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        settings: ExportSettings,
        outputURL: URL,
        allCompositions: [Composition] = [],
        lutTextures: [String: SendableTextureBox] = [:],
        lutDomains: [String: LUTDomain] = [:]
    ) -> AsyncStream<ExportProgress> {
        cancelExportOnly()
        let runID = UUID()
        lastError = nil
        activeExportRunID = runID
        activeOutputURL = outputURL

        return AsyncStream { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                await self.executeExport(
                    runID: runID,
                    composition: composition,
                    assetsByID: assetsByID,
                    assetURLs: assetURLs,
                    settings: settings,
                    outputURL: outputURL,
                    allCompositions: allCompositions,
                    lutTextures: lutTextures,
                    lutDomains: lutDomains,
                    continuation: continuation
                )
            }

            self.activeTask = task
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    /// 針對單一影片圖層真實執行 `VelocityIntegrator` + `FrameInterpolatorEngine`，
    /// 輸出並原子註冊至 `BakeCacheManager`（`Caches/BakedClips/<hash>.mov`）。
    public func prebakeClip(
        layer: Layer,
        assetURL: URL,
        outputFPS: Double,
        outputSize: (width: Int, height: Int)
    ) -> AsyncStream<ExportProgress> {
        cancelPrebake(for: layer.id)
        let runID = UUID()
        bakedCacheKeys.removeValue(forKey: layer.id)
        activeBakeRunIDs[layer.id] = runID
        lastError = nil

        return AsyncStream { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                await self.executePrebake(
                    runID: runID,
                    layer: layer,
                    assetURL: assetURL,
                    outputFPS: outputFPS,
                    outputSize: outputSize,
                    continuation: continuation
                )
            }

            self.activeBakeTasks[layer.id] = task
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    // MARK: - 核心匯出流程

    private func cancelExportOnly() {
        activeTask?.cancel()
        activeTask = nil
        activeExportRunID = nil
        if let url = activeOutputURL {
            Self.removeFileIfExists(at: url)
            activeOutputURL = nil
        }
    }

    private func executeExport(
        runID: UUID,
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        settings: ExportSettings,
        outputURL: URL,
        allCompositions: [Composition],
        lutTextures: [String: SendableTextureBox],
        lutDomains: [String: LUTDomain],
        continuation: AsyncStream<ExportProgress>.Continuation
    ) async {
        do {
            try await runExportPipeline(
                composition: composition,
                assetsByID: assetsByID,
                assetURLs: assetURLs,
                settings: settings,
                outputURL: outputURL,
                allCompositions: allCompositions,
                lutTextures: lutTextures,
                lutDomains: lutDomains,
                continuation: continuation
            )
            if activeExportRunID == runID && activeOutputURL == outputURL {
                activeOutputURL = nil
            }
        } catch is CancellationError {
            recordFailure(.cancelled, runID: runID, cleanupURL: outputURL)
        } catch let error as ExportError {
            recordFailure(error, runID: runID, cleanupURL: outputURL)
        } catch {
            recordFailure(.finishWritingFailed(error.localizedDescription), runID: runID, cleanupURL: outputURL)
        }
        clearActiveTask(runID: runID)
        continuation.finish()
    }

    private func runExportPipeline(
        composition: Composition,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        settings: ExportSettings,
        outputURL: URL,
        allCompositions: [Composition],
        lutTextures: [String: SendableTextureBox],
        lutDomains: [String: LUTDomain],
        continuation: AsyncStream<ExportProgress>.Continuation
    ) async throws {
        // Keep the export model fixed across all frames, including nested compositions.
        let policy = await interpolator.modelPolicy()
        let composition = policy.exportSnapshot(composition)
        let allCompositions = allCompositions.map { policy.exportSnapshot($0) }
        let width = max(2, (settings.width / 2) * 2)
        let height = max(2, (settings.height / 2) * 2)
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

        let fileType: AVFileType = .mp4
        let hdr = settings.colorSpace == .hdrHLG
        let effectiveCodec: VideoCodecPreset = hdr ? .hevc : settings.codec.normalizedForMP4
        let hdrScratch = hdr ? try HDRFrames.allocate(width, height) : nil
        let effectiveBitrateKbps = settings.effectiveVideoBitrateKbps

        let writer = try Self.makeWriter(outputURL: outputURL, fileType: fileType)
        let videoSettings = Self.makeVideoSettings(
            width: width,
            height: height,
            fps: fps,
            codec: effectiveCodec,
            bitrateKbps: effectiveBitrateKbps,
            colorSpace: settings.colorSpace
        )

        let (videoInput, adaptor) = try Self.attachVideoInput(
            to: writer,
            videoSettings: videoSettings,
            width: width,
            height: height
        )

        let mixedAudio = try await mixCompositionAudio(
            composition: composition, allCompositions: allCompositions,
            assetURLs: assetURLs,
            durationSeconds: durationSeconds
        )
        let audioInput: AVAssetWriterInput?
        let audioFormatDesc: CMAudioFormatDescription?
        if mixedAudio != nil {
            let attached = try Self.attachAudioInput(
                to: writer,
                bitratePreset: settings.audioBitrate
            )
            audioInput = attached.input
            audioFormatDesc = attached.formatDescription
        } else {
            audioInput = nil
            audioFormatDesc = nil
        }

        guard writer.startWriting() else {
            let reason = writer.error?.localizedDescription ?? "startWriting() 失敗"
            throw ExportError.writerCreationFailed(reason)
        }
        writer.startSession(atSourceTime: .zero)

        let resolvedLUTs = await resolveLUTEntries(
            composition: composition,
            allCompositions: allCompositions,
            assetURLs: assetURLs,
            existingTextures: lutTextures,
            existingDomains: lutDomains
        )

        let startWallTime = CFAbsoluteTimeGetCurrent()
        var frameIndex = 0
        var audioCursorFrame = 0
        var phase = "讀取素材"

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

                var sourceTextures: [UUID: SendableTextureBox] = [:]
                var retainedInputTextures: [CVMetalTexture] = []
                var visitedComps = Set<UUID>()

                phase = "讀取素材"
                try await collectActiveTextures(
                    for: composition,
                    allCompositions: allCompositions,
                    at: rationalTime,
                    assetsByID: assetsByID,
                    assetURLs: assetURLs,
                    depth: 0,
                    visited: &visitedComps,
                    textures: &sourceTextures,
                    retainedCVTextures: &retainedInputTextures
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

                phase = "渲染畫面"
                let pixelBuffer = try Self.dequeuePixelBuffer(from: adaptor)
                let (outputCVTexture, destinationTexture) = try makeOutputMetalTexture(
                    from: hdrScratch ?? pixelBuffer,
                    width: width,
                    height: height
                )

                // 保留所有輸入與輸出 CVMetalTexture 強參考至 GPU 完成渲染並寫入編碼器為止。
                try await renderActor.render(
                    snapshot: snapshot,
                    sourceTextures: sourceTextures,
                    isResetRequired: frameIndex == 0,
                    destination: SendableTextureBox(destinationTexture),
                    colorSpace: settings.colorSpace,
                    allCompositions: allCompositions,
                    lutTextures: resolvedLUTs.textures,
                    lutDomains: resolvedLUTs.domains
                )
                withExtendedLifetime(retainedInputTextures) {}

                if let hdrScratch { HDRFrames.writeHLG(hdrScratch, to: pixelBuffer) }
                phase = "寫入影像"
                try await waitUntilReady(
                    videoInput: videoInput,
                    writer: writer,
                    audioInput: audioInput,
                    mixedAudio: mixedAudio,
                    audioFormatDescription: audioFormatDesc,
                    audioCursorFrame: &audioCursorFrame
                )

                // RenderActor 已收到 Metal 完成回呼，現在可將影格交給編碼器。
                let appended = withExtendedLifetime(outputCVTexture) {
                    adaptor.append(pixelBuffer, withPresentationTime: pts)
                }
                guard appended else {
                    let message = writer.error?.localizedDescription ?? "append() 回傳 false"
                    throw ExportError.appendFrameFailed(message)
                }

                phase = "寫入音訊"
                // 交錯寫入音訊取樣緩衝區，保持 AVAssetWriter 影音時間軸同步。
                if let audioInput, let mixedAudio, let audioFormatDesc {
                    let targetAudioFrame = Int(((Double(frameIndex + 1) / fps) * Double(Self.exportAudioSampleRate)).rounded())
                    try Self.pumpAudioChunks(
                        audioInput: audioInput,
                        writer: writer,
                        samples: mixedAudio,
                        formatDescription: audioFormatDesc,
                        cursorFrame: &audioCursorFrame,
                        upToFrame: targetAudioFrame
                    )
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

            if let audioInput, let mixedAudio, let audioFormatDesc {
                try await drainAudioChunks(
                    audioInput: audioInput,
                    writer: writer,
                    samples: mixedAudio,
                    formatDescription: audioFormatDesc,
                    cursorFrame: &audioCursorFrame
                )
            }

            await writer.finishWriting()

            if writer.status == .cancelled {
                throw ExportError.cancelled
            }
            if writer.status != .completed {
                let message = writer.error?.localizedDescription ?? "未知封裝錯誤"
                throw ExportError.finishWritingFailed(message)
            }

            CVMetalTextureCacheFlush(textureCache, 0)
        } catch {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            CVMetalTextureCacheFlush(textureCache, 0)
            if Task.isCancelled || error is CancellationError { throw ExportError.cancelled }
            if let exportError = error as? ExportError, case .cancelled = exportError { throw exportError }
            if frameIndex < totalFrames {
                throw ExportError.frameProcessingFailed(frame: frameIndex + 1, total: totalFrames,
                                                        phase: phase, reason: error.localizedDescription)
            }
            throw error
        }
    }

    // MARK: - 核心預烘焙流程

    private func executePrebake(
        runID: UUID,
        layer: Layer,
        assetURL: URL,
        outputFPS: Double,
        outputSize: (width: Int, height: Int),
        continuation: AsyncStream<ExportProgress>.Continuation
    ) async {
        guard case let .video(assetID, sourceDuration) = layer.payload else {
            if activeBakeRunIDs[layer.id] == runID {
                lastError = .invalidConfiguration("僅影片圖層支援預烘焙。")
            }
            clearActiveBake(for: layer.id, runID: runID)
            continuation.finish()
            return
        }

        let policy = await interpolator.modelPolicy()
        let layer = policy.resolved(layer, for: .preview)
        let cacheKey = TimeRemapResolver.cacheKey(for: layer, assetID: assetID)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("motionfx-bake-\(cacheKey.prefix(16))-\(UUID().uuidString).mov")
        if activeBakeRunIDs[layer.id] == runID {
            activeBakeURLs[layer.id] = tempURL
        }

        do {
            try await runPrebakePipeline(
                layer: layer,
                assetID: assetID,
                sourceDuration: sourceDuration,
                assetURL: assetURL,
                outputFPS: outputFPS,
                outputSize: outputSize,
                cacheKey: cacheKey,
                tempURL: tempURL,
                continuation: continuation
            )
            if activeBakeRunIDs[layer.id] == runID {
                bakedCacheKeys[layer.id] = cacheKey
            }
        } catch is CancellationError {
            recordBakeFailure(.cancelled, layerID: layer.id, runID: runID, cleanupURL: tempURL)
        } catch let error as ExportError {
            recordBakeFailure(error, layerID: layer.id, runID: runID, cleanupURL: tempURL)
        } catch {
            recordBakeFailure(
                .finishWritingFailed(error.localizedDescription),
                layerID: layer.id,
                runID: runID,
                cleanupURL: tempURL
            )
        }

        Self.removeFileIfExists(at: tempURL)
        clearActiveBake(for: layer.id, runID: runID)
        continuation.finish()
    }

    private func runPrebakePipeline(
        layer: Layer,
        assetID: UUID,
        sourceDuration: RationalTime,
        assetURL: URL,
        outputFPS: Double,
        outputSize: (width: Int, height: Int),
        cacheKey: String,
        tempURL: URL,
        continuation: AsyncStream<ExportProgress>.Continuation
    ) async throws {
        let meta = try await mediaDecoder.videoMetadata(assetID: assetID, url: assetURL)
        let hdr = await mediaDecoder.isHDR(assetID)
        let resolvedWidth = outputSize.width > 0 ? outputSize.width : meta.width
        let resolvedHeight = outputSize.height > 0 ? outputSize.height : meta.height
        let width = max(2, (resolvedWidth / 2) * 2)
        let height = max(2, (resolvedHeight / 2) * 2)
        let fps = outputFPS.isFinite && outputFPS > 0 ? outputFPS : meta.fps
        let resolvedSourceDuration = sourceDuration.seconds > 0 ? sourceDuration.seconds : meta.durationSeconds
        let clipDurationSeconds: Double = {
            if layer.outPoint > layer.inPoint {
                return max(1.0 / fps, (layer.outPoint - layer.inPoint).seconds)
            }
            return max(1.0 / fps, resolvedSourceDuration)
        }()

        let totalFrames = max(1, Int((clipDurationSeconds * fps).rounded()))
        let fpsTimescale = max(1, Int32((fps * 1000.0).rounded()))

        Self.removeFileIfExists(at: tempURL)
        let writer = try Self.makeWriter(outputURL: tempURL, fileType: .mov)
        let pixelRatio = Double(width * height) / (1920.0 * 1080.0)
        let bitrateKbps = max(8_000, min(60_000, Int((pixelRatio * 20_000.0).rounded())))
        let videoSettings = Self.makeVideoSettings(
            width: width,
            height: height,
            fps: fps,
            codec: .hevc,
            bitrateKbps: bitrateKbps,
            colorSpace: hdr ? .hdrHLG : .rec709
        )

        let (videoInput, adaptor) = try Self.attachVideoInput(
            to: writer,
            videoSettings: videoSettings,
            width: width,
            height: height
        )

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

                let throttleInfo = Self.thermalThrottleParameters()
                if throttleInfo.delayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: throttleInfo.delayNanoseconds)
                    if Task.isCancelled {
                        throw ExportError.cancelled
                    }
                }

                let bakedSeconds = Double(frameIndex) / fps
                let compTime = layer.inPoint + RationalTime.fromSeconds(
                    bakedSeconds,
                    timescale: RationalTime.defaultTimescale
                )
                let pts = CMTime(value: Int64(frameIndex) * 1000, timescale: fpsTimescale)

                let sample = TimeRemapResolver.sampleRequest(
                    for: layer,
                    at: compTime,
                    sourceFPS: meta.fps,
                    sourceDuration: resolvedSourceDuration
                )

                let frameBox = try await resolveInterpolatedPixelBuffer(
                    layer: layer,
                    assetID: assetID,
                    url: assetURL,
                    sample: sample,
                    sourceFPS: meta.fps, use: .preview
                )

                let destBuffer = try Self.dequeuePixelBuffer(from: adaptor)
                if hdr {
                    HDRFrames.writeHLG(frameBox.pixelBuffer, to: destBuffer)
                } else {
                    try Self.copyOrResizePixelBuffer(from: frameBox.pixelBuffer, to: destBuffer)
                }

                try await waitUntilReady(videoInput: videoInput, writer: writer)
                guard adaptor.append(destBuffer, withPresentationTime: pts) else {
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
                let message = writer.error?.localizedDescription ?? "未知預烘焙封裝錯誤"
                throw ExportError.finishWritingFailed(message)
            }

            _ = try await bakeCache.registerCache(key: cacheKey, fileURL: tempURL)
        } catch {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw error
        }
    }

    // MARK: - 圖層紋理收集與時間重映射／插補

    private func collectActiveTextures(
        for composition: Composition,
        allCompositions: [Composition],
        at compositionTime: RationalTime,
        assetsByID: [UUID: AssetReference],
        assetURLs: [UUID: URL],
        depth: Int,
        visited: inout Set<UUID>,
        textures: inout [UUID: SendableTextureBox],
        retainedCVTextures: inout [CVMetalTexture]
    ) async throws {
        guard depth <= 4, visited.insert(composition.id).inserted else {
            return
        }
        defer { visited.remove(composition.id) }

        let hasSolo = composition.layers.contains { $0.isSolo && $0.isEnabled }

        for layer in composition.layers {
            if Task.isCancelled {
                throw ExportError.cancelled
            }
            guard layer.isActive(at: compositionTime) else { continue }
            if hasSolo && !layer.isSolo { continue }
            guard textures[layer.id] == nil else { continue }

            switch layer.payload {
            case let .video(assetID, sourceDuration):
                guard let url = assetURLs[assetID] else { continue }
                let (box, cvRetention) = try await decodeVideoLayerTexture(
                    layer: layer,
                    assetID: assetID,
                    url: url,
                    compositionTime: compositionTime,
                    sourceDuration: sourceDuration,
                    assetFPS: assetsByID[assetID]?.fps,
                    compositionFPS: composition.fps
                )
                var source = box
                for (id, earlier) in LayerTextureGenerator.echoTimes(layer, at: compositionTime, fps: composition.fps) {
                    try Task.checkCancellation()
                    let (past, retention) = try await decodeVideoLayerTexture(
                        layer: layer, assetID: assetID, url: url, compositionTime: earlier,
                        sourceDuration: sourceDuration, assetFPS: assetsByID[assetID]?.fps, compositionFPS: composition.fps)
                    source.auxiliary[id, default: []].append(past)
                    if let retention { retainedCVTextures.append(retention) }
                }
                textures[layer.id] = source
                if let cvRetention {
                    retainedCVTextures.append(cvRetention)
                }

            case .solid, .shape, .text, .image:
                if let generator = textureGenerator,
                   let generated = try await generator.texture(
                       for: layer,
                       compositionWidth: composition.width,
                       compositionHeight: composition.height,
                       assetURLs: assetURLs,
                       at: compositionTime
                   ) {
                    textures[layer.id] = generated
                }

            case let .precomp(compositionID):
                if let subComp = allCompositions.first(where: { $0.id == compositionID }) {
                    let subTime = ClipTimeMap(layer, duration: subComp.duration.seconds).childTime(at: compositionTime)
                    try await collectActiveTextures(
                        for: subComp,
                        allCompositions: allCompositions,
                        at: subTime,
                        assetsByID: assetsByID,
                        assetURLs: assetURLs,
                        depth: depth + 1,
                        visited: &visited,
                        textures: &textures,
                        retainedCVTextures: &retainedCVTextures
                    )
                }

            case .audio, .null, .adjustment:
                continue
            }
        }
    }

    private func decodeVideoLayerTexture(
        layer: Layer,
        assetID: UUID,
        url: URL,
        compositionTime: RationalTime,
        sourceDuration: RationalTime,
        assetFPS: Double?,
        compositionFPS: Double
    ) async throws -> (SendableTextureBox, CVMetalTexture?) {
        let derivedKey = TimeRemapResolver.cacheKey(for: layer, assetID: assetID)
        if layer.frameInterpolation.mode != .rife, await bakeCache.cachedURL(for: derivedKey) != nil {
            let bakedTex = try await mediaDecoder.decodeTexture(
                for: layer,
                assetID: assetID,
                url: url,
                at: compositionTime,
                sourceDuration: sourceDuration,
                bakeCache: bakeCache
            )
            return (bakedTex, nil)
        }

        let meta = try? await mediaDecoder.videoMetadata(assetID: assetID, url: url)
        let sourceFPS: Double = {
            if let fps = assetFPS, fps.isFinite && fps > 0 { return fps }
            if let fps = meta?.fps, fps.isFinite && fps > 0 { return fps }
            return compositionFPS.isFinite && compositionFPS > 0 ? compositionFPS : 30.0
        }()
        let resolvedDuration = sourceDuration.seconds > 0
            ? sourceDuration.seconds
            : (meta?.durationSeconds ?? 0.0)

        let sample = TimeRemapResolver.sampleRequest(
            for: layer,
            at: compositionTime,
            sourceFPS: sourceFPS,
            sourceDuration: resolvedDuration
        )

        let needsInterpolation =
            layer.frameInterpolation.mode != .nearest
            && sample.sourceFrameIndex0 != sample.sourceFrameIndex1
            && sample.fractionT > 1e-4
            && sample.fractionT < (1.0 - 1e-4)

        if !needsInterpolation {
            let targetTime = RationalTime.fromSeconds(sample.nearestSourceTime(fps: sourceFPS))
            let tex = try await mediaDecoder.decodeTexture(assetID: assetID, url: url, at: targetTime)
            return (tex, nil)
        }

        let interpolatedBox = try await resolveInterpolatedPixelBuffer(
            layer: layer,
            assetID: assetID,
            url: url,
            sample: sample,
            sourceFPS: sourceFPS
        )
        let (cvTexture, metalTexture) = try makeInputMetalTexture(from: interpolatedBox.pixelBuffer)
        return (SendableTextureBox(metalTexture), cvTexture)
    }

    private func resolveInterpolatedPixelBuffer(
        layer: Layer,
        assetID: UUID,
        url: URL,
        sample: FrameSampleRequest,
        sourceFPS: Double,
        use: RIFEUse = .export
    ) async throws -> SendablePixelBufferBox {
        let safeFPS = max(1e-3, sourceFPS)
        let t0 = RationalTime.fromSeconds(Double(sample.sourceFrameIndex0) / safeFPS, timescale: RationalTime.defaultTimescale)
        let t1 = RationalTime.fromSeconds(Double(sample.sourceFrameIndex1) / safeFPS, timescale: RationalTime.defaultTimescale)

        let needsInterpolation =
            layer.frameInterpolation.mode != .nearest
            && sample.sourceFrameIndex0 != sample.sourceFrameIndex1
            && sample.fractionT > 1e-4
            && sample.fractionT < (1.0 - 1e-4)

        if !needsInterpolation {
            let pickSecond = sample.sourceFrameIndex0 != sample.sourceFrameIndex1 && sample.fractionT >= 0.5
            return try await mediaDecoder.decodePixelBuffer(
                assetID: assetID,
                url: url,
                at: pickSecond ? t1 : t0
            )
        }

        let box0 = try await mediaDecoder.decodePixelBuffer(assetID: assetID, url: url, at: t0)
        let box1 = try await mediaDecoder.decodePixelBuffer(assetID: assetID, url: url, at: t1)
        let result = try await interpolator.interpolate(
            frame0: box0.pixelBuffer,
            frame1: box1.pixelBuffer,
            fractionT: Double(sample.fractionT),
            config: layer.frameInterpolation, use: use
        )
        return SendablePixelBufferBox(result.pixelBuffer)
    }

    private func resolveLUTEntries(
        composition: Composition,
        allCompositions: [Composition],
        assetURLs: [UUID: URL],
        existingTextures: [String: SendableTextureBox],
        existingDomains: [String: LUTDomain]
    ) async -> (textures: [String: SendableTextureBox], domains: [String: LUTDomain]) {
        guard let generator = textureGenerator else {
            return (textures: existingTextures, domains: existingDomains)
        }
        var resolvedTextures = existingTextures
        var resolvedDomains = existingDomains
        var candidates: [String] = []
        let all = [composition] + allCompositions

        for comp in all {
            for layer in comp.layers {
                for fx in layer.effects where fx.isEnabled && fx.effectID == "color.lut" {
                    guard let prop = fx.parameters["lutAssetID"] else { continue }
                    if case let .resourceRef(rawID) = prop.staticValue, !rawID.isEmpty {
                        candidates.append(rawID)
                    }
                    for kf in prop.keyframes {
                        if case let .resourceRef(rawID) = kf.value, !rawID.isEmpty {
                            candidates.append(rawID)
                        }
                    }
                }
            }
        }

        for rawID in candidates {
            guard resolvedTextures[rawID] == nil else { continue }
            guard let uuid = UUID(uuidString: rawID),
                  resolvedTextures[uuid.uuidString] == nil,
                  let url = assetURLs[uuid] else {
                continue
            }
            if let entry = try? await generator.lut3DEntry(assetID: uuid, url: url) {
                resolvedTextures[uuid.uuidString] = entry.texture
                resolvedDomains[uuid.uuidString] = entry.domain
            }
        }
        return (textures: resolvedTextures, domains: resolvedDomains)
    }

    // MARK: - AVAssetWriter 與 CVPixelBuffer 輔助方法

    private func makeOutputMetalTexture(
        from pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int
    ) throws -> (CVMetalTexture, any MTLTexture) {
        var cvTextureRef: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            HDRFrames.isLinear(pixelBuffer) ? .rgba16Float : .bgra8Unorm,
            width,
            height,
            0,
            &cvTextureRef
        )
        guard status == kCVReturnSuccess,
              let cvTexture = cvTextureRef,
              let metalTexture = CVMetalTextureGetTexture(cvTexture) else {
            throw ExportError.textureConversionFailed
        }
        return (cvTexture, metalTexture)
    }

    private func makeInputMetalTexture(
        from pixelBuffer: CVPixelBuffer
    ) throws -> (CVMetalTexture, any MTLTexture) {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else {
            throw ExportError.textureConversionFailed
        }
        let format: MTLPixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_64RGBAHalf
            ? .rgba16Float
            : .bgra8Unorm_srgb
        var cvTextureRef: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            format,
            width,
            height,
            0,
            &cvTextureRef
        )
        guard status == kCVReturnSuccess,
              let cvTexture = cvTextureRef,
              let metalTexture = CVMetalTextureGetTexture(cvTexture) else {
            throw ExportError.textureConversionFailed
        }
        return (cvTexture, metalTexture)
    }

    private func waitUntilReady(
        videoInput: AVAssetWriterInput,
        writer: AVAssetWriter,
        audioInput: AVAssetWriterInput? = nil,
        mixedAudio: [Int16]? = nil,
        audioFormatDescription: CMAudioFormatDescription? = nil,
        audioCursorFrame: inout Int
    ) async throws {
        var lastProgress = ContinuousClock.now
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
            if let audioInput, let mixedAudio, let audioFormatDescription {
                let before = audioCursorFrame
                let totalFrames = mixedAudio.count / Self.exportAudioChannels
                try Self.pumpAudioChunks(
                    audioInput: audioInput,
                    writer: writer,
                    samples: mixedAudio,
                    formatDescription: audioFormatDescription,
                    cursorFrame: &audioCursorFrame,
                    upToFrame: totalFrames
                )
                if audioCursorFrame > before { lastProgress = .now }
            }
            if lastProgress.duration(to: .now) > .seconds(60) {
                throw ExportError.appendFrameFailed("等待視訊編碼器超過 60 秒，影音寫入均無進度。")
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func waitUntilReady(videoInput: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        var unusedCursor = 0
        try await waitUntilReady(
            videoInput: videoInput,
            writer: writer,
            audioInput: nil,
            mixedAudio: nil,
            audioFormatDescription: nil,
            audioCursorFrame: &unusedCursor
        )
    }

    private func recordFailure(_ error: ExportError, runID: UUID, cleanupURL: URL) {
        Self.removeFileIfExists(at: cleanupURL)
        guard activeExportRunID == runID else { return }
        lastError = error
        if activeOutputURL == cleanupURL {
            activeOutputURL = nil
        }
    }

    private func recordBakeFailure(_ error: ExportError, layerID: UUID, runID: UUID, cleanupURL: URL) {
        Self.removeFileIfExists(at: cleanupURL)
        guard activeBakeRunIDs[layerID] == runID else { return }
        lastError = error
        bakedCacheKeys.removeValue(forKey: layerID)
        if activeBakeURLs[layerID] == cleanupURL {
            activeBakeURLs.removeValue(forKey: layerID)
        }
    }

    private func clearActiveTask(runID: UUID) {
        guard activeExportRunID == runID else { return }
        activeTask = nil
        activeExportRunID = nil
    }

    private func clearActiveBake(for layerID: UUID, runID: UUID) {
        guard activeBakeRunIDs[layerID] == runID else { return }
        activeBakeTasks.removeValue(forKey: layerID)
        activeBakeRunIDs.removeValue(forKey: layerID)
        activeBakeURLs.removeValue(forKey: layerID)
    }

    private static func makeWriter(outputURL: URL, fileType: AVFileType) throws -> AVAssetWriter {
        do {
            return try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        } catch {
            throw ExportError.writerCreationFailed(error.localizedDescription)
        }
    }

    private static func attachVideoInput(
        to writer: AVAssetWriter,
        videoSettings: [String: Any],
        width: Int,
        height: Int
    ) throws -> (AVAssetWriterInput, AVAssetWriterInputPixelBufferAdaptor) {
        let colors = videoSettings[AVVideoColorPropertiesKey] as? [String: String]
        let hdr = colors?[AVVideoTransferFunctionKey] == AVVideoTransferFunction_ITU_R_2100_HLG
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw ExportError.invalidConfiguration("此裝置不支援所選影片格式或尺寸。")
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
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
        return (videoInput, adaptor)
    }

    private static func dequeuePixelBuffer(
        from adaptor: AVAssetWriterInputPixelBufferAdaptor
    ) throws -> CVPixelBuffer {
        guard let pool = adaptor.pixelBufferPool else {
            throw ExportError.pixelBufferPoolUnavailable
        }
        var pixelBufferRef: CVPixelBuffer?
        let poolStatus = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBufferRef)
        guard poolStatus == kCVReturnSuccess, let pixelBuffer = pixelBufferRef else {
            throw ExportError.appendFrameFailed("配置輸出 CVPixelBuffer 失敗（status: \(poolStatus)）。")
        }
        return pixelBuffer
    }

    private static func copyOrResizePixelBuffer(from source: CVPixelBuffer, to destination: CVPixelBuffer) throws {
        let srcFormat = CVPixelBufferGetPixelFormatType(source)
        let dstFormat = CVPixelBufferGetPixelFormatType(destination)
        guard dstFormat == kCVPixelFormatType_32BGRA else {
            throw ExportError.appendFrameFailed("預烘焙目標緩衝區格式必須為 32BGRA。")
        }
        guard srcFormat == kCVPixelFormatType_32BGRA
            || srcFormat == kCVPixelFormatType_32RGBA
            || srcFormat == kCVPixelFormatType_32ARGB else {
            throw ExportError.appendFrameFailed("不支援的來源像素格式：\(srcFormat)")
        }

        let srcW = CVPixelBufferGetWidth(source)
        let srcH = CVPixelBufferGetHeight(source)
        let dstW = CVPixelBufferGetWidth(destination)
        let dstH = CVPixelBufferGetHeight(destination)
        guard srcW > 0, srcH > 0, dstW > 0, dstH > 0 else {
            throw ExportError.appendFrameFailed("無效的影格尺寸。")
        }

        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }

        guard let srcBase = CVPixelBufferGetBaseAddress(source),
              let dstBase = CVPixelBufferGetBaseAddress(destination) else {
            throw ExportError.appendFrameFailed("無法鎖定 CVPixelBuffer 記憶體位址。")
        }

        let srcStride = CVPixelBufferGetBytesPerRow(source)
        let dstStride = CVPixelBufferGetBytesPerRow(destination)

        // 相同格式與尺寸時採快速逐列 memcpy。
        if srcFormat == dstFormat && srcW == dstW && srcH == dstH {
            let rowBytes = min(dstW * 4, min(srcStride, dstStride))
            for y in 0..<dstH {
                let srcRow = srcBase.advanced(by: y * srcStride)
                let dstRow = dstBase.advanced(by: y * dstStride)
                dstRow.copyMemory(from: srcRow, byteCount: rowBytes)
            }
            return
        }

        if srcFormat == dstFormat {
            var input = vImage_Buffer(data: srcBase, height: vImagePixelCount(srcH), width: vImagePixelCount(srcW), rowBytes: srcStride)
            var output = vImage_Buffer(data: dstBase, height: vImagePixelCount(dstH), width: vImagePixelCount(dstW), rowBytes: dstStride)
            if vImageScale_ARGB8888(&input, &output, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError { return }
        }
        // 不同尺寸或通道排列時執行雙線性縮放並轉換為 32BGRA。
        let scaleX = Double(max(1, srcW - 1)) / Double(max(1, dstW - 1))
        let scaleY = Double(max(1, srcH - 1)) / Double(max(1, dstH - 1))

        for ty in 0..<dstH {
            let fy = Double(ty) * scaleY
            let y0 = Int(fy.rounded(.down))
            let y1 = min(srcH - 1, y0 + 1)
            let wy = Float(fy - Double(y0))
            let row0 = srcBase.advanced(by: y0 * srcStride).assumingMemoryBound(to: UInt8.self)
            let row1 = srcBase.advanced(by: y1 * srcStride).assumingMemoryBound(to: UInt8.self)
            let dstRow = dstBase.advanced(by: ty * dstStride).assumingMemoryBound(to: UInt8.self)

            for tx in 0..<dstW {
                let fx = Double(tx) * scaleX
                let x0 = Int(fx.rounded(.down))
                let x1 = min(srcW - 1, x0 + 1)
                let wx = Float(fx - Double(x0))

                let p00 = readBGRA(row: row0, x: x0, format: srcFormat)
                let p10 = readBGRA(row: row0, x: x1, format: srcFormat)
                let p01 = readBGRA(row: row1, x: x0, format: srcFormat)
                let p11 = readBGRA(row: row1, x: x1, format: srcFormat)

                let top = p00 + (p10 - p00) * wx
                let bottom = p01 + (p11 - p01) * wx
                let blended = top + (bottom - top) * wy

                let dstIdx = tx * 4
                dstRow[dstIdx + 0] = UInt8(min(max(blended.x.rounded(), 0.0), 255.0))
                dstRow[dstIdx + 1] = UInt8(min(max(blended.y.rounded(), 0.0), 255.0))
                dstRow[dstIdx + 2] = UInt8(min(max(blended.z.rounded(), 0.0), 255.0))
                dstRow[dstIdx + 3] = UInt8(min(max(blended.w.rounded(), 0.0), 255.0))
            }
        }
    }

    private static func readBGRA(row: UnsafeMutablePointer<UInt8>, x: Int, format: OSType) -> SIMD4<Float> {
        let idx = x * 4
        switch format {
        case kCVPixelFormatType_32RGBA:
            return SIMD4(Float(row[idx + 2]), Float(row[idx + 1]), Float(row[idx + 0]), Float(row[idx + 3]))
        case kCVPixelFormatType_32ARGB:
            return SIMD4(Float(row[idx + 3]), Float(row[idx + 2]), Float(row[idx + 1]), Float(row[idx + 0]))
        default:
            return SIMD4(Float(row[idx + 0]), Float(row[idx + 1]), Float(row[idx + 2]), Float(row[idx + 3]))
        }
    }

    // MARK: - 音訊離線混音與 AAC 編碼

    private static let exportAudioSampleRate: Int = 48_000
    private static let exportAudioChannels: Int = 2
    private static let exportAudioChunkFrames: Int = 2_048

    private static func attachAudioInput(
        to writer: AVAssetWriter,
        bitratePreset: AudioBitratePreset
    ) throws -> (input: AVAssetWriterInput, formatDescription: CMAudioFormatDescription) {
        let audioOutputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Double(exportAudioSampleRate),
            AVNumberOfChannelsKey: exportAudioChannels,
            AVEncoderBitRateKey: bitratePreset.bitsPerSecond
        ]

        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(exportAudioSampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(exportAudioChannels * MemoryLayout<Int16>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(exportAudioChannels * MemoryLayout<Int16>.size),
            mChannelsPerFrame: UInt32(exportAudioChannels),
            mBitsPerChannel: 16,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard status == noErr, let formatDesc else {
            throw ExportError.invalidConfiguration("無法建立音訊格式描述（status: \(status)）。")
        }

        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: audioOutputSettings,
            sourceFormatHint: formatDesc
        )
        audioInput.expectsMediaDataInRealTime = false

        guard writer.canAdd(audioInput) else {
            throw ExportError.invalidConfiguration("AVAssetWriter 不接受指定的 AAC 音訊編碼設定。")
        }
        writer.add(audioInput)
        return (input: audioInput, formatDescription: formatDesc)
    }

    /// 離線混音合成中所有啟用中的音訊與含音軌影片圖層（支援音量 dB、裁切區間與倒放）。
    private func mixCompositionAudio(
        composition: Composition, allCompositions: [Composition],
        assetURLs: [UUID: URL],
        durationSeconds: Double
    ) async throws -> [Int16]? {
        let totalFrames = Int((max(0.0, durationSeconds) * Double(Self.exportAudioSampleRate)).rounded())
        guard totalFrames > 0 else { return nil }

        let audioBearingLayers = AudioLayerPath.collect(composition, in: allCompositions)
        guard !audioBearingLayers.isEmpty else { return nil }

        var pcmCache: [UUID: [Float]] = [:]
        var mixBuffer = [Float](repeating: 0.0, count: totalFrames * Self.exportAudioChannels)
        var didMixAny = false

        for item in audioBearingLayers {
            if Task.isCancelled {
                throw ExportError.cancelled
            }
            guard let url = assetURLs[item.assetID],
                  FileManager.default.fileExists(atPath: url.path) else {
                continue
            }

            let sourcePCM: [Float]
            if let cached = pcmCache[item.assetID] {
                sourcePCM = cached
            } else if let decoded = try await Self.decodeAssetAudioPCM(at: url) {
                pcmCache[item.assetID] = decoded
                sourcePCM = decoded
            } else {
                pcmCache[item.assetID] = []
                continue
            }

            let srcFrames = sourcePCM.count / Self.exportAudioChannels
            guard srcFrames > 0 else { continue }

            let layer = item.layer
            let gain = Float(pow(10.0, item.volumeDB / 20.0))
            let sr = Double(Self.exportAudioSampleRate)
            let rootStart = item.parents.first?.start ?? layer.inPoint.seconds
            let rootEnd = item.parents.first?.end ?? layer.outPoint.seconds
            let startFrame = max(0, Int(ceil(rootStart * sr)))
            let endFrame = min(totalFrames, Int(ceil(rootEnd * sr)))
            guard endFrame > startFrame else { continue }

            // Reuse the same Simpson lookup tables across the entire 48 kHz stream.
            let map = ClipTimeMap(layer, duration: Double(srcFrames - 1) / sr)
            let first = max(0, Int(ceil(map.head * sr - 1e-7)))
            let last = min(srcFrames - 1, Int(floor(map.tail * sr + 1e-7)))
            guard first <= last else { continue }
            didMixAny = true
            for outFrame in startFrame..<endFrame {
                if outFrame % 8192 == 0 && Task.isCancelled { throw ExportError.cancelled }
                guard let t = item.localTime(at: Double(outFrame) / sr) else { continue }
                let exactSrcFrame = (map.source(at: t) * sr).clamped(to: Double(first)...Double(last))
                let f0 = Int(floor(exactSrcFrame))
                let f1 = min(last, f0 + 1)
                let frac = Float(exactSrcFrame - Double(f0))

                let s0 = f0 * Self.exportAudioChannels
                let s1 = f1 * Self.exportAudioChannels
                let d = outFrame * Self.exportAudioChannels

                let left = sourcePCM[s0] + (sourcePCM[s1] - sourcePCM[s0]) * frac
                let right = sourcePCM[s0 + 1] + (sourcePCM[s1 + 1] - sourcePCM[s0 + 1]) * frac
                mixBuffer[d] += left * gain
                mixBuffer[d + 1] += right * gain
            }
        }

        guard didMixAny else { return nil }

        var int16Buffer = [Int16](repeating: 0, count: mixBuffer.count)
        let scale = Float(Int16.max)
        for i in mixBuffer.indices {
            let clamped = max(-1.0, min(1.0, mixBuffer[i]))
            int16Buffer[i] = Int16((clamped * scale).rounded())
        }
        return int16Buffer
    }

    private static func decodeAssetAudioPCM(at url: URL) async throws -> [Float]? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { return nil }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            return nil
        }

        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: exportAudioChannels,
            AVSampleRateKey: Double(exportAudioSampleRate)
        ]

        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcmSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var samples: [Float] = []
        while let sampleBuffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw ExportError.cancelled
            }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            guard length > 0 else { continue }
            let floatCount = length / MemoryLayout<Float>.size
            guard floatCount > 0 else { continue }

            var chunk = [Float](repeating: 0.0, count: floatCount)
            let copyStatus = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                guard let ptr = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(
                    blockBuffer,
                    atOffset: 0,
                    dataLength: floatCount * MemoryLayout<Float>.size,
                    destination: ptr
                )
            }
            if copyStatus == kCMBlockBufferNoErr {
                samples.append(contentsOf: chunk)
            }
        }

        return samples.isEmpty ? nil : samples
    }

    private static func pumpAudioChunks(
        audioInput: AVAssetWriterInput,
        writer: AVAssetWriter,
        samples: [Int16],
        formatDescription: CMAudioFormatDescription,
        cursorFrame: inout Int,
        upToFrame: Int
    ) throws {
        let totalFrames = samples.count / exportAudioChannels
        // The video input may be waiting for the audio track to signal EOF.
        // Closing it here releases that backpressure even before the last video
        // frame. Later pump calls must not append or mark it a second time.
        guard cursorFrame < totalFrames else { return }
        let limitFrame = min(totalFrames, max(cursorFrame, upToFrame))
        while cursorFrame < limitFrame && audioInput.isReadyForMoreMediaData {
            let chunkFrames = min(exportAudioChunkFrames, limitFrame - cursorFrame)
            let buffer = try makePCMAudioSampleBuffer(
                samples: samples,
                startFrame: cursorFrame,
                frameCount: chunkFrames,
                formatDescription: formatDescription
            )
            guard audioInput.append(buffer) else {
                let message = writer.error?.localizedDescription ?? "音訊 append() 回傳 false"
                throw ExportError.appendFrameFailed(message)
            }
            cursorFrame += chunkFrames
        }
        if cursorFrame == totalFrames { audioInput.markAsFinished() }
    }

    private func drainAudioChunks(
        audioInput: AVAssetWriterInput,
        writer: AVAssetWriter,
        samples: [Int16],
        formatDescription: CMAudioFormatDescription,
        cursorFrame: inout Int
    ) async throws {
        let totalFrames = samples.count / Self.exportAudioChannels
        var lastProgress = ContinuousClock.now
        while cursorFrame < totalFrames {
            if Task.isCancelled {
                throw ExportError.cancelled
            }
            if writer.status == .failed {
                let message = writer.error?.localizedDescription ?? "音訊編碼器發生錯誤"
                throw ExportError.appendFrameFailed(message)
            }
            if writer.status == .cancelled {
                throw ExportError.cancelled
            }
            let before = cursorFrame
            try Self.pumpAudioChunks(
                audioInput: audioInput,
                writer: writer,
                samples: samples,
                formatDescription: formatDescription,
                cursorFrame: &cursorFrame,
                upToFrame: totalFrames
            )
            if cursorFrame > before {
                lastProgress = .now
            } else {
                if lastProgress.duration(to: .now) > .seconds(60) {
                    throw ExportError.appendFrameFailed("等待音訊編碼器超過 60 秒，音訊寫入無進度。")
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        }
    }

    private static func makePCMAudioSampleBuffer(
        samples: [Int16],
        startFrame: Int,
        frameCount: Int,
        formatDescription: CMAudioFormatDescription
    ) throws -> CMSampleBuffer {
        let sampleOffset = startFrame * exportAudioChannels
        let sampleCount = frameCount * exportAudioChannels
        let byteCount = sampleCount * MemoryLayout<Int16>.size

        var blockBufferRef: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBufferRef
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer = blockBufferRef else {
            throw ExportError.appendFrameFailed("建立音訊 CMBlockBuffer 失敗（status: \(createStatus)）。")
        }

        let assureStatus = CMBlockBufferAssureBlockMemory(blockBuffer)
        guard assureStatus == kCMBlockBufferNoErr else {
            throw ExportError.appendFrameFailed("配置音訊緩衝區記憶體失敗（status: \(assureStatus)）。")
        }

        let replaceStatus = samples.withUnsafeBufferPointer { buf -> OSStatus in
            guard let base = buf.baseAddress else { return -1 }
            let srcPtr = base.advanced(by: sampleOffset)
            return CMBlockBufferReplaceDataBytes(
                with: srcPtr,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard replaceStatus == kCMBlockBufferNoErr else {
            throw ExportError.appendFrameFailed("寫入音訊 PCM 資料失敗（status: \(replaceStatus)）。")
        }

        let pts = CMTime(value: Int64(startFrame), timescale: CMTimeScale(exportAudioSampleRate))
        var sampleBufferRef: CMSampleBuffer?
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBufferRef
        )
        guard sbStatus == noErr, let sampleBuffer = sampleBufferRef else {
            throw ExportError.appendFrameFailed("建立音訊 CMSampleBuffer 失敗（status: \(sbStatus)）。")
        }
        return sampleBuffer
    }

    private static func makeVideoSettings(
        width: Int,
        height: Int,
        fps: Double,
        codec: VideoCodecPreset,
        bitrateKbps: Int,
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
        case .hdrHLG:
            colorProperties = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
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

        let clampedKbps = min(max(bitrateKbps, ExportSettings.minVideoBitrateKbps), ExportSettings.maxVideoBitrateKbps)
        let targetBitrate = clampedKbps * 1_000
        let keyFrameInterval = max(1, Int(fps.rounded()))

        switch codec.normalizedForMP4 {
        case .h264:
            settings[AVVideoCodecKey] = AVVideoCodecType.h264
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: keyFrameInterval,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        case .hevc, .proRes422:
            settings[AVVideoCodecKey] = AVVideoCodecType.hevc
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: keyFrameInterval
            ]
        }

        if colorSpace == .hdrHLG {
            var compression = settings[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
            compression[AVVideoProfileLevelKey] = "HEVC_Main10_AutoLevel"
            settings[AVVideoCompressionPropertiesKey] = compression
        }
        return settings
    }

    private static func thermalThrottleParameters() -> (isThrottled: Bool, delayNanoseconds: UInt64) {
        switch ProcessInfo.processInfo.thermalState {
        case .critical:
            return (true, 400_000_000)
        case .serious:
            return (true, 30_000_000)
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
