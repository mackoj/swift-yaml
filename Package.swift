// swift-tools-version: 6.4
import PackageDescription

// The `Serialization` trait builds `YAMLSerialization`, a YAML format for swift-serialization
// (https://github.com/swiftlang/swift-serialization), the successor to Codable: an experiment, off by default.
// With the trait off, SwiftPM neither fetches nor builds swift-serialization. swift-serialization needs OS 27, and a
// manifest cannot see which traits are on, so `SWIFT_SERIALIZATION=1` both raises the floor to 27 and turns the trait
// on: `SWIFT_SERIALIZATION=1 swift test`.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"

let package = Package(
    name: "swift-yaml",
    platforms: serialization
        ? [.macOS("27"), .iOS("27"), .tvOS("27"), .watchOS("27"), .visionOS("27")]
        : [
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
        .library(name: "YAML", targets: ["YAML"]),
        // YAML for swift-serialization's `CommonEncodable` and `CommonDecodable`. Empty without the trait.
        .library(name: "YAMLSerialization", targets: ["YAMLSerialization"]),
    ],
    traits: [
        .trait(
            name: "Serialization",
            description: "Builds YAMLSerialization against swift-serialization. Needs OS 27: set SWIFT_SERIALIZATION=1."
        ),
        .default(enabledTraits: serialization ? ["Serialization"] : []),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.0.1"))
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
        .target(
            name: "YAMLSerialization",
            dependencies: ["YAML", newCodable],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "YAMLTests",
            dependencies: ["YAML", "YAMLSerialization", newCodable],
            exclude: ["Fixtures"],
            swiftSettings: strictSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)

var newCodable: Target.Dependency {
    .product(name: "NewCodable", package: "swift-serialization", condition: .when(traits: ["Serialization"]))
}

var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
