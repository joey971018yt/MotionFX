#if canImport(CoreML) && canImport(CoreVideo)
import XCTest
import CoreML
import CoreVideo

final class RIFEConversionTests: XCTestCase {
    private func input(width: Int, height: Int, left: Int) throws -> CVPixelBuffer {
        var input: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &input)
        XCTAssertEqual(status, kCVReturnSuccess)
        let frame = try XCTUnwrap(input)
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let address = try XCTUnwrap(CVPixelBufferGetBaseAddress(frame))
        let stride = CVPixelBufferGetBytesPerRow(frame)
        for y in 0..<height {
            let row = address.advanced(by: stride * y).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                row[x] = (38..<90).contains(y) && (left..<(left + 48)).contains(x) ? 0xffe0e0e0 : 0xff202020
            }
        }
        return frame
    }

    func testConvertedNetworksPredictLandscapeAndPortrait() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for name in ["RIFE425", "RIFE426"] {
            let package = root.appendingPathComponent("Models/\(name).mlpackage")
            let compiled = try MLModel.compileModel(at: package)
            defer { try? FileManager.default.removeItem(at: compiled) }
            let config = MLModelConfiguration()
            config.computeUnits = .cpuOnly
            let model = try MLModel(contentsOf: compiled, configuration: config)
            // Reference IFNet row 64, pixels brighter than 128. Motion must
            // follow t rather than returning an endpoint or a fixed midpoint.
            for (width, height, fraction) in [(256, 128, 0.25), (128, 256, 0.75)] {
                let first = try input(width: width, height: height, left: 32)
                let second = try input(width: width, height: height, left: 56)
                let t = try MLMultiArray(shape: [1, 1, 1, 1], dataType: .float16)
                t[0] = NSNumber(value: fraction)
                let features = try MLDictionaryFeatureProvider(dictionary: [
                    "first": MLFeatureValue(pixelBuffer: first), "second": MLFeatureValue(pixelBuffer: second),
                    "t": MLFeatureValue(multiArray: t)
                ])
                let prediction = try model.prediction(from: features)
                let result = try XCTUnwrap(prediction.featureValue(for: "frame")?.imageBufferValue)
                XCTAssertEqual(CVPixelBufferGetWidth(result), width)
                XCTAssertEqual(CVPixelBufferGetHeight(result), height)
                CVPixelBufferLockBaseAddress(result, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(result, .readOnly) }
                let address = try XCTUnwrap(CVPixelBufferGetBaseAddress(result))
                let row = address.advanced(by: 64 * CVPixelBufferGetBytesPerRow(result)).assumingMemoryBound(to: UInt8.self)
                let bright = (0..<width).filter { row[4 * $0] > 128 }
                let expected = name == "RIFE425" ? (width == 256 ? (39, 86) : (49, 96))
                                                  : (width == 256 ? (38, 84) : (50, 97))
                XCTAssertEqual(try XCTUnwrap(bright.first), expected.0, accuracy: 2, name)
                XCTAssertEqual(try XCTUnwrap(bright.last), expected.1, accuracy: 2, name)
            }
        }
    }
}
#endif
