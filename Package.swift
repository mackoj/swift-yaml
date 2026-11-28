// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-yaml",
    platforms: [
        // `Span`, `RawSpan`, `UTF8Span` and `InlineArray` ship in the OS 26 standard library.
        // Linux, Windows, Android and WebAssembly have no deployment floor.
        .macOS(.v26),
        .iOS(.v26),
        .tvOS(.v26),
        .watchOS(.v26),
        .visionOS(.v26),
    ],
    products: [
        // YAML 1.2 (RFC 9512): parser, events, nodes, an order-preserving value, emitter and Codable.
        // Pure Swift: no Foundation, no dependencies.
        .library(name: "YAML", targets: ["YAML"])
    ],
    targets: [
        .target(
            name: "YAML",
            swiftSettings: strictSettings,
            linkerSettings: [
                // `pow` comes from libm, which Foundation would otherwise pull in.
                .linkedLibrary("m", .when(platforms: [.linux, .android]))
            ]
        ),
        .testTarget(
            name: "YAMLTests",
            dependencies: ["YAML"],
            exclude: ["Fixtures"],
            swiftSettings: strictSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)

var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
