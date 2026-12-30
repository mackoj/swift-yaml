// swift-tools-version: 6.2
import PackageDescription

// Builds swift-yaml as a client would: a separate package depending on it by path, importing only the public API.
// CI builds it on Linux: `swift build --package-path Consumer`.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"
let package = Package(
    name: "Consumer",
    platforms: serialization
        ? [.macOS("27"), .iOS("27"), .tvOS("27"), .watchOS("27"), .visionOS("27")]
        : [.macOS(.v26), .iOS(.v26), .tvOS(.v26), .watchOS(.v26), .visionOS(.v26)],
    dependencies: [
        .package(name: "swift-yaml", path: "..", traits: serialization ? ["Serialization"] : [.defaults])
    ]
        + (serialization
            ? [.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.0"))]
            : []),
    targets: [
        .executableTarget(
            name: "Consumer",
            dependencies: [.product(name: "YAML", package: "swift-yaml")]
                + (serialization
                    ? [
                        .product(name: "YAMLSerialization", package: "swift-yaml"),
                        .product(name: "Serialization", package: "swift-serialization"),
                    ] : []),
            swiftSettings: serialization ? [.define("SERIALIZATION")] : [])
    ]
)
