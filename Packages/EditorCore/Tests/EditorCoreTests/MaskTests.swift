import XCTest
import CurveMath
@testable import EditorCore

final class MaskTests: XCTestCase {
    func testLegacyEffectAndMask() throws {
        let decoder = JSONDecoder()
        let data = Data(#"{"id":"00000000-0000-0000-0000-000000000001","effectID":"blur.gaussian","isEnabled":true,"parameters":{}}"#.utf8)
        let fx = try decoder.decode(EffectInstance.self, from: data)
        XCTAssertFalse(fx.isEffectMaskEnabled)
        XCTAssertTrue(fx.effectMasks.isEmpty && fx.linkedLayerMaskIDs.isEmpty)
        XCTAssertEqual(fx.effectOpacity.staticValue, 100)
        let original = MaskPath(path: .init(staticValue: MaskGeometry.unitBox))
        let encoded = try JSONEncoder().encode(original)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "isEnabled")
        let legacy = try decoder.decode(MaskPath.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(legacy, original)
        XCTAssertNil(legacy.geometry)
    }

    func testGeometryAndAnimation() throws {
        var g = MaskGeometry(shape: .rectangle)
        g.size.staticValue = .init(x: 0.5, y: 0.5)
        func path() -> [BezierVertex] { g.path(at: .zero, width: 200, height: 100).vertices }
        XCTAssertEqual(path()[0].position, .init(x: 0.25, y: 0.25))
        g.cornerRadius.staticValue = 10
        XCTAssertEqual(path()[0].position.x, 0.3, accuracy: 1e-8)
        g.shape = .ellipse
        XCTAssertEqual(path()[0].position, .init(x: 0.5, y: 0.25))
        g.rotation.staticValue = 90
        XCTAssertEqual(path()[0].position.x, 0.625, accuracy: 1e-8)
        g.shape = .polygon
        XCTAssertEqual(path().count, 5)
        g.innerRadiusRatio = 0.5
        XCTAssertEqual(path().count, 10)
        g.shape = .freeform
        XCTAssertEqual(path().count, 4)
        var m = MaskPath(geometry: g)
        XCTAssertFalse(m.isAnimatedMask)
        m.geometry?.center.keyframes = [.init(time: .zero, value: .zero, interpolation: .linear),
                                        .init(time: .fromSeconds(2), value: .one)]
        XCTAssertTrue(m.isAnimatedMask)
        XCTAssertEqual(m.geometry?.center.evaluate(at: .fromSeconds(1)), Vec2(x: 0.5, y: 0.5))
        let fx = EffectInstance(effectID: "distort.turbulent_displace", isEffectMaskEnabled: true,
                                effectMasks: [m], linkedLayerMaskIDs: [UUID()])
        XCTAssertEqual(try JSONDecoder().decode(EffectInstance.self, from: JSONEncoder().encode(fx)), fx)
    }

    func testLinkedAndDisabledMasks() {
        let m = MaskPath(geometry: .init())
        let layer = Layer(name: "A", type: .adjustment, masks: [m], payload: .adjustment)
        var fx = EffectInstance(effectID: "blur.gaussian", isEffectMaskEnabled: true,
                                effectMasks: [.init(isEnabled: false)], linkedLayerMaskIDs: [UUID(), m.id])
        XCTAssertEqual(fx.activeMasks(in: layer), [m])
        fx.isEffectMaskEnabled = false
        XCTAssertTrue(fx.activeMasks(in: layer).isEmpty)
    }

    func testUndoRedoMaskEdits() {
        var project = Project(name: "蒙版")
        project.compositions[0].layers = [Layer(name: "A", type: .adjustment, payload: .adjustment)]
        let doc = EditorDocument(project: project)
        func masks() -> [MaskPath] { doc.project.compositions[0].layers[0].masks }
        doc.mutate(label: "新增") { $0.compositions[0].layers[0].masks.append(.init(geometry: .init())) }
        doc.mutate(label: "反轉") { $0.compositions[0].layers[0].masks[0].isInverted = true }
        doc.beginContinuousEdit(label: "拖曳")
        for n in 1...20 {
            doc.applyContinuousEdit { $0.compositions[0].layers[0].masks[0].feather.staticValue = Double(n) }
        }
        doc.commitContinuousEdit()
        doc.mutate(label: "刪除") { $0.compositions[0].layers[0].masks.removeAll() }
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(masks().first?.feather.staticValue, 20)
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(masks().first?.feather.staticValue, 0)
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(masks().first?.isInverted, false)
        XCTAssertTrue(doc.undo())
        XCTAssertTrue(masks().isEmpty)
        for _ in 1...4 { XCTAssertTrue(doc.redo()) }
        XCTAssertTrue(masks().isEmpty)
    }
}

extension MaskTests {
    func testPickerUsesOnlyCenterNineAndWeightsAlpha() throws {
        XCTAssertNil(CanvasColorSample.average([]))
        var colors = [RGBA](repeating: .clear, count: 81)
        colors[0] = .white
        XCTAssertNil(CanvasColorSample.average(colors))
        colors[30] = RGBA(r: 1, g: 0, b: 0, a: 1)
        colors[50] = RGBA(r: 0, g: 0, b: 1, a: 0.5)
        let c = try XCTUnwrap(CanvasColorSample.average(colors))
        XCTAssertEqual(c.r, 2.0/3, accuracy: 1e-6)
        XCTAssertEqual(c.g, 0)
        XCTAssertEqual(c.b, 1.0/3, accuracy: 1e-6)
        XCTAssertEqual(c.a, 1)
    }
}
