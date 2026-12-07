import Testing
import YAML

/// What code migrating from Yams reaches for first: bytes, and scalars built in code that decode like parsed ones.
@Suite struct ConsumerConveniencesTests {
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

        // Then it reads past the mark, and offsets don't count it
        let root = try YAMLDocument.parse(bytes: bytes.span)?.root
        #expect(root?["é"]?.scalar == "x")
        #expect(root?["é"]?.range?.start.offset == 4)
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
