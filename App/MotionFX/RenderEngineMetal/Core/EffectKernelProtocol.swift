import Foundation
import CurveMath
import EditorCore
import EffectRegistry

#if canImport(Metal)
@preconcurrency import Metal
#if canImport(MetalFX)
import MetalFX
#endif

public struct RenderContext {
    public let device: any MTLDevice
    public let commandBuffer: any MTLCommandBuffer
    public let library: any MTLLibrary
    public let texturePool: TexturePool
    public let evaluationTimeSeconds: Double
    public let fps: Double
    public let isExporting: Bool
    public let motionVectors: (any MTLTexture)?
    public let lutTextures: [String: SendableTextureBox]
    public let lutDomains: [String: LUTDomain]
    var interactivePlayback = false
    var sampleRequest: CanvasSampleRequest?
    var samplePatch: SendableTextureBox?
    public var borrowedTextures: [any MTLTexture] = []

    public init(
        device: any MTLDevice,
        commandBuffer: any MTLCommandBuffer,
        library: any MTLLibrary,
        texturePool: TexturePool,
        evaluationTimeSeconds: Double,
        fps: Double,
        isExporting: Bool,
        motionVectors: (any MTLTexture)? = nil,
        lutTextures: [String: SendableTextureBox] = [:],
        lutDomains: [String: LUTDomain] = [:]
    ) {
        self.device = device
        self.commandBuffer = commandBuffer
        self.library = library
        self.texturePool = texturePool
        self.evaluationTimeSeconds = evaluationTimeSeconds
        self.fps = fps
        self.isExporting = isExporting
        self.motionVectors = motionVectors
        self.lutTextures = lutTextures
        self.lutDomains = lutDomains
    }

    // Only reuse tracked private textures after their last encoder in this command buffer.
    // Keep them out of the shared pool until GPU completion.
    private(set) var scratch: [any MTLTexture] = []
    mutating func releaseScratch(since mark: Int, keeping output: any MTLTexture) {
        for i in (mark..<borrowedTextures.count).reversed() where borrowedTextures[i] !== output {
            scratch.append(borrowedTextures.remove(at: i))
        }
    }

    public mutating func borrowTexture(width: Int, height: Int, format: MTLPixelFormat = .rgba16Float) throws -> any MTLTexture {
        if let i = scratch.lastIndex(where: { $0.width == width && $0.height == height && $0.pixelFormat == format }) {
            let tex = scratch.remove(at: i)
            borrowedTextures.append(tex)
            return tex
        }
        let tex = try texturePool.checkout(width: width, height: height, pixelFormat: format)
        borrowedTextures.append(tex)
        return tex
    }

    /// 依資源鍵值查詢已載入的 3D LUT 紋理（容錯大小寫）。
    public func lutTexture(for key: String) -> (any MTLTexture)? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let hit = lutTextures[trimmed] { return hit.texture }
        if let hit = lutTextures[trimmed.lowercased()] { return hit.texture }
        if let hit = lutTextures[trimmed.uppercased()] { return hit.texture }
        return nil
    }

    /// 依資源鍵值查詢 3D LUT 值域範圍（容錯大小寫，未指定時回傳 `[0, 1]`）。
    public func lutDomain(for key: String) -> LUTDomain {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unit }
        if let hit = lutDomains[trimmed] { return hit }
        if let hit = lutDomains[trimmed.lowercased()] { return hit }
        if let hit = lutDomains[trimmed.uppercased()] { return hit }
        return .unit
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

/// 統一管理 ComputePipelineState 快取與全部影像特效 Kernel 的分派註冊表（`time.optical_flow_retime` 走時間補幀管線）。
public final class MetalEffectKernelRegistry: @unchecked Sendable {
    private let device: any MTLDevice
    private let library: any MTLLibrary
    private var pipelineCache: [String: any MTLComputePipelineState] = [:]
    #if canImport(MetalFX)
    private let metalFXSpatial: MetalFXSpatialUpscaler
    #endif

    public init(device: any MTLDevice, library: any MTLLibrary) {
        self.device = device
        self.library = library
        #if canImport(MetalFX)
        self.metalFXSpatial = MetalFXSpatialUpscaler(device: device)
        #endif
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

    /// 套用 GPU 特效。變速在解碼時處理，逐字動畫由 Core Text 排版後交給 RenderActor 混合。
    public func applyEffect(
        context: inout RenderContext,
        effectID: String,
        params: EvaluatedEffectParams,
        previousParams: EvaluatedEffectParams? = nil,
        history: [SendableTextureBox] = [],
        transitionSource: (any MTLTexture)? = nil,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws -> Bool {
        if let style = TransitionStyle(rawValue: effectID) {
            let mode = params.string("mode")
            if mode == "雙圖層" && transitionSource == nil { return false }
            return try encodeTransition(style, params, previous: previousParams, context: context, from: transitionSource ?? input,
                                        to: input, output: output)
        }
        switch effectID {
        case "fx.echo":
            guard !history.isEmpty else { return false }
            var samples: [any MTLTexture] = []
            for box in history.prefix(4) {
                let ratio = Double(input.width)/Double(box.texture.width)
                samples.append(try linearSource(box,scale: ratio,context: &context))
            }
            var args = SIMD2<Float>(Float(samples.count), Float(min(100, max(0,params.double("decay")))/100))
            while samples.count < 4 { samples.append(input) }
            try dispatchCompute(name: "echo_kernel", context: context, textures: [input] + samples + [output],
                                bytes: &args, length: MemoryLayout.size(ofValue: args))
            return true
        case "fx.light_sweep":
            let args = [SIMD4<Float>(Float(params.double("progress")/100), Float(params.double("direction") * .pi/180),
                                     Float(params.double("intensity")/100), Float(params.double("width")/100)),
                        SIMD4<Float>(Float(params.double("warmth")/100),0,0,0)]
            try args.withUnsafeBytes { bytes in
                try dispatchCompute(name: "light_sweep_kernel", context: context, textures: [input,output],
                                    bytes: bytes.baseAddress!, length: bytes.count)
            }
            return true
        case "transition.zoom", "transition.spin", "transition.dissolve", "transition.luma":
            let mode = params.string("mode")
            if mode == "雙圖層" && transitionSource == nil { return false }
            func number(_ key: String, _ fallback: Double, _ limits: ClosedRange<Double>) -> Float {
                let x = params.double(key, default: fallback)
                return Float(min(limits.upperBound, max(limits.lowerBound, x.isFinite ? x : fallback)))
            }
            let motion = effectID == "transition.zoom" || effectID == "transition.spin"
            let p = number("progress", 50, 0...100) / 100
            let zoom = motion ? 1 + number("zoom", 0, -80...500) / 100 : 1
            let angle = motion ? number("rotation", 0, -720...720) * .pi / 180 : 0
            let blur = motion ? number("blur", 0, 0...100) / 100 : 0
            let edge = Self.wrapModeCode(params.string("edgeMode"))
            var data = [
                SIMD4<Float>(p, log(zoom), angle, blur),
                SIMD4<Float>(number("centerX", 50, 0...100)/100, number("centerY", 50, 0...100)/100,
                             Float(edge), mode == "雙圖層" ? 2 : (mode == "出場" ? 1 : 0)),
                SIMD4<Float>(effectID == "transition.luma" ? number("softness", 20, 1...100)/100 : 0, 0, 0, 0)
            ]
            try data.withUnsafeMutableBufferPointer { buffer in
                try dispatchCompute(name: "layer_transition_kernel", context: context,
                                    textures: [transitionSource ?? input, input, output],
                                    bytes: buffer.baseAddress!, length: 3 * MemoryLayout<SIMD4<Float>>.stride)
            }
            return true
        case "distort.turbulent_displace":
            try encodeTurbulentDisplace(context: &context, params: params, input: input, output: output)
            return true
        case "distort.motion_tile":
            try encodeMotionTile(context: &context, params: params, input: input, output: output)
            return true
        case "distort.optics_compensation":
            try encodeOpticsCompensation(context: &context, params: params, input: input, output: output)
            return true
        case "distort.transform":
            try encodeEffectTransform(
                context: &context,
                params: params,
                previousParams: previousParams,
                input: input,
                output: output
            )
            return true
        case "fx.motion_curve_blur":
            try encodeMotionCurveBlur(
                context: &context,
                params: params,
                previousParams: previousParams,
                input: input,
                output: output
            )
            return true
        case "fx.multi_octave_shake":
            try encodeMultiOctaveShake(context: &context, params: params, input: input, output: output)
            return true
        case "fx.chromatic_warp":
            try encodeChromaticWarp(context: &context, params: params, input: input, output: output)
            return true
        case "blur.gaussian":
            try encodeGaussianBlur(context: &context, params: params, input: input, output: output)
            return true
        case "blur.directional", "blur.zoom_radial":
            try encodeDirectionalOrZoomBlur(context: &context, effectID: effectID, params: params, input: input, output: output)
            return true
        case "blur.unsharp_mask":
            try encodeMicroContrast(context: &context, effectID: effectID, params: params, input: input, output: output)
            return true
        case "fx.micro_contrast_sharpen":
            try encodeMicroContrast(context: &context, effectID: effectID, params: params, input: input, output: output)
            return true
        case "fx.pixel_motion_blur":
            return try encodePixelMotionBlur(context: &context, params: params, input: input, output: output)
        case "color.exposure", "color.basic", "stylize.vignette", "stylize.film_grain", "stylize.invert":
            try encodeColorAdjust(context: &context, effectID: effectID, params: params, input: input, output: output)
            return true
        case "color.hsl":
            try encodeColorHSL(context: &context, params: params, input: input, output: output)
            return true
        case "color.lut":
            return try encodeLUT3D(context: &context, params: params, input: input, output: output)
        case "fx.color_wheels":
            try encodeColorWheels(context: &context, params: params, input: input, output: output)
            return true
        case "fx.deep_bloom", "fx.prism_glow":
            try encodeDeepBloom(context: &context, params: params, input: input, output: output)
            return true
        case "fx.optical_glow":
            try encodeOpticalGlow(context: &context, params: params, input: input, output: output)
            return true
        case "fx.exposure_flicker":
            try encodeExposureFlicker(context: &context, params: params, input: input, output: output)
            return true
        case "generate.fill":
            try encodeGenerateFill(context: &context, params: params, input: input, output: output)
            return true
        case "key.chroma":
            try encodeChromaKey(context: &context, params: params, input: input, output: output)
            return true
        case "upscale.fsr1":
            try encodeLayerFSR1(context: &context, params: params, input: input, output: output)
            return true
        case "upscale.metalfx":
            try encodeLayerMetalFX(context: &context, params: params, input: input, output: output)
            return true
        default:
            return try encodeCreativeEffect(context: context, effectID: effectID, params: params,
                                            input: input, output: output)
        }
    }

    // Each uniform layout mirrors the corresponding struct in CreativeEffects.metal.
    private func encodeCreativeEffect(
        context: RenderContext, effectID: String, params: EvaluatedEffectParams,
        input: any MTLTexture, output: any MTLTexture
    ) throws -> Bool {
        guard let descriptor = EffectRegistry.shared.descriptor(for: effectID) else { return false }

        func run<P: BitwiseCopyable>(_ name: String, _ uniforms: P) throws -> Bool {
            var buffer = uniforms
            try dispatchCompute(name: name, context: context, textures: [input, output],
                                bytes: &buffer, length: MemoryLayout<P>.stride)
            return true
        }

        // Imported projects and Bézier overshoot can exceed the UI slider bounds.
        func value(_ key: String) -> Float {
            guard let spec = descriptor.parameters.first(where: { $0.key == key }) else { return 0 }
            let fallback = spec.defaultValue.doubleValue ?? 0
            let v = params.double(key, default: fallback)
            return Float(min(max(v.isFinite ? v : fallback, spec.minValue ?? fallback), spec.maxValue ?? fallback))
        }
        func percent(_ key: String) -> Float { value(key) * 0.01 }
        func radians(_ key: String) -> Float { value(key) * (.pi / 180) }
        func color(_ key: String) -> SIMD4<Float> {
            let c = params.values[key]?.colorValue ?? .white
            return SIMD4(Self.srgbToLinear(Float(c.r)), Self.srgbToLinear(Float(c.g)),
                         Self.srgbToLinear(Float(c.b)), Float(min(max(c.a, 0), 1)))
        }
        func center() -> SIMD2<Float> {
            let c = params.values["center"]?.vec2Value ?? Vec2(x: 0.5, y: 0.5)
            return SIMD2(Float(min(max(c.x, 0), 1)), Float(min(max(c.y, 0), 1)))
        }
        let time = Float(context.evaluationTimeSeconds)
        let edge = Self.wrapModeCode(params.string("edgeMode"))

        switch effectID {
        case "distort.kaleidoscope", "distort.mirror", "distort.vortex":
            struct Fold {
                var center: SIMD2<Float>
                var angle, scale, sectors, mix: Float
                var mode, edge: Int32
            }
            let kind: Int32 = effectID == "distort.kaleidoscope" ? 0 : (effectID == "distort.mirror" ? 1 : 2)
            return try run("polar_fold_kernel", Fold(center: center(), angle: radians("angle"),
                scale: percent(kind == 2 ? "radius" : "zoom"), sectors: value("segments").rounded(),
                mix: percent("blend"), mode: kind, edge: edge))
        case "stylize.emboss", "stylize.posterize", "stylize.glow_edges":
            struct Ink {
                var tint: SIMD4<Float>
                var angle, width, strength, levels, original, mix: Float
                var mode: Int32
            }
            let kind: Int32 = effectID == "stylize.emboss" ? 0 : (effectID == "stylize.posterize" ? 1 : 2)
            return try run("graphic_ink_kernel", Ink(tint: color("tint"), angle: radians("angle"),
                width: value("width"), strength: value("strength"), levels: value("levels").rounded(),
                original: percent("original"), mix: percent("blend"), mode: kind))
        case "distort.wave_warp":
            struct Wave {
                var height, wavelength, direction, cycles, pinning: Float
                var shape, edge: Int32
            }
            let shape: Int32 = switch params.string("waveType") {
            case "square": 1
            case "triangle": 2
            case "noise": 3
            default: 0
            }
            return try run("wave_warp_kernel", Wave(
                height: value("height"), wavelength: value("width"), direction: radians("direction"),
                cycles: value("phase") / 360 - time * value("speed"), pinning: percent("pinning"),
                shape: shape, edge: edge))
        case "distort.spherize":
            struct Sphere {
                var center: SIMD2<Float>
                var radius, amount: Float
                var edge: Int32
            }
            return try run("spherize_kernel", Sphere(center: center(), radius: percent("radius"),
                                                     amount: percent("amount"), edge: edge))
        case "color.levels":
            struct Levels {
                var inputBlack, inputWhite, gamma, outputBlack, outputWhite, blend: Float
                var channel: Int32
            }
            let channel: Int32 = switch params.string("channel") {
            case "R": 0
            case "G": 1
            case "B": 2
            default: -1
            }
            return try run("levels_kernel", Levels(
                inputBlack: value("inputBlack"), inputWhite: value("inputWhite"), gamma: value("gamma"),
                outputBlack: value("outputBlack"), outputWhite: value("outputWhite"),
                blend: percent("blend"), channel: channel))
        case "color.tint", "color.tritone":
            struct ToneMap {
                var shadows, midtones, highlights: SIMD4<Float>
                var pivot, blend: Float
            }
            let tri = effectID == "color.tritone"
            return try run("tone_map_kernel", ToneMap(
                shadows: color("shadows"), midtones: tri ? color("midtones") : .zero,
                highlights: color("highlights"), pivot: tri ? value("pivot") : 0, blend: percent("blend")))
        case "stylize.mosaic":
            struct Mosaic {
                var counts: SIMD2<Float>
                var blend: Float
                var sharp: Int32
            }
            return try run("mosaic_kernel", Mosaic(
                counts: SIMD2(value("horizontal").rounded(), value("vertical").rounded()),
                blend: percent("blend"), sharp: params.bool("sharp") ? 1 : 0))
        case "stylize.find_edges":
            struct Edges {
                var width, gain, blend: Float
                var invert: Int32
            }
            return try run("find_edges_kernel", Edges(width: value("width"), gain: value("gain"),
                                                      blend: percent("blend"), invert: params.bool("invert") ? 1 : 0))
        case "key.color_mask":
            struct ColorMask {
                var target, replacement: SIMD4<Float>
                var hue, saturation, brightness, softness, choke, despill, blend: Float
                var space, mode, invert: Int32
            }
            let space = params.string("colorSpace")
            let mode: Int32 = switch params.string("outputMode") {
            case "colorIsolation": 1
            case "mattePreview": 2
            case "replaceTint": 3
            default: 0
            }
            return try run("color_mask_kernel", ColorMask(
                target: color("targetColor"), replacement: color("replaceColor"),
                hue: value("hueTolerance") / 180, saturation: percent("satTolerance"),
                brightness: percent("lumaTolerance"), softness: percent("softness"),
                choke: value("choke"), despill: percent("despill"), blend: percent("blend"),
                space: space == "rgb" ? 1 : (space == "chroma" ? 2 : 0),
                mode: mode, invert: params.bool("invert") ? 1 : 0))
        case "stylize.threshold", "key.luma":
            struct Matte {
                var threshold, softness, blend: Float
                var mode: Int32
            }
            let key = effectID == "key.luma"
            return try run("luma_matte_kernel", Matte(
                threshold: value(key ? "threshold" : "level"), softness: value(key ? "feather" : "softness"),
                blend: percent("blend"), mode: key ? (params.string("remove") == "brighter" ? 2 : 1) : 0))
        case "fx.star_glint":
            struct Glint {
                var threshold, brightness, size, angle, dispersion: Float
                var points: Int32
            }
            let points = params.string("points")
            return try run("star_glint_kernel", Glint(
                threshold: value("threshold"), brightness: value("brightness"), size: value("size"),
                angle: radians("angle"), dispersion: percent("dispersion"),
                points: points == "8" ? 8 : (points == "6" ? 6 : 4)))
        case "fx.volumetric_rays":
            struct Rays {
                var tint: SIMD4<Float>
                var center: SIMD2<Float>
                var threshold, length, brightness, falloff: Float
                var taps: Int32
            }
            return try run("volumetric_rays_kernel", Rays(
                tint: color("tint"), center: center(), threshold: value("threshold"),
                length: percent("length"), brightness: value("brightness"), falloff: value("falloff"),
                taps: context.interactivePlayback ? 16 : 32))
        case "fx.crt_scanlines":
            struct Scanlines {
                var spacing, thickness, sharpness, phase, opacity: Float
            }
            return try run("crt_scanlines_kernel", Scanlines(
                spacing: value("spacing"), thickness: percent("thickness"), sharpness: value("sharpness"),
                phase: time * value("speed"), opacity: percent("opacity")))
        case "fx.digital_glitch":
            struct Glitch {
                var intensity, blockSize, rgbOffset, frame, seed: Float
                var edge: Int32
            }
            return try run("digital_glitch_kernel", Glitch(
                intensity: percent("intensity"), blockSize: value("blockSize"), rgbOffset: value("rgbOffset"),
                frame: floor(time * value("frameRate")), seed: value("seed"), edge: edge))
        case "fx.vhs_tape":
            struct Tape {
                var chromaShift, tracking, noise, blur, wobble, seed, time, blend: Float
            }
            return try run("vhs_tape_kernel", Tape(
                chromaShift: value("chromaShift"), tracking: percent("tracking"), noise: percent("noise"),
                blur: value("blur"), wobble: value("wobble"), seed: value("seed"), time: time, blend: percent("blend")))
        case "fx.film_halation", "fx.pro_diffusion":
            struct Scatter {
                var tint: SIMD4<Float>
                var radius, strength, threshold, shadowLift, warmth: Float
            }
            let film = effectID == "fx.film_halation"
            return try run("film_scatter_kernel", Scatter(
                tint: film ? color("tint") : .zero, radius: value("radius"),
                strength: film ? value("strength") * percent("blend") : percent("strength"),
                threshold: film ? value("threshold") : -1,
                shadowLift: film ? 0 : value("shadowLift"), warmth: film ? 0 : value("warmth")))
        case "fx.chromatic_displacement":
            struct ChromaticDisp {
                var center: SIMD2<Float>
                var displacement, spread, softness, angle, blend: Float
                var mapSource, samples, edge: Int32
            }
            let mapCode: Int32 = switch params.string("mapSource") {
            case "radial": 1
            case "edges": 2
            default: 0
            }
            return try run("chromatic_displacement_kernel", ChromaticDisp(
                center: center(),
                displacement: value("displacement"),
                spread: percent("spread"),
                softness: value("softness"),
                angle: radians("angle"),
                blend: percent("blend"),
                mapSource: mapCode,
                samples: Int32(value("samples").rounded()),
                edge: edge
            ))
        case "fx.lens_flare":
            struct LensFlare {
                var tint: SIMD4<Float>
                var streakTint: SIMD4<Float>
                var source: SIMD2<Float>
                var brightness, scale, streak, ghosts, halo, angle, blend: Float
                var blades: Int32
            }
            let rawSource = params.values["source"]?.vec2Value ?? Vec2(x: 0.32, y: 0.28)
            let sx = rawSource.x.isFinite ? rawSource.x : 0.32
            let sy = rawSource.y.isFinite ? rawSource.y : 0.28
            let bladeCode: Int32 = switch params.string("blades") {
            case "8": 8
            case "circle": 0
            default: 6
            }
            return try run("real_lens_flare_kernel", LensFlare(
                tint: color("tint"),
                streakTint: color("streakTint"),
                source: SIMD2(Float(sx), Float(sy)),
                brightness: value("brightness"),
                scale: percent("scale"),
                streak: percent("streak"),
                ghosts: percent("ghosts"),
                halo: percent("halo"),
                angle: radians("angle"),
                blend: percent("blend"),
                blades: bladeCode
            ))
        case "fx.planar_reflection":
            struct Reflection {
                var tint: SIMD4<Float>
                var floorY, gap, opacity, falloff, blur, ripple, rippleFreq, time, blend: Float
                var _pad0, _pad1, _pad2: Int32
            }
            return try run("planar_reflection_kernel", Reflection(
                tint: color("tint"),
                floorY: percent("floorY"),
                gap: value("gap"),
                opacity: percent("opacity"),
                falloff: percent("falloff"),
                blur: value("blur"),
                ripple: value("ripple"),
                rippleFreq: value("rippleFreq"),
                time: time,
                blend: percent("blend"),
                _pad0: 0, _pad1: 0, _pad2: 0
            ))
        case "fx.drop_shadow_3d":
            struct Shadow {
                var color: SIMD4<Float>
                var angle, distance, softness, skew, scaleY, opacity: Float
                var shadowOnly, _pad: Int32
            }
            return try run("perspective_shadow_kernel", Shadow(
                color: color("color"),
                angle: radians("angle"),
                distance: value("distance"),
                softness: value("softness"),
                skew: radians("skew"),
                scaleY: percent("scaleY"),
                opacity: percent("opacity"),
                shadowOnly: params.bool("shadowOnly") ? 1 : 0,
                _pad: 0
            ))
        case "fx.heat_distortion":
            struct Heat {
                var intensity, scale, speed, angle, heatBlur, shimmer, seed, time, blend: Float
                var edge: Int32
            }
            return try run("heat_distortion_kernel", Heat(
                intensity: value("intensity"),
                scale: value("scale"),
                speed: value("speed"),
                angle: radians("angle"),
                heatBlur: value("heatBlur"),
                shimmer: percent("shimmer"),
                seed: value("seed"),
                time: time,
                blend: percent("blend"),
                edge: edge
            ))
        case "fx.cinema_mojo":
            struct Mojo {
                var mojo, skinProtect, warmth, tint, punch, fade, bleach, blend: Float
            }
            return try run("cinema_mojo_kernel", Mojo(
                mojo: percent("mojo"),
                skinProtect: percent("skinProtect"),
                warmth: percent("warmth"),
                tint: percent("tint"),
                punch: percent("punch"),
                fade: percent("fade"),
                bleach: percent("bleach"),
                blend: percent("blend")
            ))
        case "fx.film_emulation":
            struct Film {
                var strength, contrast, fade, warmth, grain, grainSize, vignette, seed, time, blend: Float
                var stock: Int32
            }
            let stockCode: Int32 = switch params.string("stock") {
            case "fuji3510": 1
            case "portra": 2
            case "bleach": 3
            case "bw_tri_x": 4
            default: 0
            }
            return try run("film_emulation_kernel", Film(
                strength: percent("strength"),
                contrast: percent("contrast"),
                fade: percent("fade"),
                warmth: percent("warmth"),
                grain: percent("grain"),
                grainSize: value("grainSize"),
                vignette: percent("vignette"),
                seed: value("seed"),
                time: time,
                blend: percent("blend"),
                stock: stockCode
            ))
        case "fx.skin_retouch":
            struct Skin {
                var smooth, radius, detailPreserve, skinHue, skinRange, evenness, warmth, blend: Float
                var showMask: Int32
            }
            return try run("skin_retouch_kernel", Skin(
                smooth: percent("smooth"),
                radius: value("radius"),
                detailPreserve: percent("detailPreserve"),
                skinHue: radians("skinHue"),
                skinRange: percent("skinRange"),
                evenness: percent("evenness"),
                warmth: percent("warmth"),
                blend: percent("blend"),
                showMask: params.bool("showMask") ? 1 : 0
            ))
        case "fx.film_renoiser":
            struct Renoiser {
                var amount, size, shadowGrain, midtoneGrain, highlightGrain, colorAmount, sharpen, seed, time, blend: Float
            }
            return try run("film_renoiser_kernel", Renoiser(
                amount: percent("amount"),
                size: value("size"),
                shadowGrain: percent("shadowGrain"),
                midtoneGrain: percent("midtoneGrain"),
                highlightGrain: percent("highlightGrain"),
                colorAmount: percent("colorAmount"),
                sharpen: percent("sharpen"),
                seed: value("seed"),
                time: time,
                blend: percent("blend")
            ))
        case "fx.colorista_grade":
            struct Colorista {
                var shadowColor, midtoneColor, highlightColor: SIMD4<Float>
                var zoneStrength, temperature, tint, pop, saturation, highlightRoll, blend: Float
                var _pad: Int32
            }
            return try run("colorista_grade_kernel", Colorista(
                shadowColor: color("shadowColor"),
                midtoneColor: color("midtoneColor"),
                highlightColor: color("highlightColor"),
                zoneStrength: percent("zoneStrength"),
                temperature: percent("temperature"),
                tint: percent("tint"),
                pop: percent("pop"),
                saturation: percent("saturation"),
                highlightRoll: percent("highlightRoll"),
                blend: percent("blend"),
                _pad: 0
            ))
        case "fx.vintage_misfire":
            struct Misfire {
                var scratches, dust, flicker, gateWeave, fading, vignette, frame, seed, blend: Float
            }
            return try run("vintage_misfire_kernel", Misfire(
                scratches: percent("scratches"),
                dust: percent("dust"),
                flicker: percent("flicker"),
                gateWeave: value("gateWeave"),
                fading: percent("fading"),
                vignette: percent("vignette"),
                frame: floor(time * value("frameRate")),
                seed: value("seed"),
                blend: percent("blend")
            ))
        case "fx.uni_ecto":
            struct Ecto {
                var innerColor, outerColor: SIMD4<Float>
                var glow, radius, turbulence, speed, originalMix, seed, time, blend: Float
                var sourceMode, _pad0, _pad1, _pad2: Int32
            }
            let srcMode: Int32 = switch params.string("sourceMode") {
            case "alpha": 1
            case "luma": 2
            default: 0
            }
            return try run("uni_ecto_kernel", Ecto(
                innerColor: color("innerColor"),
                outerColor: color("outerColor"),
                glow: value("glow"),
                radius: value("radius"),
                turbulence: percent("turbulence"),
                speed: value("speed"),
                originalMix: percent("originalMix"),
                seed: value("seed"),
                time: time,
                blend: percent("blend"),
                sourceMode: srcMode,
                _pad0: 0, _pad1: 0, _pad2: 0
            ))
        case "fx.uni_holomatrix":
            struct Holomatrix {
                var tint: SIMD4<Float>
                var colorize, scanlines, lineDensity, glitch, flicker, ghosting, speed, seed, time, blend: Float
                var _pad0, _pad1: Int32
            }
            return try run("uni_holomatrix_kernel", Holomatrix(
                tint: color("tint"),
                colorize: percent("colorize"),
                scanlines: percent("scanlines"),
                lineDensity: value("lineDensity"),
                glitch: percent("glitch"),
                flicker: percent("flicker"),
                ghosting: value("ghosting"),
                speed: value("speed"),
                seed: value("seed"),
                time: time,
                blend: percent("blend"),
                _pad0: 0, _pad1: 0
            ))
        case "fx.uni_retrograde":
            struct Retrograde {
                var colorAge, grain, edgeBlur, frameBorder, jitter, lightLeak, seed, time, blend: Float
                var format: Int32
            }
            let fmt: Int32 = switch params.string("format") {
            case "8mm": 1
            case "16mm": 2
            default: 0
            }
            return try run("uni_retrograde_kernel", Retrograde(
                colorAge: percent("colorAge"),
                grain: percent("grain"),
                edgeBlur: percent("edgeBlur"),
                frameBorder: percent("frameBorder"),
                jitter: value("jitter"),
                lightLeak: percent("lightLeak"),
                seed: value("seed"),
                time: time,
                blend: percent("blend"),
                format: fmt
            ))
        case "fx.uni_prism_displacement":
            struct PrismDisp {
                var center: SIMD2<Float>
                var facets, refraction, dispersion, angle, softness, blend: Float
                var style, edge: Int32
            }
            let styleCode: Int32 = switch params.string("style") {
            case "radial": 1
            case "diamond": 2
            default: 0
            }
            return try run("uni_prism_displacement_kernel", PrismDisp(
                center: center(),
                facets: value("facets"),
                refraction: value("refraction"),
                dispersion: percent("dispersion"),
                angle: radians("angle"),
                softness: percent("softness"),
                blend: percent("blend"),
                style: styleCode,
                edge: edge
            ))
        case "fx.uni_chromatic_aberration":
            struct ChromaAb {
                var center: SIMD2<Float>
                var amount, falloff, twist, edgeBlur, redShift, blueShift, blend: Float
                var edge: Int32
            }
            return try run("uni_chromatic_aberration_kernel", ChromaAb(
                center: center(),
                amount: percent("amount"),
                falloff: percent("falloff"),
                twist: percent("twist"),
                edgeBlur: value("edgeBlur"),
                redShift: value("redShift"),
                blueShift: value("blueShift"),
                blend: percent("blend"),
                edge: edge
            ))
        case "fx.uni_finisher":
            struct Finisher {
                var denoise, detail, radius, clarity, vibrance, shadowRecover, blend: Float
            }
            return try run("uni_finisher_kernel", Finisher(
                denoise: percent("denoise"),
                detail: percent("detail"),
                radius: value("radius"),
                clarity: percent("clarity"),
                vibrance: percent("vibrance"),
                shadowRecover: percent("shadowRecover"),
                blend: percent("blend")
            ))
        default:
            return false
        }
    }

    func encodeSample(context: RenderContext, input: any MTLTexture, uv: Vec2) throws -> SendableTextureBox? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 9, height: 9, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderWrite]
        guard let patch = context.device.makeTexture(descriptor: desc) else { return nil }
        var coords = SIMD2(Float(uv.x), Float(uv.y))
        try dispatchCompute(name: "picker_patch_kernel", context: context, textures: [input, patch],
                            bytes: &coords, length: MemoryLayout<SIMD2<Float>>.stride)
        return SendableTextureBox(patch)
    }

    func encodeEffectBlend(context: RenderContext, before: any MTLTexture, after: any MTLTexture,
                           mask: (any MTLTexture)?, opacity: Float, output: any MTLTexture) throws {
        struct Params { var opacity: Float; var hasMask: Int32 }
        var p = Params(opacity: opacity, hasMask: mask == nil ? 0 : 1)
        try dispatchCompute(name: "effect_mask_blend_kernel", context: context,
                            textures: [before, after, mask ?? before, output],
                            bytes: &p, length: MemoryLayout<Params>.stride)
    }

    /// 供 `RenderActor` 套用柵格化後的遮罩紋理（Premultiplied Alpha）。
    public func encodeMaskApply(
        context: RenderContext,
        layer: any MTLTexture,
        mask: any MTLTexture,
        output: any MTLTexture,
        opacityMultiplier: Float = 1.0,
        invertMask: Bool = false
    ) throws {
        struct Params {
            var opacityMultiplier: Float
            var invertMask: Int32
        }
        var p = Params(opacityMultiplier: opacityMultiplier, invertMask: invertMask ? 1 : 0)
        try dispatchCompute(
            name: "mask_apply_kernel",
            context: context,
            textures: [layer, mask, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    /// 以雙線性縮放拷貝／格式轉換紋理（重用 `effect_transform_kernel` 單位變換）。
    func linearSource(_ box: SendableTextureBox, scale: Double, context: inout RenderContext) throws -> any MTLTexture {
        guard let chroma = box.chroma else { return box.texture }
        let dest = try context.borrowTexture(width: max(1,Int((Double(box.texture.width)*scale).rounded())),
                                             height: max(1,Int((Double(box.texture.height)*scale).rounded())))
        var coefficients = box.yuvCoefficients
        try dispatchCompute(name: "nv12_linear_kernel",context: context,textures: [box.texture,chroma,dest],
                            bytes: &coefficients,length: MemoryLayout<SIMD4<Float>>.stride)
        return dest
    }

    public func encodeIdentityResample(
        context: RenderContext,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var posStart: SIMD2<Float>
            var posEnd: SIMD2<Float>
            var scaleStart: SIMD2<Float>
            var scaleEnd: SIMD2<Float>
            var anchorOffset: SIMD2<Float>
            var rotRadStart: Float
            var rotRadEnd: Float
            var opacityStart: Float
            var opacityEnd: Float
            var shutterScale: Float
            var skewTan: Float
            var samples: Int32
            var edgeMode: Int32
        }
        var p = Params(
            posStart: .zero,
            posEnd: .zero,
            scaleStart: SIMD2(1, 1),
            scaleEnd: SIMD2(1, 1),
            anchorOffset: .zero,
            rotRadStart: 0,
            rotRadEnd: 0,
            opacityStart: 1,
            opacityEnd: 1,
            shutterScale: 0,
            skewTan: 0,
            samples: 1,
            edgeMode: 3
        )
        try dispatchCompute(
            name: "effect_transform_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    // MARK: - 扭曲與變形 (Distort)

    private func encodeTurbulentDisplace(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var offsetPx: SIMD2<Float>
            var resolution: SIMD2<Float>
            var mode: Int32
            var edgeMode: Int32
            var cycleEvolution: Int32
            var amountPx: Float
            var sizePx: Float
            var complexity: Float
            var evolutionRad: Float
            var aspectRatio: Float
            var randomSeed: Float
        }
        let modeStr = params.string("mode", default: "turbulent")
        let edgeStr = params.string("edgeMode", default: "reflect")
        let offset = params.values["offset"]?.vec2Value ?? .zero
        var p = Params(
            offsetPx: SIMD2(Float(offset.x), Float(offset.y)),
            resolution: SIMD2(Float(output.width), Float(output.height)),
            mode: modeStr == "bulge" ? 1 : (modeStr == "twist" ? 2 : 0),
            edgeMode: edgeStr == "clamp" ? 0 : (edgeStr == "transparent" ? 3 : 1),
            cycleEvolution: params.bool("cycleEvolution") ? 1 : 0,
            amountPx: Float(params.double("amount", default: 50)),
            sizePx: Float(params.double("size", default: 100)),
            complexity: Float(params.double("complexity", default: 2)),
            evolutionRad: Float(params.double("evolution", default: 0) * .pi / 180.0),
            aspectRatio: Float(params.double("aspectRatio", default: 1.0)),
            randomSeed: Float(params.double("randomSeed", default: 0.0))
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
            tileScale: SIMD2(
                Float(params.double("tileWidth", default: 100) / 100.0),
                Float(params.double("tileHeight", default: 100) / 100.0)
            ),
            outputScale: SIMD2(
                Float(params.double("outputWidth", default: 200) / 100.0),
                Float(params.double("outputHeight", default: 200) / 100.0)
            ),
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
            var viewCenter: SIMD2<Float>
            var fovRad: Float
            var scaleFactor: Float
            var reverseLens: Int32
            var edgeMode: Int32
        }
        let center = params.values["viewCenter"]?.vec2Value ?? .init(x: 0.5, y: 0.5)
        let edgeStr = params.string("edgeMode", default: "reflect")
        var p = Params(
            viewCenter: SIMD2(Float(center.x), Float(center.y)),
            fovRad: Float(params.double("fov", default: 0) * .pi / 180.0),
            scaleFactor: Float(max(params.double("scale", default: 100.0) / 100.0, 0.2)),
            reverseLens: params.bool("reverseLens", default: true) ? 1 : 0,
            edgeMode: Self.wrapModeCode(edgeStr)
        )
        try dispatchCompute(
            name: "optics_compensation_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeEffectTransform(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        previousParams: EvaluatedEffectParams?,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var posStart: SIMD2<Float>
            var posEnd: SIMD2<Float>
            var scaleStart: SIMD2<Float>
            var scaleEnd: SIMD2<Float>
            var anchorOffset: SIMD2<Float>
            var rotRadStart: Float
            var rotRadEnd: Float
            var opacityStart: Float
            var opacityEnd: Float
            var shutterScale: Float
            var skewTan: Float
            var samples: Int32
            var edgeMode: Int32
        }
        let posEndV = params.values["position"]?.vec2Value ?? .zero
        let scaleEndV = params.values["scale"]?.vec2Value ?? Vec2(x: 100, y: 100)
        let anchorV = params.values["anchor"]?.vec2Value ?? .zero
        let skewDeg = params.double("skew", default: 0.0)
        let skewTan = Float(tan(max(min(skewDeg, 70.0), -70.0) * .pi / 180.0))
        let rotEnd = Float(params.double("rotation", default: 0) * .pi / 180.0)
        let opEnd = Float(min(max(params.double("opacity", default: 100) / 100.0, 0.0), 1.0))

        let posStartV = previousParams?.values["position"]?.vec2Value ?? posEndV
        let scaleStartV = previousParams?.values["scale"]?.vec2Value ?? scaleEndV
        let rotStart = Float((previousParams?.double("rotation", default: params.double("rotation", default: 0)) ?? 0) * .pi / 180.0)
        let opStart = Float(min(max((previousParams?.double("opacity", default: params.double("opacity", default: 100)) ?? 100) / 100.0, 0.0), 1.0))

        let shutterAngle = params.double("shutterAngle", default: 180.0)
        let shutterScale = Float(min(max(shutterAngle / 360.0, 0.0), 2.0))
        let hasMotion = abs(posEndV.x - posStartV.x) > 0.25
            || abs(posEndV.y - posStartV.y) > 0.25
            || abs(scaleEndV.x - scaleStartV.x) > 0.05
            || abs(scaleEndV.y - scaleStartV.y) > 0.05
            || abs(rotEnd - rotStart) > 0.001
        let samples: Int32 = (hasMotion && shutterScale > 0.01) ? (context.isExporting ? 16 : 8) : 1
        let edgeStr = params.string("edgeMode", default: "transparent")

        var p = Params(
            posStart: SIMD2(Float(posStartV.x), Float(posStartV.y)),
            posEnd: SIMD2(Float(posEndV.x), Float(posEndV.y)),
            scaleStart: SIMD2(Float(scaleStartV.x / 100.0), Float(scaleStartV.y / 100.0)),
            scaleEnd: SIMD2(Float(scaleEndV.x / 100.0), Float(scaleEndV.y / 100.0)),
            anchorOffset: SIMD2(Float(anchorV.x), Float(anchorV.y)),
            rotRadStart: rotStart,
            rotRadEnd: rotEnd,
            opacityStart: opStart,
            opacityEnd: opEnd,
            shutterScale: shutterScale,
            skewTan: skewTan,
            samples: samples,
            edgeMode: Self.wrapModeCode(edgeStr)
        )
        try dispatchCompute(
            name: "effect_transform_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeMotionCurveBlur(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        previousParams: EvaluatedEffectParams?,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var shiftStart: SIMD2<Float>
            var shiftEnd: SIMD2<Float>
            var centerUV: SIMD2<Float>
            var rotateRadStart: Float
            var rotateRadEnd: Float
            var zDistStart: Float
            var zDistEnd: Float
            var blurLength: Float
            var samples: Int32
            var wrapMode: Int32
            var aspect: Float
        }
        let centerV = params.values["center"]?.vec2Value ?? Vec2(x: 0.5, y: 0.5)
        let shiftEnd = params.values["shift"]?.vec2Value ?? .zero
        let rotEndDeg = params.double("rotate", default: 0)
        let rotEnd = Float(rotEndDeg * .pi / 180.0)
        let zDistEnd = Float(max(params.double("zDist", default: 1.0), 0.05))

        // 若提供前一幀 t - 1/fps 求值結果，計算真實影格間速度差
        let shiftStart: Vec2
        let rotStart: Float
        let zDistStart: Float
        if let prev = previousParams {
            shiftStart = prev.values["shift"]?.vec2Value ?? shiftEnd
            rotStart = Float(prev.double("rotate", default: rotEndDeg) * .pi / 180.0)
            zDistStart = Float(max(prev.double("zDist", default: Double(zDistEnd)), 0.05))
        } else {
            shiftStart = .zero
            rotStart = 0
            zDistStart = 1.0
        }

        let wrapStr = params.string("wrapMode", default: "reflect")
        let wrap = Self.wrapModeCode(wrapStr)
        let requestedSamples = Int32(params.double("samples", default: context.isExporting ? 16 : 8))
        let deltaMag = abs(shiftEnd.x - shiftStart.x) + abs(shiftEnd.y - shiftStart.y)
            + Double(abs(rotEnd - rotStart)) + Double(abs(zDistEnd - zDistStart))
        let effectiveSamples: Int32 = deltaMag < 1e-4 ? 1 : (context.isExporting ? requestedSamples : min(requestedSamples, 10))

        var p = Params(
            shiftStart: SIMD2(Float(shiftStart.x), Float(shiftStart.y)),
            shiftEnd: SIMD2(Float(shiftEnd.x), Float(shiftEnd.y)),
            centerUV: SIMD2(Float(centerV.x), Float(centerV.y)),
            rotateRadStart: rotStart,
            rotateRadEnd: rotEnd,
            zDistStart: zDistStart,
            zDistEnd: zDistEnd,
            blurLength: Float(params.double("blurLength", default: 1.0)),
            samples: effectiveSamples,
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
            var phase: Float
            var wrapMode: Int32
        }
        let shutterAngle = params.double("shutterAngle", default: 180.0)
        let shutterFraction = min(max(shutterAngle / 360.0, 0.0), 1.0)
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
            shutterDuration: Float(shutterFraction / max(context.fps, 1.0)),
            aspect: Float(output.width) / max(Float(output.height), 1.0),
            phase: Float(params.double("phase", default: 0.0)),
            wrapMode: Self.wrapModeCode(params.string("wrapMode", default: "reflect"))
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
            var centerUV: SIMD2<Float>
            var amount: Float
            var angleRad: Float
            var redScale: Float
            var greenScale: Float
            var blueScale: Float
            var steps: Int32
            var wrapMode: Int32
        }
        let centerV = params.values["center"]?.vec2Value ?? Vec2(x: 0.5, y: 0.5)
        var p = Params(
            centerUV: SIMD2(Float(centerV.x), Float(centerV.y)),
            amount: Float(params.double("amount", default: 0.02)),
            angleRad: Float(params.double("angle", default: 0.0) * .pi / 180.0),
            redScale: Float(params.double("redScale", default: 1.02)),
            greenScale: Float(params.double("greenScale", default: 1.0)),
            blueScale: Float(params.double("blueScale", default: 0.98)),
            steps: Int32(params.double("steps", default: context.isExporting ? 8 : 5)),
            wrapMode: Self.wrapModeCode(params.string("wrapMode", default: "reflect"))
        )
        try dispatchCompute(
            name: "chromatic_warp_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    // MARK: - 模糊與銳化 (Blur & Sharpen)

    private func encodeGaussianBlur(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var radiusPx: Float
            var repeatEdge: Int32
        }
        let baseRadius = Float(max(0.0, params.double("radius", default: 12.0)))
        let aspect = Float(max(0.1, params.double("aspectRatio", default: 1.0)))
        let dims = params.string("blurDimensions", default: "both")
        let repeatFlag: Int32 = params.bool("repeatEdge", default: true) ? 1 : 0
        var pH = Params(radiusPx: dims == "vertical" ? 0.0 : baseRadius * aspect, repeatEdge: repeatFlag)
        var pV = Params(radiusPx: dims == "horizontal" ? 0.0 : baseRadius / aspect, repeatEdge: repeatFlag)
        let intermediate = try context.borrowTexture(width: output.width, height: output.height)
        try dispatchCompute(
            name: "gaussian_blur_h_kernel",
            context: context,
            textures: [input, intermediate],
            bytes: &pH,
            length: MemoryLayout<Params>.stride
        )
        try dispatchCompute(
            name: "gaussian_blur_v_kernel",
            context: context,
            textures: [intermediate, output],
            bytes: &pV,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeMicroContrast(
        context: inout RenderContext,
        effectID: String,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params { var amount: Float; var radiusPx: Float; var edgeThreshold: Float }
        let isUnsharp = effectID == "blur.unsharp_mask"
        var p = Params(
            amount: Float(isUnsharp ? params.double("amount", default: 50.0) / 100.0 : params.double("amount", default: 0.65)),
            radiusPx: Float(params.double("radius", default: isUnsharp ? 1.5 : 2.0)),
            edgeThreshold: Float(isUnsharp ? params.double("threshold", default: 0.0) / 255.0 : params.double("edgeThreshold", default: 0.05))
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
            var centerUV: SIMD2<Float>
            var mode: Int32
            var angleRad: Float
            var lengthPx: Float
            var amount: Float
            var samples: Int32
            var edgeMode: Int32
        }
        let center = params.values["center"]?.vec2Value ?? .init(x: 0.5, y: 0.5)
        let mode: Int32 = {
            if effectID == "blur.directional" { return 0 }
            return params.string("mode", default: "zoom") == "spin" ? 2 : 1
        }()
        let requestedSamples = Int32(params.double("samples", default: context.isExporting ? 20.0 : 12.0))
        let effectiveSamples = context.isExporting ? requestedSamples : min(requestedSamples, 16)
        var p = Params(
            centerUV: SIMD2(Float(center.x), Float(center.y)),
            mode: mode,
            angleRad: Float(params.double("direction", default: 0) * .pi / 180.0),
            lengthPx: Float(params.double("length", default: 20)),
            amount: Float(params.double("amount", default: 25)),
            samples: max(4, min(32, effectiveSamples)),
            edgeMode: Self.wrapModeCode(params.string("edgeMode", default: "clamp"))
        )
        try dispatchCompute(
            name: "blur_directional_zoom_kernel",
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
    ) throws -> Bool {
        guard let motionTex = context.motionVectors else {
            return false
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
        return true
    }

    // MARK: - 調色、發光、生成與去背 (Color / Stylize / Generate / Keying)

    private func encodeColorAdjust(
        context: inout RenderContext,
        effectID: String,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var vignetteCenter: SIMD2<Float>
            var exposureEV: Float
            var offset: Float
            var gamma: Float
            var brightness: Float
            var contrast: Float
            var saturation: Float
            var temperature: Float
            var tint: Float
            var highlights: Float
            var shadows: Float
            var vibrance: Float
            var vignetteAmount: Float
            var vignetteMidpoint: Float
            var vignetteFeather: Float
            var vignetteRoundness: Float
            var invertBlend: Float
            var grainAmount: Float
            var grainSize: Float
            var timeSeed: Float
            var grainMonochrome: Int32
        }
        let vigCenter = params.values["center"]?.vec2Value ?? Vec2(x: 0.5, y: 0.5)
        let grainSeed = Float(params.double("seed", default: 1.0))
        var p = Params(
            vignetteCenter: SIMD2(Float(vigCenter.x), Float(vigCenter.y)),
            exposureEV: effectID == "color.exposure" ? Float(params.double("exposure", default: 0)) : 0,
            offset: effectID == "color.exposure" ? Float(params.double("offset", default: 0)) : 0,
            gamma: effectID == "color.exposure" ? Float(params.double("gamma", default: 1)) : 1,
            brightness: effectID == "color.basic" ? Float(params.double("brightness", default: 0)) : 0,
            contrast: effectID == "color.basic" ? Float(params.double("contrast", default: 1)) : 1,
            saturation: effectID == "color.basic" ? Float(params.double("saturation", default: 1)) : 1,
            temperature: effectID == "color.basic" ? Float(params.double("temperature", default: 0)) : 0,
            tint: effectID == "color.basic" ? Float(params.double("tint", default: 0)) : 0,
            highlights: effectID == "color.basic" ? Float(params.double("highlights", default: 0)) : 0,
            shadows: effectID == "color.basic" ? Float(params.double("shadows", default: 0)) : 0,
            vibrance: effectID == "color.basic" ? Float(params.double("vibrance", default: 0)) : 0,
            vignetteAmount: effectID == "stylize.vignette" ? Float(params.double("amount", default: 0.35)) : 0,
            vignetteMidpoint: Float(params.double("midpoint", default: 0.55)),
            vignetteFeather: Float(params.double("feather", default: 0.4)),
            vignetteRoundness: Float(params.double("roundness", default: 0.5)),
            invertBlend: effectID == "stylize.invert" ? Float(params.double("blend", default: 100) / 100.0) : 0,
            grainAmount: effectID == "stylize.film_grain" ? Float(params.double("amount", default: 0.08)) : 0,
            grainSize: Float(params.double("size", default: 1.0)),
            timeSeed: Float(context.evaluationTimeSeconds * 30.0) + grainSeed * 13.7,
            grainMonochrome: params.bool("monochrome", default: true) ? 1 : 0
        )
        try dispatchCompute(
            name: "color_adjust_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeColorHSL(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var hueShiftRad: Float
            var saturationDelta: Float
            var lightnessDelta: Float
        }
        var p = Params(
            hueShiftRad: Float(params.double("hueShift", default: 0.0) * .pi / 180.0),
            saturationDelta: Float(params.double("saturation", default: 0.0) / 100.0),
            lightnessDelta: Float(params.double("lightness", default: 0.0) / 100.0)
        )
        try dispatchCompute(
            name: "color_hsl_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeColorWheels(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var lift: SIMD4<Float>
            var gamma: SIMD4<Float>
            var gain: SIMD4<Float>
            var saturation: Float
        }
        let lift = Self.vec3Value(params, key: "lift")
        let gamma = Self.vec3Value(params, key: "gamma")
        let gain = Self.vec3Value(params, key: "gain")
        var p = Params(
            lift: SIMD4(Float(lift.x), Float(lift.y), Float(lift.z), 0),
            gamma: SIMD4(Float(gamma.x), Float(gamma.y), Float(gamma.z), 0),
            gain: SIMD4(Float(gain.x), Float(gain.y), Float(gain.z), 0),
            saturation: Float(params.double("saturation", default: 1.0))
        )
        try dispatchCompute(
            name: "color_wheels_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeLUT3D(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws -> Bool {
        let ref = Self.resourceRefValue(params, key: "lutAssetID")
        guard let lutTex = context.lutTexture(for: ref), lutTex.textureType == .type3D else {
            return false
        }
        struct Params {
            var domainMin: SIMD4<Float>
            var domainMax: SIMD4<Float>
            var intensity: Float
            var dimension: Int32
        }
        let domain = context.lutDomain(for: ref)
        var p = Params(
            domainMin: SIMD4(domain.min.x, domain.min.y, domain.min.z, 0),
            domainMax: SIMD4(domain.max.x, domain.max.y, domain.max.z, 1),
            intensity: Float(min(max(params.double("intensity", default: 100.0) / 100.0, 0.0), 1.0)),
            dimension: Int32(max(2, lutTex.width))
        )
        try dispatchCompute(
            name: "lut3d_apply_kernel",
            context: context,
            textures: [input, lutTex, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
        return true
    }

    private func encodeDeepBloom(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct PrefilterParams { var threshold: Float; var thresholdSmooth: Float }
        struct FilterParams { var radius: Float; var aspectRatio: Float; var levelWeight: Float }
        struct CompositeParams {
            var tintAndMix: SIMD4<Float>
            var exposure: Float
            var chromaticSpread: Float
        }

        let levels = context.isExporting ? 6 : 5
        var mipTextures: [any MTLTexture] = []
        var w = max(1, input.width / 2)
        var h = max(1, input.height / 2)
        for _ in 0..<levels {
            mipTextures.append(try context.borrowTexture(width: w, height: h))
            w = max(1, w / 2)
            h = max(1, h / 2)
        }

        let isPrism = params.effectID == "fx.prism_glow"
        var pre = PrefilterParams(
            threshold: Float(params.double("threshold", default: isPrism ? 0.6 : 0.75)),
            thresholdSmooth: Float(params.double("thresholdSmooth", default: 0.25))
        )
        try dispatchCompute(
            name: "deep_bloom_prefilter_kernel",
            context: context,
            textures: [input, mipTextures[0]],
            bytes: &pre,
            length: MemoryLayout<PrefilterParams>.stride
        )

        let radius = Float(isPrism ? params.double("width", default: 0.4) * 2.5 : params.double("radius", default: 1.0))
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
            let dest = try context.borrowTexture(width: mipTextures[i].width, height: mipTextures[i].height)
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
        let originalMix = Float(min(max(params.double("originalMix", default: 100.0) / 100.0, 0.0), 1.0))
        var comp = CompositeParams(
            tintAndMix: SIMD4(
                Self.srgbToLinear(Float(tintColor.r)),
                Self.srgbToLinear(Float(tintColor.g)),
                Self.srgbToLinear(Float(tintColor.b)),
                originalMix
            ),
            exposure: Float(isPrism ? params.double("brightness", default: 1.2) : params.double("exposure", default: 1.0)),
            chromaticSpread: Float(isPrism ? params.double("rgbShift", default: 0.01) * 50.0 : params.double("chromaticSpread", default: 0.0))
        )
        try dispatchCompute(
            name: "deep_bloom_composite_kernel",
            context: context,
            textures: [input, mipTextures[0], output],
            bytes: &comp,
            length: MemoryLayout<CompositeParams>.stride
        )
    }

    private func encodeOpticalGlow(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct PrefilterParams {
            var threshold: Float
            var softness: Float
            var vibrance: Float
            var alphaGlow: Int32
        }
        struct FilterParams { var radius: Float; var aspectRatio: Float; var levelWeight: Float }
        struct CompositeParams {
            var innerTint: SIMD4<Float>
            var outerTint: SIMD4<Float>
            var amount: Float
            var originalMix: Float
            var ditherSeed: Float
            var blendMode: Int32
        }

        let levels = context.isExporting ? 6 : 5
        var mipTextures: [any MTLTexture] = []
        var w = max(1, input.width / 2)
        var h = max(1, input.height / 2)
        for _ in 0..<levels {
            mipTextures.append(try context.borrowTexture(width: w, height: h))
            w = max(1, w / 2)
            h = max(1, h / 2)
        }

        var pre = PrefilterParams(
            threshold: Float(params.double("threshold", default: 0.55)),
            softness: Float(params.double("softness", default: 0.25)),
            vibrance: Float(min(max(params.double("vibrance", default: 50.0) / 100.0, 0.0), 1.0)),
            alphaGlow: params.bool("alphaGlow") ? 1 : 0
        )
        try dispatchCompute(
            name: "optical_glow_prefilter_kernel",
            context: context,
            textures: [input, mipTextures[0]],
            bytes: &pre,
            length: MemoryLayout<PrefilterParams>.stride
        )

        let size = Float(min(max(params.double("size", default: 1.0), 0.05), 4.0))
        let anamorphic = Float(min(max(params.double("anamorphic", default: 1.0), 0.2), 5.0))
        for i in 0..<(levels - 1) {
            var fp = FilterParams(radius: size, aspectRatio: anamorphic, levelWeight: 1.0)
            try dispatchCompute(
                name: "deep_bloom_downsample_kernel",
                context: context,
                textures: [mipTextures[i], mipTextures[i + 1]],
                bytes: &fp,
                length: MemoryLayout<FilterParams>.stride
            )
        }

        let coreTex = mipTextures[0]
        for i in stride(from: levels - 2, through: 0, by: -1) {
            let dest = try context.borrowTexture(width: mipTextures[i].width, height: mipTextures[i].height)
            var fp = FilterParams(radius: size, aspectRatio: anamorphic, levelWeight: 0.72)
            try dispatchCompute(
                name: "deep_bloom_upsample_kernel",
                context: context,
                textures: [mipTextures[i + 1], mipTextures[i], dest],
                bytes: &fp,
                length: MemoryLayout<FilterParams>.stride
            )
            mipTextures[i] = dest
        }

        let innerColor = params.values["innerTint"]?.colorValue ?? .white
        let outerColor = params.values["outerTint"]?.colorValue ?? .white
        let isScreen = params.string("blendMode", default: "add") == "screen"
        var comp = CompositeParams(
            innerTint: SIMD4(
                Self.srgbToLinear(Float(innerColor.r)),
                Self.srgbToLinear(Float(innerColor.g)),
                Self.srgbToLinear(Float(innerColor.b)),
                1.0
            ),
            outerTint: SIMD4(
                Self.srgbToLinear(Float(outerColor.r)),
                Self.srgbToLinear(Float(outerColor.g)),
                Self.srgbToLinear(Float(outerColor.b)),
                1.0
            ),
            amount: Float(max(params.double("amount", default: 1.2), 0.0)),
            originalMix: Float(min(max(params.double("originalMix", default: 100.0) / 100.0, 0.0), 1.0)),
            ditherSeed: Float(context.evaluationTimeSeconds.truncatingRemainder(dividingBy: 97.0) + 1.0),
            blendMode: isScreen ? 1 : 0
        )
        try dispatchCompute(
            name: "optical_glow_composite_kernel",
            context: context,
            textures: [input, coreTex, mipTextures[0], output],
            bytes: &comp,
            length: MemoryLayout<CompositeParams>.stride
        )
    }

    private func encodeExposureFlicker(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var timeSeconds: Float
            var amplitude: Float
            var frequency: Float
            var seed: Float
            var bias: Float
            var phaseRad: Float
            var waveMode: Int32
        }
        let waveStr = params.string("waveMode", default: "noise")
        let waveCode: Int32 = waveStr == "sine" ? 1 : (waveStr == "square" ? 2 : 0)
        var p = Params(
            timeSeconds: Float(context.evaluationTimeSeconds),
            amplitude: Float(params.double("amplitude", default: 0.35)),
            frequency: Float(params.double("frequency", default: 12.0)),
            seed: Float(params.double("seed", default: 7.0)),
            bias: Float(params.double("bias", default: 0.0)),
            phaseRad: Float(params.double("phase", default: 0.0) * .pi / 180.0),
            waveMode: waveCode
        )
        try dispatchCompute(
            name: "exposure_flicker_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeGenerateFill(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var color: SIMD4<Float>
            var opacity: Float
            var blendMode: Int32
        }
        let c = params.values["color"]?.colorValue ?? .white
        let blendStr = params.string("blendMode", default: "normal")
        let blendCode: Int32
        switch blendStr {
        case "multiply": blendCode = 1
        case "screen": blendCode = 2
        case "add": blendCode = 3
        case "overlay": blendCode = 4
        default: blendCode = 0
        }
        var p = Params(
            color: SIMD4(
                Self.srgbToLinear(Float(c.r)),
                Self.srgbToLinear(Float(c.g)),
                Self.srgbToLinear(Float(c.b)),
                Float(min(max(c.a, 0.0), 1.0))
            ),
            opacity: Float(min(max(params.double("opacity", default: 100.0) / 100.0, 0.0), 1.0)),
            blendMode: blendCode
        )
        try dispatchCompute(
            name: "generate_fill_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    private func encodeChromaKey(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct Params {
            var screenColor: SIMD4<Float>
            var tolerance: Float
            var softness: Float
            var despill: Float
        }
        let screen = params.values["screenColor"]?.colorValue ?? RGBA(r: 0, g: 1, b: 0, a: 1)
        var p = Params(
            screenColor: SIMD4(
                Self.srgbToLinear(Float(screen.r)),
                Self.srgbToLinear(Float(screen.g)),
                Self.srgbToLinear(Float(screen.b)),
                1.0
            ),
            tolerance: Float(min(max(params.double("tolerance", default: 0.3), 0.0), 1.0)),
            softness: Float(min(max(params.double("softness", default: 0.1), 0.0), 1.0)),
            despill: Float(min(max(params.double("despill", default: 0.5), 0.0), 1.0))
        )
        try dispatchCompute(
            name: "chroma_key_kernel",
            context: context,
            textures: [input, output],
            bytes: &p,
            length: MemoryLayout<Params>.stride
        )
    }

    // MARK: - 單圖層超分 (Upscale)

    private func encodeLayerFSR1(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct EASUParams {
            var inputSize: SIMD2<UInt32>
            var outputSize: SIMD2<UInt32>
        }
        struct RCASParams {
            var sharpness: Float
        }
        let mode = params.string("mode", default: "upscaleAndSharpen")
        let sharpness = Float(min(max(params.double("rcasSharpness", default: 0.6), 0.0), 1.0))
        var rcas = RCASParams(sharpness: sharpness)

        if mode == "rcasOnly" {
            try dispatchCompute(
                name: "fsr1_rcas_kernel",
                context: context,
                textures: [input, output],
                bytes: &rcas,
                length: MemoryLayout<RCASParams>.stride
            )
            return
        }

        let factor = min(max(params.double("scaleFactor", default: 1.5), 1.0), 2.5)
        let scaledW = max(output.width, min(4096, Int((Double(input.width) * factor).rounded())))
        let scaledH = max(output.height, min(4096, Int((Double(input.height) * factor).rounded())))
        let easuTex = try context.borrowTexture(width: scaledW, height: scaledH, format: output.pixelFormat)

        var easu = EASUParams(
            inputSize: SIMD2(UInt32(input.width), UInt32(input.height)),
            outputSize: SIMD2(UInt32(scaledW), UInt32(scaledH))
        )
        try dispatchCompute(
            name: "fsr1_easu_kernel",
            context: context,
            textures: [input, easuTex],
            bytes: &easu,
            length: MemoryLayout<EASUParams>.stride
        )

        if scaledW == output.width && scaledH == output.height {
            try dispatchCompute(
                name: "fsr1_rcas_kernel",
                context: context,
                textures: [easuTex, output],
                bytes: &rcas,
                length: MemoryLayout<RCASParams>.stride
            )
        } else {
            let rcasTex = try context.borrowTexture(width: scaledW, height: scaledH, format: output.pixelFormat)
            try dispatchCompute(
                name: "fsr1_rcas_kernel",
                context: context,
                textures: [easuTex, rcasTex],
                bytes: &rcas,
                length: MemoryLayout<RCASParams>.stride
            )
            // 超採樣後縮回圖層原尺寸以維持變換矩陣幾何一致
            try encodeIdentityResample(context: context, input: rcasTex, output: output)
        }
    }

    private func encodeLayerMetalFX(
        context: inout RenderContext,
        params: EvaluatedEffectParams,
        input: any MTLTexture,
        output: any MTLTexture
    ) throws {
        struct RCASParams {
            var sharpness: Float
        }
        let postSharpen = min(max(params.double("postSharpen", default: 0.0), 0.0), 0.5)
        let colorMode = params.string("colorMode", default: "perceptual")

        #if canImport(MetalFX)
        // 確保輸入與輸出像素格式一致（避免 MetalFX 格式斷言）
        let sourceTex: any MTLTexture
        if input.pixelFormat == output.pixelFormat {
            sourceTex = input
        } else {
            let converted = try context.borrowTexture(width: input.width, height: input.height, format: output.pixelFormat)
            try encodeIdentityResample(context: context, input: input, output: converted)
            sourceTex = converted
        }

        let config = UpscalerConfig(
            engine: .metalFXSpatial,
            targetScale: 1.0,
            rcasSharpness: postSharpen * 2.0,
            metalFXColorMode: colorMode,
            sceneResetThreshold: params.double("sceneResetThreshold", default: 0.35)
        )

        do {
            if postSharpen > 0.001 {
                let spatialTex = try context.borrowTexture(width: output.width, height: output.height, format: output.pixelFormat)
                try metalFXSpatial.encode(
                    commandBuffer: context.commandBuffer,
                    inputColor: sourceTex,
                    outputColor: spatialTex,
                    motionVectors: context.motionVectors,
                    isResetRequired: false,
                    config: config
                )
                var rcas = RCASParams(sharpness: Float(min(max(postSharpen * 2.0, 0.0), 1.0)))
                try dispatchCompute(
                    name: "fsr1_rcas_kernel",
                    context: context,
                    textures: [spatialTex, output],
                    bytes: &rcas,
                    length: MemoryLayout<RCASParams>.stride
                )
            } else {
                try metalFXSpatial.encode(
                    commandBuffer: context.commandBuffer,
                    inputColor: sourceTex,
                    outputColor: output,
                    motionVectors: context.motionVectors,
                    isResetRequired: false,
                    config: config
                )
            }
            return
        } catch {
            // 若環境不支援該尺寸之 MetalFX Spatial Scaler，安全退回 RCAS / 等比拷貝
        }
        #endif

        if postSharpen > 0.001 {
            var rcas = RCASParams(sharpness: Float(min(max(postSharpen * 2.0, 0.0), 1.0)))
            try dispatchCompute(
                name: "fsr1_rcas_kernel",
                context: context,
                textures: [input, output],
                bytes: &rcas,
                length: MemoryLayout<RCASParams>.stride
            )
        } else {
            try encodeIdentityResample(context: context, input: input, output: output)
        }
    }

    // MARK: - Helpers

    private enum TransitionStyle: String {
        case camera = "transition.camera", stretch = "transition.stretch", split = "transition.split"
        case filmRoll = "transition.film_roll", cube = "transition.cube", flip = "transition.flip"
        case roll = "transition.roll", phosphor = "transition.phosphor", ray = "transition.ray"
        case whip = "transition.whip", lens = "transition.lens", leak = "transition.leak"
        case burn = "transition.burn", glitch = "transition.glitch", flash = "transition.flash"
        case liquid = "transition.liquid", pixel = "transition.pixel"
        case wipe = "transition.wipe", iris = "transition.iris"
    }

    private func encodeTransition(_ style: TransitionStyle, _ params: EvaluatedEffectParams, previous: EvaluatedEffectParams?,
                                  context: RenderContext, from: any MTLTexture,
                                  to: any MTLTexture, output: any MTLTexture) throws -> Bool {
        guard let descriptor = EffectRegistry.shared.descriptor(for: style.rawValue) else { return false }
        func number(_ key: String) -> Float {
            guard let d = descriptor.parameters.first(where: { $0.key == key }),
                  let lo = d.minValue, let hi = d.maxValue, let fallback = d.defaultValue.doubleValue else { return 0 }
            let v = params.double(key, default: fallback)
            return Float(min(hi, max(lo, v.isFinite ? v : fallback)))
        }
        func pct(_ key: String) -> Float { number(key) / 100 }
        let mode = params.string("mode")
        let shape = params.string("shape")
        // Style ID and three controls, matching the Metal switch.
        let controls: SIMD4<Float> = switch style {
        case .camera: SIMD4(11, pct("zoom"), number("roll") * .pi / 180, 0)
        case .stretch: SIMD4(12, pct("intensity"), 0, 0)
        case .split: SIMD4(13, pct("pivot"), 0, 0)
        case .filmRoll: SIMD4(14, number("turns").rounded(), pct("gap"), 0)
        case .cube: SIMD4(15, pct("depth"), 0, 0)
        case .flip: SIMD4(16, pct("depth"), 0, 0)
        case .roll: SIMD4(17, pct("depth"), 0, 0)
        case .phosphor: SIMD4(18, pct("intensity"), 0, 0)
        case .ray: SIMD4(19, pct("intensity"), 0, 0)
        case .whip: SIMD4(1, pct("blur"), 0, 0)
        case .lens: SIMD4(2, pct("radius"), pct("highlights"), 0)
        case .leak: SIMD4(3, pct("intensity"), pct("warmth"), 0)
        case .burn: SIMD4(4, pct("intensity"), pct("softness"), 0)
        case .glitch: SIMD4(5, pct("intensity"), number("bands").rounded(), pct("split"))
        case .flash: SIMD4(6, pct("intensity"), pct("width"), 0)
        case .liquid: SIMD4(7, pct("intensity"), number("frequency"), 0)
        case .pixel: SIMD4(8, pct("block"), pct("scatter"), 0)
        case .wipe: SIMD4(9, pct("softness"), 0, 0)
        case .iris: SIMD4(10, pct("softness"), shape == "矩形" ? 2 : (shape == "菱形" ? 1 : 0), 0)
        }
        let delta = abs(pct("progress") - Float(previous?.double("progress", default: 50) ?? 50) / 100)
        let uniforms = [
            SIMD4<Float>(pct("progress"), mode == "雙圖層" ? 2 : (mode == "出場" ? 1 : 0),
                         number("direction") * .pi / 180, number("seed").rounded()),
            controls, SIMD4<Float>(pct("centerX"), pct("centerY"),
                Float(["向左", "向右", "向上", "向下"].firstIndex(of: params.string("axis")) ?? 0), min(0.15, delta)),
            SIMD4<Float>(pct("easeIn"), pct("easeOut"), pct("overshoot"), pct("shutter"))
        ]
        try uniforms.withUnsafeBytes { bytes in
            try dispatchCompute(name: "creative_transition_kernel", context: context,
                                textures: [from, to, output], bytes: bytes.baseAddress!, length: bytes.count)
        }
        return true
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

    private static func vec3Value(_ params: EvaluatedEffectParams, key: String) -> Vec3 {
        guard let value = params.values[key] else { return .zero }
        if case .vec3(let v) = value { return v }
        return .zero
    }

    private static func resourceRefValue(_ params: EvaluatedEffectParams, key: String) -> String {
        guard let value = params.values[key] else { return "" }
        if case .resourceRef(let s) = value { return s }
        return ""
    }

    private static func wrapModeCode(_ mode: String) -> Int32 {
        switch mode {
        case "clamp": return 0
        case "reflect": return 1
        case "tile": return 2
        case "black", "transparent": return 3
        default: return 1
        }
    }

    private static func srgbToLinear(_ c: Float) -> Float {
        let clamped = max(c, 0.0)
        if clamped <= 0.04045 {
            return clamped / 12.92
        }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }
}
#endif
