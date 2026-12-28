import Foundation
import EditorCore

#if canImport(Metal)
import Metal

public enum UpscalerError: Error, Sendable {
    case pipelineUnavailable(String)
    case scalerCreationFailed(String)
    case missingMotionVectors
}

/// 雙超分自選統一介面（AMD FSR 1.0 / Apple MetalFX Spatial / Apple MetalFX Temporal）。
public protocol UpscalerEngine: Sendable {
    var engineType: UpscalerEngineType { get }
    func encode(
        commandBuffer: any MTLCommandBuffer,
        inputColor: any MTLTexture,
        outputColor: any MTLTexture,
        motionVectors: (any MTLTexture)?,
        isResetRequired: Bool,
        config: UpscalerConfig
    ) throws
}

/// AMD FSR 1.0（EASU + RCAS）超分封裝。
public final class FSR1Upscaler: UpscalerEngine, @unchecked Sendable {
    public let engineType: UpscalerEngineType = .amdFSR1

    private struct EASUParams {
        var inputSize: SIMD2<UInt32>
        var outputSize: SIMD2<UInt32>
    }

    private struct RCASParams {
        var sharpness: Float
    }

    private let device: any MTLDevice
    private let easuPipeline: any MTLComputePipelineState
    private let rcasPipeline: any MTLComputePipelineState
    private var scratchTexture: (any MTLTexture)?

    public init(device: any MTLDevice, library: any MTLLibrary) throws {
        self.device = device
        guard let easuFunc = library.makeFunction(name: "fsr1_easu_kernel"),
              let rcasFunc = library.makeFunction(name: "fsr1_rcas_kernel") else {
            throw UpscalerError.pipelineUnavailable("Missing FSR1 compute functions in Metal library")
        }
        self.easuPipeline = try device.makeComputePipelineState(function: easuFunc)
        self.rcasPipeline = try device.makeComputePipelineState(function: rcasFunc)
    }

    public func encode(
        commandBuffer: any MTLCommandBuffer,
        inputColor: any MTLTexture,
        outputColor: any MTLTexture,
        motionVectors: (any MTLTexture)?,
        isResetRequired: Bool,
        config: UpscalerConfig
    ) throws {
        let outW = outputColor.width
        let outH = outputColor.height
        let scratch = ensureScratchTexture(width: outW, height: outH, format: outputColor.pixelFormat)

        if let encoder = commandBuffer.makeComputeCommandEncoder() {
            encoder.label = "FSR1 EASU"
            encoder.setComputePipelineState(easuPipeline)
            encoder.setTexture(inputColor, index: 0)
            encoder.setTexture(scratch, index: 1)
            var params = EASUParams(
                inputSize: SIMD2(UInt32(inputColor.width), UInt32(inputColor.height)),
                outputSize: SIMD2(UInt32(outW), UInt32(outH))
            )
            encoder.setBytes(&params, length: MemoryLayout<EASUParams>.stride, index: 0)
            dispatch2D(encoder: encoder, width: outW, height: outH)
            encoder.endEncoding()
        }

        if let encoder = commandBuffer.makeComputeCommandEncoder() {
            encoder.label = "FSR1 RCAS"
            encoder.setComputePipelineState(rcasPipeline)
            encoder.setTexture(scratch, index: 0)
            encoder.setTexture(outputColor, index: 1)
            var params = RCASParams(sharpness: Float(config.rcasSharpness))
            encoder.setBytes(&params, length: MemoryLayout<RCASParams>.stride, index: 0)
            dispatch2D(encoder: encoder, width: outW, height: outH)
            encoder.endEncoding()
        }
    }

    private func ensureScratchTexture(width: Int, height: Int, format: MTLPixelFormat) -> any MTLTexture {
        if let existing = scratchTexture,
           existing.width == width,
           existing.height == height,
           existing.pixelFormat == format {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        let texture = device.makeTexture(descriptor: desc)!
        scratchTexture = texture
        return texture
    }

    private func dispatch2D(encoder: any MTLComputeCommandEncoder, width: Int, height: Int) {
        let threadsPerGroup = MTLSize(width: 16, height: 16, depth: 1)
        let threadsPerGrid = MTLSize(width: width, height: height, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
    }
}

#if canImport(MetalFX)
import MetalFX

/// Apple MetalFX Spatial 超分封裝（`MTLFXSpatialScaler`）。
public final class MetalFXSpatialUpscaler: UpscalerEngine, @unchecked Sendable {
    public let engineType: UpscalerEngineType = .metalFXSpatial
    private let device: any MTLDevice
    private var scaler: (any MTLFXSpatialScaler)?
    private var cachedSignature: String = ""

    public init(device: any MTLDevice) {
        self.device = device
    }

    public func encode(
        commandBuffer: any MTLCommandBuffer,
        inputColor: any MTLTexture,
        outputColor: any MTLTexture,
        motionVectors: (any MTLTexture)?,
        isResetRequired: Bool,
        config: UpscalerConfig
    ) throws {
        let mode: MTLFXSpatialScalerColorProcessingMode =
            config.metalFXColorMode == "linear" ? .linear : .perceptual
        let sig = "\(inputColor.width)x\(inputColor.height)->\(outputColor.width)x\(outputColor.height)-\(inputColor.pixelFormat.rawValue)-\(mode.rawValue)"

        if scaler == nil || cachedSignature != sig {
            let desc = MTLFXSpatialScalerDescriptor()
            desc.inputWidth = inputColor.width
            desc.inputHeight = inputColor.height
            desc.outputWidth = outputColor.width
            desc.outputHeight = outputColor.height
            desc.colorTextureFormat = inputColor.pixelFormat
            desc.outputTextureFormat = outputColor.pixelFormat
            desc.colorProcessingMode = mode
            guard let built = desc.makeSpatialScaler(device: device) else {
                throw UpscalerError.scalerCreationFailed("Failed to create MTLFXSpatialScaler")
            }
            scaler = built
            cachedSignature = sig
        }

        guard let activeScaler = scaler else { return }
        activeScaler.colorTexture = inputColor
        activeScaler.outputTexture = outputColor
        activeScaler.encode(commandBuffer: commandBuffer)
    }
}

/// Apple MetalFX Temporal 超分封裝（`MTLFXTemporalScaler`，進階選項；切鏡/Seek 強制 reset）。
public final class MetalFXTemporalUpscaler: UpscalerEngine, @unchecked Sendable {
    public let engineType: UpscalerEngineType = .metalFXTemporal
    private let device: any MTLDevice
    private var scaler: (any MTLFXTemporalScaler)?
    private var dummyDepth: (any MTLTexture)?
    private var cachedSignature: String = ""

    public init(device: any MTLDevice) {
        self.device = device
    }

    public func encode(
        commandBuffer: any MTLCommandBuffer,
        inputColor: any MTLTexture,
        outputColor: any MTLTexture,
        motionVectors: (any MTLTexture)?,
        isResetRequired: Bool,
        config: UpscalerConfig
    ) throws {
        guard let motionVectors else {
            throw UpscalerError.missingMotionVectors
        }
        let sig = "\(inputColor.width)x\(inputColor.height)->\(outputColor.width)x\(outputColor.height)-\(inputColor.pixelFormat.rawValue)"
        if scaler == nil || cachedSignature != sig {
            let desc = MTLFXTemporalScalerDescriptor()
            desc.inputWidth = inputColor.width
            desc.inputHeight = inputColor.height
            desc.outputWidth = outputColor.width
            desc.outputHeight = outputColor.height
            desc.colorTextureFormat = inputColor.pixelFormat
            desc.outputTextureFormat = outputColor.pixelFormat
            desc.motionTextureFormat = motionVectors.pixelFormat
            desc.depthTextureFormat = .depth32Float
            desc.isAutoExposureEnabled = false
            guard let built = desc.makeTemporalScaler(device: device) else {
                throw UpscalerError.scalerCreationFailed("Failed to create MTLFXTemporalScaler")
            }
            scaler = built
            dummyDepth = makeFlatDepthTexture(width: inputColor.width, height: inputColor.height)
            cachedSignature = sig
        }

        guard let activeScaler = scaler else { return }
        activeScaler.colorTexture = inputColor
        activeScaler.motionTexture = motionVectors
        activeScaler.depthTexture = dummyDepth
        activeScaler.outputTexture = outputColor
        activeScaler.inputContentWidth = inputColor.width
        activeScaler.inputContentHeight = inputColor.height
        activeScaler.jitterOffsetX = 0
        activeScaler.jitterOffsetY = 0
        activeScaler.motionVectorScaleX = 1.0
        activeScaler.motionVectorScaleY = 1.0
        activeScaler.isDepthReversed = false
        activeScaler.reset = isResetRequired
        activeScaler.encode(commandBuffer: commandBuffer)
    }

    private func makeFlatDepthTexture(width: Int, height: Int) -> any MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .renderTarget]
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)!
    }
}
#endif
#endif
