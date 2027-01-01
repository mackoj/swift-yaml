import Testing
import YAML

@Suite("YAML.Value")
struct YAMLValueTests {
    @Test func coreSchemaResolvesPlainScalars() throws {
        let value = try YAML.Value(
            parsing: """
                - ~
                - null
                - True
                - yes
                - 0o17
                - 0x1F
                - -12
                - 1_000
                - .5
                - -.inf
                - .NaN
                - 1e3
                - "1"
                - !!str 2
                - 2001-12-14
                """)
        #expect(value[0] == .null)
        #expect(value[1] == .null)
        #expect(value[2] == .bool(true))
        #expect(value[3] == .string("yes"))
        #expect(value[4] == .int(15))
        #expect(value[5] == .int(31))
        #expect(value[6] == .int(-12))
        #expect(value[7] == .string("1_000"))
        #expect(value[8] == .double(0.5))
        #expect(value[9] == .double(-.infinity))
        #expect(value[10] == .double(.nan))
        #expect(value[11] == .double(1000))
        #expect(value[12] == .string("1"))
        #expect(value[13] == .string("2"))
        #expect(value[14] == .string("2001-12-14"))
    }

    @Test func yaml11SchemaIsUsedForYAML11Documents() throws {
        let value = try YAML.Value(
            parsing: """
                %YAML 1.1
                ---
                [yes, off, 0b101, 017, 1_000, 190:20:30, 1:30.5, 2001-12-14, =]
                """)
        #expect(value[0] == .bool(true))
        #expect(value[1] == .bool(false))
        #expect(value[2] == .int(5))
        #expect(value[3] == .int(15))
        #expect(value[4] == .int(1000))
        #expect(value[5] == .int(685_230))
        #expect(value[6] == .double(90.5))
        #expect(value[7]?.timestampValue == YAML.Timestamp(year: 2001, month: 12, day: 14))
        #expect(value[8] == .string("="))
    }

    @Test func jsonSchemaRejectsNonJSONPlainScalars() {
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: "[1, abc]", options: .init(schema: .json)) }
        #expect(
            (try? YAML.Value(parsing: "[1, -2.5e3, true, null]", options: .init(schema: .json)))
                == [1, -2500.0, true, nil])
    }

    @Test func failsafeSchemaKeepsStrings() throws {
        #expect(try YAML.Value(parsing: "[1, true, ~]", options: .init(schema: .failsafe)) == ["1", "true", "~"])
    }

    @Test func mergeKeys() throws {
        let value = try YAML.Value(
            parsing: """
                base: &base {a: 1, b: 2}
                other: &other {b: 3, c: 4}
                merged:
                  <<: [*base, *other]
                  c: 5
                """)
        let merged = try #require(value["merged"]?.mappingValue)
        #expect(merged == ["a": 1, "b": 2, "c": 5])
        #expect(merged.keys == ["a", "b", "c"])
        #expect(try YAML.Value(parsing: "<<: {a: 1}", options: .init(mergeKeys: false)) == ["<<": ["a": 1]])
    }

    @Test func equalityIgnoresMappingOrderAtEveryLevel() throws {
        let lhs = try YAML.Value(parsing: "{? [1, {a: 1, b: 2}]: x, ? {k: v}: y, s: !t {c: 1, d: 2}}")
        let rhs = try YAML.Value(parsing: "{s: !t {d: 2, c: 1}, ? {k: v}: y, ? [1, {b: 2, a: 1}]: x}")
        #expect(lhs == rhs)
        #expect(lhs.hashValue == rhs.hashValue)
        #expect(try lhs != YAML.Value(parsing: "{? [1, {a: 1, b: 3}]: x, ? {k: v}: y, s: !t {c: 1, d: 2}}"))
        #expect(try lhs != YAML.Value(parsing: "{? [1, {a: 1, b: 2}]: x, ? {k: v}: z, s: !t {c: 1, d: 2}}"))
        #expect(try lhs != YAML.Value(parsing: "{? [1, {a: 1, b: 2}]: x, ? {k: v}: y, s: !u {c: 1, d: 2}}"))
        #expect(try YAML.Value(parsing: "[1, [2]]") != YAML.Value(parsing: "[1, 2]"))
        #expect(try YAML.Value(parsing: "{a: .nan}") == YAML.Value(parsing: "{a: .nan}"))
    }

    @Test func nestedAndInvalidMergeKeys() throws {
        // A merge source's own merge keys apply, its tag is ignored, and a later key in the mapping overrides.
        let nested = "a: &a {x: 1}\nb: &b !thing {<<: *a, y: 2}\nc: {<<: *b, x: 3}"
        #expect(try YAML.Value(parsing: nested)["c"] == ["x": 3, "y": 2])
        #expect(try YAML.Value(parsing: "<<: []\na: 1") == ["a": 1])
        #expect(try YAML.Value(parsing: "a: {<<: {<<: {x: 1}}}")["a"] == ["x": 1])
        for invalid in ["<<: 1", "<<: [1]", "<<: [{a: 1}, [2]]"] {
            let error = try #require(throws: YAML.Error.self, "\(invalid)") { try YAML.Value(parsing: invalid) }
            #expect(error.kind == .constructor)
            #expect(error.message.contains("expected a mapping or a sequence of mappings to merge"))
        }
        // Errors follow document order: an invalid merge source after an invalid key is not reached.
        let first = try #require(throws: YAML.Error.self) { try YAML.Value(parsing: "!!int x: 1\n<<: 2") }
        #expect(first.message.contains("!!int"))
    }

    @Test func duplicateKeysSkipTheirValues() throws {
        // With .keepFirst, the value of a dropped duplicate is never constructed, so it cannot fail.
        let yaml = "a: 1\na: !!int x"
        #expect(try YAML.Value(parsing: yaml, options: .init(duplicateKeys: .keepFirst)) == ["a": 1])
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: yaml, options: .init(duplicateKeys: .keepLast)) }
        let error = try #require(throws: YAML.Error.self) { try YAML.Value(parsing: yaml) }
        #expect(error.message.contains("duplicate"))
    }

    @Test func duplicateKeys() throws {
        let error = try #require(throws: YAML.Error.self) { try YAML.Value(parsing: "a: 1\nb: 2\na: 3") }
        #expect(error.kind == .constructor)
        #expect(error.location?.line == 3)
        #expect(try YAML.Value(parsing: "a: 1\na: 2", options: .init(duplicateKeys: .keepFirst)) == ["a": 1])
        #expect(try YAML.Value(parsing: "a: 1\na: 2", options: .init(duplicateKeys: .keepLast)) == ["a": 2])
        // 1 and 0x1 are the same key once constructed.
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: "{1: a, 0x1: b}") }
    }

    @Test func aliases() throws {
        #expect(try YAML.Value(parsing: "a: &x [1, 2]\nb: *x") == ["a": [1, 2], "b": [1, 2]])
        let undefined = try #require(throws: YAML.Error.self) { try YAML.Value(parsing: "a: *nope") }
        #expect(undefined.kind == .composer)
        let recursive = try #require(throws: YAML.Error.self) { try YAML.Value(parsing: "&a [*a]") }
        #expect(recursive.message.contains("recursive"))
    }

    @Test func billionLaughsIsStopped() {
        var yaml = "a0: &a0 [lol, lol, lol, lol, lol, lol, lol, lol, lol]\n"
        for level in 1...9 {
            let aliases = Array(repeating: "*a\(level - 1)", count: 9).joined(separator: ", ")
            yaml += "a\(level): &a\(level) [\(aliases)]\n"
        }
        let error = try? #require(throws: YAML.Error.self) { try YAML.Value(parsing: yaml) }
        #expect(error?.kind == .limitExceeded)
    }

    @Test func singleDocumentIsEnforced() throws {
        #expect(try YAML.Value(parsing: "") == .null)
        #expect(try YAML.Value(parsing: "# only a comment\n") == .null)
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: "a\n---\nb") }
        #expect(try YAML.Value.parseAll("a\n---\nb\n") == ["a", "b"])
    }

    @Test func tagsAreKept() throws {
        let value = try YAML.Value(
            parsing: """
                point: !point {x: 1}
                data: !!binary aGVsbG8=
                set: !!set {a, b}
                """)
        #expect(value["point"] == .tagged("!point", ["x": 1]))
        #expect(value["point"]?["x"] == 1)
        #expect(value["data"]?.binaryValue == Array("hello".utf8))
        #expect(value["set"]?.tag == .set)
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: "!!int abc") }
    }

    @Test func largeIntegersBecomeDoubles() throws {
        #expect(try YAML.Value(parsing: "-9223372036854775808") == .int(.min))
        #expect(try YAML.Value(parsing: "99999999999999999999") == .double(1e20))
    }

    @Test func timestamps() {
        let timestamp = YAML.Timestamp("2001-12-14t21:59:43.10-05:00")
        #expect(timestamp?.utcOffset == -18_000)
        #expect(timestamp?.nanosecond == 100_000_000)
        #expect(timestamp?.timeIntervalSince1970 == 1_008_385_183.1)
        #expect(timestamp?.description == "2001-12-14T21:59:43.1-05:00")
        #expect(YAML.Timestamp("2001-12-14 21:59:43.10 Z")?.utcOffset == 0)
        #expect(YAML.Timestamp("2001-13-14") == nil)
    }

    @Test func nodesKeepPresentation() throws {
        let document = try #require(try YAML.Document.parse("key: &a 'value'\nother: *a\n"))
        let value = try #require(document.root["key"])
        #expect(value.scalarStyle == .singleQuoted)
        #expect(value.anchor == "a")
        #expect(value.tag == .str)
        #expect(value.range?.start.line == 1)
        #expect(document.root["other"] == value)
    }
}

@Suite struct BlockScalarAtEndOfInputTests {
    // YAML 1.2 b-chomped-last: the end of the input ends the last line without a line break to keep.
    @Test func clipAndKeepKeepNoBreakAtEndOfInput() throws {
        #expect(try YAML.Value(parsing: "--- |\n  a") == "a")
        #expect(try YAML.Value(parsing: "--- |+\n  a") == "a")
        #expect(try YAML.Value(parsing: "--- >\n  a\n  b") == "a b")
        #expect(try YAML.Value(parsing: "--- |\n  a\n") == "a\n")
    }

    @Test(arguments: ["{{", "{{a", "{[a", "{{a: 1", "{{a,", "{{{", "{[{a", "- {{a\n"])
    func anUnclosedCollectionInAFlowMappingIsAnError(_ yaml: String) {
        // The key still possible in the outer mapping must not ask for tokens past the end of the input.
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: yaml) }
    }
}
