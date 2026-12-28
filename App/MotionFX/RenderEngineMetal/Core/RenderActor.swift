import Foundation
import EditorCore
import EffectRegistry
import CurveMath

#if canImport(Metal)
@preconcurrency import Metal

/// Metal 4 FP16 合成渲染執行者（隔離 GPU 指令提交與紋理複用池）。
public actor RenderActor {
    private let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let library: any MTLLibrary
    private let texturePool: TexturePool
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
    }

    private struct OutputTransformParams {
        var colorSpace: Int32
        var enableToneMap: Int32
        var ditherAmount: Float
    }

    private struct SplitCompareParams {
        var splitPosition: Float
        var lineWidthPx: Float
    }

    public init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        guard let device,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else {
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
        let thermal = ProcessInfo.processInfo.thermalState
        switch thermal {
        case .critical: return min(requested, 0.25)
        case .serious: return min(requested, 0.5)
        default: return requested
        }
    }

    /// 執行完整 Render Graph 並輸出至目標紋理（預覽或匯出）。
    public func render(
        snapshot: CompositionSnapshot,
        sourceTextures: [UUID: SendableTextureBox],
        motionVectors: SendableTextureBox? = nil,
        isResetRequired: Bool = false,
        destination: SendableTextureBox,
        colorSpace: ColorSpacePreset = .rec709
    ) throws {
        let destTex = destination.texture
        let mvTex = motionVectors?.texture

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        commandBuffer.label = snapshot.isExporting ? "MotionFX Export Frame" : "MotionFX Preview Frame"

        let comp = snapshot.composition
        let scale = snapshot.isExporting ? 1.0 : effectivePreviewScale(requested: snapshot.previewScale)
        let renderW = max(1, Int((Double(comp.width) * scale).rounded()))
        let renderH = max(1, Int((Double(comp.height) * scale).rounded()))

        var ctx = RenderContext(
            device: device,
            commandBuffer: commandBuffer,
            library: library,
            texturePool: texturePool,
            evaluationTimeSeconds: snapshot.evaluationTime.seconds,
            fps: comp.fps,
            isExporting: snapshot.isExporting,
            motionVectors: mvTex
        )

        var canvas = ctx.borrowTexture(width: renderW, height: renderH)
        clearTexture(canvas, color: comp.backgroundColor, commandBuffer: commandBuffer)

        let hasSolo = comp.layers.contains { $0.isSolo && $0.isEnabled }

        for layer in comp.layers {
            guard layer.isActive(at: snapshot.evaluationTime) else { continue }
            if hasSolo && !layer.isSolo { continue }
            if layer.type == .audio || layer.type == .null { continue }

            let localTime = snapshot.evaluationTime - layer.startTime

            if layer.type == .adjustment {
                canvas = try applyEffectStack(
                    layer.effects,
                    at: localTime,
                    input: canvas,
                    context: &ctx
                )
                continue
            }

            guard let rawSource = sourceTextures[layer.id]?.texture else { continue }
            let processed = try applyEffectStack(
                layer.effects,
                at: localTime,
                input: rawSource,
                context: &ctx
            )

            let samples = resolveMotionBlurSamples(for: layer, in: comp, isExporting: snapshot.isExporting)
            let worldMatrix = LayerTransformResolver.worldMatrix(
                for: layer.id,
                in: comp.layers,
                at: snapshot.evaluationTime
            )
            let nextCanvas = ctx.borrowTexture(width: renderW, height: renderH)
            try compositeLayer(
                base: canvas,
                layerTexture: processed,
                output: nextCanvas,
                worldMatrix: worldMatrix,
                opacity: Float(layer.transform.opacity.evaluate(at: localTime) / 100.0),
                blendMode: layer.blendMode,
                scale: scale,
                motionBlurSamples: samples,
                commandBuffer: commandBuffer
            )
            canvas = nextCanvas
        }

        // 全域超分與即時分割對比
        var finalLinear = canvas
        if snapshot.upscaler.engine != .none {
            let upscaled = ctx.borrowTexture(width: destTex.width, height: destTex.height)
            try encodeUpscaler(
                commandBuffer: commandBuffer,
                input: canvas,
                output: upscaled,
                motionVectors: mvTex,
                isResetRequired: isResetRequired,
                config: snapshot.upscaler
            )
            if !snapshot.isExporting && snapshot.upscaler.splitCompareEnabled {
                let compared = ctx.borrowTexture(width: destTex.width, height: destTex.height)
                try encodeSplitCompare(
                    commandBuffer: commandBuffer,
                    left: canvas,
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
            colorSpace: colorSpace
        )

        let borrowed = ctx.borrowedTextures
        let pool = self.texturePool
        commandBuffer.addCompletedHandler { _ in
            for tex in borrowed {
                pool.recycle(tex)
            }
        }
        commandBuffer.commit()
        if snapshot.isExporting {
            commandBuffer.waitUntilCompleted()
        }
    }

    public func purgeCaches() {
        texturePool.purgeUnused()
    }

    private func applyEffectStack(
        _ effects: [EffectInstance],
        at localTime: RationalTime,
        input: any MTLTexture,
        context: inout RenderContext
    ) throws -> any MTLTexture {
        var current = input
        for fx in effects where fx.isEnabled {
            let evaluated = EffectRegistry.shared.evaluate(instance: fx, at: localTime)
            let next = context.borrowTexture(width: current.width, height: current.height)
            let handled = try kernelRegistry.applyEffect(
                context: &context,
                effectID: fx.effectID,
                params: evaluated,
                input: current,
                output: next
            )
            if handled {
                current = next
            }
        }
        return current
    }

    private func resolveMotionBlurSamples(for layer: Layer, in comp: Composition, isExporting: Bool) -> Int {
        guard comp.isMotionBlurEnabled && layer.isMotionBlurEnabled else { return 1 }
        return isExporting ? comp.exportSamplesPerFrame : comp.previewSamplesPerFrame
    }

    private func compositeLayer(
        base: any MTLTexture,
        layerTexture: any MTLTexture,
        output: any MTLTexture,
        worldMatrix: Matrix3x3,
        opacity: Float,
        blendMode: BlendMode,
        scale: Double,
        motionBlurSamples: Int,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        // 將畫布預覽縮放整合後求反矩陣
        let scaled = Matrix3x3.scale(x: scale, y: scale) * worldMatrix
        let inv = invertAffine(scaled)
        let blendIndex = Int32(BlendMode.allCases.firstIndex(of: blendMode) ?? 0)
        var params = CompositeParams(
            invRow0: SIMD4(Float(inv.m00), Float(inv.m01), Float(inv.m02), 0),
            invRow1: SIMD4(Float(inv.m10), Float(inv.m11), Float(inv.m12), 0),
            invRow2: SIMD4(Float(inv.m20), Float(inv.m21), Float(inv.m22), 0),
            opacity: max(0, min(1, opacity)),
            blendMode: blendIndex,
            layerWidth: Int32(layerTexture.width),
            layerHeight: Int32(layerTexture.height)
        )
        _ = motionBlurSamples // 進階多採樣將透過 transform_motion_blur_accumulate_kernel 迭代累加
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
            try metalFXTemporal.encode(
                commandBuffer: commandBuffer,
                inputColor: input,
                outputColor: output,
                motionVectors: motionVectors,
                isResetRequired: isResetRequired,
                config: config
            )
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
        colorSpace: ColorSpacePreset
    ) throws {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.label = "Output Transform"
        encoder.setComputePipelineState(try kernelRegistry.pipeline(named: "output_transform_kernel"))
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        var params = OutputTransformParams(
            colorSpace: colorSpace == .displayP3 ? 1 : 0,
            enableToneMap: 1,
            ditherAmount: 1.0 / 512.0
        )
        encoder.setBytes(&params, length: MemoryLayout<OutputTransformParams>.stride, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: output.width, height: output.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    private func clearTexture(_ texture: any MTLTexture, color: RGBA, commandBuffer: any MTLCommandBuffer) {
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = texture
        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: color.r, green: color.g, blue: color.b, alpha: color.a)
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) {
            encoder.endEncoding()
        }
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
