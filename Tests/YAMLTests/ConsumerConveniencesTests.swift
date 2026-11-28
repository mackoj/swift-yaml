import Testing
import YAML

/// What code migrating from Yams reaches for first: bytes of any collection type, mapping entries looked up by key,
/// and scalars built in code that decode like parsed ones.
@Suite struct ConsumerConveniencesTests {
    @Test func bytesOfAnyCollectionParse() throws {
        // Given the UTF-8 bytes of a document, as a slice (Foundation's `Data` is the common case)
        let bytes = Array("name: web\nreplicas: 3\n".utf8)[...]

        // Then every byte entry point reads them
        #expect(try YAMLValue(parsing: bytes) == ["name": "web", "replicas": 3])
        #expect(try YAMLValue.parseAll(bytes: bytes) == [["name": "web", "replicas": 3]])
        #expect(try YAMLDocument.parse(bytes: bytes)?.root["replicas"]?.scalar == "3")
        #expect(try YAMLDocument.parseAll(bytes: bytes).count == 1)
        #expect(try YAMLDecoder().decode([String: String].self, from: bytes) == ["name": "web", "replicas": "3"])
    }

    @Test func borrowedBytesParse() throws {
        // Given bytes held as a span, as `data.span` or a memory-mapped file gives them
        let bytes = Array("name: web\nreplicas: 3\n".utf8)

        // Then every byte entry point reads the span
        #expect(try YAMLValue(parsing: bytes.span) == ["name": "web", "replicas": 3])
        #expect(try YAMLValue.parseAll(bytes: bytes.span) == [["name": "web", "replicas": 3]])
        #expect(try YAMLDocument.parse(bytes: bytes.span)?.root["replicas"]?.scalar == "3")
        #expect(try YAMLDocument.parseAll(bytes: bytes.span).count == 1)
        #expect(try YAMLDecoder().decode([String: String].self, from: bytes.span) == ["name": "web", "replicas": "3"])
    }

    @Test func aUTF8ByteOrderMarkIsSkippedWhateverTheInput() throws {
        // Given a document that starts with a UTF-8 byte order mark
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("é: x\n".utf8)

        // Then it reads the same from an array, a slice and a span, and offsets don't count the mark
        for root in [
            try YAMLDocument.parse(bytes: bytes)?.root,
            try YAMLDocument.parse(bytes: bytes[...])?.root,
            try YAMLDocument.parse(bytes: bytes.span)?.root,
        ] {
            #expect(root?["é"]?.scalar == "x")
            #expect(root?["é"]?.range?.start.offset == 4)
        }
    }

    @Test func mappingEntriesAreFoundByKey() throws {
        let root = try #require(try YAMLDocument.parse("a: 1\nb: {c: 2}\n")?.root)
        let entries = try #require(root.mapping)

        #expect(entries["a"]?.scalar == "1")
        #expect(entries["b"]?.mapping?["c"]?.scalar == "2")
        #expect(entries["missing"] == nil)
    }

    @Test func aPlainScalarBuiltInCodeIsTypedByTheSchema() throws {
        #expect(YAMLNode(plain: "12").tag == .int)
        #expect(YAMLNode(plain: "true").tag == .bool)
        #expect(YAMLNode(plain: "~").tag == .null)
        #expect(YAMLNode(plain: "web").tag == .str)
        #expect(YAMLNode(plain: "yes", schema: .yaml11).tag == .bool)

        // A plain `12` decodes as a number, as it would have been read; `YAMLNode("12")` is a string on purpose.
        #expect(try YAMLDecoder().decode(Int.self, from: YAMLNode(plain: "12")) == 12)
        #expect(throws: DecodingError.self) { try YAMLDecoder().decode(Int.self, from: YAMLNode("12")) }
    }
}
