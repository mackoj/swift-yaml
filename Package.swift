// swift-tools-version: 6.2
import PackageDescription

// The `Collections` trait stores `OrderedDictionary` in swift-collections' `OrderedDictionary`
// (https://github.com/apple/swift-collections) instead of the library's own arrays: an experiment to compare the two,
// off by default. With the trait off, SwiftPM neither fetches nor builds swift-collections. `SWIFT_COLLECTIONS=1` turns
// the trait on for this package and the ones that build it from its path (Benchmarks, Consumer):
// `SWIFT_COLLECTIONS=1 swift test`.
let collections = Context.environment["SWIFT_COLLECTIONS"] == "1"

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
    traits: [
        .trait(
            name: "Collections",
            description: "Stores OrderedDictionary in swift-collections' OrderedDictionary. Set SWIFT_COLLECTIONS=1."
        ),
        .default(enabledTraits: collections ? ["Collections"] : []),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.1.0")
    ],
    targets: [
        .target(
            name: "YAML",
            dependencies: [
                .product(
                    name: "OrderedCollections", package: "swift-collections",
                    condition: .when(traits: ["Collections"]))
            ],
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
