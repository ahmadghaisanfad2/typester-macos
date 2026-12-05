// swift-tools-version:5.9
import PackageDescription
import Foundation

// Get the package directory to use for absolute path
let packageDir = URL(fileURLWithPath: #file).deletingLastPathComponent().path

// llama.cpp (dictation cleanup) and whisper.cpp (ggml models for the Local
// provider): one static XCFramework built by scripts/build-llama.sh
// (git-ignored, ~3 min to build). When it is missing, Alir builds without it:
// Cleanup reports that it is not part of this build and only WhisperKit models
// can be used. A framework from before whisper.cpp was added still links;
// TYPESTER_WHISPERCPP is only defined when it carries whisper.h. SwiftPM caches
// this manifest, so after building or deleting the XCFramework pass
// `--manifest-cache none` once (build-release.sh always does) or run
// `swift package reset`.
let llamaPath = "Vendor/llama/llama.xcframework"
let hasLlama = FileManager.default.fileExists(atPath: "\(packageDir)/\(llamaPath)")
let llamaTargets: [Target] = hasLlama ? [.binaryTarget(name: "llama", path: llamaPath)] : []
let llamaDependencies: [Target.Dependency] = hasLlama ? ["llama"] : []
let hasWhisperCpp = hasLlama && FileManager.default.fileExists(
    atPath: "\(packageDir)/\(llamaPath)/macos-arm64_x86_64/Headers/whisper.h"
)
let whisperCppSettings: [SwiftSetting] = hasWhisperCpp ? [.define("TYPESTER_WHISPERCPP")] : []

let package = Package(
    name: "typester",
    platforms: [.macOS(.v13)],
    dependencies: [
        // On-device Whisper (CoreML). Pinned: the Local provider's model
        // catalog and loading code are written against this release.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.1.1")
    ],
    targets: llamaTargets + [
        // Objective-C shims for AVFAudio calls that raise NSExceptions
        .target(
            name: "TypesterObjC",
            path: "Sources/TypesterObjC"
        ),
        // Non-UI logic (builds with Command Line Tools; used by tests)
        .target(
            name: "TypesterCore",
            dependencies: [
                "TypesterObjC",
                .product(name: "WhisperKit", package: "WhisperKit")
            ] + llamaDependencies,
            path: "Sources/TypesterLogic",
            swiftSettings: whisperCppSettings
        ),
        // SwiftUI / AppKit UI (requires SwiftUI macro plugins; CI / full Xcode)
        .target(
            name: "TypesterUI",
            dependencies: ["TypesterCore"],
            path: "Sources/TypesterCore"
        ),
        // Executable that imports the UI library
        .executableTarget(
            name: "typester",
            dependencies: ["TypesterUI"],
            path: "Sources",
            exclude: ["TypesterCore", "TypesterLogic", "TypesterObjC", "DictionarySmoke", "Info.plist", "typester.entitlements"],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "\(packageDir)/Sources/Info.plist"])
            ]
        ),
        .testTarget(
            name: "TypesterTests",
            dependencies: ["TypesterCore", "TypesterObjC"],
            path: "Tests",
            swiftSettings: whisperCppSettings
        ),
        // CLI smoke checks for environments without XCTest (Command Line Tools only)
        .executableTarget(
            name: "dictionary-smoke",
            dependencies: ["TypesterCore"],
            path: "Sources/DictionarySmoke"
        )
    ]
)
