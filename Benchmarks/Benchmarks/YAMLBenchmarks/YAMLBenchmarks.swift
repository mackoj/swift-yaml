import Benchmark
import Foundation
import YAML
import Yams

/// The documents the benchmarks read: every yaml-test-suite input the tests run, and a generated catalogue far larger
/// than a configuration file, to show costs that grow with size.
enum Fixtures {
    /// `in.yaml` of every valid yaml-test-suite case: every corner of the syntax, in small documents.
    static let suite: [String] = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tests/YAMLTests/Fixtures/yaml-test-suite")
        let manager = FileManager.default
        let directories = (try? manager.subpathsOfDirectory(atPath: root.path)) ?? []
        return directories.filter { $0.hasSuffix("in.yaml") }.sorted().compactMap { path in
            let directory = root.appendingPathComponent(path).deletingLastPathComponent()
            guard !manager.fileExists(atPath: directory.appendingPathComponent("error").path) else { return nil }
            return try? String(contentsOf: directory.appendingPathComponent("in.yaml"), encoding: .utf8)
        }
    }()

    /// A catalogue of `books` books in block style, with nested reviews and flow sequences: about 1.3 MB for 5,000.
    static func catalogueText(books: Int = 5_000) -> String {
        let categories = ["reference", "fiction", "poetry", "history"]
        var text = "store:\n  bicycle: {color: red, price: 399.99}\n  book:\n"
        for index in 0..<books {
            text += """
                  - category: \(categories[index % categories.count])
                    author: Author \(index % 97)
                    title: "Title \(index) \\u00e9"
                    isbn: 0-\(index)-21311-3
                    price: \(Double(index % 40) + 0.99)
                    available: \(index % 3 != 0)
                    summary: |
                      A long description of book \(index),
                      over two lines.
                    reviews:
                      - {stars: \(index % 5 + 1), by: r\(index)}
                      - stars: \((index + 2) % 5 + 1)
                        by: s\(index)
                        tags: [a, b, ~]

                """
        }
        return text
    }

    static let largeText = catalogueText()
    static let large: YAML.Value = try! YAML.Value(parsing: largeText)
}

/// A Codable model of one book.
struct Book: Codable {
    struct Review: Codable {
        var stars: Int
        var by: String
        var tags: [String?]?
    }
    var category: String
    var author: String
    var title: String
    var isbn: String
    var price: Double
    var available: Bool
    var summary: String
    var reviews: [Review]
}

struct Catalogue: Codable {
    struct Store: Codable { var book: [Book] }
    var store: Store
}

let benchmarks: @Sendable () -> Void = {
    Benchmark.defaultConfiguration = .init(
        // Memory: allocations and bytes allocated per run, and the process' peak resident memory.
        metrics: [.wallClock, .cpuTotal, .mallocCountTotal, .mallocBytesCount, .peakMemoryResident],
        timeUnits: .microseconds,
        units: [.mallocCountTotal: .count],
        maxDuration: .seconds(2),
        maxIterations: 1_000
    )

    // MARK: Parsing

    Benchmark("Parse events, large") { _ in
        var parser = YAML.Parser(Fixtures.largeText)
        while let event = try parser.next() { blackHole(event) }
    }
    Benchmark("Parse YAML, large") { _ in
        blackHole(try YAML.Value(parsing: Fixtures.largeText))
    }
    Benchmark("Yams: load, large") { _ in
        blackHole(try Yams.load(yaml: Fixtures.largeText))
    }
    Benchmark("Compose nodes, large") { _ in
        blackHole(try YAML.Document.parse(Fixtures.largeText))
    }
    Benchmark("Yams: compose, large") { _ in
        blackHole(try Yams.compose(yaml: Fixtures.largeText))
    }
    Benchmark("Parse YAML, test suite") { _ in
        // Some valid suite inputs repeat a key, which `YAML.Value` rejects by default (RFC 9512 §3.2).
        let options = YAML.Options(duplicateKeys: .keepLast)
        for text in Fixtures.suite { blackHole(try YAML.Value.parseAll(text, options: options)) }
    }
    Benchmark("Yams: load, test suite") { _ in
        // Yams rejects some valid suite inputs; those are skipped, not counted as failures.
        for text in Fixtures.suite { blackHole(try? Array(Yams.load_all(yaml: text))) }
    }

    // MARK: Emitting

    Benchmark("Emit YAML, large") { _ in
        blackHole(YAML.Emitter().emit(Fixtures.large))
    }
    // A composed node, as `Yams: serialize` writes: no value to represent first.
    let node = try! YAML.Document.parse(Fixtures.largeText)!.root
    Benchmark("Emit nodes, large") { _ in
        blackHole(try YAML.Emitter().emit(node))
    }
    let yamsNode = try! Yams.compose(yaml: Fixtures.largeText)!
    Benchmark("Yams: serialize, large") { _ in
        blackHole(try Yams.serialize(node: yamsNode))
    }

    // MARK: Mappings from another module

    // What a consumer does with mappings: its calls to `YAML.Value.Mapping` run in this module, where they inline only
    // if `YAML.Value.Mapping` is `@inlinable`.
    let bookMappings: [YAML.Value.Mapping] =
        Fixtures.large["store"]?["book"]?.sequenceValue?.compactMap(\.mappingValue) ?? []
    Benchmark("Read mapping entries from another module, large") { _ in
        var total = 0.0
        for book in bookMappings {
            total += book["price"]?.doubleValue ?? 0
            if book.contains(key: "isbn") { total += 1 }
            for (key, value) in book where key == "available" { total += value.boolValue == true ? 1 : 0 }
        }
        blackHole(total)
    }
    Benchmark("Build mappings from another module, large") { _ in
        var mappings: [YAML.Value.Mapping] = []
        mappings.reserveCapacity(bookMappings.count)
        for book in bookMappings {
            var mapping = YAML.Value.Mapping()
            for (key, value) in book { mapping[key] = value }
            mapping["seen"] = true
            mappings.append(mapping)
        }
        blackHole(mappings)
    }

    // MARK: Codable

    Benchmark("Decode catalogue, large") { _ in
        blackHole(try YAML.Decoder().decode(Catalogue.self, from: Fixtures.largeText))
    }
    Benchmark("Yams: decode catalogue, large") { _ in
        blackHole(try Yams.YAMLDecoder().decode(Catalogue.self, from: Fixtures.largeText))
    }
    let catalogue = try! YAML.Decoder().decode(Catalogue.self, from: Fixtures.largeText)
    Benchmark("Encode catalogue, large") { _ in
        blackHole(try YAML.Encoder().encode(catalogue))
    }
    // The encoder alone, without the emitter.
    Benchmark("Encode catalogue to nodes, large") { _ in
        blackHole(try YAML.Encoder().encodeNode(catalogue))
    }
    Benchmark("Yams: encode catalogue, large") { _ in
        blackHole(try Yams.YAMLEncoder().encode(catalogue))
    }
    let nodes = try! YAML.Document.parse(Fixtures.largeText)!.root
    Benchmark("Decode catalogue from nodes, large") { _ in
        blackHole(try YAML.Decoder().decode(Catalogue.self, from: nodes))
    }
    #if SERIALIZATION
    serializationBenchmarks(nodes: nodes)
    #endif
}
