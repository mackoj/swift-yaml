#if SERIALIZATION
import Benchmark
import NewCodable
import YAML
import YAMLSerialization

/// `Book` for swift-serialization: the same fields, conformances from `@CommonCodable` instead of Codable.
@CommonCodable
struct CommonBook {
    @CommonCodable
    struct Review {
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

@CommonCodable
struct CommonCatalogue {
    @CommonCodable
    struct Store { var book: [CommonBook] }
    var store: Store
}

/// The Codable benchmarks of the catalogue again, through `CommonYAMLDecoder` and `CommonYAMLEncoder`. The
/// `from nodes` and `to nodes` pairs leave parsing and emitting out, to compare the bridges alone.
func serializationBenchmarks(nodes: YAMLNode) {
    Benchmark("Common: decode catalogue, large") { _ in
        blackHole(try CommonYAMLDecoder().decode(CommonCatalogue.self, from: Fixtures.largeText))
    }
    Benchmark("Common: decode catalogue from nodes, large") { _ in
        blackHole(try CommonYAMLDecoder().decode(CommonCatalogue.self, from: nodes))
    }
    let catalogue = try! CommonYAMLDecoder().decode(CommonCatalogue.self, from: nodes)
    Benchmark("Common: encode catalogue, large") { _ in
        blackHole(try CommonYAMLEncoder().encode(catalogue))
    }
    Benchmark("Common: encode catalogue to nodes, large") { _ in
        blackHole(try CommonYAMLEncoder().encodeNode(catalogue))
    }
}
#endif
