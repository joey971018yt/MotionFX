// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "MotionFXCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v15)
    ],
    products: [
        .library(name: "CurveMath", targets: ["CurveMath"]),
        .library(name: "EditorCore", targets: ["EditorCore"]),
        .library(name: "EffectRegistry", targets: ["EffectRegistry"]),
        .library(name: "PresetArchive", targets: ["PresetArchive"])
    ],
    targets: [
        .target(
            name: "MotionFXRender", dependencies: ["CurveMath", "EditorCore", "EffectRegistry", "PresetArchive"],
            path: "App/MotionFX",
            exclude: ["EditorUI", "Resources", "App/EditorStore.swift", "App/MotionFXApp.swift",
                      "MediaIO/MovieImport.swift", "MediaIO/ProjectStorage.swift", "MediaIO/AudioWaveformAnalyzer.swift",
                      "RenderEngineMetal/Shaders"]
        ),
        .testTarget(name: "MaskRasterTests", dependencies: ["CurveMath", "MotionFXRender", "EditorCore", "PresetArchive"],
                    path: "Tests/MaskRasterTests", resources: [.copy("Fixtures")]),
        // Exercise the app's actual picker staging and AVFoundation export on macOS CI.
        .target(
            name: "MediaImport",
            dependencies: ["CurveMath", "EditorCore", "EffectRegistry", "PresetArchive"],
            path: "App/MotionFX/MediaIO",
            exclude: ["AudioWaveformAnalyzer.swift", "MediaDecodeActor.swift", "VideoExporter.swift", "VideoAcceleration.swift"]
        ),
        .testTarget(
            name: "MediaImportTests",
            dependencies: ["MediaImport", "EditorCore"],
            path: "Tests/MediaImportTests",
            resources: [.copy("Fixtures")]
        ),

        .target(
            name: "CurveMath",
            path: "Packages/CurveMath/Sources/CurveMath"
        ),
        .testTarget(
            name: "CurveMathTests",
            dependencies: ["CurveMath"],
            path: "Packages/CurveMath/Tests/CurveMathTests"
        ),

        .target(
            name: "EditorCore",
            dependencies: ["CurveMath"],
            path: "Packages/EditorCore/Sources/EditorCore"
        ),
        .testTarget(
            name: "EditorCoreTests",
            dependencies: ["EditorCore", "CurveMath"],
            path: "Packages/EditorCore/Tests/EditorCoreTests"
        ),

        .target(
            name: "EffectRegistry",
            dependencies: ["EditorCore"],
            path: "Packages/EffectRegistry/Sources/EffectRegistry"
        ),
        .testTarget(
            name: "EffectRegistryTests",
            dependencies: ["EffectRegistry", "EditorCore"],
            path: "Packages/EffectRegistry/Tests/EffectRegistryTests"
        ),

        .target(
            name: "PresetArchive",
            dependencies: ["EditorCore", "EffectRegistry"],
            path: "Packages/PresetArchive/Sources/PresetArchive"
        ),
        .testTarget(
            name: "PresetArchiveTests",
            dependencies: ["PresetArchive", "EditorCore", "EffectRegistry"],
            path: "Packages/PresetArchive/Tests/PresetArchiveTests"
        )
    ]
)
