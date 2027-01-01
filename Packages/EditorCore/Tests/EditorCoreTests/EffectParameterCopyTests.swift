import XCTest
@testable import EditorCore

final class EffectParameterCopyTests: XCTestCase {
    private func video(_ effects: [EffectInstance] = []) -> Layer {
        Layer(name: "Video", type: .video, inPoint: .fromSeconds(4), outPoint: .fromSeconds(10),
              startTime: .fromSeconds(2), effects: effects,
              payload: .video(assetID: UUID(), sourceDuration: .fromSeconds(12)))
    }

    func testInspectorOrderAndPinnedSource() {
        let ids = ["fx.echo", "transition.film_roll", "key.luma"]
        let layer = video(ids.map { EffectInstance(effectID: $0) })
        XCTAssertEqual(layer.inspectorEffects.map(\.effectID), Array(ids.reversed()))
        XCTAssertEqual(layer.effects.map(\.effectID), ids)
        XCTAssertTrue(layer.canMovePanel(at: 1, .up))
        XCTAssertTrue(layer.canMovePanel(at: 2, .down))
        XCTAssertFalse(layer.canMovePanel(at: 2, .up))
        XCTAssertFalse(layer.canMovePanel(at: 1, .down))
        XCTAssertFalse(layer.canMovePanel(at: 0, .up))
        XCTAssertEqual(1 + Layer.PanelMove.up.renderOffset, 2)
        XCTAssertEqual(2 + Layer.PanelMove.down.renderOffset, 1)
    }

    func testSnapshotPreservesCurvesAndOffsetsTrimmedClips() throws {
        let key = Keyframe<PropertyValue>(time: .fromSeconds(2.25), value: .double(40),
                                          interpolation: .linear)
        var fx = EffectInstance(effectID: "key.luma", parameters: [
            "threshold": .init(staticValue: .double(10), keyframes: [key])
        ], effectOpacity: .init(staticValue: 60), linkedLayerMaskIDs: [UUID()])
        let copy = EffectParameterCopy(effect: fx, layer: video([fx]))
        fx.parameters.removeAll()
        var target = video()
        target.startTime = target.inPoint
        let id = try XCTUnwrap(copy.paste(on: &target))
        XCTAssertNotEqual(id, fx.id)
        let pasted = try XCTUnwrap(target.effects.first)
        XCTAssertEqual(pasted.effectOpacity.staticValue, 60)
        XCTAssertTrue(pasted.linkedLayerMaskIDs.isEmpty)
        let frame = try XCTUnwrap(pasted.parameters["threshold"]?.keyframes.first)
        XCTAssertEqual(frame.time.seconds, 0.25, accuracy: 0.00001)
        XCTAssertEqual(frame.value, key.value)
        XCTAssertEqual(frame.interpolation, key.interpolation)
        XCTAssertNotEqual(frame.id, key.id)
        copy.paste(on: &target)
        XCTAssertNotEqual(target.effects.last?.parameters["threshold"]?.keyframes.first?.id, frame.id)
    }

    func testReplaceOnlyChosenInstanceAndUndo() {
        let source = EffectInstance(effectID: "key.luma", effectOpacity: .init(staticValue: 30))
        let copy = EffectParameterCopy(effect: source, layer: video([source]))
        let old = EffectInstance(effectID: "key.luma", isEnabled: false, linkedLayerMaskIDs: [UUID()])
        let layer = video([EffectInstance(effectID: "key.luma"), old])
        let doc = EditorDocument(project: Project(name: "Test", compositions: [Composition(layers: [layer])]))
        doc.mutate(label: "Paste") { project in
            let id = copy.paste(on: &project.compositions[0].layers[0], replacing: old.id)
            XCTAssertEqual(id, old.id)
        }
        var expected = old
        expected.effectOpacity = source.effectOpacity
        XCTAssertEqual(doc.project.compositions[0].layers[0].effects, [layer.effects[0], expected])
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.project.compositions[0].layers[0], layer)
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.project.compositions[0].layers[0].effects.last, expected)
    }

    func testSourceRestrictionsAndWrongTarget() throws {
        let echo = EffectInstance(effectID: "fx.echo")
        let copy = EffectParameterCopy(effect: echo, layer: video([echo]))
        let other = EffectInstance(effectID: "key.luma")
        var layer = video([other])
        XCTAssertNil(copy.paste(on: &layer, replacing: other.id))
        let id = try XCTUnwrap(copy.paste(on: &layer))
        XCTAssertEqual(layer.effects.first?.id, id)
        XCTAssertNil(copy.paste(on: &layer))
        XCTAssertEqual(copy.paste(on: &layer, replacing: id), id)
        layer.isLocked = true
        XCTAssertNil(copy.paste(on: &layer, replacing: id))
        XCTAssertFalse(copy.canPaste(on: .subtitle(in: Composition(), at: .zero)))
    }
}
