// swift-tools-version: 6.2
import PackageDescription

// Builds swift-yaml as a client would: a separate package depending on it by path, importing only the public API.
// CI builds it on Linux: `swift build --package-path Consumer`.
let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v26), .iOS(.v26), .tvOS(.v26), .watchOS(.v26), .visionOS(.v26)],
    dependencies: [
        .package(name: "swift-yaml", path: "..")
    ],
    targets: [
        .executableTarget(name: "Consumer", dependencies: [.product(name: "YAML", package: "swift-yaml")])
    ]
)
