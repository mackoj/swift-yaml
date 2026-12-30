import Testing
import YAML

/// What code migrating from Yams reaches for first: bytes, and scalars built in code that decode like parsed ones.
@Suite struct ConsumerConveniencesTests {
    @Test func borrowedBytesParse() throws {
        // Given bytes held as a span, as `data.span` or a memory-mapped file gives them
        let bytes = Array("name: web\nreplicas: 3\n".utf8)

        // Then every byte entry point reads the span
        #expect(try YAML.Value(parsing: bytes.span) == ["name": "web", "replicas": 3])
        #expect(try YAML.Value.parseAll(bytes: bytes.span) == [["name": "web", "replicas": 3]])
        #expect(try YAML.Document.parse(bytes: bytes.span)?.root["replicas"]?.scalar == "3")
        #expect(try YAML.Document.parseAll(bytes: bytes.span).count == 1)
        #expect(try YAML.Decoder().decode([String: String].self, from: bytes.span) == ["name": "web", "replicas": "3"])
    }

    @Test func aUTF8ByteOrderMarkIsSkippedWhateverTheInput() throws {
        // Given a document that starts with a UTF-8 byte order mark
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("é: x\n".utf8)

        // Then it reads past the mark, and offsets don't count it
        let root = try YAML.Document.parse(bytes: bytes.span)?.root
        #expect(root?["é"]?.scalar == "x")
        #expect(root?["é"]?.range?.start.offset == 4)
    }

    @Test func aPlainScalarBuiltInCodeIsTypedByTheSchema() throws {
        #expect(YAML.Node(plain: "12").tag == .int)
        #expect(YAML.Node(plain: "true").tag == .bool)
        #expect(YAML.Node(plain: "~").tag == .null)
        #expect(YAML.Node(plain: "web").tag == .str)
        #expect(YAML.Node(plain: "yes", schema: .yaml11).tag == .bool)

        // A plain `12` decodes as a number, as it would have been read; `YAML.Node("12")` is a string on purpose.
        #expect(try YAML.Decoder().decode(Int.self, from: YAML.Node(plain: "12")) == 12)
        #expect(throws: DecodingError.self) { try YAML.Decoder().decode(Int.self, from: YAML.Node("12")) }
    }
}
