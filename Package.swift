// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-yaml",
    platforms: [
        // `Span` itself works on these; `Array.span` needs OS 26, so the library doesn't use it.
        // Linux, Windows, Android and WebAssembly have no deployment floor.
        .macOS(.v13),
        .iOS(.v16),
        .tvOS(.v16),
        .watchOS(.v9),
        .visionOS(.v1),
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
