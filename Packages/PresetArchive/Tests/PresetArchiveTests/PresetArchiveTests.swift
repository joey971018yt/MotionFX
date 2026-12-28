import XCTest
@testable import PresetArchive
import EditorCore
import EffectRegistry

final class PresetArchiveTests: XCTestCase {
    func testSHA256AndCRC32StandardVectors() {
        XCTAssertEqual(
            ArchiveHasher.sha256Hex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            ArchiveHasher.sha256Hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            ArchiveHasher.crc32(Data("123456789".utf8)),
            0xcbf43926
        )
    }

    func testPresetZipRoundTripWithLUTAndApplyStretch() throws {
        let fx = EffectInstance(
            effectID: "fx.motion_curve_blur",
            parameters: [
                "zDist": AnimatableProperty(
                    staticValue: .double(1.0),
                    keyframes: [
                        Keyframe(time: .zero, value: .double(0.6)),
                        Keyframe(time: .fromSeconds(1.0), value: .double(1.0))
                    ]
                )
            ]
        )
        let payload = PresetPayload(
            durationMode: .stretchToClip,
            referenceDuration: .fromSeconds(1.0),
            anchor: .clipStart,
            effects: [fx],
            luts: ["luts/cine.cube"]
        )
        let manifest = ArchiveManifest(
            packageType: .preset,
            name: "Impact X-Shake",
            author: "Tester",
            payloadFile: "preset.json"
        )

        let lutBytes = Data("LUT_3D_SIZE 2\n0 0 0\n".utf8)
        let zipData = try ZipPackager.packagePreset(
            manifest: manifest,
            payload: payload,
            extras: ["luts/cine.cube": lutBytes]
        )

        let (decoded, files, report) = try SafeZipExtractor.extractAndValidatePreset(zipData: zipData)
        XCTAssertEqual(decoded.effects.count, 1)
        XCTAssertEqual(files["luts/cine.cube"], lutBytes)
        XCTAssertTrue(report.warnings.isEmpty)

        // 套用到 3 秒片段，關鍵幀應自動拉伸到 0s -> 3s
        var layer = Layer(
            name: "Clip",
            type: .solid,
            inPoint: .zero,
            outPoint: .fromSeconds(3.0),
            payload: .solid(color: .white, width: 1080, height: 1920)
        )
        let result = PresetApplier.apply(preset: decoded, to: &layer)
        XCTAssertEqual(result.appliedEffectCount, 1)
        let kfs = layer.effects[0].parameters["zDist"]?.keyframes ?? []
        XCTAssertEqual(kfs.count, 2)
        XCTAssertEqual(kfs[1].time.seconds, 3.0, accuracy: 1e-4)
    }

    func testProjectZipRoundTrip() throws {
        let project = Project(name: "AMV Sample")
        let manifest = ArchiveManifest(
            packageType: .project,
            name: project.name,
            payloadFile: "project.json"
        )
        let zipData = try ZipPackager.packageProject(manifest: manifest, project: project)
        let (decoded, _, report) = try SafeZipExtractor.extractAndValidateProject(zipData: zipData)
        XCTAssertEqual(decoded.name, "AMV Sample")
        XCTAssertEqual(report.manifest.packageType, .project)
    }

    func testRejectsZipSlipAndAbsolutePaths() throws {
        let evilZip = try ZipArchiveCodec.encode(entries: [
            ZipEntry(path: "../evil.txt", data: Data("boom".utf8))
        ])
        XCTAssertThrowsError(
            try ZipArchiveCodec.decode(data: evilZip, limits: .presetDefault)
        ) { error in
            XCTAssertEqual(error as? ArchiveError, .zipSlipDetected(filename: "../evil.txt"))
        }

        let absZip = try ZipArchiveCodec.encode(entries: [
            ZipEntry(path: "/etc/passwd", data: Data("nope".utf8))
        ])
        XCTAssertThrowsError(
            try ZipArchiveCodec.decode(data: absZip, limits: .presetDefault)
        ) { error in
            XCTAssertEqual(error as? ArchiveError, .zipSlipDetected(filename: "/etc/passwd"))
        }
    }

    func testRejectsZipBombAndTamperedChecksum() throws {
        let tinyLimits = ArchiveSecurityLimits(
            maxCompressedBytes: 1024 * 1024,
            maxUncompressedBytes: 100,
            maxFileCount: 10,
            maxJSONFileBytes: 50
        )
        let bigZip = try ZipArchiveCodec.encode(entries: [
            ZipEntry(path: "big.bin", data: Data(repeating: 0x41, count: 200))
        ])
        XCTAssertThrowsError(
            try ZipArchiveCodec.decode(data: bigZip, limits: tinyLimits)
        )

        // 竄改 checksums.sha256（為 preset.json 填入真實 SHA-256，確保無論遍歷順序皆精準命中 manifest.json 雜湊錯誤）
        let manifestData = Data("{}".utf8)
        let presetData = Data("{}".utf8)
        let presetHash = ArchiveHasher.sha256Hex(presetData)
        let checksumsLines = [
            "0000000000000000000000000000000000000000000000000000000000000000  manifest.json",
            "\(presetHash)  preset.json"
        ].joined(separator: "\n") + "\n"
        let tamperedZip = try ZipArchiveCodec.encode(entries: [
            ZipEntry(path: "manifest.json", data: manifestData),
            ZipEntry(path: "preset.json", data: presetData),
            ZipEntry(path: "checksums.sha256", data: Data(checksumsLines.utf8))
        ])
        XCTAssertThrowsError(
            try SafeZipExtractor.extractAndValidatePreset(zipData: tamperedZip)
        ) { error in
            XCTAssertEqual(error as? ArchiveError, .checksumMismatch(filename: "manifest.json"))
        }
    }

    func testUnknownEffectPreservedWithWarning() throws {
        let payload = PresetPayload(effects: [EffectInstance(effectID: "future.magic_fx")])
        let manifest = ArchiveManifest(packageType: .preset, name: "Future FX", payloadFile: "preset.json")
        let zipData = try ZipPackager.packagePreset(manifest: manifest, payload: payload)
        let (decoded, _, report) = try SafeZipExtractor.extractAndValidatePreset(zipData: zipData)
        XCTAssertEqual(decoded.effects.first?.effectID, "future.magic_fx")
        XCTAssertTrue(report.warnings.contains(.unknownEffectPreserved("future.magic_fx")))
    }
}
