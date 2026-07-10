// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "cutter",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.7.1")
    ],
    targets: [
        .target(name: "CutterCore"),
        .executableTarget(
            name: "cutter",
            dependencies: [
                "CutterCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "CutterApp",
            dependencies: ["CutterCore"],
            linkerSettings: [
                // SwiftPM autolink misses these; VideoPlayer's AVPlayerView
                // superclass then fails runtime demangling and aborts (§B.3)
                .linkedFramework("AVKit"),
                .linkedFramework("AVFoundation"),
            ]
        ),
        .testTarget(
            name: "CutterCoreTests",
            dependencies: ["CutterCore"]
        ),
    ]
)
