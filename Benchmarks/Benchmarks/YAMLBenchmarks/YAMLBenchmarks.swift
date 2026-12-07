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
    static let large: YAMLValue = try! YAMLValue(parsing: largeText)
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
        metrics: [.wallClock, .cpuTotal, .mallocCountTotal, .peakMemoryResident],
        timeUnits: .microseconds,
        units: [.mallocCountTotal: .count],
        maxDuration: .seconds(2),
        maxIterations: 1_000
    )

    // MARK: Parsing

    Benchmark("Parse events, large") { _ in
        var parser = YAMLParser(Fixtures.largeText)
        while let event = try parser.next() { blackHole(event) }
    }
    Benchmark("Parse YAML, large") { _ in
        blackHole(try YAMLValue(parsing: Fixtures.largeText))
    }
    Benchmark("Yams: load, large") { _ in
        blackHole(try Yams.load(yaml: Fixtures.largeText))
    }
    Benchmark("Compose nodes, large") { _ in
        blackHole(try YAMLDocument.parse(Fixtures.largeText))
    }
    Benchmark("Yams: compose, large") { _ in
        blackHole(try Yams.compose(yaml: Fixtures.largeText))
    }
    Benchmark("Parse YAML, test suite") { _ in
        for text in Fixtures.suite { blackHole(try YAMLValue.parseAll(text)) }
    }
    Benchmark("Yams: load, test suite") { _ in
        // Yams rejects some valid suite inputs; those are skipped, not counted as failures.
        for text in Fixtures.suite { blackHole(try? Array(Yams.load_all(yaml: text))) }
    }

    // MARK: Emitting

    Benchmark("Emit YAML, large") { _ in
        blackHole(YAMLEmitter().emit(Fixtures.large))
    }
    let yamsNode = try! Yams.compose(yaml: Fixtures.largeText)!
    Benchmark("Yams: serialize, large") { _ in
        blackHole(try Yams.serialize(node: yamsNode))
    }

    // MARK: OrderedDictionary from another module

    // What a consumer does with mappings: its calls to the generic `OrderedDictionary` run in this module, where they
    // are specialized only if `OrderedDictionary` is `@inlinable`.
    let bookMappings: [OrderedDictionary<YAMLValue, YAMLValue>] =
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
        var mappings: [OrderedDictionary<YAMLValue, YAMLValue>] = []
        mappings.reserveCapacity(bookMappings.count)
        for book in bookMappings {
            var mapping = OrderedDictionary<YAMLValue, YAMLValue>()
            for (key, value) in book { mapping[key] = value }
            mapping["seen"] = true
            mappings.append(mapping)
        }
        blackHole(mappings)
    }
    // One mapping far past the linear-search limit, where lookups hash: 10,000 string keys.
    let wideKeys = (0..<10_000).map { YAMLValue.string("key\($0)") }
    Benchmark("Build a 10,000-key mapping") { _ in
        var mapping = OrderedDictionary<YAMLValue, YAMLValue>()
        for (index, key) in wideKeys.enumerated() { mapping[key] = .int(index) }
        blackHole(mapping)
    }
    let wideMapping = OrderedDictionary(wideKeys.enumerated().map { ($0.element, YAMLValue.int($0.offset)) })
    Benchmark("Look up every key of a 10,000-key mapping") { _ in
        var total = 0
        for key in wideKeys { total += wideMapping[key]?.intValue ?? 0 }
        blackHole(total)
    }

    // MARK: Codable

    Benchmark("Decode catalogue, large") { _ in
        blackHole(try YAML.YAMLDecoder().decode(Catalogue.self, from: Fixtures.largeText))
    }
    Benchmark("Yams: decode catalogue, large") { _ in
        blackHole(try Yams.YAMLDecoder().decode(Catalogue.self, from: Fixtures.largeText))
    }
    let catalogue = try! YAML.YAMLDecoder().decode(Catalogue.self, from: Fixtures.largeText)
    Benchmark("Encode catalogue, large") { _ in
        blackHole(try YAML.YAMLEncoder().encode(catalogue))
    }
    // The encoder alone, without the emitter.
    Benchmark("Encode catalogue to nodes, large") { _ in
        blackHole(try YAML.YAMLEncoder().encodeNode(catalogue))
    }
    Benchmark("Yams: encode catalogue, large") { _ in
        blackHole(try Yams.YAMLEncoder().encode(catalogue))
    }
}
