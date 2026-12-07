import Testing
import YAML

/// `YAML.Options.checkDuplicateKeysWhileComposing` (#8): the node tree rejects a mapping key equal to an earlier one,
/// as Yams' `compose` did, instead of leaving the check to `YAML.Value` and `YAML.Decoder`.
@Suite struct ComposeDuplicateKeysTests {
    private let checking = YAML.Options(checkDuplicateKeysWhileComposing: true)

    @Test func nodesKeepDuplicateKeysByDefault() throws {
        let root = try #require(try YAML.Document.parse("a: 1\na: 2\n")?.root)

        #expect(root.mapping?.count == 2)
    }

    @Test func aDuplicateKeyIsReportedAtTheSecondKey() throws {
        let error = try #require(throws: YAML.Error.self) {
            try YAML.Document.parse("a: 1\nb: 2\na: 3\n", options: checking)
        }

        #expect(error.kind == .composer)
        #expect(error.message == "found duplicate key 'a'")
        #expect(error.location?.line == 3)
        #expect(error.location?.column == 1)
    }

    @Test(arguments: ["outer:\n  a: 1\n  a: 2\n", "{a: 1, a: 2}", "- &k a: 1\n  *k : 2\n"])
    func theseInputsAreValidWithoutTheCheck(_ yaml: String) throws {
        #expect(try YAML.Document.parse(yaml) != nil)
    }

    @Test func nestedFlowAndAliasedKeysAreChecked() {
        #expect(throws: YAML.Error.self) { try YAML.Document.parse("outer:\n  a: 1\n  a: 2\n", options: checking) }
        #expect(throws: YAML.Error.self) { try YAML.Document.parse("{a: 1, a: 2}", options: checking) }
        #expect(throws: YAML.Error.self) { try YAML.Document.parse("- &k a: 1\n  *k : 2\n", options: checking) }
        #expect(throws: YAML.Error.self) { try YAML.Document.parseAll("x: 1\n---\na: 1\na: 2\n", options: checking) }
    }

    @Test func keysOfDifferentTagsAreDistinct() throws {
        // `1` is an integer and `"1"` a string, so they are different keys (YAML 1.2 §3.2.1.1 compares nodes).
        let root = try #require(try YAML.Document.parse("1: a\n\"1\": b\n", options: checking)?.root)

        #expect(root.mapping?.count == 2)
    }

    @Test func everyEntryPointChecks() {
        struct Config: Decodable { var a: Int }
        let yaml = "a: 1\na: 2\n"
        var options = checking
        options.duplicateKeys = .keepLast

        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: yaml, options: options) }
        #expect(throws: (any Error).self) { try YAML.Decoder(options: options).decode(Config.self, from: yaml) }
    }
}
