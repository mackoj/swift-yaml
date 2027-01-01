// swift-tools-version: 6.2
import PackageDescription

// Builds swift-yaml as a client would: a separate package depending on it by path, importing only the public API.
// CI builds it on Linux: `swift build --package-path Consumer`.
let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v13), .iOS(.v16), .tvOS(.v16), .watchOS(.v9), .visionOS(.v1)],
    dependencies: [
        .package(name: "swift-yaml", path: "..")
    ],
    targets: [
        .executableTarget(name: "Consumer", dependencies: [.product(name: "YAML", package: "swift-yaml")])
    ]
)
