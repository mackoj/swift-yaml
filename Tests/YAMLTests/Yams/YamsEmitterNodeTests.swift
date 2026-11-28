// Ports of Yams' EmitterTests, RepresenterTests, NodeTests, YamlErrorTests, MarkTests and NodeInternalHelpersTests
// (https://github.com/jpsim/Yams/tree/main/Tests/YamsTests), adapted to the swift-yaml API.
//
// Mapping of concepts:
// - `Yams.serialize(node:)` → `YAMLEmitter(options:).emit(_: YAMLNode)`
// - `Yams.dump(object:)` → `YAMLEmitter().emit(_: YAMLValue)`
// - `Node(swiftValue)` (Representer) → `YAMLEncoder().encodeNode(_:)` / `YAMLEmitter().represent(_:)`
// - `Yams.compose(yaml:)` / `Parser.singleRoot()` → `YAMLDocument.parse(_:)`
// - `Node.mark` → `YAMLNode.range?.start`
// - `YamlError` → `YAMLError` (kind + location are compared; message texts differ from libyaml's)
//
// Yams resolves plain scalars with a YAML 1.1-like resolver, so tests relying on that use `.yaml11`.

import Testing
import YAML

// MARK: - Helpers

/// The base64 test image used by Yams' RepresenterTests and NodeTests.
private let gifBase64 =
    "R0lGODlhDAAMAIQAAP//9/X17unp5WZmZgAAAOfn515eXvPz7Y6OjuDg4J+fn5"
    + "OTk6enp56enmlpaWNjY6Ojo4SEhP/++f/++f/++f/++f/++f/++f/++f/++f/+"
    + "+f/++f/++f/++f/++f/++SH+Dk1hZGUgd2l0aCBHSU1QACwAAAAADAAMAAAFLC"
    + "AgjoEwnuNAFOhpEMTRiggcz4BNJHrv/zCFcLiwMWYNG84BwwEeECcgggoBADs="

/// An independent base64 decoder (stands in for Foundation's `Data(base64Encoded:)`), ignoring unknown characters.
private func decodeBase64(_ text: String) -> [UInt8] {
    let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
    var bytes: [UInt8] = []
    var buffer: UInt32 = 0
    var bits = 0
    for character in text.utf8 {
        guard let index = alphabet.firstIndex(of: character) else { continue }
        buffer = (buffer << 6) | UInt32(index)
        bits += 6
        if bits >= 8 {
            bits -= 8
            bytes.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
        }
    }
    return bytes
}

private func serialize(_ node: YAMLNode, _ options: YAMLEmitter.Options = .default) throws -> String {
    try YAMLEmitter(options: options).emit(node)
}

private func scalarNode(_ text: String, style: ScalarStyle) -> YAMLNode {
    YAMLNode(text, tag: .str, style: style)
}

private func strings(_ texts: [String]) -> [YAMLNode] { texts.map { YAMLNode($0) } }

private func pairs(_ entries: [(String, String)]) -> [YAMLNode.Pair] {
    entries.map { YAMLNode.Pair(YAMLNode($0.0), YAMLNode($0.1)) }
}

private let yaml11 = YAMLOptions(schema: .yaml11)

// MARK: - EmitterTests

@Suite("Yams EmitterTests")
struct YamsEmitterTests {
    // Yams: EmitterTests.testScalar
    @Test func scalar() throws {
        // Yams' `.any` style has no counterpart: our nodes always carry a concrete style, `.plain` being the default.
        #expect(try serialize(YAMLNode("key")) == "key\n")
        #expect(try serialize(scalarNode("key", style: .plain)) == "key\n")
        #expect(try serialize(scalarNode("key", style: .singleQuoted)) == "'key'\n")
        #expect(try serialize(scalarNode("key", style: .doubleQuoted)) == "\"key\"\n")
        #expect(try serialize(scalarNode("key", style: .literal)) == "|-\n  key\n")
        #expect(try serialize(scalarNode("key", style: .folded)) == ">-\n  key\n")
    }

    // Yams: EmitterTests.testSequence
    @Test func sequence() throws {
        let expectedBlock = """
            - a
            - b
            - c

            """
        // `.any` → default style, which is block.
        #expect(try serialize(YAMLNode(sequence: strings(["a", "b", "c"]))) == expectedBlock)
        #expect(try serialize(YAMLNode(sequence: strings(["a", "b", "c"]), style: .block)) == expectedBlock)
        #expect(try serialize(YAMLNode(sequence: strings(["a", "b", "c"]), style: .flow)) == "[a, b, c]\n")
    }

    // Yams: EmitterTests.testIndentation
    @Test func indentation() throws {
        // Arrays are not indented
        let node = YAMLNode(mapping: [
            YAMLNode.Pair(
                YAMLNode("key1"),
                YAMLNode(mapping: [YAMLNode.Pair(YAMLNode("key2"), YAMLNode(sequence: strings(["a", "b"])))]))
        ])
        func expected(_ indentationCount: Int) -> String {
            let indentation = String(repeating: " ", count: indentationCount)
            return """
                key1:
                \(indentation)key2:
                \(indentation)- a
                \(indentation)- b

                """
        }
        func options(indent: Int) -> YAMLEmitter.Options { YAMLEmitter.Options(indent: indent) }
        #expect(try serialize(node) == expected(2))
        #expect(try serialize(node, options(indent: -2)) == expected(2))
        #expect(try serialize(node, options(indent: -1)) == expected(2))
        #expect(try serialize(node, options(indent: 0)) == expected(2))
        #expect(try serialize(node, options(indent: 4)) == expected(4))
        #expect(try serialize(node, options(indent: 9)) == expected(9))
        // Difference: libyaml falls back to 2 for an out-of-range indent of 10; swift-yaml documents `indent` as 2...9
        // and clamps it, so 10 behaves like 9.
        #expect(try serialize(node, options(indent: 10)) == expected(9))
    }

    // Yams: EmitterTests.testMapping
    @Test func mapping() throws {
        let entries = pairs([("key1", "value1"), ("key2", "value2")])
        let expectedBlock = """
            key1: value1
            key2: value2

            """
        #expect(try serialize(YAMLNode(mapping: entries)) == expectedBlock)
        #expect(try serialize(YAMLNode(mapping: entries, style: .block)) == expectedBlock)
        #expect(try serialize(YAMLNode(mapping: entries, style: .flow)) == "{key1: value1, key2: value2}\n")
    }

    // Yams: EmitterTests.testLineBreaks
    @Test func lineBreaks() throws {
        let node = YAMLNode("key")
        let expected = ["key", ""]
        #expect(try serialize(node, .init(lineBreak: .lf)) == expected.joined(separator: "\n"))
        #expect(try serialize(node, .init(lineBreak: .cr)) == expected.joined(separator: "\r"))
        #expect(try serialize(node, .init(lineBreak: .crlf)) == expected.joined(separator: "\r\n"))
    }

    // Yams: EmitterTests.testAllowUnicode
    @Test func allowUnicode() throws {
        // Yams defaults to `allowUnicode: false`; swift-yaml defaults to `true`, so both values are passed explicitly.
        let hiragana = YAMLNode("あ")
        #expect(try serialize(hiragana, .init(allowUnicode: false)) == "\"\\u3042\"\n")
        #expect(try serialize(hiragana, .init(allowUnicode: true)) == "あ\n")

        let emoji = YAMLNode("😀")
        #expect(try serialize(emoji, .init(allowUnicode: false)) == "\"\\U0001F600\"\n")
        // Difference: libyaml escapes characters outside the BMP even with `allowUnicode` (a libyaml limitation:
        // its printable check only knows 1-3 byte UTF-8). They are printable in YAML 1.2 (§5.1), so swift-yaml writes
        // them as is.
        let unicode = try serialize(emoji, .init(allowUnicode: true))
        #expect(unicode == "😀\n")
        #expect(try YAMLValue(parsing: unicode) == "😀")
    }

    // Yams: EmitterTests.testSortKeys
    @Test func sortKeys() throws {
        let node = YAMLNode(mapping: pairs([("key3", "value3"), ("key2", "value2"), ("key1", "value1")]))
        #expect(try serialize(node) == "key3: value3\nkey2: value2\nkey1: value1\n")
        #expect(try serialize(node, .init(sortKeys: true)) == "key1: value1\nkey2: value2\nkey3: value3\n")
    }

    // Yams: EmitterTests.testSmartQuotedString
    @Test func smartQuotedString() throws {
        let samples: [(string: String, tag: YAMLTag, expected: String)] = [
            ("string", .str, "string"),
            ("true", .bool, "'true'"),
            ("1", .int, "'1'"),
            ("1.0", .float, "'1.0'"),
            ("null", .null, "'null'"),
            ("2019-07-06", .timestamp, "'2019-07-06'"),
        ]
        for sample in samples {
            // Yams' default resolver is YAML 1.1-like (it knows timestamps).
            let resolved = YAMLSchema.yaml11.resolve(plain: sample.string) ?? .str
            #expect(resolved == sample.tag, "Resolver resolves unexpected tag for \(sample.string)")
            #expect(YAMLEmitter().emit(.string(sample.string)) == "\(sample.expected)\n")
        }
    }
}

// MARK: - RepresenterTests

@Suite("Yams RepresenterTests")
struct YamsRepresenterTests {
    private func node(_ value: some Encodable) throws -> YAMLNode { try YAMLEncoder().encodeNode(value) }

    // Yams: RepresenterTests.testBool
    @Test func bool() throws {
        #expect(try node(true) == YAMLNode("true", tag: .bool))
        #expect(try node(false) == YAMLNode("false", tag: .bool))
        #expect(YAMLEmitter().represent(.bool(true)) == YAMLNode("true", tag: .bool))
    }

    // Yams: RepresenterTests.testData
    @Test func data() throws {
        // `Data` → `YAMLValue.binary(_:)` of the same bytes.
        let bytes = decodeBase64(gifBase64)
        #expect(YAMLEmitter().represent(.binary(bytes)) == YAMLNode(gifBase64, tag: .binary))
    }

    // Yams: RepresenterTests.testDate
    @Test func date() throws {
        // `Date` → `YAMLTimestamp` (no Foundation).
        let date = YAMLTimestamp(year: 2001, month: 12, day: 15, hour: 2, minute: 59, second: 43, utcOffset: 0)
        #expect(YAMLEmitter().represent(.timestamp(date)) == YAMLNode("2001-12-15T02:59:43Z", tag: .timestamp))

        // fractional seconds
        let fractional = YAMLTimestamp(
            year: 2001, month: 12, day: 15, hour: 2, minute: 59, second: 43, nanosecond: 100_000_000, utcOffset: 0)
        #expect(YAMLEmitter().represent(.timestamp(fractional)) == YAMLNode("2001-12-15T02:59:43.1Z", tag: .timestamp))
    }

    // Yams: RepresenterTests.testDouble
    @Test func double() throws {
        #expect(try node(Double.infinity) == YAMLNode(".inf", tag: .float))
        #expect(try node(-Double.infinity) == YAMLNode("-.inf", tag: .float))
        #expect(try node(Double.nan) == YAMLNode(".nan", tag: .float))
        // Difference: Yams formats doubles with `%.15g` in scientific notation ("6.8523015e+5", and the lossy
        // "1.79769313486232e+308"); swift-yaml writes the shortest text that reads back exactly (Swift's
        // `description`). Both read back as the same float.
        #expect(try node(Double(6.8523015e+5)) == YAMLNode("685230.15", tag: .float))
        #expect(try node(Double(6.8523015e-5)) == YAMLNode("6.8523015e-05", tag: .float))
        #expect(try node(Double.greatestFiniteMagnitude) == YAMLNode("1.7976931348623157e+308", tag: .float))
        #expect(try node(Double.leastNormalMagnitude) == YAMLNode("2.2250738585072014e-308", tag: .float))
        for value in [6.8523015e+5, 6.8523015e-5, Double.greatestFiniteMagnitude, Double.leastNormalMagnitude] {
            #expect(try YAMLValue(parsing: YAMLEmitter().emit(.double(value))) == .double(value))
        }
    }

    // Yams: RepresenterTests.testFloat
    @Test func float() throws {
        #expect(try node(Float.infinity) == YAMLNode(".inf", tag: .float))
        #expect(try node(-Float.infinity) == YAMLNode("-.inf", tag: .float))
        #expect(try node(Float.nan) == YAMLNode(".nan", tag: .float))
        // Difference: shortest round-tripping text instead of Yams' `%.7g` scientific notation.
        #expect(try node(Float(6.852301e+5)) == YAMLNode("685230.1", tag: .float))
        #expect(try node(Float(6.852301e-5)) == YAMLNode("6.852301e-05", tag: .float))
        #expect(try node(Float.greatestFiniteMagnitude) == YAMLNode("3.4028235e+38", tag: .float))
        #expect(try node(Float.leastNormalMagnitude) == YAMLNode("1.1754944e-38", tag: .float))
    }

    // Yams: RepresenterTests.testInteger
    @Test func integer() throws {
        func int(_ text: String) -> YAMLNode { YAMLNode(text, tag: .int) }
        if MemoryLayout<Int>.size == 4 {
            #expect(try node(Int.max) == int("2147483647"))
            #expect(try node(Int.min) == int("-2147483648"))
            #expect(try node(UInt.max) == int("4294967295"))
        } else if MemoryLayout<Int>.size == 8 {
            #expect(try node(Int.max) == int("9223372036854775807"))
            #expect(try node(Int.min) == int("-9223372036854775808"))
            #expect(try node(UInt.max) == int("18446744073709551615"))
        }
        #expect(try node(Int(0)) == int("0"))
        #expect(try node(UInt(0)) == int("0"))

        #expect(try node(Int16.max) == int("32767"))
        #expect(try node(Int16(0)) == int("0"))
        #expect(try node(Int16.min) == int("-32768"))
        #expect(try node(Int32.max) == int("2147483647"))
        #expect(try node(Int32(0)) == int("0"))
        #expect(try node(Int32.min) == int("-2147483648"))
        #expect(try node(Int64.max) == int("9223372036854775807"))
        #expect(try node(Int64(0)) == int("0"))
        #expect(try node(Int64.min) == int("-9223372036854775808"))
        #expect(try node(Int8.max) == int("127"))
        #expect(try node(Int8(0)) == int("0"))
        #expect(try node(Int8.min) == int("-128"))

        #expect(try node(UInt16.max) == int("65535"))
        #expect(try node(UInt16(0)) == int("0"))
        #expect(try node(UInt32.max) == int("4294967295"))
        #expect(try node(UInt32(0)) == int("0"))
        #expect(try node(UInt64.max) == int("18446744073709551615"))
        #expect(try node(UInt64(0)) == int("0"))
        #expect(try node(UInt8.max) == int("255"))
        #expect(try node(UInt8(0)) == int("0"))

        #expect(YAMLEmitter().represent(.int(Int.min)) == int(String(Int.min)))
    }

    // Yams: RepresenterTests.testString
    @Test func string() throws {
        #expect(try node("test") == YAMLNode("test"))
        #expect(YAMLEmitter().represent("test") == YAMLNode("test"))
    }

    // Yams: RepresenterTests.testUUID — skipped: `UUID` is Foundation, and swift-yaml tests must not import it.

    // Yams: RepresenterTests.testOptional
    @Test func optional() throws {
        // Optional.none
        #expect(try node(Int?.none) == YAMLNode("null", tag: .null))
        // Optional.some(.none)
        #expect(try node(Int??.some(nil)) == YAMLNode("null", tag: .null))

        // Keyed null - https://github.com/jpsim/Yams/issues/232
        let keyedNullString = """
            A: null

            """
        let keyedNullObject = try YAMLValue(parsing: keyedNullString)
        #expect(YAMLEmitter().emit(keyedNullObject) == keyedNullString)
    }

    // Yams: RepresenterTests.testArray
    @Test func array() throws {
        let expected = YAMLNode(sequence: ["1", "2", "3"].map { YAMLNode($0, tag: .int) })
        #expect(try node([1, 2, 3]) == expected)
        #expect(YAMLEmitter().represent([1, 2, 3]) == expected)
    }

    // Yams: RepresenterTests.testDictionary
    @Test func dictionary() throws {
        #expect(try node(["key": "value"]) == YAMLNode(mapping: pairs([("key", "value")])))
        // Int-keyed dictionaries: Codable encodes the keys as strings (Swift's `Dictionary: Encodable` uses string
        // coding keys for them), so the representation of `[1: 2]` is checked through `YAMLValue`.
        #expect(
            YAMLEmitter().represent([1: 2])
                == YAMLNode(mapping: [YAMLNode.Pair(YAMLNode("1", tag: .int), YAMLNode("2", tag: .int))]))
    }

    // Yams: RepresenterTests.testEmptyDictionary
    @Test func emptyDictionary() {
        #expect(YAMLEmitter().emit(.mapping([:])) == "{}\n")
    }
}

// MARK: - NodeTests

@Suite("Yams NodeTests")
struct YamsNodeTests {
    // Yams: NodeTests.testExpressibleByArrayLiteral, testExpressibleByDictionaryLiteral,
    // testExpressibleByStringLiteral — skipped: `YAMLNode` deliberately has no literal conformances; the equivalent
    // convenience initializers are exercised throughout this file.

    // Yams: NodeTests.testExpressibleByFloatLiteral (the literal goes through `YAMLValue`, which has literals)
    @Test func expressibleByFloatLiteral() {
        #expect(YAMLEmitter().represent(0.0) == YAMLNode(String(0.0), tag: .float))
    }

    // Yams: NodeTests.testExpressibleByIntegerLiteral
    @Test func expressibleByIntegerLiteral() {
        #expect(YAMLEmitter().represent(0) == YAMLNode(String(0), tag: .int))
    }

    // Yams: NodeTests.testTypedAccessorProperties
    @Test func typedAccessorProperties() throws {
        #expect(try YAMLValue(parsing: "true").boolValue == true)
        #expect(try YAMLValue(parsing: "1.0").doubleValue == 1.0)
        #expect(try YAMLValue(parsing: "null").isNull)
        #expect(try YAMLValue(parsing: "1").intValue == 1)
        // UUID accessor skipped: Foundation.

        // Yams decodes base64 from any scalar on request; swift-yaml only for `!!binary` values.
        let binary = try YAMLValue(parsing: "!!binary \(gifBase64)")
        #expect(binary.binaryValue == decodeBase64(gifBase64))

        // Timestamps are resolved by the YAML 1.1 schema (Yams' default resolver).
        let timestamp = try YAMLValue(parsing: "2001-12-15T02:59:43.1Z", options: yaml11)
        #expect(
            timestamp.timestampValue
                == YAMLTimestamp(
                    year: 2001, month: 12, day: 15, hour: 2, minute: 59, second: 43, nanosecond: 100_000_000,
                    utcOffset: 0))
    }

    // Yams: NodeTests.testArray
    @Test func array() throws {
        let sequence = try #require(YAMLDocument.parse("[true, '1.0', 1.0, 1, \(gifBase64)]")?.root)
        // Yams' `array(of: String.self)` returns the text of every scalar.
        #expect(sequence.sequence?.compactMap(\.scalar) == ["true", "1.0", "1.0", "1", gifBase64])

        let values = try #require(try YAMLValue(sequence).sequenceValue)
        #expect(values.compactMap(\.boolValue) == [true])
        #expect(values.compactMap(\.doubleValue) == [1.0, 1.0])
        #expect(values.compactMap(\.stringValue) == ["1.0", gifBase64])
        // Difference: `intValue` also accepts integral doubles, so `1.0` counts too (Yams: [1]).
        #expect(values.compactMap(\.intValue) == [1, 1])
        // `array(of: Data.self)` skipped: swift-yaml only decodes base64 for `!!binary` values.
    }

    // Yams: NodeTests.testSubscriptMapping
    @Test func subscriptMapping() {
        let mapping = YAMLNode(mapping: pairs([("key1", "value1"), ("key2", "value2"), ("key3", "value3")]))
        #expect(mapping["key1"]?.scalar == "value1")
        #expect(mapping[String("key2")]?.scalar == "value2")
        #expect(mapping["key3"]?.scalar == "value3")
        #expect(mapping["key4"] == nil)
    }

    // Yams: NodeTests.testSubscriptSequence
    @Test func subscriptSequence() {
        // Yams' `node["0" as Node]` (a node key resolved as an integer) has no counterpart.
        let sequence = YAMLNode(sequence: strings(["value1", "value2", "value3"]))
        #expect(sequence[0]?.scalar == "value1")
        #expect(sequence[1]?.scalar == "value2")
        #expect(sequence[Int(2)]?.scalar == "value3")
        #expect(sequence[3] == nil)
    }

    // Yams: NodeTests.testSubscriptWithNonDefaultResolver
    @Test func subscriptWithNonDefaultResolver() throws {
        let yaml = "200: value"
        #expect(try YAMLDocument.parse(yaml)?.root["200"]?.scalar == "value")
        // `.basic` resolver → failsafe schema.
        #expect(try YAMLDocument.parse(yaml, options: YAMLOptions(schema: .failsafe))?.root["200"]?.scalar == "value")
        #expect(try YAMLValue(parsing: yaml, options: YAMLOptions(schema: .failsafe))["200"] == "value")
        #expect(try YAMLValue(parsing: yaml)[key: 200] == "value")
    }

    // Yams: NodeTests.testMappingBehavesLikeADictionary (Node.Mapping → YAMLValue's OrderedDictionary)
    @Test func mappingBehavesLikeADictionary() throws {
        let value: YAMLValue = ["key1": "value1", "key2": "value2"]
        let mapping = try #require(value.mappingValue)
        #expect(mapping.count == 2)
        #expect(mapping.endIndex == 2)
        #expect(mapping.first?.key == "key1" && mapping.first?.value == "value1")
        #expect(!mapping.isEmpty)
        #expect(Set(mapping.keys) == ["key1", "key2"])
        #expect(mapping.lazy.count == 2)
        #expect(mapping.startIndex == 0)
        #expect(mapping.underestimatedCount == 2)
        #expect(Set(mapping.values) == ["value1", "value2"])

        // subscript
        var mutableMapping = mapping
        mutableMapping["key3"] = "value3"
        #expect(mutableMapping["key3"] == "value3")
        mutableMapping["key3"] = "value3changed"
        #expect(mutableMapping["key3"] == "value3changed")
        mutableMapping["key3"] = nil
        #expect(mutableMapping["key3"] == nil)

        // iterator
        var iterator = mapping.makeIterator()
        let first = iterator.next()
        #expect(first?.key == "key1" && first?.value == "value1")
        let second = iterator.next()
        #expect(second?.key == "key2" && second?.value == "value2")
        #expect(iterator.next() == nil)

        // ExpressibleByDictionaryLiteral
        #expect(mapping == ["key1": "value1", "key2": "value2"])

        // The node-level mapping is an array of pairs in document order.
        let node = YAMLNode(mapping: pairs([("key1", "value1"), ("key2", "value2")]))
        #expect(node.mapping?.map { $0.key.scalar } == ["key1", "key2"])
        #expect(node.mapping?.map { $0.value.scalar } == ["value1", "value2"])
    }

    // Yams: NodeTests.testSequenceBehavesLikeAnArray (Node.Sequence → [YAMLNode])
    @Test func sequenceBehavesLikeAnArray() throws {
        let node = YAMLNode(sequence: strings(["value1", "value2", "value3"]))
        let sequence = try #require(node.sequence)
        #expect(sequence.count == 3)
        #expect(sequence.first == YAMLNode("value1"))
        #expect(sequence.last == YAMLNode("value3"))

        var mutableSequence = sequence
        mutableSequence.append(YAMLNode("value4"))
        #expect(mutableSequence.count == 4)
        #expect(mutableSequence[3] == YAMLNode("value4"))
        mutableSequence.remove(at: 2)
        #expect(mutableSequence == strings(["value1", "value2", "value4"]))

        var mutableNode = node
        mutableNode.content = .sequence(mutableSequence)
        #expect(try serialize(mutableNode) == "- value1\n- value2\n- value4\n")
    }

    // Yams: NodeTests.testScalar
    @Test func scalar() throws {
        var node = try #require(YAMLDocument.parse("1")?.root)
        #expect(node.tag == .int)
        // Difference: Yams re-resolves the implicit tag of a scalar when its text changes; swift-yaml nodes keep the
        // tag they were resolved to, so the tag is resolved explicitly here.
        node.content = .scalar("test")
        node.tag = YAMLSchema.core.resolve(plain: "test") ?? .str
        #expect(node.tag == .str)
        #expect(try YAMLDocument.parse("test")?.root.tag == .str)
    }

    // Yams: NodeTests.testAlias_read_write — adapted: aliases are resolved while composing and keep their anchor.
    @Test func aliasReadWrite() throws {
        var node = try #require(YAMLDocument.parse("- &test 1\n- *test")?.root[1])
        #expect(node.anchor == "test")
        node.anchor = "test2"
        #expect(node.anchor == "test2")
    }

    // Yams: NodeTests.testAlias_nil
    @Test func aliasNil() throws {
        let node = try #require(YAMLDocument.parse("1")?.root)
        #expect(node.anchor == nil)
        #expect(YAMLNode("1").anchor == nil)
    }
}

// MARK: - NodeInternalHelpersTests

@Suite("Yams NodeInternalHelpersTests")
struct YamsNodeInternalHelpersTests {
    // Yams: NodeInternalHelpersTests.testIsScalar
    @Test func isScalar() {
        #expect(YAMLNode("1").scalar != nil)
        #expect(YAMLNode(mapping: pairs([("key", "1")])).scalar == nil)
        #expect(YAMLNode(sequence: strings(["one", "1"])).scalar == nil)
    }
}

// MARK: - MarkTests

@Suite("Yams MarkTests")
struct YamsMarkTests {
    // Yams: MarkTests.testLocatableDeprecationMessageForSwiftLint
    @Test func locatableDeprecationMessageForSwiftLint() throws {
        let deprecatedRulesIdentifiers = [("variable_name", "identifier_name")]
        func deprecatedMessage(from rule: YAMLNode) -> String? {
            guard let entry = deprecatedRulesIdentifiers.first(where: { $0.0 == rule.scalar }) else { return nil }
            return "\(rule.range?.start.description ?? ""): warning: '\(rule.scalar ?? "")' has been renamed to "
                + "'\(entry.1)' and will be completely removed in a future release."
        }

        let yaml = """
            disabled_rules:
              - variable_name
              - line_length
            variable_name:
              min_length: 2
            """
        let configuration = try YAMLDocument.parse(yaml)?.root
        let disabledRules = configuration?["disabled_rules"]?.sequence ?? []
        let configuredRules = configuration?.mapping?.map(\.key).filter { $0.scalar != "disabled_rules" } ?? []
        let deprecatedMessages = (disabledRules + configuredRules).compactMap(deprecatedMessage(from:))
        #expect(
            deprecatedMessages == [
                "2:5: warning: 'variable_name' has been renamed to "
                    + "'identifier_name' and will be completely removed in a future release.",
                "4:1: warning: 'variable_name' has been renamed to "
                    + "'identifier_name' and will be completely removed in a future release.",
            ])
    }

    // Yams: MarkTests.testMappingMarkIsCorrect
    @Test func mappingMarkIsCorrect() throws {
        let yaml = """
            values:
              sequence:
                - Hello
                - World
            """
        let root = try YAMLDocument.parse(yaml)?.root
        let values = root?["values"]
        let sequence = values?["sequence"]
        let firstElement = sequence?[0]

        #expect(root?.range?.start.description == "1:1")
        #expect(values?.range?.start.description == "2:3")
        #expect(sequence?.range?.start.description == "3:5")
        #expect(firstElement?.range?.start.description == "3:7")
    }
}

// MARK: - YamlErrorTests

@Suite("Yams YamlErrorTests")
struct YamsYamlErrorTests {
    // Yams: YamlErrorTests.testYamlErrorEmitter
    @Test func yamlErrorEmitter() throws {
        // libyaml refuses to write a `%YAML` directive other than 1.1/1.2 ("incompatible %YAML directive").
        // Difference: swift-yaml, like YAML 1.2 §6.8.1, accepts any 1.x version (a higher minor version is read as
        // 1.2), so writing `%YAML 1.3` is fine and reads back.
        let yaml = try serialize(YAMLNode("test"), .init(version: YAMLVersion(major: 1, minor: 3)))
        #expect(yaml.hasPrefix("%YAML 1.3\n"))
        #expect(try YAMLValue(parsing: yaml) == "test")

        // A different major version is incompatible for both, so the emitter should refuse it rather than write a
        // document its own parser rejects.
        #expect(throws: YAMLError.self) { try YAMLValue(parsing: "%YAML 2.0\n--- test\n") }
        withKnownIssue("swift-yaml bug: the emitter writes a %YAML 2.0 directive that its own parser rejects") {
            let error = #expect(throws: YAMLError.self) {
                try serialize(YAMLNode("test"), .init(version: YAMLVersion(major: 2, minor: 0)))
            }
            #expect(error?.kind == .emitter)
        }
    }

    // Yams: YamlErrorTests.testYamlErrorReader
    @Test func yamlErrorReader() {
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse("test: 'テスト\u{12}'") }
        #expect(error?.kind == .invalidInput)
        #expect(error?.location?.description == "1:11")
        withKnownIssue("swift-yaml bug: reader (invalidInput) errors have no sourceLine, so description lacks the caret") {
            #expect(error?.sourceLine == "test: 'テスト\u{12}'")
        }
    }

    // Yams: YamlErrorTests.testYamlErrorScanner
    @Test func yamlErrorScanner() {
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse("test: 'テスト") }
        #expect(error?.kind == .scanner)
        #expect(error?.location?.description == "1:11")
        #expect(error?.contextLocation?.description == "1:7")
    }

    // Yams: YamlErrorTests.testYamlErrorParser
    @Test func yamlErrorParser() {
        let error = #expect(throws: YAMLError.self) {
            try YAMLDocument.parse("- [キー1: 値1]\n- [key1: value1, key2: ,")
        }
        #expect(error?.kind == .parser)
        #expect(error?.location?.description == "3:1")
    }

    // Yams: YamlErrorTests.testNextRootThrowsOnInvalidYaml
    @Test func nextRootThrowsOnInvalidYaml() throws {
        // Difference: libyaml reads `|\na` as an empty literal scalar followed by an error at 2:1, but in YAML 1.2 a
        // top-level node has indentation -1 (§8.1.1.1), so `a` at column 1 is the content of the block scalar.
        let root = try #require(try YAMLDocument.parse("|\na\n")?.root)
        #expect(root == YAMLNode("a\n"))
        #expect(root.scalarStyle == .literal)

        // The original intent (the first document is returned, reading the next one throws) with input that is
        // invalid for both: a second document with an unterminated flow sequence.
        var parser = YAMLParser("|\n a\n--- [b\n")
        var events: [YAMLEvent.Kind] = []
        let error = #expect(throws: YAMLError.self) {
            while let event = try parser.next() { events.append(event.kind) }
        }
        // first iteration returns scalar
        #expect(events.contains(.scalar("a\n", style: .literal, anchor: nil, tag: nil)))
        // second iteration throws error
        #expect(error?.kind == .parser)
        #expect(error?.location?.description == "4:1")
    }

    // Yams: YamlErrorTests.testSingleRootThrowsOnInvalidYaml
    @Test func singleRootThrowsOnInvalidYaml() {
        // `|\na` is valid YAML 1.2 (see above), so input that is invalid for both is used.
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse("|\n a\n[b\n") }
        #expect(error?.kind == .parser)
        #expect(error?.location?.description == "3:1")
    }

    // Yams: YamlErrorTests.testSingleRootThrowsOnMultipleDocuments
    @Test func singleRootThrowsOnMultipleDocuments() {
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse("document 1\n---\ndocument 2\n") }
        #expect(error?.kind == .composer)
        #expect(error?.location?.description == "2:1")
        #expect(error?.sourceLine == "---")
    }

    // Yams: YamlErrorTests.testUndefinedAliasCausesError
    @Test func undefinedAliasCausesError() {
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse("*undefinedAlias\n") }
        #expect(error?.kind == .composer)
        #expect(error?.location?.description == "1:1")
        #expect(error?.sourceLine == "*undefinedAlias")
    }

    // Yams: YamlErrorTests.testScannerErrorMayHaveNullContext
    @Test func scannerErrorMayHaveNullContext() {
        // https://github.com/realm/SwiftLint/issues/1436
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse("large_tuple: warning: 3") }
        #expect(error?.context == nil)
        #expect(
            error?.description == """
                1:21: error: scanner: mapping values are not allowed in this context:
                large_tuple: warning: 3
                                    ^
                """)
    }

    // Yams: YamlErrorTests.testYamlErrorDataCouldNotBeDecoded
    @Test func yamlErrorDataCouldNotBeDecoded() {
        // Adapted: swift-yaml detects the encoding itself (UTF-16 input is valid), so bytes that are not valid in any
        // Unicode encoding are used instead.
        let error = #expect(throws: YAMLError.self) { try YAMLDocument.parse(bytes: Array("emoji: ".utf8) + [0xC3, 0x28]) }
        #expect(error?.kind == .invalidInput)
    }

    // Yams: YamlErrorTests.testDuplicateKeysCannotBeParsed
    @Test func duplicateKeysCannotBeParsed() {
        let yaml = """
            a: value
            a: different_value
            """
        // Nodes keep duplicate keys; building a value rejects them.
        let error = #expect(throws: YAMLError.self) { try YAMLValue(parsing: yaml) }
        #expect(error?.kind == .constructor)
        #expect(error?.message.contains("'a'") == true)
        #expect(error?.location?.description == "2:1")
    }

    // Yams: YamlErrorTests.testDuplicatedKeysCannotBeParsed_MultipleDuplicates
    @Test func duplicatedKeysCannotBeParsedMultipleDuplicates() {
        let yaml = """
            a: value
            a: different_value
            b: value
            b: different_value
            b: different_different_value
            """
        // Difference: Yams lists every duplicated key; swift-yaml reports the first duplicate.
        let error = #expect(throws: YAMLError.self) { try YAMLValue(parsing: yaml) }
        #expect(error?.kind == .constructor)
        #expect(error?.message.contains("'a'") == true)
        #expect(error?.location?.description == "2:1")
    }
}
