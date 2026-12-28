// swift-tools-version: 6.0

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
