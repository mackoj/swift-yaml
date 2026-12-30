import Testing
import YAML

/// `YAML.Node.aliasRange` (#7): a node composed from an alias tells where its `*name` was written, while ``range``
/// stays the anchored node's, so tools that map nodes back to text can find both.
@Suite struct AliasRangeTests {
    private func position(_ location: YAML.SourceLocation?) -> [Int]? {
        location.map { [$0.offset, $0.line, $0.column] }
    }

    @Test func anAliasRecordsWhereItWasWritten() throws {
        let root = try #require(try YAML.Document.parse("a: &x {k: v}\nb: *x\n")?.root)
        let alias = try #require(root["b"])

        #expect(position(alias.aliasRange?.start) == [16, 2, 4])
        #expect(position(alias.aliasRange?.end) == [18, 2, 6])
        #expect(alias.range == root["a"]?.range)
    }

    @Test func theAnchoredNodeAndNodesBuiltInCodeHaveNoAliasRange() throws {
        let root = try #require(try YAML.Document.parse("a: &x 1\nb: *x\n")?.root)

        #expect(root["a"]?.aliasRange == nil)
        #expect(root.aliasRange == nil)
        #expect(YAML.Node("1").aliasRange == nil)
    }

    @Test func anAliasStillEqualsItsAnchoredNode() throws {
        // Equality considers only content and tag, so where a node was written, alias or not, does not change it.
        let root = try #require(try YAML.Document.parse("a: &x [1, 2]\nb: *x\n")?.root)

        #expect(root["a"] == root["b"])
        #expect(root["a"]?.hashValue == root["b"]?.hashValue)
    }

    @Test func anAliasedKeyRecordsItsRange() throws {
        let root = try #require(try YAML.Document.parse("- &k a: 1\n  *k : 2\n")?.root)
        let pairs = try #require(root[0]?.mapping)

        #expect(pairs[0].key.aliasRange == nil)
        #expect(position(pairs[1].key.aliasRange?.start) == [12, 2, 3])
    }
}
