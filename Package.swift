// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SkyFloe",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SkyFloe", targets: ["SkyFloe"])],
    targets: [
        .executableTarget(name: "SkyFloe"),
        .testTarget(name: "SkyFloeTests", dependencies: ["SkyFloe"])
    ]
)
