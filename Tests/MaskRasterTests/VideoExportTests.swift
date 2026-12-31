#if os(macOS)
import XCTest
import CurveMath
import EditorCore
@preconcurrency import AVFoundation
@preconcurrency import Metal
@testable import MotionFXRender

@MainActor
final class VideoExportTests: XCTestCase {
    // SwiftPM doesn't build the app's default.metallib. Compile the same compositor
    // and effect sources for the host and exercise the real writer and decoder.
    private func renderer() throws -> RenderActor {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let shaders = root.appendingPathComponent("App/MotionFX/RenderEngineMetal/Shaders")
        let source = try ["CommonTypes", "Compositor", "ExtendedEffects", "ColorAndBlur"].map {
            try String(contentsOf: shaders.appendingPathComponent($0 + ".metal"), encoding: .utf8)
                .replacingOccurrences(of: "#include \"CommonTypes.metal\"", with: "")
        }.joined(separator: "\n")
        let library = try device.makeLibrary(source: source, options: nil)
        return try XCTUnwrap(RenderActor(device: device, library: library))
    }

    private func exporter() throws -> ExportBakeActor {
        let renderer = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        return try XCTUnwrap(ExportBakeActor(renderActor: renderer, device: device))
    }

    func testTransitionModesAndOverlap() async throws {
        let renderer = try renderer()
        let generator = try XCTUnwrap(LayerTextureGenerator())
        let red = RGBA(r: 1, g: 0, b: 0, a: 1), blue = RGBA(r: 0, g: 0, b: 1, a: 1)
        var a = Layer(name: "A", type: .solid, outPoint: .fromSeconds(1), payload: .solid(color: red, width: 32, height: 32))
        var b = Layer(name: "B", type: .solid, outPoint: .fromSeconds(2), payload: .solid(color: blue, width: 64, height: 64))
        let sources = [a.id: try await generator.solidTexture(color: red, width: 32, height: 32),
                       b.id: try await generator.solidTexture(color: blue, width: 64, height: 64)]
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderRead, .shaderWrite]
        let dest = try XCTUnwrap(sources[a.id]?.texture.device.makeTexture(descriptor: desc))
        func pixel(_ mode: String, _ time: Double, _ kind: String = "zoom") async throws -> [UInt8] {
            b.effects = [EffectInstance(effectID: "transition." + kind, parameters: [
                "mode": .init(staticValue: .enumIndex(mode)),
                "sourceLayer": .init(staticValue: .enumIndex(a.id.uuidString)),
                "progress": b.transitionProgress(from: .zero, to: .fromSeconds(0.8))
            ])]
            let layers = mode == "雙圖層" ? [b, a] : [b]
            let comp = Composition(width: 64, height: 64, backgroundColor: .init(r: 0, g: 1, b: 0, a: 1), layers: layers)
            let snap = CompositionSnapshot(composition: comp, assetsByID: [:], evaluationTime: .fromSeconds(time), isExporting: true)
            try await renderer.render(snapshot: snap, sourceTextures: sources, destination: SendableTextureBox(dest))
            var bytes = [UInt8](repeating: 0, count: 4)
            dest.getBytes(&bytes, bytesPerRow: 4, from: MTLRegionMake2D(16, 16, 1, 1), mipmapLevel: 0)
            return bytes
        }
        for kind in ["zoom", "spin", "dissolve", "luma"] {
            let start = try await pixel("雙圖層", 0, kind)
            let end = try await pixel("雙圖層", 0.8, kind)
            XCTAssertGreaterThan(start[2], 245)
            XCTAssertGreaterThan(end[0], 245)
        }
        let middle = try await pixel("雙圖層", 0.4)
        XCTAssertGreaterThan(middle[0], 100)
        XCTAssertGreaterThan(middle[2], 100)
        let outside = try await pixel("雙圖層", 1.1)
        XCTAssertGreaterThan(outside[0], 245)
        // A transparent B must reveal the background, not an extra copy of A.
        b.transform.opacity.staticValue = 0
        let transparent = try await pixel("雙圖層", 0.8)
        XCTAssertGreaterThan(transparent[1], 245)
        XCTAssertLessThan(transparent[2], 10)
        b.transform.opacity.staticValue = 100
        a.isEnabled = false
        let missing = try await pixel("雙圖層", 0)
        XCTAssertGreaterThan(missing[0], 245)
        let entrance = try await pixel("進場", 0)
        let exit = try await pixel("出場", 0.8)
        XCTAssertGreaterThan(entrance[1], 245)
        XCTAssertGreaterThan(exit[1], 245)
    }

    func testEffectOnSubtitlePreservesBackground() async throws {
        let renderer = try renderer()
        let generator = try XCTUnwrap(LayerTextureGenerator())
        var layer = Layer(name: "字幕", type: .text, payload: .text(content: "字幕", fontName: "NotoSansTC",
                                                              fontSize: 52, color: .white))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let font = root.appendingPathComponent("App/MotionFX/Resources/Fonts/NotoSansTC.ttf")
        let source = try await generator.textTexture(content: "字幕", fontName: "NotoSansTC", fontSize: 52,
                                                     color: .white, width: 256, height: 144, fontURL: font)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                  width: 256, height: 144, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead, .shaderWrite]
        let output = try XCTUnwrap(source.texture.device.makeTexture(descriptor: descriptor))
        var frames = [[UInt8]]()
        for inverted in [false, true] {
            if inverted { layer.effects = [EffectInstance(effectID: "stylize.invert")] }
            let comp = Composition(width: 256, height: 144, backgroundColor: .init(r: 1, g: 0, b: 0, a: 1),
                                   layers: [layer])
            let snapshot = CompositionSnapshot(composition: comp, assetsByID: [:], evaluationTime: .zero, isExporting: true)
            try await renderer.render(snapshot: snapshot, sourceTextures: [layer.id: source],
                                      destination: SendableTextureBox(output))
            var bytes = [UInt8](repeating: 0, count: 256 * 144 * 4)
            output.getBytes(&bytes, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 144), mipmapLevel: 0)
            XCTAssertGreaterThan(bytes[2], 245)
            XCTAssertLessThan(bytes[0], 10)
            frames.append(bytes)
        }
        let changed = stride(from: 0, to: frames[0].count, by: 4).filter { frames[0][$0] > 200 && frames[1][$0] < 50 }
        XCTAssertGreaterThan(changed.count, 100)
    }

    func testSubtitlePivotFollowsInkAndPreservesManualAnchor() throws {
        var comp = Composition(width: 640, height: 360)
        var layer = Layer.subtitle(in: comp, at: .zero)
        let font = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/MotionFX/Resources/Fonts/NotoSansTC.ttf")
        func layout() throws {
            let rect = LayerTextureGenerator.subtitleBounds(try XCTUnwrap(TextLayerValues(layer)),
                                                            width: 640, height: 360, fontURL: font)
            layer.subtitleLayout = SubtitleLayout(bounds: rect, width: 640, height: 360, crop: layer.transform.crop)
            comp.layers = [layer]
        }
        func bounds() -> LayerBounds {
            LayerTransformResolver.worldBounds(for: layer, in: comp, assetsByID: [:], at: .zero)
        }
        func anchor() -> (x: Double, y: Double) {
            let point = LayerTransformResolver.rotationAnchorInWorld(for: layer, in: comp, assetsByID: [:], at: .zero)
            return (point.x, point.y)
        }
        try layout()
        let start = bounds()
        XCTAssertGreaterThan(start.centerY, 240)
        layer.transform.separateScaleDimensions = true
        layer.transform.scaleX.staticValue = 225
        layer.transform.scaleY.staticValue = 70
        layer.transform.rotation.staticValue = 47
        try layout()
        XCTAssertEqual(bounds().centerX, start.centerX, accuracy: 1e-6)
        XCTAssertEqual(bounds().centerY, start.centerY, accuracy: 1e-6)
        var values = try XCTUnwrap(TextLayerValues(layer))
        values.content = "字幕\n文字 ABC"
        values.size = 40
        values.style.alignment = .left
        values.apply(to: &layer)
        try layout()
        XCTAssertLessThan(anchor().x, 200)
        XCTAssertEqual(bounds().centerX, anchor().x, accuracy: 1e-6)
        XCTAssertEqual(bounds().centerY, anchor().y, accuracy: 1e-6)
        let before = bounds()
        let target = (x: 200.0, y: 170.0)
        let moved = LayerTransformResolver.resolveAnchorMove(toWorldPoint: .init(x: target.x, y: target.y), for: layer, in: comp,
                                                             assetsByID: [:], at: .zero)
        layer.transform.anchorPoint.staticValue = moved.anchorPoint
        layer.transform.customTextAnchor = true
        layer.transform.position.staticValue = moved.position
        try layout()
        for (a, b) in zip(before.corners, bounds().corners) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-6)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
        }
        layer = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        XCTAssertNil(layer.subtitleLayout)
        values.style.alignment = .right
        values.apply(to: &layer)
        try layout()
        XCTAssertEqual(anchor().x, target.x, accuracy: 1e-6)
        XCTAssertEqual(anchor().y, target.y, accuracy: 1e-6)
        layer.transform.anchorPoint.staticValue = .init(x: 0, y: 0)
        XCTAssertFalse(layer.followsSubtitleCenter)
        layer.transform.customTextAnchor = nil
        XCTAssertTrue(layer.followsSubtitleCenter)
    }

    func testSubtitleSelectionMatchesRenderedPixels() throws {
        let comp = Composition(width: 640, height: 360)
        let layer = Layer.subtitle(in: comp, at: .zero)
        var text = try XCTUnwrap(TextLayerValues(layer))
        let font = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/MotionFX/Resources/Fonts/NotoSansTC.ttf")
        func check() throws {
            let rect = LayerTextureGenerator.subtitleBounds(text, width: 640, height: 360, fontURL: font)
            let bounds = LayerTransformResolver.worldBounds(for: layer, in: comp, assetsByID: [:],
                                                            at: .zero, normalizedContentBounds: rect)
            let ctx = try LayerTextureGenerator.textBitmap(content: text.content, fontName: text.fontName,
                fontSize: text.size, color: text.color, width: 640, height: 360, style: text.style, fontURL: font)
            let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            var pixels = CGRect.null
            for y in 0..<360 {
                for x in 0..<640 where data[y * ctx.bytesPerRow + x * 4 + 3] > 8 {
                    pixels = pixels.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            XCTAssertEqual(bounds.minX, pixels.minX, accuracy: 3)
            XCTAssertEqual(bounds.maxX, pixels.maxX, accuracy: 3)
            XCTAssertEqual(bounds.minY, pixels.minY, accuracy: 3)
            XCTAssertEqual(bounds.maxY, pixels.maxY, accuracy: 3)
        }
        try check()
        text.size = 52
        text.content = "字幕 ABC\n文字"
        text.style = .init(placement: .top, alignment: .left)
        try check()
        text.content = "這是一段需要自動換行的字幕 ABC"
        text.style = .init(placement: .center, outlined: true, alignment: .right)
        try check()
        text.content = ""
        let empty = LayerTextureGenerator.subtitleBounds(text, width: 640, height: 360, fontURL: font)
        XCTAssertGreaterThan(empty.width, 0)
        XCTAssertLessThan(empty.width, 0.2)
    }

    func testSubtitleOutlineDoesNotCrossGlyphInteriors() throws {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/MotionFX/Resources/Fonts")
        for name in ["NotoSansTC", "NotoSerifTC"] {
            func render(_ outlined: Bool, alpha: Double = 1) throws -> [UInt8] {
                let ctx = try LayerTextureGenerator.textBitmap(
                    content: "文字", fontName: name, fontSize: 112,
                    color: .init(r: 1, g: 1, b: 1, a: alpha), width: 320, height: 180,
                    style: .init(outlined: outlined), fontURL: fonts.appendingPathComponent(name + ".ttf"))
                let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
                return Array(UnsafeBufferPointer(start: data, count: ctx.bytesPerRow * ctx.height))
            }
            let plain = try render(false)
            let outlined = try render(true)
            let translucent = try render(true, alpha: 0.5)
            let pixels = stride(from: 0, to: plain.count, by: 4)
            let interior = pixels.filter { plain[$0 + 3] == 255 }
            XCTAssertGreaterThan(interior.count, 1000)
            XCTAssertEqual(interior.filter { outlined[$0] < 250 }.count, 0, name)
            XCTAssertGreaterThan(pixels.filter { plain[$0 + 3] == 0 && outlined[$0 + 3] > 120 }.count, 100)
            XCTAssertEqual(interior.filter { abs(Int(translucent[$0]) - 128) > 2 }.count, 0, name)
            XCTAssertLessThanOrEqual(pixels.map { translucent[$0 + 3] }.max() ?? 0, 129)
        }
    }

    func testSubtitleHorizontalAlignmentChangesCachedTexture() async throws {
        let generator = try XCTUnwrap(LayerTextureGenerator())
        var centers = [Double]()
        for alignment in [TextLayerStyle.Alignment.left, .center, .right] {
            let box = try await generator.textTexture(content: "Hi", fontName: "Helvetica", fontSize: 30,
                                                      color: .white, width: 320, height: 120,
                                                      style: .init(alignment: alignment))
            var pixels = [Float16](repeating: 0, count: 320 * 120 * 4)
            box.texture.getBytes(&pixels, bytesPerRow: 320 * 8, from: MTLRegionMake2D(0, 0, 320, 120), mipmapLevel: 0)
            let columns = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0.3 }.map { ($0 / 4) % 320 }
            XCTAssertFalse(columns.isEmpty)
            centers.append(Double(columns.reduce(0, +)) / Double(max(1, columns.count)))
        }
        XCTAssertLessThan(centers[0], 60)
        XCTAssertEqual(centers[1], 160, accuracy: 10)
        XCTAssertGreaterThan(centers[2], 260)
    }

    func testSubtitleTexturesAndProjectFont() async throws {
        let generator = try XCTUnwrap(LayerTextureGenerator())
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/MotionFX/Resources/Fonts")
        let id = UUID()
        var layer = Layer(name: "字幕", type: .text, payload: .text(content: "繁體中文\nMotionFX",
                         fontName: "ProjectFont", fontSize: 24, color: .white))
        var results = [[Float16]]()
        for (name, position) in [("NotoSansTC", TextLayerStyle.Placement.bottom),
                                 ("NotoSerifTC", .bottom), ("NotoSerifTC", .top)] {
            let url = fonts.appendingPathComponent(name + ".ttf")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            layer.textStyle = .init(placement: position, outlined: true, fontAssetID: id)
            let box = try await generator.texture(for: layer, compositionWidth: 320, compositionHeight: 240,
                                                  assetURLs: [id: url], at: .zero)
            let texture = try XCTUnwrap(box?.texture)
            var pixels = [Float16](repeating: 0, count: 320 * 240 * 4)
            texture.getBytes(&pixels, bytesPerRow: 320 * 8, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
            let alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
            let rows = alpha.indices.filter { alpha[$0] > 0.1 }.map { $0 / 320 }
            XCTAssertGreaterThan(rows.count, 300)
            if position == .bottom { XCTAssertGreaterThan(try XCTUnwrap(rows.min()), 120) }
            else { XCTAssertLessThan(try XCTUnwrap(rows.max()), 120) }
            results.append(alpha)
        }
        XCTAssertFalse(results[0] == results[1])
    }

    func testBakedVideoScaleReset() async throws {
        let renderer = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        // A 4:3 source baked into a 16:9 proxy must still occupy x = 20..<140.
        let asset = AssetReference(kind: .video, originalFilename: "clip.mp4", relativePath: "clip.mp4",
                                   width: 1200, height: 900)
        let duration = RationalTime.fromSeconds(1)
        var layer = Layer(name: "Proxy", type: .video, inPoint: .zero, outPoint: duration, startTime: .zero,
                          payload: .video(assetID: asset.id, sourceDuration: duration))
        layer.transform.setSeparateScaleDimensions(true)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                  width: 160, height: 90, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead, .shaderWrite]
        let proxy = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let output = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let region = MTLRegionMake2D(0, 0, 160, 90)
        let white = [UInt8](repeating: 255, count: 160 * 90 * 4)
        proxy.replace(region: region, mipmapLevel: 0, withBytes: white, bytesPerRow: 640)
        for (x, y) in [(150.0, 50.0), (100.0, 100.0)] {
            layer.transform.scaleX.staticValue = x
            layer.transform.scaleY.staticValue = y
            let comp = Composition(width: 160, height: 90, fps: 30, duration: duration,
                                   backgroundColor: .init(r: 0, g: 0, b: 0, a: 1), layers: [layer])
            // Export mode waits for GPU completion before CPU readback.
            let snapshot = CompositionSnapshot(composition: comp, assetsByID: [asset.id: asset],
                                               evaluationTime: .zero, isExporting: true)
            try await renderer.render(snapshot: snapshot, sourceTextures: [layer.id: SendableTextureBox(proxy)],
                                      destination: SendableTextureBox(output))
            var pixels = [UInt8](repeating: 0, count: white.count)
            output.getBytes(&pixels, bytesPerRow: 640, from: region, mipmapLevel: 0)
            func lit(_ col: Int, _ row: Int) -> Bool { pixels[(row * 160 + col) * 4] > 128 }
            XCTAssertEqual(lit(19, 45), x == 150)
            XCTAssertTrue(lit(20, 45))
            XCTAssertTrue(lit(139, 45))
            XCTAssertEqual(lit(140, 45), x == 150)
            XCTAssertEqual(lit(80, 5), y == 100)
        }
    }

    func testMain10HLGExportAndDecode() async throws {
        let actor = try exporter()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let comp = Composition(width: 256, height: 256, fps: 24, duration: .fromSeconds(0.25),
                               backgroundColor: .init(r: 1, g: 0, b: 0, a: 1), isMotionBlurEnabled: false, layers: [])
        let settings = ExportSettings(width: 256, height: 256, fps: 24, codec: .hevc, colorSpace: .hdrHLG)
        let stream = await actor.export(composition: comp, assetsByID: [:], assetURLs: [:],
                                        settings: settings, outputURL: url)
        for await _ in stream {}
        if let failure = await actor.recentError { throw failure }
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let formats = try await track.load(.formatDescriptions)
        let format = try XCTUnwrap(formats.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
        let atoms = CMFormatDescriptionGetExtension(format,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        let config = try XCTUnwrap(atoms?["hvcC"] as? Data)
        guard config.count > 18 else { return XCTFail("Invalid HEVC decoder configuration") }
        XCTAssertEqual(config[17] & 7, 2, "HEVC bitDepthLumaMinus8")
        XCTAssertEqual(config[18] & 7, 2, "HEVC bitDepthChromaMinus8")
        let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        XCTAssertEqual(transfer, kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
        let decoder = try XCTUnwrap(MediaDecodeActor())
        let box = try await decoder.decodePixelBuffer(assetID: UUID(), url: url, at: .zero)
        let pixel = box.pixelBuffer
        XCTAssertTrue(HDRFrames.isLinear(pixel))
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let red = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixel)).assumingMemoryBound(to: Float16.self)
        XCTAssertGreaterThan(Float(red[0]), 0.35)
        XCTAssertLessThan(Float(red[1]), 0.15)
    }

    func testExportWithLongerAudioTrack() async throws {
        try await verifyMovie(offset: 0, fps: 24, codec: .h264, expectedFrames: 360)
    }

    func testHEVCWithMaskAndLateClipAt8256Kbps() async throws {
        try await verifyMovie(offset: 4.35, fps: 60, codec: .hevc, expectedFrames: 1161)
    }

    private func verifyMovie(offset: Double, fps: Double, codec: VideoCodecPreset, expectedFrames: Int) async throws {
        let actor = try exporter()
        let input = try XCTUnwrap(Bundle.module.url(forResource: "audio-tail", withExtension: "mp4", subdirectory: "Fixtures"))
        let id = UUID()
        let duration = RationalTime.fromSeconds(15 + offset)
        let start = RationalTime.fromSeconds(offset)
        var layer = Layer(name: "Audio tail", type: .video, inPoint: start, outPoint: duration, startTime: start,
                          payload: .video(assetID: id, sourceDuration: .fromSeconds(15)))
        if codec == .hevc {
            layer.effects = [EffectInstance(effectID: "key.color_mask", isEffectMaskEnabled: true,
                                            effectMasks: [MaskPath(geometry: .init(shape: .ellipse))])]
        }
        let comp = Composition(width: 128, height: 128, fps: fps, duration: duration,
                               isMotionBlurEnabled: false, layers: [layer])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = ExportSettings(width: 128, height: 128, fps: fps, codec: codec,
                                      bitrateMode: .custom, customBitrateKbps: 8000, audioBitrate: .kbps256)
        let stream = await actor.export(composition: comp, assetsByID: [:], assetURLs: [id: input],
                                        settings: settings, outputURL: url)
        var frames = 0
        for await progress in stream { frames = progress.currentFrame }
        if let failure = await actor.recentError {
            XCTFail("Stopped after \(frames)/\(expectedFrames) frames: \(failure.localizedDescription)")
            return
        }
        XCTAssertEqual(frames, expectedFrames)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let audio = try XCTUnwrap(audioTracks.first)
        let videoRange = try await video.load(.timeRange)
        let audioRange = try await audio.load(.timeRange)
        XCTAssertEqual(videoRange.duration.seconds, duration.seconds, accuracy: 0.05)
        XCTAssertEqual(audioRange.duration.seconds, duration.seconds, accuracy: 0.05)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        var last: CVPixelBuffer?
        while let sample = output.copyNextSampleBuffer() {
            last = CMSampleBufferGetImageBuffer(sample)
            count += 1
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(count, expectedFrames)
        // The fixture ends in red. Reject a black filler frame or a truncated stream.
        let pixelBuffer = try XCTUnwrap(last)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
        let center = base.advanced(by: CVPixelBufferGetBytesPerRow(pixelBuffer) * 64 + 4 * 64)
            .assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(center[2], 180)
        XCTAssertLessThan(center[1], 60)
    }
}
#endif
