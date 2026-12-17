// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ThisFrame",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .tvOS(.v17),
        .visionOS(.v1)
    ],
    products: [
        .library(name: "ThisFrameFeature", targets: ["ThisFrameFeature"]),
        .library(name: "ThisFramePlayback", targets: ["ThisFramePlayback"])
    ],
    dependencies: [],
    targets: [
        .target(name: "ThisFrameCore"),
        .target(name: "ThisFrameNetworking", dependencies: ["ThisFrameCore"]),
        .target(name: "ThisFrameDiscovery", dependencies: ["ThisFrameCore", "ThisFrameNetworking"]),
        .target(
            name: "ThisFrameFeature",
            dependencies: ["ThisFrameCore", "ThisFrameNetworking", "ThisFramePlayback", "ThisFrameDiscovery"]
        ),
        .target(name: "ThisFramePlayback", dependencies: ["ThisFrameCore"]),
        .testTarget(name: "ThisFrameCoreTests", dependencies: ["ThisFrameCore"]),
        .testTarget(name: "ThisFramePlaybackTests", dependencies: ["ThisFramePlayback"]),
        .testTarget(
            name: "ThisFrameNetworkingTests",
            dependencies: ["ThisFrameNetworking"]
        ),
        .testTarget(
            name: "ThisFrameDiscoveryTests",
            dependencies: ["ThisFrameDiscovery", "ThisFrameNetworking", "ThisFrameCore"]
        ),
        .testTarget(
            name: "ThisFrameFeatureTests",
            dependencies: ["ThisFrameFeature", "ThisFrameCore", "ThisFrameNetworking", "ThisFramePlayback"]
        )
    ]
)
