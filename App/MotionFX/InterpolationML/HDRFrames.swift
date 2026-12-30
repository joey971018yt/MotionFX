#if canImport(CoreImage) && canImport(CoreVideo)
import CoreImage
import CoreVideo
import CoreGraphics

/// Core Image interprets HLG/PQ from the source attachments. The compositor
/// works in extended linear sRGB. Only the encoder boundary uses BT.2100 HLG.
enum HDRFrames {
    static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    static let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
    static let context = CIContext(options: [.workingColorSpace: linear, .cacheIntermediates: false])

    static func isLinear(_ frame: CVPixelBuffer) -> Bool {
        CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_64RGBAHalf
    }

    static func allocate(_ width: Int, _ height: Int, proxy: Bool = false) throws -> CVPixelBuffer {
        let attributes: [CFString: Any] = [kCVPixelBufferMetalCompatibilityKey: true,
                                          kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, proxy ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_64RGBAHalf,
                                  attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else {
            throw InterpolationError.pixelBufferCreationFailed
        }
        return buffer
    }

    static func convert(_ source: CVPixelBuffer, proxy: Bool = false, fromProxy: Bool = false) throws -> CVPixelBuffer {
        let input = CIImage(cvPixelBuffer: source, options: fromProxy ? [.colorSpace: hlg] : [:])
        let output = try allocate(CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source), proxy: proxy)
        context.render(input, to: output, bounds: input.extent, colorSpace: proxy ? hlg : linear)
        return output
    }

    static func writeHLG(_ source: CVPixelBuffer, to destination: CVPixelBuffer) {
        let image = CIImage(cvPixelBuffer: source, options: [.colorSpace: linear])
        let width = CGFloat(CVPixelBufferGetWidth(destination))
        let height = CGFloat(CVPixelBufferGetHeight(destination))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: width / image.extent.width,
                                                           y: height / image.extent.height))
        CVBufferSetAttachment(destination, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(destination, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(destination, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        context.render(scaled, to: destination, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: hlg)
    }

    static func blend(_ first: CVPixelBuffer, _ second: CVPixelBuffer, fraction: Double) throws -> CVPixelBuffer {
        let a = CIImage(cvPixelBuffer: first, options: [.colorSpace: linear])
        let b = CIImage(cvPixelBuffer: second, options: [.colorSpace: linear])
        let output = try allocate(CVPixelBufferGetWidth(first), CVPixelBufferGetHeight(first))
        let mixed = a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: fraction])
        context.render(mixed, to: output, bounds: a.extent, colorSpace: linear)
        return output
    }
}
#endif
