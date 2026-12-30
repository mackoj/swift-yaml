import Testing

@testable import YAML

/// `YAML.Decoder.decode(_:from:)` over text decodes from a flat tape of the document; decoding the composed node is the
/// reference it must agree with, in values and in errors.
@Suite("Decoding from text without composing nodes")
struct TapeDecodingTests {
    struct Review: Codable, Equatable {
        var stars: Int
        var by: String
        var tags: [String?]?
    }

    struct Book: Codable, Equatable {
        var title: String
        var price: Double
        var pages: Int?
        var available: Bool
        var reviews: [Review]
        var ratings: [String: Int]
        var extra: YAML.Value?
        var raw: YAML.Node?
    }

    static let books = """
        - title: "Sayings of the Century \\u00e9"
          price: 8.95
          available: true
          ratings: {}
          reviews:
          - {stars: 5, by: r1, tags: [a, ~, null, '']}
          - stars: !!int "4"
            by: é
          extra: &x {a: [1, 2.5, true, null], b: !custom tagged}
        - price: 22
          pages: 1216
          title: The Lord of the Rings
          available: false
          reviews: []
          ratings: {a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8, i: 9, j: 10}
          raw: |
            folded
            text
          unknown: [{deep: [1, [2, [3]]]}]
        """

    /// The composed reference: decode the node the document parses to.
    func composed<T: Decodable>(_ type: T.Type, _ text: String, options: YAML.Options = .default) throws -> T {
        let root = try YAML.Document.parse(text, options: options)?.root ?? YAML.Node("", tag: .null)
        return try YAML.Decoder(options: options).decode(type, from: root)
    }

    /// The error each path throws, described.
    func errors<T: Decodable>(_ type: T.Type, _ text: String, options: YAML.Options = .default) -> (String, String) {
        func describe(_ body: () throws -> T) -> String {
            do {
                _ = try body()
                return "no error"
            } catch {
                return String(describing: error)
            }
        }
        return (
            describe { try YAML.Decoder(options: options).decode(type, from: text) },
            describe { try composed(type, text, options: options) }
        )
    }

    @Test func decodesWhatTheComposedNodeDecodes() throws {
        let books = try YAML.Decoder().decode([Book].self, from: Self.books)
        #expect(books == (try composed([Book].self, Self.books)))
        #expect(books[0].reviews[0].tags == ["a", nil, nil, ""])
        #expect(books[0].reviews[1].stars == 4)
        #expect(books[1].ratings.count == 10)
        #expect(books[1].raw?.range != nil)
        #expect(try YAML.Decoder().decode([Book].self, from: Array(Self.books.utf8).span) == books)
    }

    @Test func onlyAliasesMergeKeysAndErrorsAreComposed() {
        func takesTheTape(_ text: String, mergeKeys: Bool = true) -> Bool {
            var options = YAML.Options.default
            options.mergeKeys = mergeKeys
            return DecodingTape(YAML.Parser(text), options: options) != nil
        }
        #expect(takesTheTape(Self.books))
        #expect(takesTheTape("--- &a [1]\n...\n"))
        #expect(!takesTheTape("a: &x 1\nb: *x"))
        #expect(!takesTheTape("<<: {a: 1}"))
        #expect(takesTheTape("<<: {a: 1}", mergeKeys: false))
        #expect(!takesTheTape("key: ["))
        #expect(!takesTheTape("a\n--- b"))
        #expect(!takesTheTape(""))
    }

    @Test func versionsAndSchemasResolveAsComposed() throws {
        let yaml11 = "%YAML 1.1\n---\n[yes, on, 0o17, 017, 1_000]"
        #expect(try YAML.Decoder().decode([String].self, from: yaml11) == (try composed([String].self, yaml11)))
        #expect(try YAML.Decoder().decode([Bool].self, from: "%YAML 1.1\n---\n[yes, off]") == [true, false])
        let json = YAML.Options(schema: .json)
        let (tape, node) = errors([String].self, "[1, yes]", options: json)
        #expect(tape == node)
    }

    @Test(arguments: [YAML.Options.DuplicateKeys.error, .keepFirst, .keepLast])
    func duplicateKeysFollowTheOption(_ policy: YAML.Options.DuplicateKeys) throws {
        var options = YAML.Options.default
        options.duplicateKeys = policy
        let small = "{a: 1, b: 2, a: 3}"
        let large = "{a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8, i: 9, a: 10}"
        for text in [small, large] {
            let (tape, node) = errors([String: Int].self, text, options: options)
            #expect(tape == node, "\(text)")
            guard policy != .error else { continue }
            let decoded = try YAML.Decoder(options: options).decode([String: Int].self, from: text)
            #expect(decoded == (try composed([String: Int].self, text, options: options)))
            #expect(decoded["a"] == (policy == .keepFirst ? 1 : (text == small ? 3 : 10)))
        }
    }

    @Test func aliasesAndMergeKeysAreComposed() throws {
        let text = """
            base: &base {stars: 1, by: anchor}
            list:
            - *base
            - <<: *base
              stars: 2
            """
        struct Document: Decodable, Equatable {
            let list: [Review]
        }
        let decoded = try YAML.Decoder().decode(Document.self, from: text)
        #expect(decoded.list == [Review(stars: 1, by: "anchor"), Review(stars: 2, by: "anchor")])
    }

    @Test func errorsMatchTheComposedNode() throws {
        let cases: [(String, any Decodable.Type)] = [
            ("[{stars: 1, by: a}, {stars: many, by: b}]", [Review].self),
            ("[{stars: 1}]", [Review].self),
            ("{stars: [1], by: a}", Review.self),
            ("stars: 1\nby: [x]", Review.self),
            ("[1, 2]", Review.self),
            ("plain", [Int].self),
            ("[1, 2]", [String: Int].self),
            ("{a: 300}", [String: UInt8].self),
            ("!!str 12", Int.self),
            ("'true'", Bool.self),
            ("[]", Int.self),
        ]
        for (text, type) in cases {
            let (tape, node) = errors(type, text)
            #expect(tape == node, "\(text)")
            #expect(tape != "no error", "\(text)")
        }
        // A sequence too short for a tuple-like type.
        struct Pair: Decodable {
            init(from decoder: any Decoder) throws {
                var container = try decoder.unkeyedContainer()
                _ = try container.decode(Int.self)
                _ = try container.decode(Int.self)
            }
        }
        let (tape, node) = errors(Pair.self, "[1]")
        #expect(tape == node)
    }

    @Test func malformedYAMLThrowsTheParserError() throws {
        for text in ["key: [", "a: 1\n- b", "*undefined", "--- a\n--- b"] {
            let (tape, node) = errors([String: String].self, text)
            #expect(tape.contains("error: "), "\(text)")
            #expect(tape == node || node.contains("error: "), "\(text)")
            #expect(throws: YAML.Error.self) { try YAML.Decoder().decode([String: String].self, from: text) }
        }
    }

    @Test func anEmptyStreamDecodesAsNull() throws {
        #expect(try YAML.Decoder().decode(Int?.self, from: "") == nil)
        #expect(try YAML.Decoder().decode(Int?.self, from: "# only a comment") == nil)
    }

    /// A deep `YAML.Value` inside a model is composed from the tape without recursing per level.
    @Test func deepNodesInsideAModelAreSafeOnASmallStack() throws {
        struct Holder: Decodable { let value: YAML.Value }
        let depth = 500
        let text = "value: " + String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        let decoded = try onSmallStack { try YAML.Decoder().decode(Holder.self, from: text) }
        #expect(decoded.value == (try composed(Holder.self, text)).value)
    }
}
