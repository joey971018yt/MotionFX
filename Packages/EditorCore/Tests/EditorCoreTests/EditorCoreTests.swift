import XCTest
@testable import EditorCore
import CurveMath

final class EditorCoreTests: XCTestCase {
    func testRationalTimeArithmeticAndEquality() {
        let t1 = RationalTime.fromSeconds(0.5)
        let t2 = RationalTime(value: 15, timescale: 30)
        XCTAssertEqual(t1, t2)
        XCTAssertEqual((t1 + t2).seconds, 1.0, accuracy: 1e-9)
        XCTAssertEqual((t1 - t2).seconds, 0.0, accuracy: 1e-9)
        XCTAssertTrue(RationalTime.fromSeconds(0.25) < t1)
    }

    func testAnimatablePropertyInterpolationAndSeparateDimensions() {
        var transform = TransformState(
            position: AnimatableProperty(
                staticValue: Vec2(x: 0, y: 0),
                keyframes: [
                    Keyframe(time: .zero, value: Vec2(x: 0, y: 0), interpolation: .linear),
                    Keyframe(time: .fromSeconds(2.0), value: Vec2(x: 200, y: 400), interpolation: .linear)
                ]
            )
        )
        XCTAssertEqual(transform.evaluatedPosition(at: .fromSeconds(1.0)), Vec2(x: 100, y: 200))

        transform.setSeparateDimensions(true)
        XCTAssertTrue(transform.separateDimensions)
        XCTAssertEqual(transform.evaluatedPosition(at: .fromSeconds(1.0)).x, 100, accuracy: 1e-6)
        XCTAssertEqual(transform.evaluatedPosition(at: .fromSeconds(1.0)).y, 200, accuracy: 1e-6)

        // Hold 模式測試
        let holdProp = AnimatableProperty<Double>(
            staticValue: 0,
            keyframes: [
                Keyframe(time: .zero, value: 10, interpolation: .hold),
                Keyframe(time: .fromSeconds(2.0), value: 90, interpolation: .linear)
            ]
        )
        XCTAssertEqual(holdProp.evaluate(at: .fromSeconds(1.5)), 10.0)
        XCTAssertEqual(holdProp.evaluate(at: .fromSeconds(2.0)), 90.0)
    }

    func testParentingMatrixAndCycleProtection() {
        let parent = Layer(
            name: "Null",
            type: .null,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 100, y: 50)),
                scale: AnimatableProperty(staticValue: Vec2(x: 200, y: 200))
            ),
            payload: .null
        )
        let child = Layer(
            name: "Clip",
            type: .solid,
            parentID: parent.id,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 10, y: 20))
            ),
            payload: .solid(color: .white, width: 100, height: 100)
        )

        let world = LayerTransformResolver.worldMatrix(for: child.id, in: [parent, child], at: .zero)
        let origin = world.transformPoint(.zero)
        XCTAssertEqual(origin.x, 120.0, accuracy: 1e-6)
        XCTAssertEqual(origin.y, 90.0, accuracy: 1e-6)

        // 環狀參照不應無限遞迴
        var a = Layer(name: "A", type: .null, payload: .null)
        var b = Layer(name: "B", type: .null, parentID: a.id, payload: .null)
        a.parentID = b.id
        let cycleMatrix = LayerTransformResolver.worldMatrix(for: a.id, in: [a, b], at: .zero)
        XCTAssertTrue(cycleMatrix.m02.isFinite)
    }

    func testUndoRedoHistoryLimitAndTransactionCoalescing() {
        let doc = EditorDocument(project: Project(name: "UndoTest"), maxHistoryCount: 120)

        // 模擬 50 次拖曳應合併為 1 筆 Undo
        doc.beginContinuousEdit(label: "拖曳縮放")
        for step in 1...50 {
            doc.applyContinuousEdit { $0.name = "Drag \(step)" }
        }
        doc.commitContinuousEdit()

        XCTAssertEqual(doc.undoManager.undoCount, 1)
        XCTAssertEqual(doc.project.name, "Drag 50")
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.project.name, "UndoTest")
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.project.name, "Drag 50")

        // 連續 130 筆獨立操作，Undo 上限應維持 120
        for i in 1...130 {
            doc.mutate(label: "Rename \(i)") { $0.name = "P\(i)" }
        }
        XCTAssertEqual(doc.undoManager.undoCount, 120)
    }

    func testSplitLayerAndProjectJSONRoundTrip() throws {
        let clip = Layer(
            name: "Main",
            type: .solid,
            inPoint: .zero,
            outPoint: .fromSeconds(4.0),
            payload: .solid(color: .white, width: 1080, height: 1920)
        )
        let doc = EditorDocument(project: Project(name: "RoundTrip"))
        doc.addLayer(clip)

        let secondID = doc.splitLayer(id: clip.id, at: .fromSeconds(1.5))
        XCTAssertNotNil(secondID)

        let layers = doc.project.compositions[0].layers
        XCTAssertEqual(layers.count, 2)
        XCTAssertEqual(layers[0].outPoint, .fromSeconds(1.5))
        XCTAssertEqual(layers[1].inPoint, .fromSeconds(1.5))
        XCTAssertEqual(layers[1].outPoint, .fromSeconds(4.0))

        let encoded = try SchemaMigrator.encodeProject(doc.project)
        let (decoded, report) = try SchemaMigrator.migrateIfNeeded(projectData: encoded)
        XCTAssertEqual(decoded.name, doc.project.name)
        XCTAssertEqual(decoded.compositions[0].layers.count, 2)
        XCTAssertEqual(report.migratedVersion, Project.currentSchemaVersion)
    }
}
