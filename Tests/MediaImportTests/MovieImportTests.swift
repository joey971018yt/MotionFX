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

    func testProjectFontReopensAndInvalidFontIsRejected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ProjectStorage(baseDirectory: root)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/MotionFX/Resources/Fonts/NotoSansTC.ttf")
        var project = Project(name: "字幕")
        let (asset, local) = try await storage.importAssetFile(from: source, kind: .font, projectID: project.id)
        project.assets.append(asset)
        project.compositions[0].layers = [Layer(name: "字幕", type: .text,
            payload: .text(content: "Hello", fontName: asset.originalFilename, fontSize: 48, color: .white),
            textStyle: .init(placement: .bottom, outlined: true, fontAssetID: asset.id))]
        try await storage.saveProject(project)
        let reopened = ProjectStorage(baseDirectory: root)
        let projects = await reopened.loadAllProjects()
        let saved = try XCTUnwrap(projects.first)
        XCTAssertEqual(saved.compositions[0].layers.first?.textStyle?.fontAssetID, asset.id)
        XCTAssertEqual(reopened.resolveAssetURL(for: try XCTUnwrap(saved.assets.first), projectID: saved.id), local)
        XCTAssertEqual(try Data(contentsOf: local), try Data(contentsOf: source))
        let bad = root.appendingPathComponent("invalid.otf")
        try Data("invalid".utf8).write(to: bad)
        do {
            _ = try await storage.importAssetFile(from: bad, kind: .font, projectID: project.id)
            XCTFail("Invalid font accepted")
        } catch ProjectStorageError.invalidSourceFile { }
        let files = try FileManager.default.contentsOfDirectory(atPath: local.deletingLastPathComponent().path)
        XCTAssertEqual(files, [local.lastPathComponent])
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
