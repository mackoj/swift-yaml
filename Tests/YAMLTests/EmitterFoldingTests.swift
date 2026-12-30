import Testing
import YAML

@Suite("YAML.Emitter folding")
struct EmitterFoldingTests {
    /// Doubled quotes widen a single-quoted scalar past its own length, so a space after them is past the width and
    /// folds, even though the text alone would fit (#37).
    @Test func singleQuotedScalarFoldsAfterDoubledQuotes() throws {
        let text = String(repeating: "'", count: 12) + " x y"
        let yaml = YAML.Emitter(options: .init(width: 20)).emit(.string(text))
        #expect(yaml == "'" + String(repeating: "''", count: 12) + "\n  x y'\n")
        #expect(try YAML.Value(parsing: yaml) == .string(text))
    }
}
