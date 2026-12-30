import Foundation
import XCTest
import EditorCore
import PresetArchive
@testable import MotionFXRender

#if canImport(CoreML)
import CoreML
#endif
#if canImport(CoreVideo)
import CoreVideo
#endif

final class RIFEModelManagerTests: XCTestCase {
    private func makeTempDir(_ suffix: String = UUID().uuidString) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MotionFX-RIFE-Tests-\(suffix)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeMockPackageEntries(prefix: String = "") -> [ZipEntry] {
        let p = prefix.isEmpty ? "" : "\(prefix)/"
        let manifest = Data("""
        {
          "fileFormatVersion": "1.0.0",
          "itemInfoEntries": {},
          "rootModelIdentifier": "test-root"
        }
        """.utf8)
        let model = Data("mock-coreml-model".utf8)
        let weights = Data(repeating: 0x2A, count: 256)
        return [
            ZipEntry(path: "\(p)Manifest.json", data: manifest),
            ZipEntry(path: "\(p)Data/com.apple.CoreML/model.mlmodel", data: model),
            ZipEntry(path: "\(p)Data/com.apple.CoreML/weights/weight.bin", data: weights)
        ]
    }

    private func writeMockMLPackage(to directory: URL) throws {
        let fm = FileManager.default
        for entry in makeMockPackageEntries() {
            let fileURL = directory.appendingPathComponent(entry.path, isDirectory: false)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entry.data.write(to: fileURL)
        }
    }

    func testVariantsHaveRealPinnedURLsAndNonPlaceholderChecksums() {
        let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
        let allZeros = String(repeating: "0", count: 64)
        let expectedPaths: Set<String> = [
            "Manifest.json",
            "Data/com.apple.CoreML/model.mlmodel",
            "Data/com.apple.CoreML/weights/weight.bin"
        ]

        for variant in RIFEModelVariant.allCases {
            let checksum = variant.expectedSHA256
            XCTAssertFalse(checksum.isPlaceholder, "\(variant) should not use placeholder checksum")
            XCTAssertEqual(checksum.sha256.count, 64)
            XCTAssertNotEqual(checksum.sha256, allZeros)
            XCTAssertTrue(checksum.sha256.unicodeScalars.allSatisfy { hexSet.contains($0) })

            XCTAssertEqual(variant.packageFiles.count, 3)
            XCTAssertEqual(Set(variant.packageFiles.map(\.relativePath)), expectedPaths)
            for file in variant.packageFiles {
                let newModel = variant == .lite425 || variant == .v426
                XCTAssertEqual(file.url.host, newModel ? "raw.githubusercontent.com" : "huggingface.co")
                XCTAssertNotEqual(file.url.host, "models.motionfx.app")
                XCTAssertEqual(file.sha256.count, 64)
                XCTAssertNotEqual(file.sha256, allZeros)
                XCTAssertTrue(file.sha256.unicodeScalars.allSatisfy { hexSet.contains($0) })
                XCTAssertGreaterThan(file.expectedBytes, 0)
            }

            let summed = variant.packageFiles.reduce(Int64(0)) { $0 + $1.expectedBytes }
            XCTAssertEqual(variant.approximateSizeBytes, summed)
        }
        XCTAssertEqual(RIFEModelVariant.lite.approximateSizeBytes, 4_797_697)
        XCTAssertEqual(RIFEModelVariant.standard.approximateSizeBytes, 8_974_695)
        XCTAssertLessThan(RIFEModelVariant.lite.approximateSizeBytes, RIFEModelVariant.standard.approximateSizeBytes)
    }

    func testInstallLocalMLPackageDirectoryAndVerifyIntegrity() async throws {
        let tempRoot = try makeTempDir("dir")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let modelsRoot = tempRoot.appendingPathComponent("MLModels", isDirectory: true)
        let sourcePkg = tempRoot.appendingPathComponent("Sample.mlpackage", isDirectory: true)
        try writeMockMLPackage(to: sourcePkg)
        let expectedTreeSHA = try RIFEModelManager.computeSHA256(at: sourcePkg)

        let manager = RIFEModelManager(baseDirectory: modelsRoot)
        let installedURL = try await manager.installLocalModel(.lite, from: sourcePkg, expectedSHA256: expectedTreeSHA)

        let isInstalled = await manager.isInstalled(.lite)
        XCTAssertTrue(isInstalled)
        let resolvedURL = await manager.modelURL(for: .lite)
        XCTAssertEqual(resolvedURL?.standardizedFileURL, installedURL.standardizedFileURL)
        let verified = try await manager.verifyModelIntegrity(.lite, expectedSHA256: expectedTreeSHA)
        XCTAssertTrue(verified)

        let compiledCache = modelsRoot
            .appendingPathComponent("Compiled", isDirectory: true)
            .appendingPathComponent("\(RIFEModelVariant.lite.rawValue).mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: compiledCache, withIntermediateDirectories: true)
        try Data("cached".utf8).write(to: compiledCache.appendingPathComponent("coremldata.bin"))

        try await manager.deleteModel(.lite)
        let installedAfterDelete = await manager.isInstalled(.lite)
        XCTAssertFalse(installedAfterDelete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: compiledCache.path))
    }

    func testInstallLocalZipExtractsMLPackageAndRejectsFlatFile() async throws {
        let tempRoot = try makeTempDir("zip")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let modelsRoot = tempRoot.appendingPathComponent("MLModels", isDirectory: true)
        let zipData = try ZipArchiveCodec.encode(entries: makeMockPackageEntries(prefix: "MockModel.mlpackage"))
        let zipURL = tempRoot.appendingPathComponent("mock-model.mlpackage.zip")
        try zipData.write(to: zipURL)
        let zipSHA = ArchiveHasher.sha256Hex(zipData)

        let manager = RIFEModelManager(baseDirectory: modelsRoot)
        let installedURL = try await manager.installLocalModel(.standard, from: zipURL, expectedSHA256: zipSHA)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: installedURL.path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installedURL.appendingPathComponent("Manifest.json").path))
        let installed = await manager.isInstalled(.standard)
        XCTAssertTrue(installed)

        let flatFile = tempRoot.appendingPathComponent("corrupt.bin")
        try Data("not-a-zip".utf8).write(to: flatFile)
        do {
            _ = try await manager.installLocalModel(.lite, from: flatFile, expectedSHA256: nil)
            XCTFail("Expected invalidPackageFormat for flat binary file")
        } catch let error as RIFEModelError {
            if case .invalidPackageFormat = error {
                // expected
            } else {
                XCTFail("Unexpected RIFEModelError: \(error)")
            }
        }

        let fakePkgFile = modelsRoot.appendingPathComponent(RIFEModelVariant.lite.packageFilename)
        try Data("flat".utf8).write(to: fakePkgFile)
        let fakeInstalled = await manager.isInstalled(.lite)
        XCTAssertFalse(fakeInstalled, "Flat file at .mlpackage path must not be reported as installed")
    }

    func testDownloadFromUnreachableLocalhostFailsFastWithoutHanging() async throws {
        let tempRoot = try makeTempDir("unreachable")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let manager = RIFEModelManager(baseDirectory: tempRoot.appendingPathComponent("MLModels", isDirectory: true))
        let badURL = URL(string: "http://127.0.0.1:1/unreachable.zip")!
        let start = Date()
        let stream = await manager.downloadModel(.lite, from: badURL)
        for await _ in stream {}
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertLessThan(elapsed, 20.0, "Download should fail fast instead of waiting indefinitely")
        let installed = await manager.isInstalled(.lite)
        XCTAssertFalse(installed)
        let err = await manager.lastError(for: .lite)
        XCTAssertNotNil(err)
    }

    func testDownloadFromLocalFileZipURLReaches100Percent() async throws {
        let tempRoot = try makeTempDir("file-dl")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let zipData = try ZipArchiveCodec.encode(entries: makeMockPackageEntries(prefix: "Local.mlpackage"))
        let zipURL = tempRoot.appendingPathComponent("local-model.mlpackage.zip")
        try zipData.write(to: zipURL)
        let zipSHA = ArchiveHasher.sha256Hex(zipData)

        let manager = RIFEModelManager(baseDirectory: tempRoot.appendingPathComponent("MLModels", isDirectory: true))
        let stream = await manager.downloadModel(.lite, from: zipURL, expectedSHA256: zipSHA)
        var maxFraction = 0.0
        var sawComplete = false
        for await progress in stream {
            maxFraction = max(maxFraction, progress.fraction)
            if progress.isComplete {
                sawComplete = true
            }
        }

        XCTAssertTrue(sawComplete)
        XCTAssertEqual(maxFraction, 1.0, accuracy: 1e-6)
        let installed = await manager.isInstalled(.lite)
        XCTAssertTrue(installed)
        let err = await manager.lastError(for: .lite)
        XCTAssertNil(err)
    }

    #if canImport(CoreML) && canImport(CoreVideo)
    func testCHWMultiArrayRoundTripPreservesRGBChannels() throws {
        let width = 4
        let height = 4
        var maybeBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary,
            &maybeBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let input = try XCTUnwrap(maybeBuffer)

        CVPixelBufferLockBaseAddress(input, [])
        let inBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(input))
        let inStride = CVPixelBufferGetBytesPerRow(input)
        for y in 0..<height {
            let row = inBase.advanced(by: y * inStride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let idx = x * 4
                let r = UInt8((x * 60 + y * 10) % 256)
                let g = UInt8((y * 60 + 40) % 256)
                let b = UInt8((220 - x * 40 - y * 20 + 256) % 256)
                row[idx + 0] = b
                row[idx + 1] = g
                row[idx + 2] = r
                row[idx + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(input, [])

        let tensor = try FrameInterpolatorEngine.pixelBufferToCHWMultiArray(
            input,
            height: height,
            width: width,
            dataType: .float32
        )
        let output = try FrameInterpolatorEngine.pixelBuffer(from: tensor, width: width, height: height)

        CVPixelBufferLockBaseAddress(input, .readOnly)
        CVPixelBufferLockBaseAddress(output, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(output, .readOnly)
            CVPixelBufferUnlockBaseAddress(input, .readOnly)
        }
        let origBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(input))
        let outBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(output))
        let origStride = CVPixelBufferGetBytesPerRow(input)
        let outStride = CVPixelBufferGetBytesPerRow(output)

        for y in 0..<height {
            let origRow = origBase.advanced(by: y * origStride).assumingMemoryBound(to: UInt8.self)
            let outRow = outBase.advanced(by: y * outStride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let idx = x * 4
                XCTAssertLessThanOrEqual(abs(Int(outRow[idx + 0]) - Int(origRow[idx + 0])), 1, "B mismatch at (\(x),\(y))")
                XCTAssertLessThanOrEqual(abs(Int(outRow[idx + 1]) - Int(origRow[idx + 1])), 1, "G mismatch at (\(x),\(y))")
                XCTAssertLessThanOrEqual(abs(Int(outRow[idx + 2]) - Int(origRow[idx + 2])), 1, "R mismatch at (\(x),\(y))")
            }
        }
    }
    #endif
}

extension RIFEModelManagerTests {
    func testPinnedPackagesMatchAppDigests() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for (variant, folder) in [(RIFEModelVariant.lite425, "RIFE425"), (.v426, "RIFE426")] {
            let package = root.appendingPathComponent("Models/\(folder).mlpackage")
            XCTAssertEqual(try RIFEModelManager.computeSHA256(at: package), variant.expectedSHA256.sha256)
            for spec in variant.packageFiles {
                let file = package.appendingPathComponent(spec.relativePath)
                XCTAssertEqual(try RIFEModelManager.computeSHA256(at: file), spec.sha256)
                XCTAssertEqual(Int64(try Data(contentsOf: file).count), spec.expectedBytes)
            }
        }
    }

    func testOppositeLegacyFilenamesMigrateByContentAcrossRelaunch() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = "rife-v4.15-lite-fp16", b = "rife-v4.6-fp16"
        let first = root.appendingPathComponent(a + ".mlpackage")
        let second = root.appendingPathComponent(b + ".mlpackage")
        try writeMockMLPackage(to: first)
        try writeMockMLPackage(to: second)
        try Data("other".utf8).write(to: second.appendingPathComponent("Data/com.apple.CoreML/weights/weight.bin"))
        let checksums: [RIFEModelVariant: String] = [
            .standard: try RIFEModelManager.computeSHA256(at: first),
            .lite: try RIFEModelManager.computeSHA256(at: second)
        ]
        for _ in 0..<2 {
            let manager = RIFEModelManager(baseDirectory: root, checksumOverrides: checksums)
            let policy = await manager.policy()
            XCTAssertEqual(policy.installed, [.lite, .standard])
            XCTAssertEqual(policy.selected(a, for: .export), .standard)
            XCTAssertEqual(policy.selected(b, for: .preview), .lite)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
    }

    func testPreviewAndExportAreIndependentAndManualPinsNeverFallBack() throws {
        let installed = Set(RIFEModelVariant.allCases)
        let fast = RIFEPolicy(tier: .tierA, constrained: false, installed: installed)
        let hot = RIFEPolicy(tier: .tierA, constrained: true, installed: installed)
        let clip = Layer(name: "clip", type: .video, frameInterpolation: .init(mode: .rife),
                         payload: .video(assetID: UUID(), sourceDuration: .fromSeconds(5)))
        XCTAssertEqual(fast.resolved(clip, for: .preview).frameInterpolation.rifeModelVariant, RIFEModelVariant.lite425.rawValue)
        XCTAssertEqual(hot.resolved(clip, for: .preview).frameInterpolation.rifeModelVariant, RIFEModelVariant.lite.rawValue)
        XCTAssertEqual(hot.resolved(clip, for: .export).frameInterpolation.rifeModelVariant, RIFEModelVariant.v426.rawValue)
        let partial = RIFEPolicy(tier: .tierC, constrained: false, installed: [.lite])
        XCTAssertEqual(partial.selected("auto", for: .export), .lite)
        XCTAssertEqual(partial.selected(RIFEModelVariant.v426.rawValue, for: .export), .v426)
        XCTAssertNil(partial.selected("missing", for: .preview))
        let old = Data(#"{"mode":"rife","rifeModelVariant":"rife-v4.6-fp16","previewEnabled":false,"sceneCutThreshold":0.35}"#.utf8)
        let config = try JSONDecoder().decode(FrameInterpolationConfig.self, from: old)
        XCTAssertNil(config.rifePreviewVariant)
        XCTAssertEqual(fast.selected(config.rifeModelVariant, for: .export), .standard)
    }

    func testPreviewHysteresisAndEnumeratedSizes() {
        var budget = PreviewBudget()
        budget.record(milliseconds: 50, budget: 16)
        XCTAssertEqual(budget.longEdge, 896)
        budget.record(milliseconds: 50, budget: 16)
        XCTAssertEqual(budget.longEdge, 640)
        for _ in 0..<24 { budget.record(milliseconds: 6, budget: 16) }
        XCTAssertEqual(budget.longEdge, 896)
        let size = RIFEPolicy.dimensions(for: .v426, width: 1080, height: 1920, maxLongEdge: 1920)
        XCTAssertEqual(size?.width, 1088)
        XCTAssertEqual(size?.height, 1920)
    }
}
