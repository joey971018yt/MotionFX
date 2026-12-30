import XCTest
import Foundation
import EditorCore
@testable import MediaImport

#if canImport(AVFoundation)
@preconcurrency import AVFoundation
#endif

@MainActor
final class MovieImportTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "mp4", subdirectory: "Fixtures"))
    }

    func testPhotoProviderFileIsCopiedAndTemporaryFileIsReleased() async throws {
        let source = try fixture("with-audio")
        var staged: TemporaryMediaFile? = try TemporaryMediaFile.stageMovie(from: source)
        let url = try XCTUnwrap(staged?.url)
        XCTAssertNotEqual(url, source)
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: source))
        staged = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testStagedVideoPersistsAcrossProjectReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ProjectStorage(baseDirectory: root)
        let id = UUID()
        let source = try fixture("with-audio")
        var temp: TemporaryMediaFile? = try TemporaryMediaFile.stageMovie(from: source)
        let (asset, local) = try await storage.importAssetFile(from: XCTUnwrap(temp?.url), kind: .video, projectID: id)
        temp = nil
        let reopened = ProjectStorage(baseDirectory: root)
        XCTAssertEqual(reopened.resolveAssetURL(for: asset, projectID: id), local)
        XCTAssertEqual(try Data(contentsOf: local), try Data(contentsOf: source))
        XCTAssertEqual(asset.kind, .video)
        #if canImport(AVFoundation)
        XCTAssertEqual(try XCTUnwrap(asset.duration).seconds, 1, accuracy: 0.1)
        XCTAssertEqual(asset.width, 64)
        #endif
    }

    #if canImport(AVFoundation)
    func testExtractedM4AContainsOnlyAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let storage = ProjectStorage(baseDirectory: root)
        let source = try fixture("with-audio")
        let (asset, local) = try await storage.importSoundtrack(from: source, projectID: id)
        XCTAssertEqual(asset.kind, .audio)
        XCTAssertEqual(asset.originalFilename, "with-audio - 音訊.m4a")
        XCTAssertEqual(local.pathExtension, "m4a")
        XCTAssertEqual(try XCTUnwrap(asset.duration).seconds, 1, accuracy: 0.1)
        let directory = storage.assetsDirectoryURL(for: id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [local.lastPathComponent])
        let result = AVURLAsset(url: local)
        let audio = try await result.loadTracks(withMediaType: .audio)
        let video = try await result.loadTracks(withMediaType: .video)
        XCTAssertEqual(audio.count, 1)
        XCTAssertTrue(video.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testMovieWithoutAudioLeavesNoAsset() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ProjectStorage(baseDirectory: root)
        let source = try fixture("no-audio")
        let id = UUID()
        do {
            _ = try await storage.importSoundtrack(from: source, projectID: id)
            XCTFail("Expected an error for video without audio")
        } catch ProjectStorageError.invalidSourceFile(let message) {
            XCTAssertTrue(message.contains("沒有音軌"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.assetsDirectoryURL(for: id).path))
    }
    #endif
}
