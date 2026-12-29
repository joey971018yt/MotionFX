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
        let b = Layer(name: "B", type: .null, parentID: a.id, payload: .null)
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

    func testCanvasDimensionSanitizationAndAspectRatios() {
        XCTAssertEqual(CanvasDimensionLimits.sanitized(10), 64)
        XCTAssertEqual(CanvasDimensionLimits.sanitized(65), 66)
        XCTAssertEqual(CanvasDimensionLimits.sanitized(1081), 1082)
        XCTAssertEqual(CanvasDimensionLimits.sanitized(1920), 1920)
        XCTAssertEqual(CanvasDimensionLimits.sanitized(7680), 7680)
        XCTAssertEqual(CanvasDimensionLimits.sanitized(9999), 7680)

        XCTAssertEqual(CanvasAspectRatio.displayRatioLabel(width: 1080, height: 1920), "9:16")
        XCTAssertEqual(CanvasAspectRatio.displayRatioLabel(width: 1920, height: 1080), "16:9")
        XCTAssertEqual(CanvasAspectRatio.displayRatioLabel(width: 1080, height: 1350), "4:5")
        XCTAssertEqual(CanvasAspectRatio.displayRatioLabel(width: 2560, height: 1080), "21:9")
        XCTAssertEqual(CanvasAspectRatio.displayRatioLabel(width: 1200, height: 1400), "6:7")
        XCTAssertEqual(CanvasAspectRatio.displayRatioLabel(width: 2000, height: 750), "8:3")

        let custom5x7 = CanvasAspectRatio.dimensionsFitting(ratioWidth: 5, ratioHeight: 7, baseShortEdge: 1000)
        XCTAssertEqual(custom5x7.width, 1000)
        XCTAssertEqual(custom5x7.height, 1400)

        let cinema = CanvasAspectRatio.dimensionsFitting(ratioWidth: 2.39, ratioHeight: 1, baseShortEdge: 1080)
        XCTAssertEqual(cinema.height, 1080)
        XCTAssertEqual(cinema.width % 2, 0)
        XCTAssertEqual(Double(cinema.width) / Double(cinema.height), 2.39, accuracy: 0.01)

        let anchoredW = CanvasAspectRatio.dimensionsFitting(ratioWidth: 4, ratioHeight: 5, anchorWidth: 1080)
        XCTAssertEqual(anchoredW.width, 1080)
        XCTAssertEqual(anchoredW.height, 1350)

        let anchoredH = CanvasAspectRatio.dimensionsFitting(ratioWidth: 16, ratioHeight: 9, anchorHeight: 720)
        XCTAssertEqual(anchoredH.width, 1280)
        XCTAssertEqual(anchoredH.height, 720)

        let clamped = CanvasAspectRatio.dimensionsFitting(ratioWidth: 4, ratioHeight: 1, anchorWidth: 9000)
        XCTAssertLessThanOrEqual(clamped.width, CanvasDimensionLimits.maxDimension)
        XCTAssertEqual(clamped.width % 2, 0)
        XCTAssertEqual(clamped.height % 2, 0)

        let scaled4K = CanvasAspectRatio.scaledDimensions(width: 1080, height: 1350, targetShortEdge: 2160)
        XCTAssertEqual(scaled4K.width, 2160)
        XCTAssertEqual(scaled4K.height, 2700)
    }

    func testCropFlipReverseAndSplitPreservation() {
        let crop = LayerCrop(top: -0.2, bottom: 0.25, left: 0.1, right: 1.5)
        XCTAssertEqual(crop.top, 0.0, accuracy: 1e-6)
        XCTAssertEqual(crop.bottom, 0.25, accuracy: 1e-6)
        XCTAssertEqual(crop.left, 0.1, accuracy: 1e-6)
        XCTAssertEqual(crop.right, 0.95, accuracy: 1e-6)
        XCTAssertFalse(crop.isZero)
        XCTAssertTrue(LayerCrop.zero.isZero)

        let layer = Layer(
            name: "ReversedClip",
            type: .video,
            inPoint: .zero,
            outPoint: .fromSeconds(4.0),
            transform: TransformState(
                flipHorizontal: true,
                flipVertical: false,
                crop: LayerCrop(top: 0.1, bottom: 0.1, left: 0.05, right: 0.05)
            ),
            payload: .video(assetID: UUID(), sourceDuration: .fromSeconds(4.0)),
            isReversed: true
        )
        let doc = EditorDocument(project: Project(name: "ReverseTest"))
        doc.addLayer(layer)
        let splitID = doc.splitLayer(id: layer.id, at: .fromSeconds(2.0))
        XCTAssertNotNil(splitID)

        let layers = doc.project.compositions[0].layers
        XCTAssertEqual(layers.count, 2)
        XCTAssertTrue(layers[0].isReversed)
        XCTAssertTrue(layers[1].isReversed)
        XCTAssertTrue(layers[1].transform.flipHorizontal)
        XCTAssertFalse(layers[1].transform.flipVertical)
        XCTAssertEqual(layers[1].transform.crop.top, 0.1, accuracy: 1e-6)
    }

    func testWorldBoundsWithCropRotationAndViewportSnap() {
        let layer = Layer(
            name: "CropLayer",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 8, y: 12)),
                crop: LayerCrop(top: 0.25, bottom: 0.0, left: 0.1, right: 0.2)
            ),
            payload: .solid(color: .white, width: 1000, height: 1000)
        )
        let comp = Composition(width: 1080, height: 1920, layers: [layer])
        let bounds = LayerTransformResolver.worldBounds(
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(bounds.minX, 108.0, accuracy: 1e-6)
        XCTAssertEqual(bounds.maxX, 808.0, accuracy: 1e-6)
        XCTAssertEqual(bounds.minY, 262.0, accuracy: 1e-6)
        XCTAssertEqual(bounds.maxY, 1012.0, accuracy: 1e-6)

        // Rotated square bounds should expand symmetrically
        let rotatedLayer = Layer(
            name: "Rotated",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 540, y: 960)),
                anchorPoint: AnimatableProperty(staticValue: Vec2(x: 50, y: 50)),
                rotation: AnimatableProperty(staticValue: 45)
            ),
            payload: .solid(color: .white, width: 100, height: 100)
        )
        let rotComp = Composition(width: 1080, height: 1920, layers: [rotatedLayer])
        let rotBounds = LayerTransformResolver.worldBounds(
            for: rotatedLayer,
            in: rotComp,
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(rotBounds.centerX, 540.0, accuracy: 1e-6)
        XCTAssertEqual(rotBounds.centerY, 960.0, accuracy: 1e-6)
        XCTAssertEqual(rotBounds.width, 100.0 * sqrt(2.0), accuracy: 1e-4)

        // Viewport snap: left edge near 0 and centerY near 960
        let snapBounds = LayerBounds(
            minX: 5.0,
            maxX: 205.0,
            minY: 856.0,
            maxY: 1056.0,
            corners: []
        )
        let snapResult = ViewportSnapEngine.snap(
            bounds: snapBounds,
            compositionWidth: 1080.0,
            compositionHeight: 1920.0,
            threshold: 10.0
        )
        XCTAssertEqual(snapResult.deltaX, -5.0, accuracy: 1e-6)
        XCTAssertEqual(snapResult.deltaY, 4.0, accuracy: 1e-6)
        XCTAssertTrue(snapResult.activeGuides.contains { $0.kind == .leftEdge })
        XCTAssertTrue(snapResult.activeGuides.contains { $0.kind == .centerY })
    }

    func testExportSettingsKbpsAACAndLegacyDecoding() throws {
        XCTAssertEqual(VideoCodecPreset.proRes422.normalizedForMP4, .hevc)
        XCTAssertEqual(VideoCodecPreset.h264.normalizedForMP4, .h264)
        XCTAssertEqual(AudioBitratePreset.kbps128.bitsPerSecond, 128_000)
        XCTAssertEqual(AudioBitratePreset.kbps192.bitsPerSecond, 192_000)
        XCTAssertEqual(AudioBitratePreset.kbps256.bitsPerSecond, 256_000)
        XCTAssertEqual(AudioBitratePreset.kbps320.bitsPerSecond, 320_000)

        let clampedLow = ExportSettings(bitrateMode: .custom, customBitrateKbps: 100)
        XCTAssertEqual(clampedLow.effectiveVideoBitrateKbps, ExportSettings.minVideoBitrateKbps)

        let clampedHigh = ExportSettings(bitrateMode: .custom, customBitrateKbps: 250_000)
        XCTAssertEqual(clampedHigh.effectiveVideoBitrateKbps, ExportSettings.maxVideoBitrateKbps)
        XCTAssertEqual(clampedHigh.bitrateMbps, 100.0, accuracy: 1e-6)

        let recH264 = ExportSettings.recommendedBitrateKbps(width: 1920, height: 1080, fps: 30, codec: .h264)
        let recHEVC = ExportSettings.recommendedBitrateKbps(width: 1920, height: 1080, fps: 30, codec: .hevc)
        XCTAssertGreaterThan(recH264, recHEVC)

        // Legacy JSON decoding without new fields (flip/crop/isReversed/bitrateMode/customBitrateKbps/audioBitrate)
        let baseLayer = Layer(name: "Legacy", type: .solid, payload: .solid(color: .white, width: 1080, height: 1920))
        let baseProject = Project(
            name: "LegacyProject",
            globalExportSettings: ExportSettings(codec: .h264, bitrateMbps: 18.5),
            compositions: [Composition(layers: [baseLayer])]
        )
        let encoded = try SchemaMigrator.encodeProject(baseProject, prettyPrinted: false)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        if var settings = root["globalExportSettings"] as? [String: Any] {
            settings.removeValue(forKey: "bitrateMode")
            settings.removeValue(forKey: "customBitrateKbps")
            settings.removeValue(forKey: "audioBitrate")
            root["globalExportSettings"] = settings
        }
        if var comps = root["compositions"] as? [[String: Any]],
           var layers = comps[0]["layers"] as? [[String: Any]] {
            layers[0].removeValue(forKey: "isReversed")
            if var transform = layers[0]["transform"] as? [String: Any] {
                transform.removeValue(forKey: "flipHorizontal")
                transform.removeValue(forKey: "flipVertical")
                transform.removeValue(forKey: "crop")
                layers[0]["transform"] = transform
            }
            comps[0]["layers"] = layers
            root["compositions"] = comps
        }
        let legacyData = try JSONSerialization.data(withJSONObject: root)
        let (decoded, _) = try SchemaMigrator.migrateIfNeeded(projectData: legacyData)
        XCTAssertEqual(decoded.globalExportSettings.bitrateMode, .recommended)
        XCTAssertEqual(decoded.globalExportSettings.customBitrateKbps, 18_500)
        XCTAssertEqual(decoded.globalExportSettings.audioBitrate, .kbps256)
        let decodedLayer = decoded.compositions[0].layers[0]
        XCTAssertFalse(decodedLayer.isReversed)
        XCTAssertFalse(decodedLayer.transform.flipHorizontal)
        XCTAssertFalse(decodedLayer.transform.flipVertical)
        XCTAssertTrue(decodedLayer.transform.crop.isZero)
    }
}
