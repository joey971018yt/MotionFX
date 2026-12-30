import Foundation
import EditorCore

#if canImport(AVFoundation)
@preconcurrency import AVFoundation
#endif

/// Own only a unique temporary directory. Never remove the user's source file.
final class TemporaryMediaFile: Sendable {
    let url: URL
    private let directory: URL

    init(filename: String) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MotionFX-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        directory = folder
        url = folder.appendingPathComponent((filename as NSString).lastPathComponent)
    }

    /// The provider's URL expires when its FileRepresentation callback returns.
    static func stageMovie(from source: URL) throws -> TemporaryMediaFile {
        let file = try TemporaryMediaFile(filename: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: file.url)
        return file
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

#if canImport(CoreTransferable) && canImport(UniformTypeIdentifiers)
import CoreTransferable
import UniformTypeIdentifiers

struct PickedMovie: Transferable {
    let file: TemporaryMediaFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try Task.checkCancellation()
            return PickedMovie(file: try TemporaryMediaFile.stageMovie(from: received.file))
        }
    }
}
#endif

extension ProjectStorage {
    /// Keep security-scoped access open through the export, then persist only the audio.
    func importSoundtrack(from movie: URL, projectID: UUID) async throws -> (AssetReference, URL) {
        #if canImport(AVFoundation)
        guard movie.isFileURL else { throw ProjectStorageError.invalidSourceFile("請選取影片檔案。") }
        let scoped = movie.startAccessingSecurityScopedResource()
        defer { if scoped { movie.stopAccessingSecurityScopedResource() } }
        let audio = try await Self.extractSoundtrack(from: movie)
        defer { withExtendedLifetime(audio) {} }
        try Task.checkCancellation()
        return try await importAssetFile(from: audio.url, kind: .audio, projectID: projectID)
        #else
        throw ProjectStorageError.invalidSourceFile("此平台無法提取影片音訊。")
        #endif
    }

    #if canImport(AVFoundation)
    private static func extractSoundtrack(from movie: URL) async throws -> TemporaryMediaFile {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: movie)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw ProjectStorageError.invalidSourceFile("這部影片沒有音軌，請選擇含有聲音的影片。")
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
              exporter.supportedFileTypes.contains(.m4a) else {
            throw ProjectStorageError.invalidSourceFile("無法將這部影片的音軌轉為 M4A。")
        }

        let name = String(movie.deletingPathExtension().lastPathComponent.prefix(48))
        let output = try TemporaryMediaFile(filename: "\(name) - 音訊.m4a")
        try await exporter.export(to: output.url, as: .m4a)
        try Task.checkCancellation()
        let audio = AVURLAsset(url: output.url)
        let duration = try await audio.load(.duration)
        let audioTracks = try await audio.loadTracks(withMediaType: .audio)
        guard duration.seconds.isFinite, duration.seconds > 0, !audioTracks.isEmpty else {
            throw ProjectStorageError.invalidSourceFile("未能提取可播放的音訊。")
        }
        return output
    }
    #endif
}
