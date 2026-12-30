import Testing
import YAML

/// ``YAML.Options/lenientFlowIndentation``: flow lines no more indented than their block parent, as libyaml reads them.
@Suite struct LenientFlowIndentationTests {
    let lenient = YAML.Options(lenientFlowIndentation: true)

    @Test func aClosingBracketAtTheKeysIndentationIsAnErrorByDefault() {
        // Given a closing bracket under its key (YAML 1.2 §7.1, yaml-test-suite 9C9N)
        let yaml = "matrix: [\n  [1, 2],\n  {k: v}\n]\n"

        // Then the default, strict reading refuses it
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: yaml) }
    }

    @Test func aClosingBracketAtTheKeysIndentationReadsWhenLenient() throws {
        let yaml = "matrix: [\n  [1, 2],\n  {k: v}\n]\nnext: 1\n"
        #expect(try YAML.Value(parsing: yaml, options: lenient) == ["matrix": [[1, 2], ["k": "v"]], "next": 1])
    }

    @Test func nestedClosingBracesReadWhenLenient() throws {
        // Given the style JSON-minded authors write inside a block mapping
        let yaml = """
            steps:
              - payload: {
                  name: x,
                  tags: [a,
                b]
              }
            """
        let value = try YAML.Value(parsing: yaml, options: lenient)
        #expect(value["steps"]?[0]?["payload"] == ["name": "x", "tags": ["a", "b"]])
    }

    @Test func aMultilinePlainScalarInAFlowCollectionReadsWhenLenient() throws {
        // Given 9C9N itself: flow entries and a folded plain scalar at column 0
        let yaml = "---\nflow: [a,\nb,\nc d\ne]\n"
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: yaml) }
        #expect(try YAML.Value(parsing: yaml, options: lenient) == ["flow": ["a", "b", "c d e"]])
    }

    @Test func theOptionReachesNodesAndDecoding() throws {
        let yaml = "a: [\n1]\n"
        #expect(try YAML.Document.parse(yaml, options: lenient)?.root["a"]?[0]?.scalar == "1")
        #expect(try YAML.Decoder(options: lenient).decode([String: [Int]].self, from: yaml) == ["a": [1]])
    }
}
