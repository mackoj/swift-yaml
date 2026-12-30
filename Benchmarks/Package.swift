// swift-tools-version: 6.2
import PackageDescription

// swift-yaml's benchmarks, on ordo-one/package-benchmark (https://www.swift.org/blog/benchmarks/), side by side with
// Yams. A separate package so the benchmark dependency, Yams and Foundation stay out of the library's dependency
// budget. Run from the repository root: `swift package --package-path Benchmarks benchmark`.
//
// `SWIFT_SERIALIZATION=1` adds the swift-serialization benchmarks (`Common: …`), with swift-yaml's `Serialization`
// trait on: `SWIFT_SERIALIZATION=1 swift package --package-path Benchmarks benchmark`.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"

let package = Package(
    name: "Benchmarks",
    platforms: [serialization ? .macOS("27") : .macOS(.v26)],
    dependencies: [
        .package(name: "swift-yaml", path: "..", traits: serialization ? ["Serialization"] : [.defaults]),
        .package(url: "https://github.com/ordo-one/package-benchmark.git", from: "1.38.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
    ]
        + (serialization
            ? [.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.0"))]
            : []),
    targets: [
        .executableTarget(
            name: "YAMLBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "YAML", package: "swift-yaml"),
                .product(name: "Yams", package: "Yams"),
            ]
                + (serialization
                    ? [
                        .product(name: "YAMLSerialization", package: "swift-yaml"),
                        .product(name: "Serialization", package: "swift-serialization"),
                    ]
                    : []),
            path: "Benchmarks/YAMLBenchmarks",
            // Not `canImport`: a module left in `.build` by an earlier run would satisfy it.
            swiftSettings: serialization ? [.define("SERIALIZATION")] : [],
            plugins: [
                .plugin(name: "BenchmarkPlugin", package: "package-benchmark")
            ]
        ),
        // Reads two `benchmark --format markdown` outputs and prints each benchmark's p50 before and after.
        .executableTarget(name: "p50", path: "Tools/P50"),
        // Reads an exported Time Profiler table and prints the hottest functions (scripts/profile.sh).
        .executableTarget(name: "hotspots", path: "Tools/Hotspots"),
    ]
)
