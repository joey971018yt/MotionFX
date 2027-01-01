import Foundation
import CurveMath
import EditorCore
import EffectRegistry

#if canImport(Metal)
@preconcurrency import Metal

/// Metal 4 FP16 合成渲染執行者（隔離 GPU 指令提交與紋理複用池）。
public actor RenderActor {
    private static let maxPrecompDepth = 4

    private let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let library: any MTLLibrary
    private let texturePool: TexturePool
    // Frame-local working set, excluding media, cached masks and drawable.
    private(set) var previewGPUSeconds = 0.0
    private(set) var lastWorkingTextureBytes = 0
    private let kernelRegistry: MetalEffectKernelRegistry
    private let fsr1Upscaler: FSR1Upscaler?
    #if canImport(MetalFX)
    private let metalFXSpatial: MetalFXSpatialUpscaler
    private let metalFXTemporal: MetalFXTemporalUpscaler
    #endif

    private struct CompositeParams {
        var invRow0: SIMD4<Float>
        var invRow1: SIMD4<Float>
        var invRow2: SIMD4<Float>
        var opacity: Float
        var blendMode: Int32
        var layerWidth: Int32
        var layerHeight: Int32
        var cropInsets: SIMD4<Float>
        var flipFlags: Int32
        var pad0: Int32 = 0
        var pad1: Int32 = 0
        var pad2: Int32 = 0
    }

    private struct AccumulateParams {
        var weight: Float
    }

    private struct OutputTransformParams {
        var colorSpace: Int32
        var enableToneMap: Int32
        var ditherAmount: Float
        var checker: Int32
    }

    private struct SplitCompareParams {
        var splitPosition: Float
        var lineWidthPx: Float
    }

    public init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
                 library suppliedLibrary: (any MTLLibrary)? = nil) {
        guard let device,
              let queue = device.makeCommandQueue(),
              let library = suppliedLibrary ?? device.makeDefaultLibrary() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.library = library
        self.texturePool = TexturePool(device: device)
        self.kernelRegistry = MetalEffectKernelRegistry(device: device, library: library)
        self.fsr1Upscaler = try? FSR1Upscaler(device: device, library: library)
        #if canImport(MetalFX)
        self.metalFXSpatial = MetalFXSpatialUpscaler(device: device)
        self.metalFXTemporal = MetalFXTemporalUpscaler(device: device)
        #endif
    }

    /// 依散熱狀態自動調整預覽比例，防止過熱降頻強制中止。
    public func effectivePreviewScale(requested: Double) -> Double {
        if texturePool.isUnderMemoryPressure() { return min(requested, 0.25) }
        let thermal = ProcessInfo.processInfo.thermalState
        switch thermal {
        case .critical: return min(requested, 0.25)
        case .serious: return min(requested, 0.5)
        default: return requested
        }
    }

    /// 執行完整 Render Graph（含遮罩、Pre-comp 遞迴與真實 Transform Motion Blur）並輸出至目標紋理。
    public func render(
        snapshot: CompositionSnapshot,
        sourceTextures: [UUID: SendableTextureBox],
        motionVectors: SendableTextureBox? = nil,
        isResetRequired: Bool = false,
        destination: SendableTextureBox,
        colorSpace: ColorSpacePreset = .rec709,
        allCompositions: [Composition] = [],
        lutTextures: [String: SendableTextureBox] = [:],
        lutDomains: [String: LUTDomain] = [:],
        showTransparency: Bool = false,
        playing: Bool = false,
        sample: CanvasSampleRequest? = nil
    ) async throws {
        let destTex = destination.texture
        let mvTex = motionVectors?.texture

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { throw UpscalerError.pipelineUnavailable("Metal command queue") }
        commandBuffer.label = snapshot.isExporting ? "MotionFX Export Frame" : "MotionFX Preview Frame"

        var comp = snapshot.composition
        let checker = showTransparency && !snapshot.isExporting
        if checker { comp.backgroundColor = RGBA(r: 0, g: 0, b: 0, a: 0) }
        let scale = snapshot.isExporting ? 1.0 : effectivePreviewScale(requested: snapshot.previewScale)

        var compositionsByID: [UUID: Composition] = [:]
        compositionsByID.reserveCapacity(allCompositions.count + 1)
        for item in allCompositions {
            compositionsByID[item.id] = item
        }
        compositionsByID[comp.id] = comp

        var ctx = RenderContext(
            device: device,
            commandBuffer: commandBuffer,
            library: library,
            texturePool: texturePool,
            evaluationTimeSeconds: snapshot.evaluationTime.seconds,
            fps: comp.fps,
            isExporting: snapshot.isExporting,
            motionVectors: mvTex,
            lutTextures: lutTextures,
            lutDomains: lutDomains
        )
        if !snapshot.isExporting {
            ctx.sampleRequest = sample
            ctx.interactivePlayback = playing && sample == nil
        }
        var transientMaskTextures: [SendableTextureBox] = []

        let canvas = try renderComposition(
            comp,
            at: snapshot.evaluationTime,
            scale: scale,
            sourceTextures: sourceTextures,
            assetsByID: snapshot.assetsByID,
            compositionsByID: compositionsByID,
            context: &ctx,
            transientMaskTextures: &transientMaskTextures,
            depth: 0,
            visited: [comp.id]
        )

        // 全域超分與即時分割對比
        var finalLinear = canvas
        if snapshot.upscaler.engine != .none {
            let upscaled = try ctx.borrowTexture(width: destTex.width, height: destTex.height)
            try encodeUpscaler(
                commandBuffer: commandBuffer,
                input: canvas,
                output: upscaled,
                motionVectors: mvTex,
                isResetRequired: isResetRequired,
                config: snapshot.upscaler
            )
            if !snapshot.isExporting && snapshot.upscaler.splitCompareEnabled {
                let leftSource: any MTLTexture
                if canvas.width == destTex.width && canvas.height == destTex.height {
                    leftSource = canvas
                } else {
                    let resized = try ctx.borrowTexture(width: destTex.width, height: destTex.height)
                    try kernelRegistry.encodeIdentityResample(context: ctx, input: canvas, output: resized)
                    leftSource = resized
                }
                let compared = try ctx.borrowTexture(width: destTex.width, height: destTex.height)
                try encodeSplitCompare(
                    commandBuffer: commandBuffer,
                    left: leftSource,
                    right: upscaled,
                    output: compared,
                    position: Float(snapshot.upscaler.splitComparePosition)
                )
                finalLinear = compared
            } else {
                finalLinear = upscaled
            }
        }

        try encodeOutputTransform(
            commandBuffer: commandBuffer,
            input: finalLinear,
            output: destTex,
            colorSpace: colorSpace, checker: checker
        )

        if let request = ctx.sampleRequest {
            let patch = ctx.samplePatch
            commandBuffer.addCompletedHandler { buffer in
                var colors: [RGBA] = []
                if let patch, buffer.status == .completed {
                    var bytes = [UInt8](repeating: 0, count: 9 * 9 * 4)
                    bytes.withUnsafeMutableBytes { raw in
                        patch.texture.getBytes(raw.baseAddress!, bytesPerRow: 36,
                                               from: MTLRegionMake2D(0, 0, 9, 9), mipmapLevel: 0)
                    }
                    for i in stride(from: 0, to: bytes.count, by: 4) {
                        colors.append(RGBA(r: Double(bytes[i])/255, g: Double(bytes[i+1])/255,
                                           b: Double(bytes[i+2])/255, a: Double(bytes[i+3])/255))
                    }
                }
                Task { @MainActor [colors] in request.deliver(request.id, colors) }
            }
        }

        let boxedBorrowed = (ctx.borrowedTextures + ctx.scratch).map { SendableTextureBox($0) }
        lastWorkingTextureBytes = boxedBorrowed.reduce(0) { $0 + $1.texture.allocatedSize }
        let retainedInputs = transientMaskTextures + Array(sourceTextures.values) + Array(lutTextures.values)
        if let drawable = destination.presentationDrawable {
            commandBuffer.present(drawable)
        }
        let pool = self.texturePool
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime(retainedInputs) {}
            for item in boxedBorrowed {
                pool.recycle(item.texture)
            }
        }
        // The viewport holds its in-flight flag until the GPU has actually finished.
        // Suspend the caller without blocking the main thread or the render actor.
        let gpuSeconds = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Double, Error>) in
            commandBuffer.addCompletedHandler { buffer in
                if buffer.status == .completed {
                    done.resume(returning: max(0, buffer.gpuEndTime - buffer.gpuStartTime))
                } else {
                    done.resume(throwing: buffer.error ?? UpscalerError.pipelineUnavailable("Metal command buffer"))
                }
            }
            commandBuffer.commit()
        }
        if !snapshot.isExporting { previewGPUSeconds = gpuSeconds }
    }

    public func purgeCaches() {
        maskCache.removeAll()
        texturePool.purgeUnused()
    }

    // MARK: - 遞迴合成渲染

    private func renderComposition(
        _ comp: Composition,
        at evaluationTime: RationalTime,
        scale: Double,
        sourceTextures: [UUID: SendableTextureBox],
        assetsByID: [UUID: AssetReference],
        compositionsByID: [UUID: Composition],
        context: inout RenderContext,
        transientMaskTextures: inout [SendableTextureBox],
        depth: Int,
        visited: Set<UUID>, isolated: UUID? = nil
    ) throws -> any MTLTexture {
        let renderW = max(1, Int((Double(comp.width) * scale).rounded()))
        let renderH = max(1, Int((Double(comp.height) * scale).rounded()))

        let layerMark = context.borrowedTextures.count
        var canvas = try context.borrowTexture(width: renderW, height: renderH)
        clearTexture(canvas, color: isolated == nil ? comp.backgroundColor : RGBA(r: 0, g: 0, b: 0, a: 0), commandBuffer: context.commandBuffer)

        let hasSolo = comp.layers.contains { $0.isSolo && $0.isEnabled }

        // Resolve disjoint pairs before drawing so A is not also composited underneath B.
        var pairs: [UUID: (source: UUID, index: Int)] = [:]
        var consumed = Set<UUID>()
        if isolated == nil && comp.layers.contains(where: { $0.effects.contains(where: { $0.effectID.hasPrefix("transition.") }) }) {
            let eligible = Set(comp.layers.filter {
                $0.isActive(at: evaluationTime) && (!hasSolo || $0.isSolo) &&
                $0.canTransition && ($0.type == .precomp || sourceTextures[$0.id] != nil)
            }.map(\.id))
            for target in comp.layers where eligible.contains(target.id) && !consumed.contains(target.id) {
                for (index, fx) in target.effects.enumerated() where fx.isEnabled && fx.effectID.hasPrefix("transition.") {
                    let t = evaluationTime - target.startTime
                    guard fx.parameters["mode"]?.evaluate(at: t).enumValue == "雙圖層",
                          fx.effectOpacity.evaluate(at: t) > 0,
                          let key = fx.parameters["sourceLayer"]?.evaluate(at: t).enumValue,
                          let id = UUID(uuidString: key), id != target.id, eligible.contains(id),
                          !consumed.contains(id), pairs[id] == nil else { continue }
                    pairs[target.id] = (id, index)
                    consumed.insert(id)
                    break
                }
            }
        }

        // 由底層（陣列尾端）畫至頂層（index 0），使時間軸最上方圖層永遠位於畫面最前景，
        // 且置頂的調整圖層可正確作用於其下方所有圖層。
        for layer in comp.layers.reversed() {
            if let isolated, isolated != layer.id { continue }
            if consumed.contains(layer.id) { continue }
            guard layer.isActive(at: evaluationTime) else { continue }
            if hasSolo && !layer.isSolo { continue }
            if layer.type == .audio || layer.type == .null { continue }

            let localTime = evaluationTime - layer.startTime
            defer { context.releaseScratch(since: layerMark, keeping: canvas) }

            if let pair = pairs[layer.id], let idx = comp.layers.firstIndex(where: { $0.id == layer.id }) {
                // Keep both transform hierarchies intact. Only draw the requested layer on clear.
                var inputs = comp
                inputs.layers[idx].effects = Array(layer.effects.prefix(pair.index))
                func isolatedImage(_ id: UUID) throws -> any MTLTexture {
                    try renderComposition(inputs, at: evaluationTime, scale: scale, sourceTextures: sourceTextures,
                                          assetsByID: assetsByID, compositionsByID: compositionsByID,
                                          context: &context, transientMaskTextures: &transientMaskTextures,
                                          depth: depth, visited: visited, isolated: id)
                }
                let a = try isolatedImage(pair.source)
                let b = try isolatedImage(layer.id)
                var post = layer
                post.effects = Array(layer.effects.dropFirst(pair.index))
                let mixed = try applyEffectStack(post, at: localTime, input: b, width: comp.width, height: comp.height,
                                                 scale: scale, context: &context, retained: &transientMaskTextures,
                                                 transitionSource: a)
                let output = try context.borrowTexture(width: renderW, height: renderH)
                try encodeCompositePass(base: canvas, layerTexture: mixed, output: output, worldMatrix: .identity,
                                        logicalLayerSize: (renderW, renderH), opacity: 1, blendMode: .normal,
                                        crop: .zero, flipHorizontal: false, flipVertical: false, scale: 1,
                                        commandBuffer: context.commandBuffer)
                canvas = output
                continue
            }

            if layer.type == .adjustment {
                let adjusted = try applyEffectStack(layer, at: localTime, input: canvas,
                                                    width: comp.width, height: comp.height, scale: scale,
                                                    context: &context, retained: &transientMaskTextures)
                canvas = try blend(before: canvas, after: adjusted, masks: layer.masks,
                                   opacity: 1, width: comp.width, height: comp.height, scale: scale,
                                   at: localTime, context: &context, retained: &transientMaskTextures)
                continue
            }

            let rawSource: any MTLTexture
            let logicalWidth: Int
            let logicalHeight: Int

            if case .precomp(let childCompID) = layer.payload {
                guard depth < Self.maxPrecompDepth,
                      !visited.contains(childCompID),
                      let childComp = compositionsByID[childCompID] else {
                    continue
                }
                let childTime = ClipTimeMap(layer, duration: childComp.duration.seconds).childTime(at: evaluationTime)
                var nextVisited = visited
                nextVisited.insert(childCompID)
                rawSource = try renderComposition(
                    childComp,
                    at: childTime,
                    scale: scale,
                    sourceTextures: sourceTextures,
                    assetsByID: assetsByID,
                    compositionsByID: compositionsByID,
                    context: &context,
                    transientMaskTextures: &transientMaskTextures,
                    depth: depth + 1,
                    visited: nextVisited
                )
                logicalWidth = max(1, childComp.width)
                logicalHeight = max(1, childComp.height)
            } else {
                guard let source = sourceTextures[layer.id] else { continue }
                let provided = source.texture
                rawSource = try kernelRegistry.linearSource(source,scale: min(1,scale),context: &context)
                // Baked and live interpolation textures can have different dimensions
                // from the source. Keep geometry in the selection overlay's coordinates.
                if case let .video(assetID, _) = layer.payload,
                   let size = LayerTransformResolver.videoSourceSize(assetsByID[assetID]) {
                    logicalWidth = size.width
                    logicalHeight = size.height
                } else {
                    logicalWidth = max(1, provided.width)
                    logicalHeight = max(1, provided.height)
                }
            }

            var processed = try applyEffectStack(
                layer, at: localTime, input: rawSource, width: logicalWidth, height: logicalHeight,
                scale: scale, context: &context, retained: &transientMaskTextures,
                nativeYUV: sourceTextures[layer.id]?.chroma != nil, auxiliary: sourceTextures[layer.id]?.auxiliary ?? [:]
            )

            if let maskTex = try maskTexture(layer.masks, width: logicalWidth, height: logicalHeight,
                                             scale: scale, at: localTime) {
                transientMaskTextures.append(SendableTextureBox(maskTex))
                let masked = try context.borrowTexture(width: processed.width, height: processed.height)
                try kernelRegistry.encodeMaskApply(
                    context: context,
                    layer: processed,
                    mask: maskTex,
                    output: masked
                )
                processed = masked
            }

            let samples = resolveMotionBlurSamples(
                for: layer,
                in: comp,
                isExporting: context.isExporting
            )
            let nextCanvas = try compositeLayerWithMotionBlur(
                base: canvas,
                layerTexture: processed,
                logicalLayerSize: (width: logicalWidth, height: logicalHeight),
                layer: layer,
                in: comp,
                at: evaluationTime,
                scale: scale,
                requestedSamples: samples,
                context: &context
            )
            canvas = nextCanvas
        }

        return canvas
    }

    static func scaledParams(_ params: EvaluatedEffectParams, _ scale: Double) -> EvaluatedEffectParams {
        guard scale < 1, let descriptor = EffectRegistry.shared.descriptor(for: params.effectID) else { return params }
        var values = params.values
        for spec in descriptor.parameters where spec.unitLabel == "px" {
            // Twist uses the amount as an angle, despite the shared pixel label.
            if params.effectID == "distort.turbulent_displace", spec.key == "amount",
               params.string("mode") == "twist" { continue }
            if let x = values[spec.key]?.doubleValue { values[spec.key] = .double(x * scale) }
        }
        let offsets: [String]
        switch params.effectID {
        case "distort.transform": offsets = ["position", "anchor"]
        case "distort.turbulent_displace": offsets = ["offset"]
        default: offsets = []
        }
        for key in offsets {
            if let v = values[key]?.vec2Value { values[key] = .vec2(Vec2(x: v.x * scale, y: v.y * scale)) }
        }
        return EvaluatedEffectParams(effectID: params.effectID, values: values)
    }

    private func applyEffectStack(
        _ layer: Layer, at localTime: RationalTime, input: any MTLTexture,
        width: Int, height: Int, scale: Double,
        context: inout RenderContext, retained: inout [SendableTextureBox],
        transitionSource: (any MTLTexture)? = nil, nativeYUV: Bool = false, auxiliary: [UUID: [SendableTextureBox]] = [:]
    ) throws -> any MTLTexture {
        let stackMark = context.borrowedTextures.count
        var current = input
        // Only raw media needs shrinking. The adjustment, precomp and paired canvases
        // are already rendered at preview resolution. Preserve logical layer geometry.
        let rawMedia = layer.type == .video || layer.type == .image
        let shrink = rawMedia && transitionSource == nil && !context.isExporting && scale < 1 &&
            layer.effects.contains { $0.isEnabled && $0.effectOpacity.evaluate(at: localTime) > 0 }
        if shrink && !nativeYUV {
            current = try context.borrowTexture(width: max(1, Int((Double(input.width)*scale).rounded())),
                                                height: max(1, Int((Double(input.height)*scale).rounded())))
            try kernelRegistry.encodeIdentityResample(context: context, input: input, output: current)
        }
        let scaled = nativeYUV || shrink || layer.type == .adjustment || layer.type == .precomp || transitionSource != nil
        let pixelScale = scaled && !context.isExporting ? scale : 1
        let frameStep = RationalTime.fromSeconds(1.0 / max(context.fps, 1.0))
        let prevTime = localTime - frameStep

        for fx in layer.effects {
            if let request = context.sampleRequest, request.target.layerID == layer.id,
               request.target.effectID == fx.id, request.localTime == localTime {
                let patch = try kernelRegistry.encodeSample(context: context, input: current, uv: request.uv)
                context.samplePatch = patch
            }
            guard fx.isEnabled else { continue }
            let opacity = Float(min(1, max(0, fx.effectOpacity.evaluate(at: localTime) / 100)))
            if opacity == 0 { continue }
            defer { context.releaseScratch(since: stackMark, keeping: current) }
            if fx.effectID == "fx.text_animator" {
                if let animated = auxiliary[fx.id]?.first {
                    current = try blend(before: current, after: animated.texture, masks: fx.activeMasks(in: layer),
                                        opacity: opacity, width: width, height: height, scale: scale,
                                        at: localTime, context: &context, retained: &retained)
                }
                continue
            }
            let evaluated = Self.scaledParams(EffectRegistry.shared.evaluate(instance: fx, at: localTime), pixelScale)
            if context.interactivePlayback && fx.effectID == "fx.color_wheels",
               evaluated.double("saturation") == 1,
               ["lift", "gamma", "gain"].allSatisfy({ evaluated.values[$0] == .vec3(.zero) }) {
                continue
            }
            // The visible endpoint of a single-layer transition is the unchanged input.
            if fx.effectID.hasPrefix("transition.") {
                let mode = evaluated.string("mode")
                let progress = evaluated.double("progress")
                if (mode == "進場" && progress >= 100) || (mode == "出場" && progress <= 0) { continue }
            }
            // Only motion-dependent kernels consume a second evaluation.
            let needsHistory = fx.effectID == "distort.transform" || fx.effectID == "fx.motion_curve_blur"
                || fx.effectID.hasPrefix("transition.")
            let prevEvaluated = needsHistory
                ? Self.scaledParams(EffectRegistry.shared.evaluate(instance: fx, at: prevTime), pixelScale) : nil
            let next = try context.borrowTexture(width: current.width, height: current.height)
            let handled = try kernelRegistry.applyEffect(
                context: &context,
                effectID: fx.effectID,
                params: evaluated,
                previousParams: prevEvaluated,
                history: auxiliary[fx.id] ?? [],
                transitionSource: fx.id == layer.effects.first?.id ? transitionSource : nil,
                input: current,
                output: next
            )
            if handled {
                current = try blend(before: current, after: next, masks: fx.activeMasks(in: layer),
                                    opacity: opacity, width: width, height: height, scale: scale,
                                    at: localTime, context: &context, retained: &retained)
            }
        }
        return current
    }

    private func blend(before: any MTLTexture, after: any MTLTexture, masks: [MaskPath],
                       opacity: Float, width: Int, height: Int, scale: Double, at time: RationalTime,
                       context: inout RenderContext, retained: inout [SendableTextureBox]) throws -> any MTLTexture {
        let mask = try maskTexture(masks, width: width, height: height, scale: scale, at: time)
        guard mask != nil || opacity < 1 else { return after }
        if let mask { retained.append(SendableTextureBox(mask)) }
        let result = try context.borrowTexture(width: after.width, height: after.height)
        try kernelRegistry.encodeEffectBlend(context: context, before: before, after: after,
                                             mask: mask, opacity: opacity, output: result)
        return result
    }

    // Small bounded cache. Keep just the latest evaluation of each animated stack.
    private struct MaskEntry {
        let masks: [MaskPath]
        let width, height: Int
        let scale: Double
        let time: RationalTime?
        let texture: any MTLTexture
    }
    private var maskCache: [MaskEntry] = []

    private func maskTexture(_ masks: [MaskPath], width: Int, height: Int, scale: Double,
                             at time: RationalTime) throws -> (any MTLTexture)? {
        guard masks.contains(where: \.isEnabled) else { return nil }
        let stamp = masks.contains(where: \.isAnimatedMask) ? time : nil
        if let entry = maskCache.first(where: {
            $0.width == width && $0.height == height && $0.scale == scale && $0.time == stamp && $0.masks == masks
        }) { return entry.texture }
        guard let texture = try LayerTextureGenerator.rasterizeMasksTexture(
            device: device, masks: masks, width: width, height: height, at: time, scale: scale
        ) else { return nil }
        maskCache.removeAll { $0.masks.first?.id == masks.first?.id }
        maskCache.append(MaskEntry(masks: masks, width: width, height: height, scale: scale,
                                   time: stamp, texture: texture))
        while maskCache.count > 8 || maskCache.reduce(0, { $0 + $1.texture.allocatedSize }) > 32 * 1024 * 1024 {
            maskCache.removeFirst()
        }
        return texture
    }

    private func resolveMotionBlurSamples(for layer: Layer, in comp: Composition, isExporting: Bool) -> Int {
        guard comp.isMotionBlurEnabled && layer.isMotionBlurEnabled else { return 1 }
        return max(1, isExporting ? comp.exportSamplesPerFrame : comp.previewSamplesPerFrame)
    }

    private func compositeLayerWithMotionBlur(
        base: any MTLTexture,
        layerTexture: any MTLTexture,
        logicalLayerSize: (width: Int, height: Int),
        layer: Layer,
        in comp: Composition,
        at evaluationTime: RationalTime,
        scale: Double,
        requestedSamples: Int,
        context: inout RenderContext
    ) throws -> any MTLTexture {
        let shutterAngle = layer.transform.shutterAngleOverride ?? comp.shutterAngle
        let shutterDurationSec = max(0.0, shutterAngle / 360.0) / max(comp.fps, 1.0)
        let srcSize = Vec2(
            x: Double(max(1, logicalLayerSize.width)),
            y: Double(max(1, logicalLayerSize.height))
        )

        let mCenter = LayerTransformResolver.contentToWorldMatrix(
            for: layer,
            in: comp,
            sourceSize: srcSize,
            at: evaluationTime
        )
        var effectiveSamples = 1
        if requestedSamples > 1 && shutterDurationSec > 1e-6 {
            let halfShutter = RationalTime.fromSeconds(shutterDurationSec * 0.5)
            let mStart = LayerTransformResolver.contentToWorldMatrix(
                for: layer,
                in: comp,
                sourceSize: srcSize,
                at: evaluationTime - halfShutter
            )
            let mEnd = LayerTransformResolver.contentToWorldMatrix(
                for: layer,
                in: comp,
                sourceSize: srcSize,
                at: evaluationTime + halfShutter
            )
            let disp = maxCornerDisplacement(
                from: mStart,
                mid: mCenter,
                to: mEnd,
                layerSize: logicalLayerSize,
                scale: scale
            )
            // 移動量極小時自動退化為單採樣，保留銳利度並節省 GPU 頻寬
            if disp >= 0.5 {
                effectiveSamples = min(requestedSamples, 32)
            }
        }

        if effectiveSamples <= 1 {
            let output = try context.borrowTexture(width: base.width, height: base.height)
            let localTime = evaluationTime - layer.startTime
            let opacity = Float(layer.transform.opacity.evaluate(at: localTime) / 100.0)
            try encodeCompositePass(
                base: base,
                layerTexture: layerTexture,
                output: output,
                worldMatrix: mCenter,
                logicalLayerSize: logicalLayerSize,
                opacity: opacity,
                blendMode: layer.blendMode,
                crop: layer.transform.crop,
                flipHorizontal: layer.transform.flipHorizontal,
                flipVertical: layer.transform.flipVertical,
                scale: scale,
                commandBuffer: context.commandBuffer
            )
            return output
        }

        let accumTex = try context.borrowTexture(width: base.width, height: base.height)
        clearTexture(accumTex, color: RGBA(r: 0, g: 0, b: 0, a: 0), commandBuffer: context.commandBuffer)
        let subCanvas = try context.borrowTexture(width: base.width, height: base.height)
        let weight = Float(1.0 / Double(effectiveSamples))

        for i in 0..<effectiveSamples {
            let frac = Double(i) / Double(effectiveSamples - 1) - 0.5
            let subTime = evaluationTime + RationalTime.fromSeconds(frac * shutterDurationSec)
            let subLocalTime = subTime - layer.startTime
            let subMatrix = LayerTransformResolver.contentToWorldMatrix(
                for: layer,
                in: comp,
                sourceSize: srcSize,
                at: subTime
            )
            let subOpacity = Float(layer.transform.opacity.evaluate(at: subLocalTime) / 100.0)

            try encodeCompositePass(
                base: base,
                layerTexture: layerTexture,
                output: subCanvas,
                worldMatrix: subMatrix,
                logicalLayerSize: logicalLayerSize,
                opacity: subOpacity,
                blendMode: layer.blendMode,
                crop: layer.transform.crop,
                flipHorizontal: layer.transform.flipHorizontal,
                flipVertical: layer.transform.flipVertical,
                scale: scale,
                commandBuffer: context.commandBuffer
            )
            try encodeMotionBlurAccumulate(
                sampleTex: subCanvas,
                accumTex: accumTex,
                weight: weight,
                commandBuffer: context.commandBuffer
            )
        }
        return accumTex
    }

    private func encodeCompositePass(
        base: any MTLTexture,
        layerTexture: any MTLTexture,
        output: any MTLTexture,
        worldMatrix: Matrix3x3,
        logicalLayerSize: (width: Int, height: Int),
        opacity: Float,
        blendMode: BlendMode,
        crop: LayerCrop,
        flipHorizontal: Bool,
        flipVertical: Bool,
        scale: Double,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        let scaled = Matrix3x3.scale(x: scale, y: scale) * worldMatrix
        let inv = invertAffine(scaled)
        let blendIndex = Int32(BlendMode.allCases.firstIndex(of: blendMode) ?? 0)
        var flipFlags: Int32 = 0
        if flipHorizontal { flipFlags |= 1 }
        if flipVertical { flipFlags |= 2 }
        var params = CompositeParams(
            invRow0: SIMD4(Float(inv.m00), Float(inv.m01), Float(inv.m02), 0),
            invRow1: SIMD4(Float(inv.m10), Float(inv.m11), Float(inv.m12), 0),
            invRow2: SIMD4(Float(inv.m20), Float(inv.m21), Float(inv.m22), 0),
            opacity: max(0, min(1, opacity)),
            blendMode: blendIndex,
            layerWidth: Int32(max(1, logicalLayerSize.width)),
            layerHeight: Int32(max(1, logicalLayerSize.height)),
            cropInsets: SIMD4(
                Float(crop.left),
                Float(crop.top),
                Float(crop.right),
                Float(crop.bottom)
            ),
            flipFlags: flipFlags
        )
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.label = "Layer Composite"
        encoder.setComputePipelineState(try kernelRegistry.pipeline(named: "layer_composite_kernel"))
        encoder.setTexture(base, index: 0)
        encoder.setTexture(layerTexture, index: 1)
        encoder.setTexture(output, index: 2)
        encoder.setBytes(&params, length: MemoryLayout<CompositeParams>.stride, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: output.width, height: output.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    private func encodeMotionBlurAccumulate(
        sampleTex: any MTLTexture,
        accumTex: any MTLTexture,
        weight: Float,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.label = "Motion Blur Accumulate"
        encoder.setComputePipelineState(try kernelRegistry.pipeline(named: "transform_motion_blur_accumulate_kernel"))
        encoder.setTexture(sampleTex, index: 0)
        encoder.setTexture(accumTex, index: 1)
        var params = AccumulateParams(weight: weight)
        encoder.setBytes(&params, length: MemoryLayout<AccumulateParams>.stride, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: accumTex.width, height: accumTex.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    private func maxCornerDisplacement(
        from mStart: Matrix3x3,
        mid mMid: Matrix3x3,
        to mEnd: Matrix3x3,
        layerSize: (width: Int, height: Int),
        scale: Double
    ) -> Double {
        let w = Double(layerSize.width)
        let h = Double(layerSize.height)
        let corners = [
            Vec2(x: 0, y: 0),
            Vec2(x: w, y: 0),
            Vec2(x: 0, y: h),
            Vec2(x: w, y: h)
        ]
        var maxDist = 0.0
        for pt in corners {
            let p0 = mStart.transformPoint(pt)
            let p1 = mMid.transformPoint(pt)
            let p2 = mEnd.transformPoint(pt)
            let d02 = hypot(p2.x - p0.x, p2.y - p0.y) * scale
            let d01 = hypot(p1.x - p0.x, p1.y - p0.y) * scale
            let d12 = hypot(p2.x - p1.x, p2.y - p1.y) * scale
            maxDist = max(maxDist, max(d02, max(d01, d12)))
        }
        return maxDist
    }

    private func encodeUpscaler(
        commandBuffer: any MTLCommandBuffer,
        input: any MTLTexture,
        output: any MTLTexture,
        motionVectors: (any MTLTexture)?,
        isResetRequired: Bool,
        config: UpscalerConfig
    ) throws {
        switch config.engine {
        case .none:
            return
        case .amdFSR1:
            try fsr1Upscaler?.encode(
                commandBuffer: commandBuffer,
                inputColor: input,
                outputColor: output,
                motionVectors: motionVectors,
                isResetRequired: isResetRequired,
                config: config
            )
        case .metalFXSpatial:
            #if canImport(MetalFX)
            try metalFXSpatial.encode(
                commandBuffer: commandBuffer,
                inputColor: input,
                outputColor: output,
                motionVectors: motionVectors,
                isResetRequired: isResetRequired,
                config: config
            )
            #endif
        case .metalFXTemporal:
            #if canImport(MetalFX)
            if motionVectors != nil {
                try metalFXTemporal.encode(
                    commandBuffer: commandBuffer,
                    inputColor: input,
                    outputColor: output,
                    motionVectors: motionVectors,
                    isResetRequired: isResetRequired,
                    config: config
                )
            } else {
                try metalFXSpatial.encode(
                    commandBuffer: commandBuffer,
                    inputColor: input,
                    outputColor: output,
                    motionVectors: nil,
                    isResetRequired: isResetRequired,
                    config: config
                )
            }
            #endif
        }
    }

    private func encodeSplitCompare(
        commandBuffer: any MTLCommandBuffer,
        left: any MTLTexture,
        right: any MTLTexture,
        output: any MTLTexture,
        position: Float
    ) throws {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.label = "Split Compare"
        encoder.setComputePipelineState(try kernelRegistry.pipeline(named: "split_compare_kernel"))
        encoder.setTexture(left, index: 0)
        encoder.setTexture(right, index: 1)
        encoder.setTexture(output, index: 2)
        var params = SplitCompareParams(splitPosition: position, lineWidthPx: 2.0)
        encoder.setBytes(&params, length: MemoryLayout<SplitCompareParams>.stride, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: output.width, height: output.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    private func encodeOutputTransform(
        commandBuffer: any MTLCommandBuffer,
        input: any MTLTexture,
        output: any MTLTexture,
        colorSpace: ColorSpacePreset, checker: Bool
    ) throws {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.label = "Output Transform"
        encoder.setComputePipelineState(try kernelRegistry.pipeline(named: "output_transform_kernel"))
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        var params = OutputTransformParams(
            colorSpace: colorSpace == .displayP3 ? 1 : 0,
            enableToneMap: output.pixelFormat == .rgba16Float ? 0 : 1,
            ditherAmount: 1.0 / 512.0, checker: checker ? 1 : 0
        )
        encoder.setBytes(&params, length: MemoryLayout<OutputTransformParams>.stride, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: output.width, height: output.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    private func clearTexture(_ texture: any MTLTexture, color: RGBA, commandBuffer: any MTLCommandBuffer) {
        let a = max(0.0, min(1.0, color.a))
        let linR = srgbToLinearChannel(color.r) * a
        let linG = srgbToLinearChannel(color.g) * a
        let linB = srgbToLinearChannel(color.b) * a
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = texture
        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: linR, green: linG, blue: linB, alpha: a)
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) {
            encoder.endEncoding()
        }
    }

    private func srgbToLinearChannel(_ value: Double) -> Double {
        let c = max(0.0, min(1.0, value))
        if c <= 0.04045 {
            return c / 12.92
        }
        return pow((c + 0.055) / 1.055, 2.4)
    }

    private func invertAffine(_ m: Matrix3x3) -> Matrix3x3 {
        let det = m.m00 * m.m11 - m.m01 * m.m10
        guard abs(det) > 1e-8 else { return .identity }
        let invDet = 1.0 / det
        let a = m.m11 * invDet
        let b = -m.m01 * invDet
        let d = -m.m10 * invDet
        let e = m.m00 * invDet
        let c = -(a * m.m02 + b * m.m12)
        let f = -(d * m.m02 + e * m.m12)
        return Matrix3x3(a, b, c, d, e, f, 0, 0, 1)
    }
}
#endif
