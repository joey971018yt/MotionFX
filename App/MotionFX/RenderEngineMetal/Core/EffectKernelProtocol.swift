import Foundation
import EditorCore
import EffectRegistry

#if canImport(Metal)
import Metal

public struct RenderContext {
    public let device: any MTLDevice
    public let commandBuffer: any MTLCommandBuffer
    public let library: any MTLLibrary
    public let texturePool: TexturePool
    public let evaluationTimeSeconds: Double
    public let fps: Double
    public let isExporting: Bool
    public let motionVectors: (any MTLTexture)?
    public var borrowedTextures: [any MTLTexture] = []

    public init(
        device: any MTLDevice,
        commandBuffer: any MTLCommandBuffer,
        library: any MTLLibrary,
        texturePool: TexturePool,
        evaluationTimeSeconds: Double,
        fps: Double,
        isExporting: Bool,
        motionVectors: (any MTLTexture)? = nil
    ) {
        self.device = device
        self.commandBuffer = commandBuffer
        self.library = library
        self.texturePool = texturePool
        self.evaluationTimeSeconds = evaluationTimeSeconds
        self.fps = fps
        self.isExporting = isExporting
        self.motionVectors = motionVectors
    }

    public mutating func borrowTexture(width: Int, height: Int, format: MTLPixelFormat = .rgba16Float) -> any MTLTexture {
        let tex = texturePool.checkout(width: width, height: height, pixelFormat: format)
        borrowedTextures.append(tex)
        return tex
    }
}

public protocol MetalEffectKernel: Sendable {
    var effectID: String { get }
    func encode(
        context: inout RenderContext,
        input: any MTLTexture,
        output: any MTLTexture,
        params: EvaluatedEffectParams
    ) throws
}

/// 統一管理 ComputePipelineState 快取與所有特效 Kernel 的分派註冊表。
public final class MetalEffectKernelRegistry: @unchecked Sendable {
    private let device: any MTLDevice
    private let library: any MTLLibrary
    private var pipelineCache: [String: any MTLComputePipelineState] = [:]

    public init(device: any MTLDevice, library: any MTLLibrary) {
        self.device = device
        self.library = library
    }

    public func pipeline(named name: String) throws -> any MTLComputePipelineState {
        if let cached = pipelineCache[name] {
            return cached
        }
        guard let fn = library.makeFunction(name: name) else {
            throw UpscalerError.pipelineUnavailable("Missing Metal function: \(name)")
        }
        let state = try device.makeComputePipelineState(function: fn)
        pipelineCache[name] = state
        return state
    }

    public func applyEffect(
        context: inout RenderContext,
        effectID: String,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws -> Bool {
        switch effectID {
        case "distort.turbulent_displace":
            try encodeTurbulentDisplace(context: &context, params: params, input: input, output: output)
            return true
        case "distort.motion_tile":
            try encodeMotionTile(context: &context, params: params, input: input, output: output)
            return true
        case "distort.optics_compensation":
            try encodeOpticsCompensation(context: &context, params: params, input: input, output: output)
            return true
        case "fx.motion_curve_blur":
            try encodeMotionCurveBlur(context: &context, params: params, input: input, output: output)
            return true
        case "fx.multi_octave_shake":
            try encodeMultiOctaveShake(context: &context, params: params, input: input, output: output)
            return true
        case "fx.chromatic_warp":
            try encodeChromaticWarp(context: &context, params: params, input: input, output: output)
            return true
        case "fx.deep_bloom", "fx.prism_glow":
            try encodeDeepBloom(context: &context, params: params, input: input, output: output)
            return true
        case "fx.micro_contrast_sharpen", "blur.unsharp_mask":
            try encodeMicroContrast(context: &context, params: params, input: input, output: output)
            return true
        case "blur.directional", "blur.zoom_radial":
            try encodeDirectionalOrZoomBlur(context: &context, effectID: effectID, params: params, input: input, output: output)
            return true
        case "color.exposure", "color.basic", "stylize.vignette", "stylize.film_grain", "stylize.invert":
            try encodeColorAdjust(context: &context, effectID: effectID, params: params, input: input, output: output)
            return true
        case "fx.pixel_motion_blur":
            try encodePixelMotionBlur(context: &context, params: params, input: input, output: output)
            return true
        default:
            return false
        }
    }

    private func encodeTurbulentDisplace(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var mode: Int32
            var edgeMode: Int32
            var cycleEvolution: Int32
            var amountPx: Float
            var sizePx: Float
            var complexity: Float
            var evolutionRad: Float
            var offsetPx: SIMD2<Float>
            var resolution: SIMD2<Float>
        }
        let modeStr = params.string("mode", default: "turbulent")
        let edgeStr = params.string("edgeMode", default: "reflect")
        let offset = params.values["offset"]?.vec2Value ?? .zero
        var p = Params(
            mode: modeStr == "bulge" ? 1 : (modeStr == "twist" ? 2 : 0),
            edgeMode: edgeStr == "clamp" ? 0 : (edgeStr == "transparent" ? 3 : 1),
            cycleEvolution: params.bool("cycleEvolution") ? 1 : 0,
            amountPx: Float(params.double("amount", default: 50)),
            sizePx: Float(params.double("size", default: 100)),
            complexity: Float(params.double("complexity", default: 2)),
            evolutionRad: Float(params.double("evolution", default: 0) * .pi / 180.0),
            offsetPx: SIMD2(Float(offset.x), Float(offset.y)),
            resolution: SIMD2(Float(output.width), Float(output.height))
        )
        try dispatchCompute(
            name: "turbulent_displace_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeMotionTile(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var tileCenter: SIMD2<Float>
            var tileScale: SIMD2<Float>
            var outputScale: SIMD2<Float>
            var phaseOffset: Float
            var mirrorEdges: Int32
        }
        let center = params.values["tileCenter"]?.vec2Value ?? .init(x: 0.5, y: 0.5)
        var p = Params(
            tileCenter: SIMD2(Float(center.x), Float(center.y)),
            tileScale: SIMD2(Float(params.double("tileWidth", default: 100) / 100.0),
                             Float(params.double("tileHeight", default: 100) / 100.0)),
            outputScale: SIMD2(Float(params.double("outputWidth", default: 200) / 100.0),
                               Float(params.double("outputHeight", default: 200) / 100.0)),
            phaseOffset: Float(params.double("phase", default: 0) / 360.0),
            mirrorEdges: params.bool("mirrorEdges", default: true) ? 1 : 0
        )
        try dispatchCompute(
            name: "motion_tile_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeOpticsCompensation(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var fovRad: Float
            var reverseLens: Int32
            var viewCenter: SIMD2<Float>
        }
        let center = params.values["viewCenter"]?.vec2Value ?? .init(x: 0.5, y: 0.5)
        var p = Params(
            fovRad: Float(params.double("fov", default: 0) * .pi / 180.0),
            reverseLens: params.bool("reverseLens", default: true) ? 1 : 0,
            viewCenter: SIMD2(Float(center.x), Float(center.y))
        )
        try dispatchCompute(
            name: "optics_compensation_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeMotionCurveBlur(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var shiftStart: SIMD2<Float>
            var shiftEnd: SIMD2<Float>
            var rotateRadStart: Float
            var rotateRadEnd: Float
            var zDistStart: Float
            var zDistEnd: Float
            var blurLength: Float
            var samples: Int32
            var wrapMode: Int32
            var aspect: Float
        }
        let shift = params.values["shift"]?.vec2Value ?? .zero
        let rot = Float(params.double("rotate", default: 0) * .pi / 180.0)
        let zDist = Float(params.double("zDist", default: 1.0))
        let wrapStr = params.string("wrapMode", default: "reflect")
        let wrap: Int32 = wrapStr == "clamp" ? 0 : (wrapStr == "tile" ? 2 : (wrapStr == "black" ? 3 : 1))
        let requestedSamples = Int32(params.double("samples", default: context.isExporting ? 16 : 8))
        var p = Params(
            shiftStart: .zero,
            shiftEnd: SIMD2(Float(shift.x), Float(shift.y)),
            rotateRadStart: 0,
            rotateRadEnd: rot,
            zDistStart: 1.0,
            zDistEnd: zDist,
            blurLength: Float(params.double("blurLength", default: 1.0)),
            samples: context.isExporting ? requestedSamples : min(requestedSamples, 10),
            wrapMode: wrap,
            aspect: Float(output.width) / max(Float(output.height), 1.0)
        )
        try dispatchCompute(
            name: "motion_curve_blur_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeMultiOctaveShake(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var timeSeconds: Float
            var amplitude: Float
            var frequency: Float
            var xAmp: Float
            var yAmp: Float
            var tiltAmp: Float
            var zAmp: Float
            var octaves: Float
            var seed: Float
            var motionBlur: Int32
            var samples: Int32
            var shutterDuration: Float
            var aspect: Float
        }
        var p = Params(
            timeSeconds: Float(context.evaluationTimeSeconds),
            amplitude: Float(params.double("amplitude", default: 0.5)),
            frequency: Float(params.double("frequency", default: 8.0)),
            xAmp: Float(params.double("xAmp", default: 1.0)),
            yAmp: Float(params.double("yAmp", default: 1.0)),
            tiltAmp: Float(params.double("tiltAmp", default: 0.4)),
            zAmp: Float(params.double("zAmp", default: 0.2)),
            octaves: Float(params.double("octaves", default: 2.0)),
            seed: Float(params.double("seed", default: 42.0)),
            motionBlur: params.bool("motionBlur", default: true) ? 1 : 0,
            samples: context.isExporting ? 16 : 6,
            shutterDuration: Float(0.5 / max(context.fps, 1.0)),
            aspect: Float(output.width) / max(Float(output.height), 1.0)
        )
        try dispatchCompute(
            name: "multi_octave_shake_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeChromaticWarp(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var amount: Float
            var redScale: Float
            var blueScale: Float
            var steps: Int32
        }
        var p = Params(
            amount: Float(params.double("amount", default: 0.02)),
            redScale: Float(params.double("redScale", default: 1.02)),
            blueScale: Float(params.double("blueScale", default: 0.98)),
            steps: Int32(params.double("steps", default: context.isExporting ? 8 : 5))
        )
        try dispatchCompute(
            name: "chromatic_warp_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeDeepBloom(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct PrefilterParams { var threshold: Float; var thresholdSmooth: Float }
        struct FilterParams { var radius: Float; var aspectRatio: Float; var levelWeight: Float }
        struct CompositeParams { var exposure: Float; var chromaticSpread: Float; var tint: SIMD3<Float> }

        let levels = context.isExporting ? 6 : 5
        var mipTextures: [any MTLTexture] = []
        var w = max(1, input.width / 2)
        var h = max(1, input.height / 2)
        for _ in 0..<levels {
            mipTextures.append(context.borrowTexture(width: w, height: h))
            w = max(1, w / 2)
            h = max(1, h / 2)
        }

        var pre = PrefilterParams(
            threshold: Float(params.double("threshold", default: 0.75)),
            thresholdSmooth: Float(params.double("thresholdSmooth", default: 0.25))
        )
        try dispatchCompute(
            name: "deep_bloom_prefilter_kernel",
            context: context,
            textures: [input, mipTextures[0]],
            bytes: &pre,
            length: MemoryLayout<PrefilterParams>.stride
        )

        let radius = Float(params.double("radius", default: 1.0))
        let aspectRatio = Float(params.double("aspectRatio", default: 1.0))
        for i in 0..<(levels - 1) {
            var fp = FilterParams(radius: radius, aspectRatio: aspectRatio, levelWeight: 1.0)
            try dispatchCompute(
                name: "deep_bloom_downsample_kernel",
                context: context,
                textures: [mipTextures[i], mipTextures[i + 1]],
                bytes: &fp,
                length: MemoryLayout<FilterParams>.stride
            )
        }

        for i in stride(from: levels - 2, through: 0, by: -1) {
            let dest = context.borrowTexture(width: mipTextures[i].width, height: mipTextures[i].height)
            // 反平方律近似衰減權重
            var fp = FilterParams(radius: radius, aspectRatio: aspectRatio, levelWeight: 0.65)
            try dispatchCompute(
                name: "deep_bloom_upsample_kernel",
                context: context,
                textures: [mipTextures[i + 1], mipTextures[i], dest],
                bytes: &fp,
                length: MemoryLayout<FilterParams>.stride
            )
            mipTextures[i] = dest
        }

        let tintColor = params.values["tint"]?.colorValue ?? .white
        var comp = CompositeParams(
            exposure: Float(params.double("exposure", default: params.double("brightness", default: 1.0))),
            chromaticSpread: Float(params.double("chromaticSpread", default: params.double("rgbShift", default: 0.0))),
            tint: SIMD3(Float(tintColor.r), Float(tintColor.g), Float(tintColor.b))
        )
        try dispatchCompute(
            name: "deep_bloom_composite_kernel",
            context: context,
            textures: [input, mipTextures[0], output],
            bytes: &comp,
            length: MemoryLayout<CompositeParams>.stride
        )
    }

    private func encodeMicroContrast(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params { var amount: Float; var radiusPx: Float; var edgeThreshold: Float }
        var p = Params(
            amount: Float(params.double("amount", default: 0.65)),
            radiusPx: Float(params.double("radius", default: 2.0)),
            edgeThreshold: Float(params.double("edgeThreshold", default: params.double("threshold", default: 0.05)))
        )
        try dispatchCompute(
            name: "micro_contrast_sharpen_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeDirectionalOrZoomBlur(
        context: inout RenderContext,
        effectID: String,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var mode: Int32
            var angleRad: Float
            var lengthPx: Float
            var centerUV: SIMD2<Float>
            var amount: Float
            var samples: Int32
        }
        let center = params.values["center"]?.vec2Value ?? .init(x: 0.5, y: 0.5)
        let mode: Int32 = {
            if effectID == "blur.directional" { return 0 }
            return params.string("mode", default: "zoom") == "spin" ? 2 : 1
        }()
        var p = Params(
            mode: mode,
            angleRad: Float(params.double("direction", default: 0) * .pi / 180.0),
            lengthPx: Float(params.double("length", default: 20)),
            centerUV: SIMD2(Float(center.x), Float(center.y)),
            amount: Float(params.double("amount", default: 25)),
            samples: context.isExporting ? 20 : 10
        )
        try dispatchCompute(
            name: "blur_directional_zoom_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeColorAdjust(
        context: inout RenderContext,
        effectID: String,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var exposureEV: Float
            var offset: Float
            var gamma: Float
            var brightness: Float
            var contrast: Float
            var saturation: Float
            var temperature: Float
            var vignetteAmount: Float
            var vignetteMidpoint: Float
            var vignetteFeather: Float
            var invertBlend: Float
            var grainAmount: Float
            var grainSize: Float
            var timeSeed: Float
        }
        var p = Params(
            exposureEV: effectID == "color.exposure" ? Float(params.double("exposure", default: 0)) : 0,
            offset: effectID == "color.exposure" ? Float(params.double("offset", default: 0)) : 0,
            gamma: effectID == "color.exposure" ? Float(params.double("gamma", default: 1)) : 1,
            brightness: effectID == "color.basic" ? Float(params.double("brightness", default: 0)) : 0,
            contrast: effectID == "color.basic" ? Float(params.double("contrast", default: 1)) : 1,
            saturation: effectID == "color.basic" ? Float(params.double("saturation", default: 1)) : 1,
            temperature: effectID == "color.basic" ? Float(params.double("temperature", default: 0)) : 0,
            vignetteAmount: effectID == "stylize.vignette" ? Float(params.double("amount", default: 0.35)) : 0,
            vignetteMidpoint: Float(params.double("midpoint", default: 0.55)),
            vignetteFeather: Float(params.double("feather", default: 0.4)),
            invertBlend: effectID == "stylize.invert" ? Float(params.double("blend", default: 100) / 100.0) : 0,
            grainAmount: effectID == "stylize.film_grain" ? Float(params.double("amount", default: 0.08)) : 0,
            grainSize: Float(params.double("size", default: 1.0)),
            timeSeed: Float(context.evaluationTimeSeconds * 30.0)
        )
        try dispatchCompute(
            name: "color_adjust_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodePixelMotionBlur(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        guard let motionTex = context.motionVectors else {
            return
        }
        struct Params { var blurAmount: Float; var sensitivity: Float; var samples: Int32 }
        var p = Params(
            blurAmount: Float(params.double("blurAmount", default: 0.5)),
            sensitivity: Float(params.double("sensitivity", default: 70)),
            samples: context.isExporting ? 16 : 8
        )
        try dispatchCompute(
            name: "pixel_motion_blur_kernel",
            context: context,
            textures: [input, motionTex, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func dispatchCompute(
        name: String,
        context: RenderContext,
        textures: [any MTLTexture],
        bytes: UnsafeRawPointer,
        length: Int
    ) throws {
        guard let encoder = context.commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.label = name
        encoder.setComputePipelineState(try pipeline(named: name))
        for (idx, tex) in textures.enumerated() {
            encoder.setTexture(tex, index: idx)
        }
        encoder.setBytes(bytes, length: length, index: 0)
        let target = textures.last ?? textures[0]
        let threadsPerGroup = MTLSize(width: 16, height: 16, depth: 1)
        let threadsPerGrid = MTLSize(width: target.width, height: target.height, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()
    }
}
#endif
