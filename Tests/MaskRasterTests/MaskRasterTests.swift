#if canImport(Metal) && canImport(CoreGraphics)
import XCTest
import EditorCore
@preconcurrency import Metal
@testable import MotionFXRender

final class MaskRasterTests: XCTestCase {
    private func raster(_ masks: [MaskPath], scale: Double = 1) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let tex = try XCTUnwrap(LayerTextureGenerator.rasterizeMasksTexture(
            device: device, masks: masks, width: 100, height: 100, at: .zero, scale: scale))
        var bytes = [UInt8](repeating: 0, count: tex.width * tex.height)
        bytes.withUnsafeMutableBytes { raw in
            tex.getBytes(raw.baseAddress!, bytesPerRow: tex.width,
                         from: MTLRegionMake2D(0, 0, tex.width, tex.height), mipmapLevel: 0)
        }
        return bytes
    }

    func testShapesAndFeather() throws {
        for shape in MaskShapePreset.allCases {
            let mask = MaskPath(geometry: .init(shape: shape))
            let bytes = try raster([mask])
            XCTAssertEqual(bytes[5050], 255)
            XCTAssertEqual(bytes[0], 0)
        }
        var m = MaskPath(geometry: .init(shape: .rectangle))
        XCTAssertEqual(try raster([m])[2323], 255)
        m.geometry?.cornerRadius.staticValue = 20
        XCTAssertEqual(try raster([m])[2323], 0)
        m.feather.staticValue = 8
        let edge = try raster([m])[5022]
        XCTAssertGreaterThan(edge, 0)
        XCTAssertLessThan(edge, 255)
        XCTAssertEqual(try raster([m], scale: 0.5).count, 2500)
    }

    func testBooleanOrderAndInversion() throws {
        var m = MaskPath(geometry: .init())
        m.mode = .subtract
        let minus = try raster([m])
        XCTAssertEqual(minus[5050], 0)
        XCTAssertEqual(minus[0], 255)
        m.mode = .intersect
        XCTAssertEqual(try raster([m])[5050], 255)
        m.isInverted = true
        XCTAssertEqual(try raster([m]), minus)
        m.isInverted = false
        m.expansion.staticValue = 10
        XCTAssertEqual(try raster([m])[5016], 255)
        m.expansion.staticValue = -10
        XCTAssertEqual(try raster([m])[5026], 0)
    }
}
#endif
