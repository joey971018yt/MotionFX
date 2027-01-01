import XCTest
@testable import EditorCore
import CurveMath

final class EditorCoreTests: XCTestCase {
    func testTimelineMediaNamesPreserveOriginalAndCustomNames() {
        let first = AssetReference(kind: .video, originalFilename: "IMG_4321.mov", relativePath: "v1")
        let audio = AssetReference(kind: .audio, originalFilename: "Track.one.m4a", relativePath: "a")
        let second = AssetReference(kind: .video, originalFilename: "IMG_4321.mov", relativePath: "v2")
        let names = TimelineMediaNames(assets: [first, audio, second])
        let duration = RationalTime.fromSeconds(5)
        var video = Layer(name: "IMG_4321", type: .video, outPoint: duration,
                          payload: .video(assetID: second.id, sourceDuration: duration))
        let sound = Layer(name: "Track.one", type: .audio, outPoint: duration,
                          payload: .audio(assetID: audio.id, volumeDB: 0))
        XCTAssertEqual(names.displayName(for: video), "影片 2")
        XCTAssertEqual(names.displayName(for: sound), "音訊 1")
        XCTAssertEqual(video.name, "IMG_4321")
        video.name += " (2)"
        XCTAssertEqual(names.displayName(for: video), "影片 2 (2)")
        video.name = "IMG_4321 訪談"
        XCTAssertEqual(names.displayName(for: video), video.name)
        XCTAssertEqual(TimelineMediaNames(assets: []).displayName(for: sound), "Track.one")
    }

    func testInstantSubtitleAndLiveEdits() throws {
        let comp = Composition(width: 1920, height: 1080, duration: .fromSeconds(10))
        var layer = Layer.subtitle(in: comp, at: .fromSeconds(2))
        XCTAssertTrue(layer.isActive(at: .fromSeconds(2)))
        XCTAssertEqual(layer.outPoint, .fromSeconds(5))
        XCTAssertEqual(layer.textStyle?.placement, .bottom)
        XCTAssertEqual(TextLayerValues(layer)?.content, "文字")
        XCTAssertEqual(Layer.subtitle(in: comp, at: .fromSeconds(9)).outPoint, comp.duration)
        XCTAssertEqual(Layer.subtitle(in: comp, at: comp.duration).inPoint, .fromSeconds(7))
        let original = layer
        layer.effects = [EffectInstance(effectID: "stylize.invert")]
        let effects = layer.effects
        var values = try XCTUnwrap(TextLayerValues(layer))
        values.content = ""
        values.apply(to: &layer)
        XCTAssertEqual(TextLayerValues(layer)?.content, "")
        values.content = "  Hello\n世界  "
        values.style.alignment = .right
        values.size = 96
        values.apply(to: &layer)
        XCTAssertEqual(TextLayerValues(layer), values)
        XCTAssertEqual(layer.effects, effects)
        XCTAssertEqual(layer.id, original.id)
        XCTAssertEqual(layer.inPoint, original.inPoint)
        XCTAssertEqual(layer.transform, original.transform)
        layer.isLocked = true
        values.content = "Should not overwrite"
        values.apply(to: &layer)
        XCTAssertEqual(TextLayerValues(layer)?.content, "  Hello\n世界  ")
    }

    func testV240TextAlignmentMigration() throws {
        let legacy = Data(#"{"placement":"bottom","outlined":true}"#.utf8)
        let style = try JSONDecoder().decode(TextLayerStyle.self, from: legacy)
        XCTAssertEqual(style, .init(placement: .bottom, outlined: true, alignment: .center))
    }

    func testTextLayerStyleAndLegacyDecoding() throws {
        let payload = LayerPayload.text(content: "字幕\n第二行", fontName: "PingFangTC-Semibold",
                                        fontSize: 60, color: .white)
        var layer = Layer(name: "字幕", type: .text, effects: [EffectInstance(effectID: "blur.gaussian")],
                          payload: payload)
        let old = try JSONEncoder().encode(layer)
        XCTAssertNil(try JSONDecoder().decode(Layer.self, from: old).textStyle)
        layer.textStyle = .init(placement: .bottom, outlined: true, fontAssetID: UUID())
        XCTAssertEqual(try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer)), layer)
        let doc = EditorDocument(project: Project(name: "字幕", compositions: [Composition(layers: [layer])]))
        XCTAssertNotNil(doc.splitLayer(id: layer.id, at: .fromSeconds(1)))
        XCTAssertEqual(doc.project.compositions[0].layers.last?.textStyle, layer.textStyle)
    }

    func testCompositionEndDrag() {
        let targets = [TimelineSnapTarget(time: 10, kind: .compositionEnd),
                       TimelineSnapTarget(time: 7.125, kind: .clipOut),
                       TimelineSnapTarget(time: 12, kind: .playhead)]
        func end(_ time: Double, threshold: Double = 0.1) -> Double {
            TimelineSnapEngine.compositionEnd(rawTime: time, fps: 30, targets: targets, threshold: threshold)
        }
        XCTAssertEqual(end(7.1), 7.125)
        XCTAssertEqual(end(7.1, threshold: 0), 7.1)
        XCTAssertEqual(end(12.07), 12)
        XCTAssertEqual(end(10.04), 301.0 / 30)
        XCTAssertEqual(end(-1), 1)
        XCTAssertEqual(end(750), 600)
    }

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

        // Rotated square bounds should expand symmetrically around media center
        let rotatedLayer = Layer(
            name: "Rotated",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 490, y: 910)),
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

    func testVideoAndImageAutoFitContentToWorldMatrixAndBounds() {
        // 1. 16-aligned 16:9 video (1456x816) in 1920x1080 comp -> fills canvas with no hairlines
        let videoAssetID = UUID()
        let videoAsset = AssetReference(
            id: videoAssetID,
            kind: .video,
            originalFilename: "clip.mp4",
            relativePath: "media/clip.mp4",
            width: 1456,
            height: 816
        )
        let videoLayer = Layer(
            name: "Clip16x9",
            type: .video,
            payload: .video(assetID: videoAssetID, sourceDuration: .fromSeconds(5.0))
        )
        let videoComp = Composition(width: 1920, height: 1080, layers: [videoLayer])
        let videoAssets = [videoAssetID: videoAsset]

        let videoFit = LayerTransformResolver.baseFitParams(
            for: videoLayer,
            in: videoComp,
            sourceSize: Vec2(x: 1456, y: 816)
        )
        let expectedVideoScale = max(1920.0 / 1456.0, 1080.0 / 816.0)
        XCTAssertTrue(videoFit.usesAutoFit)
        XCTAssertEqual(videoFit.scale, expectedVideoScale, accuracy: 1e-6)
        XCTAssertEqual(videoFit.fittedSize.x, 1456.0 * expectedVideoScale, accuracy: 1e-6)
        XCTAssertEqual(videoFit.fittedSize.y, 1080.0, accuracy: 1e-6)
        XCTAssertEqual(videoFit.offsetY, 0.0, accuracy: 1e-6)

        let videoFittedSize = LayerTransformResolver.baseFittedSize(
            for: videoLayer,
            in: videoComp,
            assetsByID: videoAssets
        )
        XCTAssertEqual(videoFittedSize.x, videoFit.fittedSize.x, accuracy: 1e-6)
        XCTAssertEqual(videoFittedSize.y, videoFit.fittedSize.y, accuracy: 1e-6)

        let videoBounds = LayerTransformResolver.worldBounds(
            for: videoLayer,
            in: videoComp,
            assetsByID: videoAssets,
            at: .zero
        )
        XCTAssertLessThanOrEqual(videoBounds.minX, 0.0)
        XCTAssertGreaterThanOrEqual(videoBounds.maxX, 1920.0)
        XCTAssertEqual(videoBounds.minY, 0.0, accuracy: 1e-6)
        XCTAssertEqual(videoBounds.maxY, 1080.0, accuracy: 1e-6)
        XCTAssertEqual(videoBounds.centerX, 960.0, accuracy: 1e-6)
        XCTAssertEqual(videoBounds.centerY, 540.0, accuracy: 1e-6)

        let videoMatrix = LayerTransformResolver.contentToWorldMatrix(
            for: videoLayer,
            in: videoComp,
            sourceSize: Vec2(x: 1456, y: 816),
            at: .zero
        )
        let mappedCenter = videoMatrix.transformPoint(Vec2(x: 728, y: 408))
        XCTAssertEqual(mappedCenter.x, 960.0, accuracy: 1e-6)
        XCTAssertEqual(mappedCenter.y, 540.0, accuracy: 1e-6)

        // 2. 9:16 portrait image (1080x1920) in 1920x1080 comp -> centered strict Aspect Fit
        let imageAssetID = UUID()
        let imageAsset = AssetReference(
            id: imageAssetID,
            kind: .image,
            originalFilename: "portrait.png",
            relativePath: "media/portrait.png",
            width: 1080,
            height: 1920
        )
        let imageLayer = Layer(
            name: "PortraitImg",
            type: .image,
            payload: .image(assetID: imageAssetID)
        )
        let imageComp = Composition(width: 1920, height: 1080, layers: [imageLayer])
        let imageAssets = [imageAssetID: imageAsset]

        let imageFit = LayerTransformResolver.baseFitParams(
            for: imageLayer,
            in: imageComp,
            sourceSize: Vec2(x: 1080, y: 1920)
        )
        XCTAssertTrue(imageFit.usesAutoFit)
        XCTAssertEqual(imageFit.scale, 1080.0 / 1920.0, accuracy: 1e-6)
        XCTAssertEqual(imageFit.fittedSize.x, 607.5, accuracy: 1e-6)
        XCTAssertEqual(imageFit.fittedSize.y, 1080.0, accuracy: 1e-6)
        XCTAssertEqual(imageFit.offsetX, 656.25, accuracy: 1e-6)
        XCTAssertEqual(imageFit.offsetY, 0.0, accuracy: 1e-6)

        let imageBounds = LayerTransformResolver.worldBounds(
            for: imageLayer,
            in: imageComp,
            assetsByID: imageAssets,
            at: .zero
        )
        XCTAssertEqual(imageBounds.minX, 656.25, accuracy: 1e-6)
        XCTAssertEqual(imageBounds.maxX, 1263.75, accuracy: 1e-6)
        XCTAssertEqual(imageBounds.minY, 0.0, accuracy: 1e-6)
        XCTAssertEqual(imageBounds.maxY, 1080.0, accuracy: 1e-6)
        XCTAssertEqual(imageBounds.centerX, 960.0, accuracy: 1e-6)
        XCTAssertEqual(imageBounds.centerY, 540.0, accuracy: 1e-6)

        // 3. Center-pivot scaling and rotation keep canvas center fixed
        let transformedImage = Layer(
            name: "TransformedPortrait",
            type: .image,
            transform: TransformState(
                scale: AnimatableProperty(staticValue: Vec2(x: 50, y: 50)),
                rotation: AnimatableProperty(staticValue: 90)
            ),
            payload: .image(assetID: imageAssetID)
        )
        let transformedComp = Composition(width: 1920, height: 1080, layers: [transformedImage])
        let transformedBounds = LayerTransformResolver.worldBounds(
            for: transformedImage,
            in: transformedComp,
            assetsByID: imageAssets,
            at: .zero
        )
        XCTAssertEqual(transformedBounds.centerX, 960.0, accuracy: 1e-6)
        XCTAssertEqual(transformedBounds.centerY, 540.0, accuracy: 1e-6)
        XCTAssertEqual(transformedBounds.width, 540.0, accuracy: 1e-5)
        XCTAssertEqual(transformedBounds.height, 303.75, accuracy: 1e-5)

        // 4. Solid layers stay in raw pixel coordinates (usesAutoFit == false)
        let solidLayer = Layer(
            name: "RawSolid",
            type: .solid,
            payload: .solid(color: .white, width: 640, height: 360)
        )
        let solidComp = Composition(width: 1920, height: 1080, layers: [solidLayer])
        let solidFit = LayerTransformResolver.baseFitParams(
            for: solidLayer,
            in: solidComp,
            sourceSize: Vec2(x: 640, y: 360)
        )
        XCTAssertFalse(solidFit.usesAutoFit)
        XCTAssertEqual(solidFit.scale, 1.0, accuracy: 1e-6)
        XCTAssertEqual(solidFit.offsetX, 0.0, accuracy: 1e-6)
        XCTAssertEqual(solidFit.offsetY, 0.0, accuracy: 1e-6)
        XCTAssertEqual(solidFit.fittedSize, Vec2(x: 640, y: 360))

        let solidWorld = LayerTransformResolver.worldMatrix(for: solidLayer.id, in: solidComp.layers, at: .zero)
        let solidContent = LayerTransformResolver.contentToWorldMatrix(
            for: solidLayer,
            in: solidComp,
            sourceSize: Vec2(x: 640, y: 360),
            at: .zero
        )
        XCTAssertEqual(solidContent, solidWorld)

        let solidBounds = LayerTransformResolver.worldBounds(
            for: solidLayer,
            in: solidComp,
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(solidBounds.minX, 0.0, accuracy: 1e-6)
        XCTAssertEqual(solidBounds.maxX, 640.0, accuracy: 1e-6)
        XCTAssertEqual(solidBounds.minY, 0.0, accuracy: 1e-6)
        XCTAssertEqual(solidBounds.maxY, 360.0, accuracy: 1e-6)
    }

    func testSeparateScaleDimensionsAndLegacyDecoding() throws {
        var transform = TransformState(
            scale: AnimatableProperty(
                staticValue: Vec2(x: 120, y: 80),
                keyframes: [
                    Keyframe(
                        time: .zero,
                        value: Vec2(x: 100, y: 100),
                        interpolation: .linear,
                        handleLock: .broken,
                        inInfluence: Vec2(x: 0.2, y: 0.8),
                        outInfluence: Vec2(x: 0.4, y: 0.1)
                    ),
                    Keyframe(
                        time: .fromSeconds(2.0),
                        value: Vec2(x: 200, y: 300),
                        interpolation: .linear
                    )
                ]
            )
        )
        XCTAssertFalse(transform.separateScaleDimensions)
        XCTAssertTrue(transform.uniformScaleLocked)
        let coupledMid = transform.evaluatedScale(at: .fromSeconds(1.0))
        XCTAssertEqual(coupledMid.x, 150.0, accuracy: 1e-6)
        XCTAssertEqual(coupledMid.y, 200.0, accuracy: 1e-6)

        // Split scale keyframes into scaleX / scaleY preserving metadata
        transform.setSeparateScaleDimensions(true)
        XCTAssertTrue(transform.separateScaleDimensions)
        XCTAssertFalse(transform.uniformScaleLocked)
        XCTAssertEqual(transform.scaleX.staticValue, 120.0, accuracy: 1e-6)
        XCTAssertEqual(transform.scaleY.staticValue, 80.0, accuracy: 1e-6)
        XCTAssertEqual(transform.scaleX.keyframes.count, 2)
        XCTAssertEqual(transform.scaleY.keyframes.count, 2)
        XCTAssertEqual(transform.scaleX.keyframes[0].interpolation, .linear)
        XCTAssertEqual(transform.scaleX.keyframes[0].handleLock, .broken)
        XCTAssertEqual(transform.scaleX.keyframes[0].inInfluence, Vec2(x: 0.2, y: 0.8))
        XCTAssertEqual(transform.scaleX.keyframes[0].outInfluence, Vec2(x: 0.4, y: 0.1))
        XCTAssertEqual(transform.scaleY.keyframes[0].interpolation, .linear)
        XCTAssertEqual(transform.scaleY.keyframes[0].handleLock, .broken)
        XCTAssertEqual(transform.scaleY.keyframes[0].inInfluence, Vec2(x: 0.2, y: 0.8))
        XCTAssertEqual(transform.scaleY.keyframes[0].outInfluence, Vec2(x: 0.4, y: 0.1))

        // Divergent X/Y keyframe evaluated via evaluatedScale and localMatrix
        transform.scaleY.upsertKeyframe(
            Keyframe(time: .fromSeconds(1.0), value: 400.0, interpolation: .linear)
        )
        let diverged = transform.evaluatedScale(at: .fromSeconds(1.0))
        XCTAssertEqual(diverged.x, 150.0, accuracy: 1e-6)
        XCTAssertEqual(diverged.y, 400.0, accuracy: 1e-6)

        let scaledLayer = Layer(
            name: "ScaleXYLayer",
            type: .solid,
            transform: transform,
            payload: .solid(color: .white, width: 100, height: 100)
        )
        let localMat = LayerTransformResolver.localMatrix(for: scaledLayer, at: .fromSeconds(1.0))
        let mapped = localMat.transformPoint(Vec2(x: 100, y: 100))
        XCTAssertEqual(mapped.x, 150.0, accuracy: 1e-6)
        XCTAssertEqual(mapped.y, 400.0, accuracy: 1e-6)

        // Merge scaleX / scaleY keyframes back into coupled scale
        transform.setSeparateScaleDimensions(false)
        XCTAssertFalse(transform.separateScaleDimensions)
        XCTAssertEqual(transform.scale.staticValue, Vec2(x: 120, y: 80))
        XCTAssertEqual(transform.scale.keyframes.count, 3)
        let mergedMid = transform.evaluatedScale(at: .fromSeconds(1.0))
        XCTAssertEqual(mergedMid.x, 150.0, accuracy: 1e-6)
        XCTAssertEqual(mergedMid.y, 400.0, accuracy: 1e-6)
        let mergedEnd = transform.evaluatedScale(at: .fromSeconds(2.0))
        XCTAssertEqual(mergedEnd.x, 200.0, accuracy: 1e-6)
        XCTAssertEqual(mergedEnd.y, 300.0, accuracy: 1e-6)

        // Round-trip JSON encoding with separateScaleDimensions = true
        let separatedLayer = Layer(
            name: "SeparatedScale",
            type: .solid,
            transform: TransformState(
                separateScaleDimensions: true,
                scaleX: AnimatableProperty(staticValue: 160),
                scaleY: AnimatableProperty(staticValue: 75),
                uniformScaleLocked: false
            ),
            payload: .solid(color: .white, width: 100, height: 100)
        )
        let sepEncoded = try JSONEncoder().encode(separatedLayer)
        let sepDecoded = try JSONDecoder().decode(Layer.self, from: sepEncoded)
        XCTAssertTrue(sepDecoded.transform.separateScaleDimensions)
        XCTAssertEqual(sepDecoded.transform.scaleX.staticValue, 160.0, accuracy: 1e-6)
        XCTAssertEqual(sepDecoded.transform.scaleY.staticValue, 75.0, accuracy: 1e-6)
        XCTAssertEqual(sepDecoded.transform.evaluatedScale(at: .zero), Vec2(x: 160, y: 75))

        // Legacy JSON decoding without separateScaleDimensions / scaleX / scaleY
        let legacyLayer = Layer(
            name: "LegacyScale",
            type: .solid,
            transform: TransformState(
                scale: AnimatableProperty(staticValue: Vec2(x: 135, y: 85))
            ),
            payload: .solid(color: .white, width: 100, height: 100)
        )
        let encoded = try JSONEncoder().encode(legacyLayer)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var transformJSON = try XCTUnwrap(json["transform"] as? [String: Any])
        transformJSON.removeValue(forKey: "separateScaleDimensions")
        transformJSON.removeValue(forKey: "scaleX")
        transformJSON.removeValue(forKey: "scaleY")
        json["transform"] = transformJSON
        let strippedData = try JSONSerialization.data(withJSONObject: json)
        let decodedLegacy = try JSONDecoder().decode(Layer.self, from: strippedData)
        XCTAssertFalse(decodedLegacy.transform.separateScaleDimensions)
        XCTAssertEqual(decodedLegacy.transform.scale.staticValue, Vec2(x: 135, y: 85))
        XCTAssertEqual(decodedLegacy.transform.scaleX.staticValue, 135.0, accuracy: 1e-6)
        XCTAssertEqual(decodedLegacy.transform.scaleY.staticValue, 85.0, accuracy: 1e-6)
    }

    func testScalePivotFixedAtMediaCenterIndependentOfRotationAnchor() {
        // 1. Video layer (auto-fit) with offset rotation anchor and rotation != 0
        let videoAssetID = UUID()
        let videoAsset = AssetReference(
            id: videoAssetID,
            kind: .video,
            originalFilename: "sample.mp4",
            relativePath: "media/sample.mp4",
            width: 1920,
            height: 1080
        )
        let videoAssets = [videoAssetID: videoAsset]
        var videoLayer = Layer(
            name: "VideoPivot",
            type: .video,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 30, y: -20)),
                anchorPoint: AnimatableProperty(staticValue: Vec2(x: 420, y: -180)),
                scale: AnimatableProperty(staticValue: Vec2(x: 100, y: 100)),
                rotation: AnimatableProperty(staticValue: 37)
            ),
            payload: .video(assetID: videoAssetID, sourceDuration: .fromSeconds(5.0))
        )
        let videoComp = Composition(width: 1920, height: 1080, layers: [videoLayer])
        let baseCenter = LayerTransformResolver.worldBounds(
            for: videoLayer,
            in: videoComp,
            assetsByID: videoAssets,
            at: .zero
        )
        for scaleVec in [Vec2(x: 50, y: 50), Vec2(x: 200, y: 200), Vec2(x: 150, y: 75)] {
            videoLayer.transform.scale.staticValue = scaleVec
            let updatedComp = Composition(width: 1920, height: 1080, layers: [videoLayer])
            let scaledBounds = LayerTransformResolver.worldBounds(
                for: videoLayer,
                in: updatedComp,
                assetsByID: videoAssets,
                at: .zero
            )
            XCTAssertEqual(scaledBounds.centerX, baseCenter.centerX, accuracy: 1e-5)
            XCTAssertEqual(scaledBounds.centerY, baseCenter.centerY, accuracy: 1e-5)
        }

        // 2. Image layer (auto-fit) with offset rotation anchor and rotation != 0
        let imageAssetID = UUID()
        let imageAsset = AssetReference(
            id: imageAssetID,
            kind: .image,
            originalFilename: "photo.png",
            relativePath: "media/photo.png",
            width: 1080,
            height: 1920
        )
        let imageAssets = [imageAssetID: imageAsset]
        var imageLayer = Layer(
            name: "ImagePivot",
            type: .image,
            transform: TransformState(
                anchorPoint: AnimatableProperty(staticValue: Vec2(x: -250, y: 310)),
                scale: AnimatableProperty(staticValue: Vec2(x: 100, y: 100)),
                rotation: AnimatableProperty(staticValue: -60)
            ),
            payload: .image(assetID: imageAssetID)
        )
        let imageComp = Composition(width: 1920, height: 1080, layers: [imageLayer])
        let imageBaseCenter = LayerTransformResolver.worldBounds(
            for: imageLayer,
            in: imageComp,
            assetsByID: imageAssets,
            at: .zero
        )
        imageLayer.transform.scale.staticValue = Vec2(x: 180, y: 60)
        let scaledImageBounds = LayerTransformResolver.worldBounds(
            for: imageLayer,
            in: Composition(width: 1920, height: 1080, layers: [imageLayer]),
            assetsByID: imageAssets,
            at: .zero
        )
        XCTAssertEqual(scaledImageBounds.centerX, imageBaseCenter.centerX, accuracy: 1e-5)
        XCTAssertEqual(scaledImageBounds.centerY, imageBaseCenter.centerY, accuracy: 1e-5)

        // 3. Solid layer (non-auto-fit) scales strictly around its media center even with offset anchor
        var solidLayer = Layer(
            name: "SolidPivot",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 200, y: 150)),
                anchorPoint: AnimatableProperty(staticValue: Vec2(x: 150, y: -90)),
                scale: AnimatableProperty(staticValue: Vec2(x: 100, y: 100)),
                rotation: AnimatableProperty(staticValue: 25)
            ),
            payload: .solid(color: .white, width: 400, height: 200)
        )
        let solidComp = Composition(width: 1920, height: 1080, layers: [solidLayer])
        let solidBaseCenter = LayerTransformResolver.worldBounds(
            for: solidLayer,
            in: solidComp,
            assetsByID: [:],
            at: .zero
        )
        solidLayer.transform.scale.staticValue = Vec2(x: 200, y: 50)
        let scaledSolidBounds = LayerTransformResolver.worldBounds(
            for: solidLayer,
            in: Composition(width: 1920, height: 1080, layers: [solidLayer]),
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(scaledSolidBounds.centerX, solidBaseCenter.centerX, accuracy: 1e-5)
        XCTAssertEqual(scaledSolidBounds.centerY, solidBaseCenter.centerY, accuracy: 1e-5)
    }

    func testCustomRotationAnchorStaysFixedDuringRotationAndCompensatesOnMove() {
        var layer = Layer(
            name: "CustomAnchorSolid",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 400, y: 300))
            ),
            payload: .solid(color: .white, width: 200, height: 100)
        )
        var comp = Composition(width: 1920, height: 1080, layers: [layer])
        // Unrotated bounds: [400..600] x [300..400], top-right corner = (600, 300)
        let topRightTarget = Vec2(x: 600, y: 300)
        let moveToTR = LayerTransformResolver.resolveAnchorMove(
            toWorldPoint: topRightTarget,
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        layer.transform.anchorPoint.staticValue = moveToTR.anchorPoint
        layer.transform.position.staticValue = moveToTR.position

        for angle in [0.0, 45.0, 90.0, 180.0] {
            layer.transform.rotation.staticValue = angle
            comp = Composition(width: 1920, height: 1080, layers: [layer])
            let anchorWorld = LayerTransformResolver.rotationAnchorInWorld(
                for: layer,
                in: comp,
                assetsByID: [:],
                at: .zero
            )
            XCTAssertEqual(anchorWorld.x, topRightTarget.x, accuracy: 1e-6)
            XCTAssertEqual(anchorWorld.y, topRightTarget.y, accuracy: 1e-6)

            let bounds = LayerTransformResolver.worldBounds(
                for: layer,
                in: comp,
                assetsByID: [:],
                at: .zero
            )
            // Corner index 1 is top-right
            XCTAssertEqual(bounds.corners[1].x, topRightTarget.x, accuracy: 1e-5)
            XCTAssertEqual(bounds.corners[1].y, topRightTarget.y, accuracy: 1e-5)
        }

        // Move anchor while rotated (90 deg) -> layer corners must NOT visually jump
        layer.transform.rotation.staticValue = 90.0
        comp = Composition(width: 1920, height: 1080, layers: [layer])
        let beforeMoveBounds = LayerTransformResolver.worldBounds(
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        let newAnchorTarget = Vec2(x: 820, y: 540)
        let compensated = LayerTransformResolver.resolveAnchorMove(
            toWorldPoint: newAnchorTarget,
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        layer.transform.anchorPoint.staticValue = compensated.anchorPoint
        layer.transform.position.staticValue = compensated.position
        comp = Composition(width: 1920, height: 1080, layers: [layer])

        let afterMoveBounds = LayerTransformResolver.worldBounds(
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        for i in 0..<4 {
            XCTAssertEqual(afterMoveBounds.corners[i].x, beforeMoveBounds.corners[i].x, accuracy: 1e-5)
            XCTAssertEqual(afterMoveBounds.corners[i].y, beforeMoveBounds.corners[i].y, accuracy: 1e-5)
        }
        let updatedAnchorWorld = LayerTransformResolver.rotationAnchorInWorld(
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(updatedAnchorWorld.x, newAnchorTarget.x, accuracy: 1e-6)
        XCTAssertEqual(updatedAnchorWorld.y, newAnchorTarget.y, accuracy: 1e-6)
    }

    func testNineAnchorSnapPointsAndViewportBoundsClamping() {
        let layer = Layer(
            name: "SnapSolid",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 400, y: 300))
            ),
            payload: .solid(color: .white, width: 200, height: 100)
        )
        let comp = Composition(width: 1920, height: 1080, layers: [layer])
        let points = LayerTransformResolver.mediaAnchorSnapPoints(
            for: layer,
            in: comp,
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(points.count, 9)
        XCTAssertEqual(Set(points.map(\.kind)), Set(AnchorSnapPoint.Kind.allCases))

        // Verify exact snapping to all 9 points
        for target in points {
            let near = Vec2(x: target.position.x + 5.0, y: target.position.y - 4.0)
            let snapped = AnchorSnapEngine.snap2D(
                point: near,
                targets: points,
                compositionWidth: 1920,
                compositionHeight: 1080,
                threshold: 12.0
            )
            XCTAssertEqual(snapped.snappedTarget?.kind, target.kind)
            XCTAssertEqual(snapped.point.x, target.position.x, accuracy: 1e-6)
            XCTAssertEqual(snapped.point.y, target.position.y, accuracy: 1e-6)
        }

        // Verify rotated layer still produces 9 distinct media points matching rotated corners/midpoints
        let rotatedLayer = Layer(
            name: "RotatedSnapSolid",
            type: .solid,
            transform: TransformState(
                position: AnimatableProperty(staticValue: Vec2(x: 400, y: 300)),
                rotation: AnimatableProperty(staticValue: 45)
            ),
            payload: .solid(color: .white, width: 200, height: 100)
        )
        let rotComp = Composition(width: 1920, height: 1080, layers: [rotatedLayer])
        let rotPoints = LayerTransformResolver.mediaAnchorSnapPoints(
            for: rotatedLayer,
            in: rotComp,
            assetsByID: [:],
            at: .zero
        )
        XCTAssertEqual(rotPoints.count, 9)
        XCTAssertEqual(Set(rotPoints.map(\.kind)).count, 9)
        let rotBounds = LayerTransformResolver.worldBounds(
            for: rotatedLayer,
            in: rotComp,
            assetsByID: [:],
            at: .zero
        )
        let rotTL = rotPoints.first { $0.kind == .topLeft }!
        XCTAssertEqual(rotTL.position.x, rotBounds.corners[0].x, accuracy: 1e-6)
        XCTAssertEqual(rotTL.position.y, rotBounds.corners[0].y, accuracy: 1e-6)

        // Viewport clamping: out-of-range inputs stay strictly within [0, compW] x [0, compH]
        let clampedLow = AnchorSnapEngine.snap2D(
            point: Vec2(x: -500, y: -200),
            targets: points,
            compositionWidth: 1920,
            compositionHeight: 1080,
            threshold: 12.0
        )
        XCTAssertEqual(clampedLow.point, Vec2(x: 0, y: 0))

        let clampedHigh = AnchorSnapEngine.snap2D(
            point: Vec2(x: 5000, y: 9000),
            targets: points,
            compositionWidth: 1920,
            compositionHeight: 1080,
            threshold: 12.0
        )
        XCTAssertEqual(clampedHigh.point, Vec2(x: 1920, y: 1080))

        // Offscreen snap targets MUST NOT be snapped to
        let offscreenTargets = [
            AnchorSnapPoint(kind: .topLeft, position: Vec2(x: -5, y: 200)),
            AnchorSnapPoint(kind: .bottomRight, position: Vec2(x: 1930, y: 900))
        ]
        let noOffscreenSnap = AnchorSnapEngine.snap2D(
            point: Vec2(x: 2, y: 200),
            targets: offscreenTargets,
            compositionWidth: 1920,
            compositionHeight: 1080,
            threshold: 15.0
        )
        XCTAssertNil(noOffscreenSnap.snappedTarget)
        XCTAssertEqual(noOffscreenSnap.point, Vec2(x: 2, y: 200))

        // snapAxis: snaps along X and Y independently and clamps to viewport
        let axisX = AnchorSnapEngine.snapAxis(
            currentPoint: Vec2(x: 410, y: 350),
            isY: false,
            rawValue: 494,
            targets: points,
            compositionWidth: 1920,
            compositionHeight: 1080,
            threshold: 12.0
        )
        XCTAssertEqual(axisX.point.x, 500.0, accuracy: 1e-6)
        XCTAssertEqual(axisX.point.y, 350.0, accuracy: 1e-6)
        XCTAssertEqual(axisX.snappedTarget?.kind, .center)

        let axisYClamped = AnchorSnapEngine.snapAxis(
            currentPoint: Vec2(x: 500, y: 350),
            isY: true,
            rawValue: 2000,
            targets: points,
            compositionWidth: 1920,
            compositionHeight: 1080,
            threshold: 12.0
        )
        XCTAssertEqual(axisYClamped.point.x, 500.0, accuracy: 1e-6)
        XCTAssertEqual(axisYClamped.point.y, 1080.0, accuracy: 1e-6)
    }

    func testEffectPropertyValueBezierAndHoldKeyframeEvaluation() {
        let t0 = RationalTime.fromSeconds(0.0)
        let tMid = RationalTime.fromSeconds(0.5)
        let tEnd = RationalTime.fromSeconds(1.0)

        // .double with .linear
        let linearDouble = AnimatableProperty<PropertyValue>(
            staticValue: .double(0),
            keyframes: [
                Keyframe(time: t0, value: .double(10), interpolation: .linear),
                Keyframe(time: tEnd, value: .double(50), interpolation: .linear)
            ]
        )
        XCTAssertEqual(linearDouble.evaluate(at: tMid).doubleValue ?? -1, 30.0, accuracy: 1e-4)

        // .double with .bezier (.overshoot exceeds target mid-way)
        let overshootOut = CubicBezierCurve.overshoot.p1
        let overshootIn = Vec2(x: 1.0 - CubicBezierCurve.overshoot.p2.x, y: CubicBezierCurve.overshoot.p2.y)
        let overshootDouble = AnimatableProperty<PropertyValue>(
            staticValue: .double(0),
            keyframes: [
                Keyframe(time: t0, value: .double(0), interpolation: .bezier, outInfluence: overshootOut),
                Keyframe(time: tEnd, value: .double(100), interpolation: .bezier, inInfluence: overshootIn)
            ]
        )
        XCTAssertGreaterThan(overshootDouble.evaluate(at: tMid).doubleValue ?? 0, 100.0)

        // .double with .hold stays at start value until end keyframe
        let holdDouble = AnimatableProperty<PropertyValue>(
            staticValue: .double(0),
            keyframes: [
                Keyframe(time: t0, value: .double(25), interpolation: .hold),
                Keyframe(time: tEnd, value: .double(75), interpolation: .linear)
            ]
        )
        XCTAssertEqual(holdDouble.evaluate(at: RationalTime.fromSeconds(0.99)).doubleValue ?? -1, 25.0, accuracy: 1e-6)
        XCTAssertEqual(holdDouble.evaluate(at: tEnd).doubleValue ?? -1, 75.0, accuracy: 1e-6)

        // .vec2 with .bezier (.fastOutSlowIn progresses faster than linear at t=0.5)
        let fastOut = CubicBezierCurve.fastOutSlowIn.p1
        let fastIn = Vec2(x: 1.0 - CubicBezierCurve.fastOutSlowIn.p2.x, y: CubicBezierCurve.fastOutSlowIn.p2.y)
        let bezierVec2 = AnimatableProperty<PropertyValue>(
            staticValue: .vec2(Vec2(x: 0, y: 0)),
            keyframes: [
                Keyframe(time: t0, value: .vec2(Vec2(x: 0, y: 0)), interpolation: .bezier, outInfluence: fastOut),
                Keyframe(time: tEnd, value: .vec2(Vec2(x: 100, y: 200)), interpolation: .bezier, inInfluence: fastIn)
            ]
        )
        let midVec2 = bezierVec2.evaluate(at: tMid).vec2Value
        XCTAssertNotNil(midVec2)
        XCTAssertGreaterThan(midVec2?.x ?? 0, 75.0)
        XCTAssertGreaterThan(midVec2?.y ?? 0, 150.0)

        // .vec3 with .linear
        let linearVec3 = AnimatableProperty<PropertyValue>(
            staticValue: .vec3(Vec3(x: 0, y: 0, z: 0)),
            keyframes: [
                Keyframe(time: t0, value: .vec3(Vec3(x: -1, y: 0, z: 2)), interpolation: .linear),
                Keyframe(time: tEnd, value: .vec3(Vec3(x: 1, y: 1, z: 4)), interpolation: .linear)
            ]
        )
        if case .vec3(let midVec3) = linearVec3.evaluate(at: tMid) {
            XCTAssertEqual(midVec3.x, 0.0, accuracy: 1e-4)
            XCTAssertEqual(midVec3.y, 0.5, accuracy: 1e-4)
            XCTAssertEqual(midVec3.z, 3.0, accuracy: 1e-4)
        } else {
            XCTFail("Expected .vec3 result from evaluate(at:)")
        }

        // .color(RGBA) with .linear and .hold
        let linearColor = AnimatableProperty<PropertyValue>(
            staticValue: .color(.black),
            keyframes: [
                Keyframe(time: t0, value: .color(RGBA(r: 0, g: 0, b: 1, a: 1)), interpolation: .linear),
                Keyframe(time: tEnd, value: .color(RGBA(r: 1, g: 0.5, b: 0, a: 0)), interpolation: .linear)
            ]
        )
        let midColor = linearColor.evaluate(at: tMid).colorValue
        XCTAssertEqual(midColor?.r ?? -1, 0.5, accuracy: 1e-4)
        XCTAssertEqual(midColor?.g ?? -1, 0.25, accuracy: 1e-4)
        XCTAssertEqual(midColor?.b ?? -1, 0.5, accuracy: 1e-4)
        XCTAssertEqual(midColor?.a ?? -1, 0.5, accuracy: 1e-4)

        let holdColor = AnimatableProperty<PropertyValue>(
            staticValue: .color(.black),
            keyframes: [
                Keyframe(time: t0, value: .color(RGBA(r: 1, g: 0, b: 0, a: 1)), interpolation: .hold),
                Keyframe(time: tEnd, value: .color(RGBA(r: 0, g: 1, b: 0, a: 1)), interpolation: .linear)
            ]
        )
        XCTAssertEqual(holdColor.evaluate(at: tMid).colorValue, RGBA(r: 1, g: 0, b: 0, a: 1))
        XCTAssertEqual(holdColor.evaluate(at: tEnd).colorValue, RGBA(r: 0, g: 1, b: 0, a: 1))
    }

    func testBeatMarkerSourceLayerIDAndLegacyDecoding() throws {
        let audioLayerID = UUID()
        let autoMarker = BeatMarker(
            time: .fromSeconds(1.25),
            label: "Beat 1",
            isAutoDetected: true,
            colorHex: "#FF453A",
            sourceLayerID: audioLayerID
        )
        let manualMarker = BeatMarker(
            time: .fromSeconds(2.5),
            label: "Drop"
        )
        XCTAssertEqual(autoMarker.sourceLayerID, audioLayerID)
        XCTAssertNil(manualMarker.sourceLayerID)
        XCTAssertFalse(manualMarker.isAutoDetected)
        XCTAssertEqual(manualMarker.colorHex, "#FF453A")

        // Round-trip encode/decode BeatMarker with and without sourceLayerID
        let encodedAuto = try JSONEncoder().encode(autoMarker)
        let decodedAuto = try JSONDecoder().decode(BeatMarker.self, from: encodedAuto)
        XCTAssertEqual(decodedAuto, autoMarker)
        XCTAssertEqual(decodedAuto.sourceLayerID, audioLayerID)

        let encodedManual = try JSONEncoder().encode(manualMarker)
        let decodedManual = try JSONDecoder().decode(BeatMarker.self, from: encodedManual)
        XCTAssertEqual(decodedManual, manualMarker)
        XCTAssertNil(decodedManual.sourceLayerID)

        // Legacy BeatMarker JSON missing sourceLayerID
        var autoJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedAuto) as? [String: Any])
        autoJSON.removeValue(forKey: "sourceLayerID")
        let legacyNoSourceData = try JSONSerialization.data(withJSONObject: autoJSON)
        let decodedLegacyNoSource = try JSONDecoder().decode(BeatMarker.self, from: legacyNoSourceData)
        XCTAssertEqual(decodedLegacyNoSource.id, autoMarker.id)
        XCTAssertEqual(decodedLegacyNoSource.time, autoMarker.time)
        XCTAssertEqual(decodedLegacyNoSource.label, "Beat 1")
        XCTAssertTrue(decodedLegacyNoSource.isAutoDetected)
        XCTAssertEqual(decodedLegacyNoSource.colorHex, "#FF453A")
        XCTAssertNil(decodedLegacyNoSource.sourceLayerID)

        // Minimal legacy BeatMarker JSON missing label, isAutoDetected, colorHex, and sourceLayerID
        autoJSON.removeValue(forKey: "label")
        autoJSON.removeValue(forKey: "isAutoDetected")
        autoJSON.removeValue(forKey: "colorHex")
        let minimalLegacyData = try JSONSerialization.data(withJSONObject: autoJSON)
        let decodedMinimal = try JSONDecoder().decode(BeatMarker.self, from: minimalLegacyData)
        XCTAssertEqual(decodedMinimal.id, autoMarker.id)
        XCTAssertEqual(decodedMinimal.time, autoMarker.time)
        XCTAssertNil(decodedMinimal.label)
        XCTAssertFalse(decodedMinimal.isAutoDetected)
        XCTAssertEqual(decodedMinimal.colorHex, "#FF453A")
        XCTAssertNil(decodedMinimal.sourceLayerID)

        // Full Project round-trip and legacy Project JSON without beatMarkers[].sourceLayerID
        let project = Project(
            name: "BeatMarkerProject",
            beatMarkers: [autoMarker, manualMarker]
        )
        let encodedProject = try SchemaMigrator.encodeProject(project, prettyPrinted: false)
        let (roundTrippedProject, _) = try SchemaMigrator.migrateIfNeeded(projectData: encodedProject)
        XCTAssertEqual(roundTrippedProject.beatMarkers.count, 2)
        XCTAssertEqual(roundTrippedProject.beatMarkers[0].sourceLayerID, audioLayerID)
        XCTAssertNil(roundTrippedProject.beatMarkers[1].sourceLayerID)

        var projectJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedProject) as? [String: Any])
        if var markers = projectJSON["beatMarkers"] as? [[String: Any]] {
            for idx in markers.indices {
                markers[idx].removeValue(forKey: "sourceLayerID")
            }
            projectJSON["beatMarkers"] = markers
        }
        let legacyProjectData = try JSONSerialization.data(withJSONObject: projectJSON)
        let (decodedLegacyProject, _) = try SchemaMigrator.migrateIfNeeded(projectData: legacyProjectData)
        XCTAssertEqual(decodedLegacyProject.beatMarkers.count, 2)
        XCTAssertNil(decodedLegacyProject.beatMarkers[0].sourceLayerID)
        XCTAssertTrue(decodedLegacyProject.beatMarkers[0].isAutoDetected)
        XCTAssertNil(decodedLegacyProject.beatMarkers[1].sourceLayerID)
    }

    func testTimelineKeyframeRadiusDoesNotChangeOtherTargets() {
        let key = TimelineSnapTarget(time: 2, kind: .keyframe)
        for zoom in [28.0, 96, 260, 1200] {
            let radius = TimelineScale.keyframeRadius(at: zoom)
            let normal = 14 / zoom
            let near = 2 + 5 / zoom
            let far = 2 + 8 / zoom
            let edge = TimelineSnapTarget(time: 2 - 2 / zoom, kind: .clipIn)
            XCTAssertTrue(TimelineSnapEngine.snap(rawTime: near, targets: [key],
                threshold: normal, keyframeThreshold: radius).didSnap)
            XCTAssertFalse(TimelineSnapEngine.snap(rawTime: far, targets: [key],
                threshold: normal, keyframeThreshold: radius).didSnap)
            XCTAssertFalse(TimelineSnapEngine.snap(rawTime: far, targets: [key], threshold: radius).didSnap)
            XCTAssertEqual(TimelineSnapEngine.snap(rawTime: far, targets: [key, edge],
                threshold: normal, keyframeThreshold: radius).matchedTarget, edge)
            XCTAssertFalse(TimelineSnapEngine.snapClipMove(rawInTime: far - 1, duration: 1,
                targets: [key], threshold: normal, keyframeThreshold: radius).didSnap)
            XCTAssertEqual(TimelineSnapEngine.snapClipMove(rawInTime: near - 1, duration: 1,
                targets: [key], threshold: normal, keyframeThreshold: radius).matchedEdge, .trailing)
        }
    }

    func testTimelineZoomScaleAndStationaryPlayhead() {
        for zoom in [28.0, 96, 260, 600, 1200] {
            XCTAssertEqual(TimelineScale.zoom(at: TimelineScale.position(for: zoom)), zoom, accuracy: 1e-8)
        }
        XCTAssertEqual(TimelineScale.zoom(at: 1) / 60, 20, accuracy: 1e-8)
        let offset = TimelineScale.offset(after: 1200, from: 100, origin: 500, width: 800, playhead: 7)
        XCTAssertEqual(7 * 1200 - offset, 200)
        XCTAssertEqual(TimelineScale.offset(after: 200, from: 100, origin: 500, width: 800, playhead: 1), 1400)
        XCTAssertEqual(TimelineScale.offset(after: 28, from: 100, origin: 0, width: 800, playhead: 3), 0)
    }

    func testTimelineSnapEnginePointAndClipMoveSnapping() {
        let allTargets: [TimelineSnapTarget] = [
            TimelineSnapTarget(time: 0.0, kind: .origin),
            TimelineSnapTarget(time: 1.5, kind: .clipIn),
            TimelineSnapTarget(time: 2.75, kind: .keyframe),
            TimelineSnapTarget(time: 4.2, kind: .playhead),
            TimelineSnapTarget(time: 5.6, kind: .beatMarker),
            TimelineSnapTarget(time: 7.8, kind: .clipOut),
            TimelineSnapTarget(time: 10.0, kind: .compositionEnd)
        ]

        // 1. Snapping to all 7 TimelineSnapTargetKind types
        for target in allTargets {
            let raw = target.time == 10.0 ? target.time - 0.04 : target.time + 0.04
            let result = TimelineSnapEngine.snap(
                rawTime: raw,
                targets: allTargets,
                threshold: 0.1,
                minTime: 0.0,
                maxTime: 10.0
            )
            XCTAssertTrue(result.didSnap)
            XCTAssertEqual(result.matchedTarget, target)
            XCTAssertEqual(result.snappedTime, target.time, accuracy: 1e-9)
        }

        // 2. Closest target wins when multiple targets fall inside threshold
        let denseTargets: [TimelineSnapTarget] = [
            TimelineSnapTarget(time: 2.0, kind: .clipIn),
            TimelineSnapTarget(time: 2.06, kind: .keyframe)
        ]
        let closest = TimelineSnapEngine.snap(rawTime: 2.04, targets: denseTargets, threshold: 0.1)
        XCTAssertTrue(closest.didSnap)
        XCTAssertEqual(closest.matchedTarget, denseTargets[1])
        XCTAssertEqual(closest.snappedTime, 2.06, accuracy: 1e-9)

        // 3. Threshold miss, zero threshold, empty targets, and non-finite targets
        let miss = TimelineSnapEngine.snap(
            rawTime: 3.5,
            targets: allTargets,
            threshold: 0.1,
            minTime: 0.0,
            maxTime: 10.0
        )
        XCTAssertFalse(miss.didSnap)
        XCTAssertNil(miss.matchedTarget)
        XCTAssertEqual(miss.snappedTime, 3.5, accuracy: 1e-9)

        let zeroThreshold = TimelineSnapEngine.snap(rawTime: 1.52, targets: allTargets, threshold: 0.0)
        XCTAssertFalse(zeroThreshold.didSnap)
        XCTAssertEqual(zeroThreshold.snappedTime, 1.52, accuracy: 1e-9)

        let emptyTargets = TimelineSnapEngine.snap(rawTime: 1.52, targets: [], threshold: 0.1)
        XCTAssertFalse(emptyTargets.didSnap)
        XCTAssertEqual(emptyTargets.snappedTime, 1.52, accuracy: 1e-9)

        let nonFiniteResult = TimelineSnapEngine.snap(
            rawTime: 3.0,
            targets: [
                TimelineSnapTarget(time: .nan, kind: .beatMarker),
                TimelineSnapTarget(time: .infinity, kind: .clipOut)
            ],
            threshold: 1.0
        )
        XCTAssertFalse(nonFiniteResult.didSnap)
        XCTAssertEqual(nonFiniteResult.snappedTime, 3.0, accuracy: 1e-9)

        // 4. Min/max clamping and rejection of out-of-range targets
        let clampedLow = TimelineSnapEngine.snap(
            rawTime: -0.5,
            targets: [TimelineSnapTarget(time: 1.5, kind: .clipIn)],
            threshold: 0.1,
            minTime: 0.0,
            maxTime: 10.0
        )
        XCTAssertFalse(clampedLow.didSnap)
        XCTAssertEqual(clampedLow.snappedTime, 0.0, accuracy: 1e-9)

        let outOfMaxRange = TimelineSnapEngine.snap(
            rawTime: 15.0,
            targets: [TimelineSnapTarget(time: 10.05, kind: .clipOut)],
            threshold: 0.2,
            minTime: 0.0,
            maxTime: 10.0
        )
        XCTAssertFalse(outOfMaxRange.didSnap)
        XCTAssertEqual(outOfMaxRange.snappedTime, 10.0, accuracy: 1e-9)

        let outOfMinRange = TimelineSnapEngine.snap(
            rawTime: 1.98,
            targets: [TimelineSnapTarget(time: 1.95, kind: .keyframe)],
            threshold: 0.2,
            minTime: 2.0,
            maxTime: 10.0
        )
        XCTAssertFalse(outOfMinRange.didSnap)
        XCTAssertEqual(outOfMinRange.snappedTime, 2.0, accuracy: 1e-9)

        // 5. Dual-edge snapClipMove: leading vs trailing edge selection
        let leadingSnap = TimelineSnapEngine.snapClipMove(
            rawInTime: 1.46,
            duration: 2.0,
            targets: allTargets,
            threshold: 0.1
        )
        XCTAssertTrue(leadingSnap.didSnap)
        XCTAssertEqual(leadingSnap.matchedEdge, .leading)
        XCTAssertEqual(leadingSnap.matchedTarget, TimelineSnapTarget(time: 1.5, kind: .clipIn))
        XCTAssertEqual(leadingSnap.snappedInTime, 1.5, accuracy: 1e-9)

        let trailingSnap = TimelineSnapEngine.snapClipMove(
            rawInTime: 2.16,
            duration: 2.0,
            targets: allTargets,
            threshold: 0.1
        )
        XCTAssertTrue(trailingSnap.didSnap)
        XCTAssertEqual(trailingSnap.matchedEdge, .trailing)
        XCTAssertEqual(trailingSnap.matchedTarget, TimelineSnapTarget(time: 4.2, kind: .playhead))
        XCTAssertEqual(trailingSnap.snappedInTime, 2.2, accuracy: 1e-9)

        // Both edges inside threshold: closer edge wins
        let dualTargets: [TimelineSnapTarget] = [
            TimelineSnapTarget(time: 1.0, kind: .clipIn),
            TimelineSnapTarget(time: 3.04, kind: .beatMarker)
        ]
        let trailingCloser = TimelineSnapEngine.snapClipMove(
            rawInTime: 1.06,
            duration: 2.0,
            targets: dualTargets,
            threshold: 0.1
        )
        XCTAssertEqual(trailingCloser.matchedEdge, .trailing)
        XCTAssertEqual(trailingCloser.matchedTarget, dualTargets[1])
        XCTAssertEqual(trailingCloser.snappedInTime, 1.04, accuracy: 1e-9)

        let leadingCloser = TimelineSnapEngine.snapClipMove(
            rawInTime: 1.01,
            duration: 2.0,
            targets: dualTargets,
            threshold: 0.1
        )
        XCTAssertEqual(leadingCloser.matchedEdge, .leading)
        XCTAssertEqual(leadingCloser.matchedTarget, dualTargets[0])
        XCTAssertEqual(leadingCloser.snappedInTime, 1.0, accuracy: 1e-9)

        // Equal distance tie-break favors leading edge even when trailing target appears first
        let tieTargets: [TimelineSnapTarget] = [
            TimelineSnapTarget(time: 4.0, kind: .clipOut),
            TimelineSnapTarget(time: 1.0, kind: .clipIn)
        ]
        let tieResult = TimelineSnapEngine.snapClipMove(
            rawInTime: 1.05,
            duration: 3.0,
            targets: tieTargets,
            threshold: 0.1
        )
        XCTAssertEqual(tieResult.matchedEdge, .leading)
        XCTAssertEqual(tieResult.matchedTarget, tieTargets[1])
        XCTAssertEqual(tieResult.snappedInTime, 1.0, accuracy: 1e-9)

        // Trailing target that would place inTime below minInTime must be ignored
        let illegalTrailing = TimelineSnapEngine.snapClipMove(
            rawInTime: 0.02,
            duration: 2.0,
            targets: [TimelineSnapTarget(time: 1.98, kind: .keyframe)],
            threshold: 0.1,
            minInTime: 0.0
        )
        XCTAssertFalse(illegalTrailing.didSnap)
        XCTAssertNil(illegalTrailing.matchedTarget)
        XCTAssertNil(illegalTrailing.matchedEdge)
        XCTAssertEqual(illegalTrailing.snappedInTime, 0.02, accuracy: 1e-9)

        // Negative rawInTime clamps to minInTime when no snap matches
        let clampedClipMiss = TimelineSnapEngine.snapClipMove(
            rawInTime: -1.0,
            duration: 2.0,
            targets: [TimelineSnapTarget(time: 5.0, kind: .beatMarker)],
            threshold: 0.1,
            minInTime: 0.0
        )
        XCTAssertFalse(clampedClipMiss.didSnap)
        XCTAssertNil(clampedClipMiss.matchedTarget)
        XCTAssertNil(clampedClipMiss.matchedEdge)
        XCTAssertEqual(clampedClipMiss.snappedInTime, 0.0, accuracy: 1e-9)
    }
}

extension EditorCoreTests {
    func testGraphDragUsesAbsoluteTranslationAndTrimBounds() {
        func move(_ dx: Double) -> Double {
            TimelineSnapEngine.graphKeyframeTime(start: 7, translation: dx, width: 400,
                clip: 6...10, previous: nil, next: nil, fps: 30, targets: []).snappedTime
        }
        XCTAssertEqual(move(50), 7.5)
        XCTAssertEqual(move(-200), 6)
        XCTAssertEqual(move(500), 10)
    }

    func testGraphDragRejectsCollisionsButSnapsToBeat() {
        func move(_ dx: Double) -> TimelineSnapResult {
            TimelineSnapEngine.graphKeyframeTime(start: 2, translation: dx, width: 400,
                clip: 0...4, previous: 1, next: 3, fps: 25,
                targets: [.init(time: 3, kind: .keyframe), .init(time: 2.5, kind: .beatMarker)])
        }
        XCTAssertEqual(move(48).snappedTime, 2.5)
        XCTAssertTrue(move(48).didSnap)
        XCTAssertFalse(move(100).didSnap)
        XCTAssertEqual(move(100).snappedTime, 2.96, accuracy: 0.0001)
        XCTAssertEqual(move(-200).snappedTime, 1.04, accuracy: 0.0001)
    }

    func testAddLayerInsertsAtTopOfStack() {
        let layerA = Layer(name: "底層素材", type: .solid, inPoint: .zero, outPoint: .fromSeconds(5), payload: .solid(color: .white, width: 1080, height: 1920))
        let layerB = Layer(name: "頂層文字", type: .text, inPoint: .zero, outPoint: .fromSeconds(5), payload: .text(content: "Hi", fontName: "System", fontSize: 64, color: .white))
        let doc = EditorDocument(project: Project(name: "LayerOrder"))
        doc.addLayer(layerA)
        doc.addLayer(layerB)

        XCTAssertEqual(doc.project.compositions[0].layers.map(\.id), [layerB.id, layerA.id])
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.project.compositions[0].layers.map(\.id), [layerA.id])
    }

    func testBidirectionalTimelineSnapBetweenPlayheadAndKeyframes() {
        let keyframeSnap = TimelineSnapEngine.snap(
            rawTime: 2.42,
            targets: [TimelineSnapTarget(time: 2.5, kind: .keyframe)],
            threshold: 0.14,
            minTime: 0.0,
            maxTime: 10.0
        )
        XCTAssertTrue(keyframeSnap.didSnap)
        XCTAssertEqual(keyframeSnap.snappedTime, 2.5, accuracy: 1e-9)
        XCTAssertEqual(keyframeSnap.matchedTarget?.kind, .keyframe)

        let playheadSnap = TimelineSnapEngine.snap(
            rawTime: 4.11,
            targets: [TimelineSnapTarget(time: 4.0, kind: .playhead)],
            threshold: 0.14,
            minTime: 0.0,
            maxTime: nil
        )
        XCTAssertTrue(playheadSnap.didSnap)
        XCTAssertEqual(playheadSnap.snappedTime, 4.0, accuracy: 1e-9)
        XCTAssertEqual(playheadSnap.matchedTarget?.kind, .playhead)
    }
}
