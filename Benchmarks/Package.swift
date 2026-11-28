// swift-tools-version: 6.4
import PackageDescription

// swift-yaml's benchmarks, on ordo-one/package-benchmark (https://www.swift.org/blog/benchmarks/), side by side with
// Yams. A separate package so the benchmark dependency, Yams and Foundation stay out of the library's dependency
// budget. Run from the repository root: `swift package --package-path Benchmarks benchmark`.
let package = Package(
    name: "Benchmarks",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(name: "swift-yaml", path: ".."),
        .package(url: "https://github.com/ordo-one/package-benchmark.git", from: "1.38.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "YAMLBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "YAML", package: "swift-yaml"),
                .product(name: "Yams", package: "Yams"),
            ],
            path: "Benchmarks/YAMLBenchmarks",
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
