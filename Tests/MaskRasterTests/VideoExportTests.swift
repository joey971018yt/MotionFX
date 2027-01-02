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
        let source = try ["CommonTypes", "Compositor", "ExtendedEffects", "ColorAndBlur", "TurbulentDisplace", "DeepBloom", "RedGiantVFX", "RedGiantMagicBullet", "RedGiantUniverse", "CreativeEffects"].map {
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

    func testPlaybackReadAhead() async throws {
        let key = VideoAcceleration.prefetchKey
        let prefs = UserDefaults.standard
        let prior = prefs.object(forKey: key)
        defer { prefs.set(prior, forKey: key) }
        let input = try XCTUnwrap(Bundle.module.url(forResource: "audio-tail", withExtension: "mp4", subdirectory: "Fixtures"))
        let id = UUID()
        let duration = RationalTime.fromSeconds(15)
        let layer = Layer(name: "Playback", type: .video, outPoint: duration,
                          payload: .video(assetID: id, sourceDuration: duration))
        for enabled in [false, true] {
            prefs.set(enabled, forKey: key)
            let decoder = try XCTUnwrap(MediaDecodeActor())
            let fps = try await decoder.videoMetadata(assetID: id, url: input).fps
            for frame in 4...5 {
                _ = try await decoder.decodeTexture(for: layer, assetID: id, url: input,
                    at: .fromSeconds(Double(frame)/fps), sourceDuration: duration, playbackFPS: fps)
            }
            for _ in 0..<50 {
                if await decoder.currentCachedFrameCount >= 3 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let count = await decoder.currentCachedFrameCount
            if ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue {
                XCTAssertEqual(count, enabled ? 3 : 2)
            }
            await decoder.stopReadAhead()
        }
    }

    func testAccelerationAndNativeVideo() async throws {
        let prefs = UserDefaults.standard
        let key = VideoAcceleration.key
        let prior = prefs.object(forKey: key)
        defer { prefs.set(prior, forKey: key) }
        let input = try XCTUnwrap(Bundle.module.url(forResource: "audio-tail",withExtension: "mp4",subdirectory: "Fixtures"))
        let id = UUID()
        let decoder = try XCTUnwrap(MediaDecodeActor())
        for mode in VideoAcceleration.allCases {
            prefs.set(mode.rawValue, forKey: key)
            let frame = try await decoder.decodeTexture(assetID: id,url: input,at: .zero)
            XCTAssertEqual(frame.texture.pixelFormat,.r8Unorm)
            XCTAssertEqual(frame.chroma?.pixelFormat,.rg8Unorm)
            let pixel = try await decoder.decodePixelBuffer(assetID: id,url: input,at: .zero)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(pixel.pixelBuffer),kCVPixelFormatType_32BGRA)
            let actor = try exporter()
            let duration = RationalTime.fromSeconds(0.5)
            let layer = Layer(name: "NV12",type: .video,outPoint: duration,
                              payload: .video(assetID: id,sourceDuration: .fromSeconds(15)))
            let comp = Composition(width: 256,height: 256,fps: 24,duration: duration,layers: [layer])
            for codec in [VideoCodecPreset.h264, .hevc] {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
                defer { try? FileManager.default.removeItem(at: url) }
                let settings = ExportSettings(width: 256,height: 256,fps: 24,codec: codec)
                let stream = await actor.export(composition: comp,assetsByID: [:],assetURLs: [id: input],settings: settings,outputURL: url)
                for await _ in stream {}
                if mode == .automatic {
                    XCTAssertEqual(frame.decoderStatus, "系統自動")
                    XCTAssertEqual(MediaMetrics.shared.encoder, "系統自動")
                } else {
                    XCTAssertNotEqual(frame.decoderStatus, "系統自動")
                    XCTAssertNotEqual(MediaMetrics.shared.encoder, "系統自動")
                }
                if let failure = await actor.recentError { throw failure }
                let asset = AVURLAsset(url: url)
                let time = try await asset.load(.duration)
                XCTAssertEqual(time.seconds,0.5,accuracy: 0.01)
                let output = try await decoder.decodeTexture(assetID: UUID(),url: url,at: .fromSeconds(0.25))
                XCTAssertNotNil(output.chroma)
            }
        }
    }

    func testVideoSurfaceSurvivesDecoderEviction() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "audio-tail", withExtension: "mp4", subdirectory: "Fixtures"))
        let decoder = try XCTUnwrap(MediaDecodeActor())
        let renderer = try renderer()
        let id = UUID()
        let frame = try await decoder.decodeTexture(assetID: id, url: url, at: .zero)
        XCTAssertTrue(frame.hasRetainedBacking)
        await decoder.trimFrameCache()
        let remaining = await decoder.currentCachedFrameCount
        XCTAssertEqual(remaining, 0)
        let w = frame.texture.width, h = frame.texture.height
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderRead, .shaderWrite]
        let dest = try XCTUnwrap(frame.texture.device.makeTexture(descriptor: desc))
        var layer = Layer(name: "Decoded", type: .video, payload: .video(assetID: id, sourceDuration: .fromSeconds(1)))
        layer.effects = ["distort.turbulent_displace", "fx.color_wheels", "fx.micro_contrast_sharpen",
                         "fx.volumetric_rays"].map { EffectInstance(effectID: $0) }
        let comp = Composition(width: w, height: h, fps: 60, layers: [layer])
        let shot = CompositionSnapshot(composition: comp, assetsByID: [:], evaluationTime: .zero)
        try await renderer.render(snapshot: shot, sourceTextures: [layer.id: frame], destination: SendableTextureBox(dest))
        var pixel = [UInt8](repeating: 0, count: 4)
        dest.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(w/2,h/2,1,1), mipmapLevel: 0)
        XCTAssertEqual(pixel[3], 255)
    }

    func testFourEffectPreviewPlaybackAndPause() async throws {
        let renderer = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for (w,h) in [(1920,1080),(2560,1440)] {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,width: w,height: h,mipmapped: false)
            desc.storageMode = .shared
            desc.usage = [.shaderRead,.shaderWrite]
            let source = try XCTUnwrap(device.makeTexture(descriptor: desc))
            let dest = try XCTUnwrap(device.makeTexture(descriptor: desc))
            var data = [UInt32](repeating: 0xff201008,count: w*h)
            for y in 0..<h {
                for x in 0..<w where (x/100 + y/100) % 2 == 0 { data[y*w+x] = 0xffc0dfff }
            }
            source.replace(region: MTLRegionMake2D(0,0,w,h),mipmapLevel: 0,withBytes: data,bytesPerRow: 4*w)
            var layer = Layer(name: "60fps",type: .video,payload: .video(assetID: UUID(),sourceDuration: .fromSeconds(1)))
            layer.effects = ["distort.turbulent_displace", "fx.color_wheels", "fx.micro_contrast_sharpen",
                             "fx.volumetric_rays"].map { EffectInstance(effectID: $0) }
            let comp = Composition(width: w,height: h,fps: 60,layers: [layer])
            for scale in [1.0,0.5] {
                var previous = [[UInt32]](repeating: [],count: 2)
                let shot = CompositionSnapshot(composition: comp,assetsByID: [:],evaluationTime: .fromSeconds(0.5),
                                               previewScale: scale,isExporting: false)
                var timings = [[Double]](repeating: [],count: 2)
                let benchmark = ProcessInfo.processInfo.environment["MOTIONFX_BENCHMARK"] == "1"
                for i in 0..<(benchmark ? 46 : 6) {
                    let mode = i % 2
                    let start = CFAbsoluteTimeGetCurrent()
                    try await renderer.render(snapshot: shot,sourceTextures: [layer.id:SendableTextureBox(source)],
                                              destination: SendableTextureBox(dest), playing: mode == 1)
                    if benchmark && i >= 6 { timings[mode].append((CFAbsoluteTimeGetCurrent()-start)*1000) }
                    var row = [UInt32](repeating: 0,count: w)
                    dest.getBytes(&row,bytesPerRow: w*4,from: MTLRegionMake2D(0,h/2, w,1),mipmapLevel: 0)
                    XCTAssertGreaterThan(Set(row).count, 2)
                    if !previous[mode].isEmpty { XCTAssertTrue(row == previous[mode]) }
                    previous[mode] = row
                }
                let bytes = await renderer.lastWorkingTextureBytes
                if benchmark {
                    print("Four effects: medianMs=\(timings.map { $0.sorted()[10] }) \(w)x\(h) scale=\(scale) scratch=\(bytes)")
                }
                // Jittered light rays should differ between the two sampling budgets.
                XCTAssertFalse(previous[0] == previous[1])
            }
        }
    }

    func testPreviewEffectWorkingSetAndCompletion() async throws {
        let renderer = try renderer()
        let generator = try XCTUnwrap(LayerTextureGenerator())
        let w = 1920, h = 1080
        let source = try await generator.solidTexture(color: .init(r: 1,g: 0,b: 0,a: 1), width: w,height: h)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderRead,.shaderWrite]
        let dest = try XCTUnwrap(source.texture.device.makeTexture(descriptor: desc))
        func render(_ count: Int, _ scale: Double, export: Bool = false) async throws -> Int {
            var layer = Layer(name: "Preview",type: .video,payload: .video(assetID: UUID(),sourceDuration: .fromSeconds(1)))
            layer.effects = (0..<count).map { _ in EffectInstance(effectID: "blur.gaussian") }
            let comp = Composition(width: w,height: h,layers: [layer])
            let snap = CompositionSnapshot(composition: comp,assetsByID: [:],evaluationTime: .zero,
                                           previewScale: scale,isExporting: export)
            try await renderer.render(snapshot: snap,sourceTextures: [layer.id:source],destination: SendableTextureBox(dest))
            var pixel = [UInt8](repeating: 0,count: 4)
            dest.getBytes(&pixel,bytesPerRow: 4,from: MTLRegionMake2D(w/2,h/2,1,1),mipmapLevel: 0)
            XCTAssertGreaterThan(pixel[0],240)
            XCTAssertLessThan(pixel[1],5)
            return await renderer.lastWorkingTextureBytes
        }
        let half = try await render(2,0.5)
        let stacked = try await render(8,0.5)
        let full = try await render(2,1)
        let exported = try await render(2,0.25,export: true)
        XCTAssertEqual(half,stacked)
        XCTAssertLessThan(half,full/2)
        XCTAssertEqual(exported,full)
        print("1080p scratch bytes: half=\(half), eight=\(stacked), full=\(full), export=\(exported)")
    }

    func testCreativeTransitionsOnPatternedFrames() async throws {
        let renderer = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let w = 320, h = 180
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderRead, .shaderWrite]
        let region = MTLRegionMake2D(0, 0, w, h)
        func pattern(_ warm: Bool) throws -> SendableTextureBox {
            let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
            var bytes = [UInt8]()
            for y in 0..<h {
                for x in 0..<w {
                    let dx = x - (warm ? 220 : 95), dy = y - 90
                    let ring = Int(sqrt(Double(dx*dx + dy*dy)))
                    let lit = ring < 24 || (44...47).contains(ring) || ring % 36 < 2
                    let v = UInt8(26 + (x/20 + y/20) % 2 * 36)
                    let color: [UInt8] = warm ? [UInt8(60 + y), v, 8, 255] : [6, v, UInt8(235 - y), 255]
                    bytes += lit ? [255, 248, 215, 255] : color
                }
            }
            tex.replace(region: region, mipmapLevel: 0, withBytes: bytes, bytesPerRow: w*4)
            return SendableTextureBox(tex)
        }
        let a = Layer(name: "A", type: .solid, payload: .solid(color: .white, width: w, height: h))
        var b = Layer(name: "B", type: .solid, payload: .solid(color: .white, width: w, height: h))
        let sources = [a.id: try pattern(false), b.id: try pattern(true)]
        let dest = try XCTUnwrap(device.makeTexture(descriptor: desc))
        var frames = Set<Data>()
        for id in ["", "distort.kaleidoscope", "distort.mirror", "distort.vortex",
                   "stylize.emboss", "stylize.posterize", "stylize.glow_edges"] {
            b.effects = id.isEmpty ? [] : [EffectInstance(effectID: id)]
            let comp = Composition(width: w, height: h, layers: [b])
            let shot = CompositionSnapshot(composition: comp, assetsByID: [:], evaluationTime: .zero, isExporting: true)
            try await renderer.render(snapshot: shot, sourceTextures: sources, destination: SendableTextureBox(dest))
            var bytes = [UInt8](repeating: 0, count: w*h*4)
            dest.getBytes(&bytes, bytesPerRow: w*4, from: region, mipmapLevel: 0)
            XCTAssertTrue(frames.insert(Data(bytes)).inserted, "Duplicate output for " + id)
            if id == "stylize.posterize" {
                XCTAssertEqual(Set(bytes).count, 5, "Five levels on this full-range test image")
            } else {
                XCTAssertGreaterThan(Set(bytes).count, 8, id)
            }
        }
        frames.removeAll()
        for kind in ["dissolve", "whip", "lens", "leak", "burn", "glitch", "flash", "liquid", "pixel", "wipe", "iris",
                     "camera", "stretch", "split", "film_roll", "cube", "flip", "roll", "phosphor", "ray"] {
            b.effects = [EffectInstance(effectID: "transition." + kind, parameters: [
                "mode": .init(staticValue: .enumIndex("雙圖層")),
                "sourceLayer": .init(staticValue: .enumIndex(a.id.uuidString)),
                "progress": .init(staticValue: .double(43))
            ])]
            let comp = Composition(width: w, height: h, layers: [b, a])
            let snap = CompositionSnapshot(composition: comp, assetsByID: [:], evaluationTime: .zero, isExporting: true)
            try await renderer.render(snapshot: snap, sourceTextures: sources, destination: SendableTextureBox(dest))
            var bytes = [UInt8](repeating: 0, count: w*h*4)
            dest.getBytes(&bytes, bytesPerRow: w*4, from: region, mipmapLevel: 0)
            XCTAssertTrue(frames.insert(Data(bytes)).inserted, "Duplicate output for " + kind)
            if kind == "camera" {
                b.effects[0].parameters["progress"] = b.transitionProgress(from: .zero, to: .fromSeconds(1))
                func animated(_ shutter: Double, _ spring: Double) async throws -> Data {
                    b.effects[0].parameters["shutter"] = .init(staticValue: .double(shutter))
                    b.effects[0].parameters["overshoot"] = .init(staticValue: .double(spring))
                    let scene = Composition(width: w,height: h,fps: 30,layers: [b,a])
                    let shot = CompositionSnapshot(composition: scene,assetsByID: [:],
                        evaluationTime: .fromSeconds(0.72), isExporting: true)
                    try await renderer.render(snapshot: shot,sourceTextures: sources,destination: SendableTextureBox(dest))
                    dest.getBytes(&bytes,bytesPerRow: w*4,from: region,mipmapLevel: 0)
                    return Data(bytes)
                }
                let sharp = try await animated(0,0)
                let blurred = try await animated(100,0)
                let rebound = try await animated(0,100)
                XCTAssertNotEqual(sharp, blurred)
                XCTAssertNotEqual(sharp, rebound)
            }
        }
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
        for kind in ["zoom", "spin", "dissolve", "luma", "whip", "lens", "leak", "burn", "glitch",
                     "flash", "liquid", "pixel", "wipe", "iris",
                     "camera", "stretch", "split", "film_roll", "cube", "flip", "roll", "phosphor", "ray"] {
            let start = try await pixel("雙圖層", 0, kind)
            let end = try await pixel("雙圖層", 0.8, kind)
            XCTAssertGreaterThan(start[2], 245)
            XCTAssertGreaterThan(end[0], 245)
            let hiddenIn = try await pixel("進場", 0, kind)
            let hiddenOut = try await pixel("出場", 0.8, kind)
            XCTAssertGreaterThan(hiddenIn[1], 245, kind)
            XCTAssertGreaterThan(hiddenOut[1], 245, kind)
            let sample = try await pixel("雙圖層", 0.4, kind)
            let repeatSample = try await pixel("雙圖層", 0.4, kind)
            XCTAssertEqual(sample, repeatSample, kind)
            if kind == "flash" { XCTAssertGreaterThan(sample[1], 245) }
            if kind == "wipe" { XCTAssertGreaterThan(sample[0], 245) }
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

    func testImpactTextTimingAndLayout() async throws {
        let generator = try XCTUnwrap(LayerTextureGenerator())
        let comp = Composition(width: 320, height: 180)
        var layer = Layer.subtitle(in: comp, at: .fromSeconds(1))
        layer.payload = .text(content: "文字 ABC", fontName: "Helvetica", fontSize: 34, color: .white)
        let fx = EffectInstance(effectID: "fx.text_animator", parameters: [
            "progress": layer.transitionProgress(from: layer.inPoint, to: layer.inPoint + .fromSeconds(1))])
        layer.effects = [fx]
        func alpha(_ time: Double) async throws -> [Float16] {
            let result = try await generator.texture(for: layer, compositionWidth: 320, compositionHeight: 180,
                                                     assetURLs: [:], at: .fromSeconds(time))
            let source = try XCTUnwrap(result)
            let texture = source.auxiliary[fx.id]?.first?.texture ?? source.texture
            var pixels = [Float16](repeating: 0, count: 320*180*4)
            texture.getBytes(&pixels, bytesPerRow: 320*8, from: MTLRegionMake2D(0,0,320,180), mipmapLevel: 0)
            return stride(from: 3,to: pixels.count,by: 4).map { pixels[$0] }
        }
        let start = try await alpha(1), mid = try await alpha(1.5), end = try await alpha(2)
        XCTAssertFalse(start.contains { $0 > 0 })
        XCTAssertGreaterThan(mid.filter { $0 > 0 }.count, 50)
        XCTAssertLessThan(mid.filter { $0 > 0 }.count, end.filter { $0 > 0 }.count)
        let near = try await alpha(1.999)
        let overlap = zip(near,end).filter { $0 > 0.5 && $1 > 0.5 }.count
        XCTAssertGreaterThan(overlap, end.filter { $0 > 0.5 }.count * 9 / 10)
        layer.effects = []
        let plain = try await alpha(2)
        XCTAssertTrue(plain == end)
    }

    func testImpactEchoAndSweep() async throws {
        let renderer = try renderer()
        let generator = try XCTUnwrap(LayerTextureGenerator())
        let red = RGBA(r: 1,g: 0,b: 0,a: 1), blue = RGBA(r: 0,g: 0,b: 1,a: 1)
        var layer = Layer(name: "echo", type: .video, outPoint: .fromSeconds(2),
                          payload: .video(assetID: UUID(), sourceDuration: .fromSeconds(2)))
        let echo = EffectInstance(effectID: "fx.echo")
        layer.effects = [echo]
        XCTAssertEqual(LayerTextureGenerator.echoTimes(layer, at: .zero, fps: 30).count, 0)
        XCTAssertEqual(LayerTextureGenerator.echoTimes(layer, at: .fromSeconds(0.1), fps: 30).count, 1)
        var source = try await generator.solidTexture(color: red, width: 64, height: 64)
        source.auxiliary[echo.id] = [try await generator.solidTexture(color: blue, width: 64, height: 64)]
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 64, height: 64, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderRead,.shaderWrite]
        let dest = try XCTUnwrap(source.texture.device.makeTexture(descriptor: desc))
        func render() async throws -> [UInt8] {
            let comp = Composition(width: 64,height: 64,layers: [layer])
            let snap = CompositionSnapshot(composition: comp, assetsByID: [:],evaluationTime: .fromSeconds(0.1),isExporting: true)
            try await renderer.render(snapshot: snap,sourceTextures: [layer.id:source],destination: SendableTextureBox(dest))
            var row = [UInt8](repeating: 0,count: 256)
            dest.getBytes(&row,bytesPerRow: 256,from: MTLRegionMake2D(0,32,64,1),mipmapLevel: 0)
            return row
        }
        let trail = try await render()
        XCTAssertGreaterThan(trail[128],trail[130])
        XCTAssertGreaterThan(trail[130],100)
        layer.effects = [EffectInstance(effectID: "fx.light_sweep")]
        let sweep = try await render()
        XCTAssertGreaterThan(sweep[129],100)
        XCTAssertLessThan(sweep[1],5)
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

    func testRedGiantVFXSuiteMetalRendering() async throws {
        let actor = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let width = 128
        let height = 128

        func makePixels(transparentBg: Bool, brightSpot: Bool) -> [Float] {
            var buf = [Float](repeating: 0, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    let inBox = x >= 44 && x < 84 && y >= 28 && y < 72
                    let dx = x - 64
                    let dy = y - 50
                    let inSpot = brightSpot && (dx * dx + dy * dy <= 64)
                    if inSpot {
                        buf[i] = 1.0; buf[i + 1] = 0.95; buf[i + 2] = 0.85; buf[i + 3] = 1.0
                    } else if inBox {
                        buf[i] = 0.8; buf[i + 1] = 0.25; buf[i + 2] = 0.2; buf[i + 3] = 1.0
                    } else if !transparentBg {
                        buf[i] = 0.08; buf[i + 1] = 0.1; buf[i + 2] = 0.14; buf[i + 3] = 1.0
                    }
                }
            }
            return buf
        }

        func makeTexture(from pixels: [Float]) throws -> any MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
            )
            desc.storageMode = .shared
            desc.usage = [.shaderRead, .shaderWrite]
            let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
            let half = pixels.map { Float16($0) }
            half.withUnsafeBytes { raw in
                tex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: raw.baseAddress!,
                    bytesPerRow: width * 4 * MemoryLayout<Float16>.stride
                )
            }
            return tex
        }

        func runEffect(_ effectID: String, source: [Float], params: [String: PropertyValue] = [:]) async throws -> [Float] {
            var effect = EffectInstance(effectID: effectID, isEnabled: true)
            for (k, v) in params {
                effect.parameters[k] = AnimatableProperty(staticValue: v)
            }
            let assetID = UUID()
            let layer = Layer(
                name: effectID,
                type: .video,
                outPoint: .fromSeconds(2),
                effects: [effect],
                payload: .video(assetID: assetID, sourceDuration: .fromSeconds(2))
            )
            let comp = Composition(
                width: width,
                height: height,
                fps: 30,
                duration: .fromSeconds(2),
                backgroundColor: .clear,
                isMotionBlurEnabled: false,
                layers: [layer]
            )
            let srcTex = try makeTexture(from: source)
            let destDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
            )
            destDesc.storageMode = .shared
            destDesc.usage = [.shaderRead, .shaderWrite]
            let destTex = try XCTUnwrap(device.makeTexture(descriptor: destDesc))
            let snap = CompositionSnapshot(
                composition: comp,
                assetsByID: [:],
                evaluationTime: .fromSeconds(0.5),
                isExporting: true
            )
            try await actor.render(
                snapshot: snap,
                sourceTextures: [layer.id: SendableTextureBox(srcTex)],
                destination: SendableTextureBox(destTex)
            )
            var outHalf = [Float16](repeating: 0, count: width * height * 4)
            outHalf.withUnsafeMutableBytes { raw in
                destTex.getBytes(
                    raw.baseAddress!,
                    bytesPerRow: width * 4 * MemoryLayout<Float16>.stride,
                    from: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0
                )
            }
            let rendered = outHalf.map { Float($0) }
            for value in rendered {
                XCTAssertTrue(value.isFinite, "\(effectID) produced non-finite value")
            }
            return rendered
        }

        func pixel(_ buf: [Float], _ x: Int, _ y: Int) -> (Float, Float, Float, Float) {
            let i = (y * width + x) * 4
            return (buf[i], buf[i + 1], buf[i + 2], buf[i + 3])
        }

        let solidWithSpot = makePixels(transparentBg: false, brightSpot: true)
        let transparentBox = makePixels(transparentBg: true, brightSpot: false)

        // 1. Optical Glow: bright spot spreads light into surrounding dark area
        let glow = try await runEffect("fx.optical_glow", source: solidWithSpot)
        let glowBefore = pixel(solidWithSpot, 64, 88)
        let glowAfter = pixel(glow, 64, 88)
        XCTAssertGreaterThan(glowAfter.0 + glowAfter.1 + glowAfter.2, glowBefore.0 + glowBefore.1 + glowBefore.2 + 0.03)

        // 2. Chromatic Displacement: RGB channels separate near high-contrast edges
        let chroma = try await runEffect("fx.chromatic_displacement", source: solidWithSpot, params: [
            "displacement": .double(32), "spread": .double(90)
        ])
        var chromaDiff: Float = 0
        for i in stride(from: 0, to: chroma.count, by: 4) {
            let origSpread = abs(solidWithSpot[i] - solidWithSpot[i + 2])
            let newSpread = abs(chroma[i] - chroma[i + 2])
            chromaDiff = max(chromaDiff, abs(newSpread - origSpread))
        }
        XCTAssertGreaterThan(chromaDiff, 0.1)

        // 3. Real Lens Flares: adds flare energy near light source
        let flare = try await runEffect("fx.lens_flare", source: solidWithSpot, params: [
            "source": .vec2(Vec2(x: 0.25, y: 0.25)), "brightness": .double(1.5)
        ])
        let flareBefore = pixel(solidWithSpot, 32, 32)
        let flareAfter = pixel(flare, 32, 32)
        XCTAssertGreaterThan(flareAfter.0, flareBefore.0 + 0.5)

        // 4. Planar Reflection: creates reflected pixels below floorY on transparent layer
        let refl = try await runEffect("fx.planar_reflection", source: transparentBox, params: [
            "floorY": .double(0.5625 * 100.0), "opacity": .double(80), "falloff": .double(50), "blur": .double(2)
        ])
        let reflBefore = pixel(transparentBox, 64, 80)
        let reflAfter = pixel(refl, 64, 80)
        XCTAssertEqual(reflBefore.3, 0, accuracy: 1e-4)
        XCTAssertGreaterThan(reflAfter.3, 0.2)

        // 5. Perspective Shadow: casts shadow alpha offset from transparent box
        let shadow = try await runEffect("fx.drop_shadow_3d", source: transparentBox, params: [
            "angle": .double(45), "distance": .double(20), "softness": .double(4), "opacity": .double(80)
        ])
        let shadowBefore = pixel(transparentBox, 88, 76)
        let shadowAfter = pixel(shadow, 88, 76)
        XCTAssertEqual(shadowBefore.3, 0, accuracy: 1e-4)
        XCTAssertGreaterThan(shadowAfter.3, 0.2)

        // 6. Heat Distortion: displaces pixels from original positions
        let heat = try await runEffect("fx.heat_distortion", source: solidWithSpot, params: [
            "intensity": .double(24), "scale": .double(24), "speed": .double(2.5)
        ])
        var maxHeatDiff: Float = 0
        for i in 0..<heat.count {
            maxHeatDiff = max(maxHeatDiff, abs(heat[i] - solidWithSpot[i]))
        }
        XCTAssertGreaterThan(maxHeatDiff, 0.1)
    }

    func testRedGiantMagicBulletSuiteMetalRendering() async throws {
        let actor = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let width = 128
        let height = 128

        // Left half: warm skin tone with subtle speckle noise. Right half: cool blue-gray background.
        var pixels = [Float](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if x < 64 {
                    let speckle: Float = ((x + y) % 2 == 0) ? 0.04 : -0.04
                    pixels[i] = min(max(0.62 + speckle, 0), 1)
                    pixels[i + 1] = min(max(0.36 + speckle * 0.6, 0), 1)
                    pixels[i + 2] = min(max(0.24 + speckle * 0.4, 0), 1)
                    pixels[i + 3] = 1.0
                } else {
                    pixels[i] = 0.25
                    pixels[i + 1] = 0.28
                    pixels[i + 2] = 0.34
                    pixels[i + 3] = 1.0
                }
            }
        }

        func makeTexture() throws -> any MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
            )
            desc.storageMode = .shared
            desc.usage = [.shaderRead, .shaderWrite]
            let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
            let half = pixels.map { Float16($0) }
            half.withUnsafeBytes { raw in
                tex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: raw.baseAddress!,
                    bytesPerRow: width * 4 * MemoryLayout<Float16>.stride
                )
            }
            return tex
        }

        func runEffect(_ effectID: String, params: [String: PropertyValue] = [:]) async throws -> [Float] {
            var effect = EffectInstance(effectID: effectID, isEnabled: true)
            for (k, v) in params {
                effect.parameters[k] = AnimatableProperty(staticValue: v)
            }
            let layer = Layer(
                name: effectID,
                type: .video,
                outPoint: .fromSeconds(2),
                effects: [effect],
                payload: .video(assetID: UUID(), sourceDuration: .fromSeconds(2))
            )
            let comp = Composition(
                width: width,
                height: height,
                fps: 30,
                duration: .fromSeconds(2),
                backgroundColor: .clear,
                isMotionBlurEnabled: false,
                layers: [layer]
            )
            let srcTex = try makeTexture()
            let destDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
            )
            destDesc.storageMode = .shared
            destDesc.usage = [.shaderRead, .shaderWrite]
            let destTex = try XCTUnwrap(device.makeTexture(descriptor: destDesc))
            let snap = CompositionSnapshot(
                composition: comp,
                assetsByID: [:],
                evaluationTime: .fromSeconds(0.5),
                isExporting: true
            )
            try await actor.render(
                snapshot: snap,
                sourceTextures: [layer.id: SendableTextureBox(srcTex)],
                destination: SendableTextureBox(destTex)
            )
            var outHalf = [Float16](repeating: 0, count: width * height * 4)
            outHalf.withUnsafeMutableBytes { raw in
                destTex.getBytes(
                    raw.baseAddress!,
                    bytesPerRow: width * 4 * MemoryLayout<Float16>.stride,
                    from: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0
                )
            }
            let rendered = outHalf.map { Float($0) }
            for value in rendered {
                XCTAssertTrue(value.isFinite, "\(effectID) produced non-finite value")
            }
            return rendered
        }

        func pixel(_ buf: [Float], _ x: Int, _ y: Int) -> (Float, Float, Float, Float) {
            let i = (y * width + x) * 4
            return (buf[i], buf[i + 1], buf[i + 2], buf[i + 3])
        }

        // 1. Cinema Mojo: pushes non-skin shadows toward cool teal while keeping skin warmer
        let mojo = try await runEffect("fx.cinema_mojo", params: ["mojo": .double(80), "skinProtect": .double(85)])
        let bgOrig = pixel(pixels, 96, 64)
        let bgMojo = pixel(mojo, 96, 64)
        let skinMojo = pixel(mojo, 32, 64)
        XCTAssertGreaterThan(bgMojo.2 - bgMojo.0, bgOrig.2 - bgOrig.0 + 0.03)
        XCTAssertGreaterThan(skinMojo.0, skinMojo.2)

        // 2. Film Emulation: bw_tri_x produces monochrome grayscale output
        let bw = try await runEffect("fx.film_emulation", params: [
            "stock": .enumIndex("bw_tri_x"), "strength": .double(100), "grain": .double(0), "vignette": .double(0)
        ])
        let bwSample = pixel(bw, 32, 64)
        XCTAssertEqual(bwSample.0, bwSample.1, accuracy: 0.01)
        XCTAssertEqual(bwSample.1, bwSample.2, accuracy: 0.01)

        // 3. Skin Retouch (Cosmo): showMask distinguishes skin vs non-skin, smoothing reduces speckle variance
        let maskView = try await runEffect("fx.skin_retouch", params: ["showMask": .bool(true)])
        let skinMaskPx = pixel(maskView, 32, 64)
        let bgMaskPx = pixel(maskView, 96, 64)
        XCTAssertGreaterThan(skinMaskPx.1, bgMaskPx.1 + 0.25)

        let retouched = try await runEffect("fx.skin_retouch", params: [
            "smooth": .double(90), "radius": .double(6), "detailPreserve": .double(20)
        ])
        let origSpeckle = abs(pixel(pixels, 32, 64).0 - pixel(pixels, 33, 64).0)
        let newSpeckle = abs(pixel(retouched, 32, 64).0 - pixel(retouched, 33, 64).0)
        XCTAssertLessThan(newSpeckle, origSpeckle * 0.6)

        // 4. Film Renoiser: introduces non-zero grain variation on flat background
        let renoised = try await runEffect("fx.film_renoiser", params: ["amount": .double(60), "sharpen": .double(0)])
        let baseBg = pixel(pixels, 96, 64).0
        var maxGrainDelta: Float = 0
        for y in 40..<88 {
            for x in 80..<112 {
                maxGrainDelta = max(maxGrainDelta, abs(pixel(renoised, x, y).0 - baseBg))
            }
        }
        XCTAssertGreaterThan(maxGrainDelta, 0.02)

        // 5. Colorista Grade: zone tint shifts shadow colors cleanly
        let colorista = try await runEffect("fx.colorista_grade", params: [
            "shadowColor": .color(RGBA(r: 0.4, g: 0.7, b: 1.0, a: 1.0)),
            "zoneStrength": .double(100)
        ])
        let colBefore = pixel(pixels, 96, 64)
        let colAfter = pixel(colorista, 96, 64)
        XCTAssertLessThan(colAfter.0, colBefore.0 - 0.02)

        // 6. Vintage Misfire: applies fading / scratches / vignette / gate weave
        let misfire = try await runEffect("fx.vintage_misfire", params: [
            "scratches": .double(80), "dust": .double(50), "fading": .double(65), "vignette": .double(60)
        ])
        var maxMisfireDiff: Float = 0
        for i in stride(from: 0, to: misfire.count, by: 4) {
            maxMisfireDiff = max(maxMisfireDiff, abs(misfire[i] - pixels[i]))
        }
        XCTAssertGreaterThan(maxMisfireDiff, 0.1)
    }

    func testRedGiantUniverseSuiteMetalRendering() async throws {
        let actor = try renderer()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let width = 128
        let height = 128

        func makePixels(transparentBg: Bool) -> [Float] {
            var buf = [Float](repeating: 0, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    let inBox = x >= 40 && x < 88 && y >= 40 && y < 88
                    let stripe = ((x / 8) % 2 == 0)
                    if inBox {
                        let noise: Float = ((x + y) % 2 == 0) ? 0.05 : -0.05
                        buf[i] = min(max((stripe ? 0.85 : 0.25) + noise, 0), 1)
                        buf[i + 1] = min(max((stripe ? 0.80 : 0.30) + noise, 0), 1)
                        buf[i + 2] = min(max((stripe ? 0.78 : 0.35) + noise, 0), 1)
                        buf[i + 3] = 1.0
                    } else if !transparentBg {
                        buf[i] = stripe ? 0.65 : 0.18
                        buf[i + 1] = stripe ? 0.65 : 0.18
                        buf[i + 2] = stripe ? 0.65 : 0.18
                        buf[i + 3] = 1.0
                    }
                }
            }
            return buf
        }

        func makeTexture(from pixels: [Float]) throws -> any MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
            )
            desc.storageMode = .shared
            desc.usage = [.shaderRead, .shaderWrite]
            let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
            let half = pixels.map { Float16($0) }
            half.withUnsafeBytes { raw in
                tex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: raw.baseAddress!,
                    bytesPerRow: width * 4 * MemoryLayout<Float16>.stride
                )
            }
            return tex
        }

        func runEffect(_ effectID: String, source: [Float], params: [String: PropertyValue] = [:]) async throws -> [Float] {
            var effect = EffectInstance(effectID: effectID, isEnabled: true)
            for (k, v) in params {
                effect.parameters[k] = AnimatableProperty(staticValue: v)
            }
            let layer = Layer(
                name: effectID,
                type: .video,
                outPoint: .fromSeconds(2),
                effects: [effect],
                payload: .video(assetID: UUID(), sourceDuration: .fromSeconds(2))
            )
            let comp = Composition(
                width: width,
                height: height,
                fps: 30,
                duration: .fromSeconds(2),
                backgroundColor: .clear,
                isMotionBlurEnabled: false,
                layers: [layer]
            )
            let srcTex = try makeTexture(from: source)
            let destDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
            )
            destDesc.storageMode = .shared
            destDesc.usage = [.shaderRead, .shaderWrite]
            let destTex = try XCTUnwrap(device.makeTexture(descriptor: destDesc))
            let snap = CompositionSnapshot(
                composition: comp,
                assetsByID: [:],
                evaluationTime: .fromSeconds(0.5),
                isExporting: true
            )
            try await actor.render(
                snapshot: snap,
                sourceTextures: [layer.id: SendableTextureBox(srcTex)],
                destination: SendableTextureBox(destTex)
            )
            var outHalf = [Float16](repeating: 0, count: width * height * 4)
            outHalf.withUnsafeMutableBytes { raw in
                destTex.getBytes(
                    raw.baseAddress!,
                    bytesPerRow: width * 4 * MemoryLayout<Float16>.stride,
                    from: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0
                )
            }
            let rendered = outHalf.map { Float($0) }
            for value in rendered {
                XCTAssertTrue(value.isFinite, "\(effectID) produced non-finite value")
            }
            return rendered
        }

        func pixel(_ buf: [Float], _ x: Int, _ y: Int) -> (Float, Float, Float, Float) {
            let i = (y * width + x) * 4
            return (buf[i], buf[i + 1], buf[i + 2], buf[i + 3])
        }

        let striped = makePixels(transparentBg: false)
        let transparentBox = makePixels(transparentBg: true)

        // 1. Ecto: adds outer neon aura outside transparent box edges
        let ecto = try await runEffect("fx.uni_ecto", source: transparentBox, params: [
            "glow": .double(2.2), "radius": .double(10), "sourceMode": .enumIndex("edges")
        ])
        XCTAssertEqual(pixel(transparentBox, 34, 64).3, 0, accuracy: 1e-4)
        XCTAssertGreaterThan(pixel(ecto, 34, 64).3, 0.05)

        // 2. Holomatrix: shifts pixels toward cyan hologram tint
        let holo = try await runEffect("fx.uni_holomatrix", source: striped, params: [
            "colorize": .double(95), "scanlines": .double(60)
        ])
        let holoPx = pixel(holo, 64, 64)
        XCTAssertGreaterThan(holoPx.2, holoPx.0 + 0.08)

        // 3. Retrograde: creates dark rounded film gate corner border
        let retro = try await runEffect("fx.uni_retrograde", source: striped, params: [
            "frameBorder": .double(100), "format": .enumIndex("8mm")
        ])
        let corner = pixel(retro, 2, 2)
        XCTAssertLessThan(corner.0 + corner.1 + corner.2, 0.05)

        // 4. Prism Displacement: refracts and separates RGB channels across facets
        let prism = try await runEffect("fx.uni_prism_displacement", source: striped, params: [
            "refraction": .double(30), "dispersion": .double(85)
        ])
        var maxPrismDiff: Float = 0
        for i in stride(from: 0, to: prism.count, by: 4) {
            maxPrismDiff = max(maxPrismDiff, abs(prism[i] - prism[i + 2]))
        }
        XCTAssertGreaterThan(maxPrismDiff, 0.1)

        // 5. Chromatic Aberration: keeps center clean while separating edges
        let ab = try await runEffect("fx.uni_chromatic_aberration", source: striped, params: [
            "amount": .double(80), "falloff": .double(50), "edgeBlur": .double(0)
        ])
        let centerSep = abs(pixel(ab, 64, 64).0 - pixel(ab, 64, 64).2)
        var maxEdgeSep: Float = 0
        for y in 0..<16 {
            for x in 0..<width {
                let p = pixel(ab, x, y)
                maxEdgeSep = max(maxEdgeSep, abs(p.0 - p.2))
            }
        }
        XCTAssertLessThan(centerSep, 0.12)
        XCTAssertGreaterThan(maxEdgeSep, 0.15)

        // 6. Finisher: reduces fine checkerboard speckle noise inside uniform stripe
        let fin = try await runEffect("fx.uni_finisher", source: striped, params: [
            "denoise": .double(90), "detail": .double(0), "clarity": .double(0), "radius": .double(2)
        ])
        let rawNoise = abs(pixel(striped, 43, 64).0 - pixel(striped, 44, 64).0)
        let finNoise = abs(pixel(fin, 43, 64).0 - pixel(fin, 44, 64).0)
        XCTAssertLessThan(finNoise, rawNoise * 0.7)
    }
}
#endif
