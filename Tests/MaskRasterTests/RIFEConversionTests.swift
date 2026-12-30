#if canImport(CoreML) && canImport(CoreVideo)
import XCTest
import CoreML
import CoreVideo

final class RIFEConversionTests: XCTestCase {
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
            for (width, height) in [(256, 128), (128, 256)] {
                var input: CVPixelBuffer?
                let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &input)
                XCTAssertEqual(status, kCVReturnSuccess)
                let frame = try XCTUnwrap(input)
                CVPixelBufferLockBaseAddress(frame, [])
                memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(frame)), 96, CVPixelBufferGetBytesPerRow(frame) * height)
                CVPixelBufferUnlockBaseAddress(frame, [])
                let t = try MLMultiArray(shape: [1,1,1,1], dataType: .float16)
                t[0] = 0.35
                let features = try MLDictionaryFeatureProvider(dictionary: [
                    "first": MLFeatureValue(pixelBuffer: frame), "second": MLFeatureValue(pixelBuffer: frame),
                    "t": MLFeatureValue(multiArray: t)
                ])
                let prediction = try model.prediction(from: features)
                let result = try XCTUnwrap(prediction.featureValue(for: "frame")?.imageBufferValue)
                XCTAssertEqual(CVPixelBufferGetWidth(result), width)
                XCTAssertEqual(CVPixelBufferGetHeight(result), height)
                CVPixelBufferLockBaseAddress(result, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(result, .readOnly) }
                let address = try XCTUnwrap(CVPixelBufferGetBaseAddress(result))
                XCTAssertEqual(Int(address.load(as: UInt8.self)), 96, accuracy: 2)
            }
        }
    }
}
#endif
