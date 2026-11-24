// swift-tools-version: 6.0

import PackageDescription
import Foundation

// Regression suites stay local; public checkouts build without their directories.
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let localTestTargets: [Target] = ["SRECApp", "RecorderCore"].compactMap { module in
    let name = "\(module)Tests"
    let path = "Tests/\(name)"
    guard FileManager.default.fileExists(atPath: packageRoot.appendingPathComponent(path).path) else {
        return nil
    }
    return .testTarget(name: name, dependencies: [.byName(name: module)], path: path)
}

let package = Package(
    name: "SREC",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RecorderCore", targets: ["RecorderCore"]),
        .executable(name: "SREC", targets: ["SRECApp"]),
        .executable(name: "srec-mcp", targets: ["SRECMCP"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            exact: "2.9.4"
        ),
        .package(
            url: "https://github.com/vcamapp/mediapipe.git",
            exact: "0.0.16"
        ),
    ],
    targets: [
        .testTarget(
            name: "SRECWorkflowTests",
            dependencies: ["SRECApp", "RecorderCore"],
            path: "Verification/WorkflowTests"
        ),
        .target(
            name: "RecorderCore",
            path: "Sources/RecorderCore"
        ),
        .executableTarget(
            name: "SRECApp",
            dependencies: [
                "RecorderCore",
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "MediaPipeTasksVision", package: "mediapipe"),
                .product(name: "MediaPipeTasksVisionFaceLandmarker", package: "mediapipe"),
            ],
            path: "Sources/DogSCApp",
            resources: [.embedInCode("Brand/SRECMark.svg"), .embedInCode("Brand/SOPCComparison.html"),
                        .embedInCode("Brand/Tutorial/Keycap.html"), .embedInCode("Brand/Tutorial/StepLabel.html"),
                        .embedInCode("Brand/Tutorial/SpeakerName.html"),
                        .embedInCode("Brand/ChapterScene.html"), .embedInCode("Brand/BrandSummaryScene.html"), .embedInCode("Brand/SceneMark.png")],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker",
                    "-rpath",
                    "-Xlinker",
                    "@executable_path/../Frameworks",
                ]),
            ]
        ),
        .executableTarget(
            name: "SRECMCP",
            path: "Sources/DogSCMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ] + localTestTargets,
    swiftLanguageModes: [.v6]
)
