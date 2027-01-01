import Testing
import YAML

/// What code migrating from Yams reaches for first: bytes, and scalars built in code that decode like parsed ones.
@Suite struct ConsumerConveniencesTests {
    // `Array.span` needs OS 26; the entry points that take a span don't.
    @available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *)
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

    @Test func arraysOfBytesParse() throws {
        // Given bytes in an array, the way in on an OS without `Array.span`
        let bytes = Array("name: web\nreplicas: 3\n".utf8)

        // Then every byte entry point reads the array
        #expect(try YAML.Value(parsing: bytes) == ["name": "web", "replicas": 3])
        #expect(try YAML.Value.parseAll(bytes: bytes) == [["name": "web", "replicas": 3]])
        #expect(try YAML.Document.parse(bytes: bytes)?.root["replicas"]?.scalar == "3")
        #expect(try YAML.Document.parseAll(bytes: bytes).count == 1)
        #expect(try YAML.Decoder().decode([String: String].self, from: bytes) == ["name": "web", "replicas": "3"])
        var parser = YAML.Parser(bytes: bytes)
        #expect(try parser.next()?.kind == .streamStart)
    }

    @Test(arguments: [
        ("%66oo", "foo"), ("%C3%A9", "é"), ("%EF%BF%BD", "\u{FFFD}"), ("%C3", nil), ("%FF", nil), ("%ED%A0%80", nil),
    ])
    func aTagsEscapesMustBeUTF8(_ suffix: String, _ decoded: String?) throws {
        // RFC 3986 escapes in a tag (YAML 1.2.2 §6.9.1): malformed UTF-8 is an error, never a repaired character
        let tag = try? YAML.Document.parse("!\(suffix) x")?.root.tag

        #expect(tag == decoded.map { YAML.Tag(rawValue: "!" + $0) })
    }

    @Test func aUTF8ByteOrderMarkIsSkippedWhateverTheInput() throws {
        // Given a document that starts with a UTF-8 byte order mark
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("é: x\n".utf8)

        // Then it reads past the mark, and offsets don't count it
        let root = try YAML.Document.parse(bytes: bytes)?.root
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
