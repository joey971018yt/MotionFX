#if os(macOS)
import XCTest
import EditorCore
@preconcurrency import AVFoundation
@preconcurrency import Metal
@testable import MotionFXRender

@MainActor
final class VideoExportTests: XCTestCase {
    // SwiftPM doesn't build the app's default.metallib. Compile the same compositor
    // and effect sources for the host and exercise the real writer and decoder.
    private func exporter() throws -> ExportBakeActor {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let shaders = root.appendingPathComponent("App/MotionFX/RenderEngineMetal/Shaders")
        let source = try ["CommonTypes", "Compositor", "ExtendedEffects"].map {
            try String(contentsOf: shaders.appendingPathComponent($0 + ".metal"), encoding: .utf8)
                .replacingOccurrences(of: "#include \"CommonTypes.metal\"", with: "")
        }.joined(separator: "\n")
        let library = try device.makeLibrary(source: source, options: nil)
        let renderer = try XCTUnwrap(RenderActor(device: device, library: library))
        return try XCTUnwrap(ExportBakeActor(renderActor: renderer, device: device))
    }

    func testExportWithLongerAudioTrack() async throws {
        let actor = try exporter()
        let input = try XCTUnwrap(Bundle.module.url(forResource: "audio-tail", withExtension: "mp4", subdirectory: "Fixtures"))
        let id = UUID()
        let duration = RationalTime.fromSeconds(15)
        let layer = Layer(name: "Audio tail", type: .video, outPoint: duration,
                          payload: .video(assetID: id, sourceDuration: duration))
        let comp = Composition(width: 128, height: 128, fps: 24, duration: duration,
                               isMotionBlurEnabled: false, layers: [layer])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = ExportSettings(width: 128, height: 128, fps: 24, codec: .h264)
        let stream = await actor.export(composition: comp, assetsByID: [:], assetURLs: [id: input],
                                        settings: settings, outputURL: url)
        var frames = 0
        for await progress in stream { frames = progress.currentFrame }
        if let failure = await actor.recentError {
            XCTFail("Stopped after \(frames)/360 frames: \(failure.localizedDescription)")
            return
        }
        XCTAssertEqual(frames, 360)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let audio = try XCTUnwrap(audioTracks.first)
        let videoRange = try await video.load(.timeRange)
        let audioRange = try await audio.load(.timeRange)
        XCTAssertEqual(videoRange.duration.seconds, 15, accuracy: 0.05)
        XCTAssertEqual(audioRange.duration.seconds, 15, accuracy: 0.05)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while output.copyNextSampleBuffer() != nil { count += 1 }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(count, 360)
    }
}
#endif
