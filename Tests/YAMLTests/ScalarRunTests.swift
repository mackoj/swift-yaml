import Testing
import YAML

/// The scanner copies scalars in runs of bytes: their text and the locations after them stay those of the characters.
@Suite struct ScalarRunTests {
    private func scalars(_ yaml: String) throws -> [(text: String, range: [Int])] {
        var parser = YAML.Parser(yaml)
        var result: [(text: String, range: [Int])] = []
        while let event = try parser.next() {
            guard case .scalar(let text, _, _, _) = event.kind else { continue }
            let (start, end) = (event.range.start, event.range.end)
            result.append((text, [start.offset, start.line, start.column, end.offset, end.line, end.column]))
        }
        return result
    }

    @Test(arguments: [
        ("é 日本 😀: b", "é 日本 😀", [0, 1, 1, 14, 1, 7]),
        ("\"é 日本 😀\": b", "é 日本 😀", [0, 1, 1, 16, 1, 9]),
        ("'é 日本 😀': b", "é 日本 😀", [0, 1, 1, 16, 1, 9]),
    ])
    func columnsCountCharactersNotBytes(_ yaml: String, _ text: String, _ range: [Int]) throws {
        let found = try scalars(yaml)

        #expect(found.map(\.text) == [text, "b"])
        #expect(found.first?.range == range)
    }

    @Test(arguments: [
        ("a  b \n  c\td\n\n e  # comment", "a  b c\td\ne"),
        ("\"a  b \n  c\\\n  d\n\n e \\u00e9\"", "a  b cd\ne é"),
        ("'a  b \n  it''s\n\n e '", "a  b it's\ne "),
        ("|\n é  b \n  c\n", "é  b \n c\n"),
    ])
    func foldedLinesKeepTheirInnerBlanks(_ yaml: String, _ text: String) throws {
        #expect(try scalars(yaml).map(\.text) == [text])
    }

    @Test func aPlainScalarStopsAtIndicators() throws {
        #expect(try scalars("{a:b c: d:e, f#g: http://h}").map(\.text) == ["a:b c", "d:e", "f#g", "http://h"])
    }
}
