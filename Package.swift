// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BeatEtch", platforms: [.macOS(.v14)],
    products: [.executable(name: "BeatEtch", targets: ["StudioApp"])],
    targets: [
        .target(name: "StudioCore"),
        .executableTarget(name: "StudioApp", dependencies: ["StudioCore"]),
        .testTarget(name: "StudioCoreTests", dependencies: ["StudioCore"]),
        .testTarget(name: "StudioAppTests", dependencies: ["StudioApp", "StudioCore"])
    ]
)
