// Ports of Yams' Codable tests (https://github.com/jpsim/Yams, Tests/YamsTests): EncoderTests.swift,
// TopLevelDecoderTests.swift, NodeDecoderTests.swift, DecodableWithConfigurationTests.swift and
// ClassReferenceDecodingTests.swift, adapted to this library's API.
//
// Foundation types are replaced: `URL` by `String`, `Date` by `YAMLTimestamp`, `Data` by `[UInt8]` (`!!binary`).

import Testing
import YAML

// MARK: - EncoderTests

@Suite struct YamsEncoderTests {
    // MARK: Encoding Top-Level Empty Types

    // Yams: EncoderTests.testEncodingTopLevelEmptyStruct
    @Test func encodingTopLevelEmptyStruct() {
        roundTrip(of: EmptyStruct(), expectedYAML: "{}\n")
    }

    // Yams: EncoderTests.testEncodingTopLevelEmptyClass
    @Test func encodingTopLevelEmptyClass() {
        roundTrip(of: EmptyClass(), expectedYAML: "{}\n")
    }

    // MARK: Encoding Top-Level Single-Value Types

    // Yams: EncoderTests.testEncodingTopLevelSingleValueEnum
    @Test func encodingTopLevelSingleValueEnum() {
        roundTrip(of: Switch.off, expectedYAML: "false\n")
        roundTrip(of: Switch.on, expectedYAML: "true\n")
    }

    // Yams: EncoderTests.testEncodingTopLevelSingleValueStruct
    @Test func encodingTopLevelSingleValueStruct() {
        // Yams writes "3.141592653e+9"; we write the equivalent "3141592653.0" (the round trip checks it reads back).
        roundTrip(of: Timestamp(3141592653), expectedYAML: "3141592653.0\n")
    }

    // Yams: EncoderTests.testEncodingTopLevelSingleValueClass
    @Test func encodingTopLevelSingleValueClass() {
        roundTrip(of: Counter(), expectedYAML: "0\n")
    }

    // MARK: Encoding Top-Level Structured Types

    // Yams: EncoderTests.testEncodingTopLevelStructuredStruct
    @Test func encodingTopLevelStructuredStruct() {
        roundTrip(
            of: Address.testValue,
            expectedYAML: """
                street: 1 Infinite Loop
                city: Cupertino
                state: CA
                zipCode: 95014
                country: United States

                """)
    }

    // Yams: EncoderTests.testEncodingTopLevelStructuredClass
    @Test func encodingTopLevelStructuredClass() {
        roundTrip(of: Person.testValue, expectedYAML: "name: Johnny Appleseed\nemail: appleseed@apple.com\n")
    }

    // Yams: EncoderTests.testEncodingTopLevelStructuredSingleStruct
    @Test func encodingTopLevelStructuredSingleStruct() {
        roundTrip(of: Numbers.testValue, expectedYAML: "- 4\n- 8\n- 15\n- 16\n- 23\n- 42\n")
    }

    // Yams: EncoderTests.testEncodingTopLevelStructuredSingleClass
    @Test func encodingTopLevelStructuredSingleClass() {
        roundTrip(
            of: Mapping.testValue, options: YAMLEmitter.Options(sortKeys: true),
            expectedYAML: """
                Apple: http://apple.com
                localhost: http://127.0.0.1

                """)
    }

    // Yams: EncoderTests.testEncodingTopLevelDeepStructuredType
    @Test func encodingTopLevelDeepStructuredType() {
        roundTrip(
            of: Company.testValue,
            expectedYAML: """
                address:
                  street: 1 Infinite Loop
                  city: Cupertino
                  state: CA
                  zipCode: 95014
                  country: United States
                employees:
                - id: 42
                  name: Johnny Appleseed
                  email: appleseed@apple.com

                """)
    }

    // Yams: EncoderTests.testEncodingClassWhichSharesEncoderWithSuper
    @Test func encodingClassWhichSharesEncoderWithSuper() {
        roundTrip(of: Employee.testValue, expectedYAML: "id: 42\nname: Johnny Appleseed\nemail: appleseed@apple.com\n")
    }

    // Yams: EncoderTests.testEncodingTopLevelNullableType
    @Test func encodingTopLevelNullableType() {
        roundTrip(of: EnhancedBool.true, expectedYAML: "true\n")
        roundTrip(of: EnhancedBool.false, expectedYAML: "false\n")
        roundTrip(of: EnhancedBool.fileNotFound, expectedYAML: "null\n")
    }

    // MARK: Date Strategy Tests (Date -> YAMLTimestamp)
    // swift-yaml bug: `YAMLTimestamp` is documented to encode/decode as itself, but it does not conform to `Codable`
    // (the coder special-cases it, yet `T: Codable` APIs can't accept it). `TimestampBox` routes it through `YAMLNode`.

    // Yams: EncoderTests.testEncodingDate (`Date()` -> an arbitrary timestamp with a time zone and fraction)
    @Test func encodingDate() {
        roundTrip(
            of: TimestampBox(
                YAMLTimestamp(
                    year: 2026, month: 11, day: 28, hour: 1, minute: 14, second: 24, nanosecond: 339_000_000,
                    utcOffset: 3600)))
    }

    // Yams: EncoderTests.testEncodingDateMillisecondsSince1970
    @Test func encodingDateMillisecondsSince1970() {
        let timestamp = YAMLTimestamp(year: 1970, month: 1, day: 1, minute: 16, second: 40, utcOffset: 0)
        #expect(timestamp.timeIntervalSince1970 == 1000)
        // Yams writes a plain "1970-01-01T00:16:40Z" (implicit in YAML 1.1); timestamps are not implicit in the
        // YAML 1.2 core schema, so we keep the tag explicit.
        roundTrip(of: TimestampBox(timestamp), expectedYAML: "!!timestamp 1970-01-01T00:16:40Z\n")
    }

    // Yams: EncoderTests.testEncodingDateWithNanosecondGreaterThan999499977
    @Test func encodingDateWithNanosecondGreaterThan999499977() {
        roundTrip(
            of: TimestampBox(
                YAMLTimestamp(
                    year: 2026, month: 11, day: 28, hour: 0, minute: 14, second: 24, nanosecond: 999_499_977,
                    utcOffset: 0)))
    }

    // MARK: Data Tests (Data -> [UInt8])

    // Yams: EncoderTests.testEncodingBase64Data
    // Our encoder writes `[UInt8]` as a sequence of integers (there is no `Data` type to single out), so only the
    // decoding half applies: `!!binary` base64 decodes to the bytes.
    @Test func encodingBase64Data() throws {
        let bytes: [UInt8] = [0xDE, 0xAD, 0xBE, 0xEF]
        #expect(try YAMLDecoder().decode([UInt8].self, from: "!!binary 3q2+7w==\n") == bytes)
        roundTrip(of: bytes)
    }

    // MARK: Encoder Features

    // Yams: EncoderTests.testNestedContainerCodingPaths
    @Test func nestedContainerCodingPaths() {
        roundTrip(of: NestedContainersTestType())
    }

    // Yams: EncoderTests.testSuperEncoderCodingPaths
    @Test func superEncoderCodingPaths() {
        roundTrip(of: NestedContainersTestType(testSuperCoder: true))
    }

    // Yams: EncoderTests.testInterceptDecimal — skipped: `Decimal` is a Foundation type.

    // Yams: EncoderTests.testInterceptURL
    // `URL` is a Foundation type; the meaningful part is that a string value (and an optional one, encoded with
    // `encode(_:forKey:)` rather than `encodeIfPresent`) is written as a plain scalar.
    @Test func interceptURL() {
        let expectedYAML = "value: http://swift.org\n"
        roundTrip(of: TopLevelWrapper("http://swift.org"), expectedYAML: expectedYAML)
        roundTrip(of: OptionalTopLevelWrapper("http://swift.org"), expectedYAML: expectedYAML)
    }

    // Yams: EncoderTests.testNewlinesInString
    @Test func newlinesInString() {
        let expectedYamlLiteral = """
            name: |-
              This name
              Has new lines
            email: test@test.test

            """
        let expectedYamlFolded = """
            name: >-
              This name

              Has new lines
            email: test@test.test

            """
        let person = Person(name: "This name\nHas new lines", email: "test@test.test")
        roundTrip(
            of: person, options: YAMLEmitter.Options(multilineScalarStyle: .literal), expectedYAML: expectedYamlLiteral)
        roundTrip(
            of: person, options: YAMLEmitter.Options(multilineScalarStyle: .folded), expectedYAML: expectedYamlFolded)
    }

    // Yams: EncoderTests.testNumberInString
    @Test func numberInString() {
        expectDecode(String.self, from: "'10'", "10")
        expectDecode(String.self, from: "'10.5'", "10.5")

        expectDecode(Int.self, from: "10", 10)
        expectDecode(Double.self, from: "10.5", 10.5)

        withKnownIssue("swift-yaml bug: a quoted scalar ('10') decodes as a number") {
            expectDecodeFails(Int.self, from: "'10'")
            expectDecodeFails(Double.self, from: "'10.5'")
        }
    }

    // Yams: EncoderTests.testValuesInSingleValueContainer
    @Test func valuesInSingleValueContainer() {
        roundTrip(of: true)
        roundTrip(of: false)

        roundTripFixedWidthInteger(Int.self)
        roundTripFixedWidthInteger(Int8.self)
        roundTripFixedWidthInteger(Int16.self)
        roundTripFixedWidthInteger(Int32.self)
        roundTripFixedWidthInteger(Int64.self)
        roundTripFixedWidthInteger(UInt.self)
        roundTripFixedWidthInteger(UInt8.self)
        roundTripFixedWidthInteger(UInt16.self)
        roundTripFixedWidthInteger(UInt32.self)
        roundTripFixedWidthInteger(UInt64.self)

        roundTripFloatingPoint(Float.self)
        roundTripFloatingPoint(Double.self)

        // Yams could not encode an empty string as a document; we can.
        roundTrip(of: "")
        roundTrip(of: "https://apple.com")
    }

    private func roundTripFixedWidthInteger<T: FixedWidthInteger & Codable>(
        _ type: T.Type, sourceLocation: Testing.SourceLocation = #_sourceLocation
    ) {
        roundTrip(of: type.min, sourceLocation: sourceLocation)
        roundTrip(of: type.max, sourceLocation: sourceLocation)
    }

    private func roundTripFloatingPoint<T: FloatingPoint & Codable>(
        _ type: T.Type, sourceLocation: Testing.SourceLocation = #_sourceLocation
    ) {
        roundTrip(of: type.leastNormalMagnitude, sourceLocation: sourceLocation)
        roundTrip(of: type.greatestFiniteMagnitude, sourceLocation: sourceLocation)
        roundTrip(of: type.infinity, sourceLocation: sourceLocation)
    }

    // Yams: EncoderTests.testValuesInKeyedContainer
    @Test func valuesInKeyedContainer() {
        roundTrip(
            of: KeyedSynthesized(
                bool: true, int: .max, int8: .max, int16: .max, int32: .max, int64: .max,
                uint: .max, uint8: .max, uint16: .max, uint32: .max, uint64: .max,
                float: .greatestFiniteMagnitude, double: .greatestFiniteMagnitude, string: "", optionalString: nil,
                url: "https://apple.com"))
    }

    // Yams: EncoderTests.testValuesInUnkeyedContainer
    @Test func valuesInUnkeyedContainer() {
        roundTrip(
            of: Unkeyed(
                bool: true, int: .max, int8: .max, int16: .max, int32: .max, int64: .max,
                uint: .max, uint8: .max, uint16: .max, uint32: .max, uint64: .max,
                float: .greatestFiniteMagnitude, double: .greatestFiniteMagnitude, string: "", optionalString: nil,
                url: "https://apple.com"))
    }

    // Yams: EncoderTests.testDictionary
    @Test func dictionary() throws {
        // https://github.com/jpsim/Yams/issues/99
        let decoded = try YAMLDecoder().decode([String: String].self, from: "'200': ok")
        #expect(decoded == ["200": "ok"])
    }

    // Yams: EncoderTests.testNodeTypeMismatch
    @Test func nodeTypeMismatch() throws {
        // https://github.com/jpsim/Yams/pull/95
        struct Sample: Decodable {
            let values: [String]
        }

        let validYaml = """
            values:
            - hello
            """
        #expect(throws: Never.self) { try YAMLDecoder().decode(Sample.self, from: validYaml) }

        let invalidYamls = [
            // expecting scalar, but mapping instead
            """
            values:
            - hello:
            """,
            // expecting scalar, but sequence instead
            """
            values:
            - [hello1, hello2]
            """,
            // expecting mapping, but scalar instead
            """
            hello
            """,
            // expecting mapping, but sequence instead
            """
            - hello
            """,
            // expecting sequence, but scalar instead
            """
            values: hello
            """,
            // expecting sequence, but mapping instead
            """
            values:
              hello:
            """,
        ]
        for invalidYaml in invalidYamls {
            do {
                _ = try YAMLDecoder().decode(Sample.self, from: invalidYaml)
                Issue.record("expected a type mismatch decoding \(invalidYaml)")
            } catch DecodingError.typeMismatch {
            } catch {
                Issue.record("unexpected error: \(error)")
            }
        }
    }

    // Yams: EncoderTests.testDecodingConcreteTypeParameter
    @Test func decodingConcreteTypeParameter() throws {
        let yaml = try YAMLEncoder().encode(Employee.testValue)
        let decoded = try YAMLDecoder().decode(Employee.self as Person.Type, from: yaml)
        withKnownIssue("swift-yaml bug: decode(_:from:) ignores the dynamic metatype and builds the static type") {
            #expect(type(of: decoded) == Employee.self, "Expected Employee; got \(type(of: decoded))")
        }
    }

    // Yams: EncoderTests.testDecodingAnchors
    @Test func decodingAnchors() throws {
        struct AnchorSample: Decodable {
            struct Host: Decodable {
                let here: Bool
            }

            let host: Host
        }

        let yaml = """
            z: &anchor
              here: true
            host:
              <<: *anchor
            """

        let decoded = try YAMLDecoder().decode(AnchorSample.self, from: yaml)
        #expect(decoded.host.here)
    }

    // Yams: EncoderTests.test_null_yml
    @Test func nullYml() throws {
        let s = """
              n1: ~
              n2: null
              n3: NULL
              n4: Null
              n5:
            """
        struct Test: Decodable {
            let n1: String?
            let n2: String?
            let n3: String?
            let n4: String?
            let n5: String?
        }
        let t = try YAMLDecoder().decode(Test.self, from: s)
        #expect(t.n1 == nil)
        #expect(t.n2 == nil)
        #expect(t.n3 == nil)
        #expect(t.n4 == nil)
        #expect(t.n5 == nil)
    }

    // Yams: EncoderTests.testDecoderMark
    // Yams exposes `decoder.mark`; here the location comes from decoding the `YAMLNode` itself (its `range`).
    @Test func decoderMark() throws {
        let s = """
            map:
              a: Hello
              b: World
            """

        struct Locatable<Value: Decodable>: Decodable {
            let value: Value
            let location: String

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                self.value = try container.decode(Value.self)
                self.location = try container.decode(YAMLNode.self).range?.start.description ?? ""
            }
        }

        struct Root: Decodable {
            let map: Locatable<Map>

            struct Map: Decodable {
                let a: Locatable<String>
                let b: String
            }
        }

        let root = try YAMLDecoder().decode(Locatable<Root>.self, from: s)

        #expect(root.location == "1:1")
        #expect(root.value.map.location == "2:3")
        #expect(root.value.map.value.a.location == "2:6")
    }
}

// MARK: - TopLevelDecoderTests

@Suite struct YamsTopLevelDecoderTests {
    // Yams: TopLevelDecoderTests.testDecodeFromYAMLDecoder
    // Combine's `TopLevelDecoder` is not available; this decodes the same UTF-8 bytes directly.
    @Test func decodeFromYAMLDecoder() throws {
        struct Foo: Decodable {
            var name: String
        }

        let foo = try YAMLDecoder().decode(Foo.self, from: Array("name: Bird".utf8))
        #expect(foo.name == "Bird")
    }

    // Yams: TopLevelDecoderTests.testDecodeOptionalTypes
    @Test func decodeOptionalTypes() throws {
        // Yams' input closes the flow mapping with `}` in column 1. libyaml accepts that, but YAML 1.2 requires flow
        // continuation lines to be indented past the parent block (yaml-test-suite 9C9N), so we reject it and the
        // `}` is indented here.
        #expect(throws: YAMLError.self) {
            try YAMLDecoder().decode(YAMLValue.self, from: "json: {\n  \"FFF\": \"\"\n}\n")
        }
        let yaml = """
            AAA: ''
            BBB:
            CCC: null
            DDD: ~
            EEE: ""
            json: {
              "FFF": "",
              "GGG": "null"
             }
            array:
            - one
            - ''
            - null
            - 'null'
            - '~'
            """

        struct Container: Codable, Equatable {
            struct JSON: Codable, Equatable {
                var FFF: String?
                var GGG: String?
            }

            var AAA: String?
            var BBB: String?
            var CCC: Int?
            var DDD: String?
            var EEE: String?
            var json: JSON
            var array: [String?]
        }

        let container = try YAMLDecoder().decode(Container.self, from: yaml)

        #expect(container.AAA == "")
        #expect(container.BBB == nil)
        #expect(container.CCC == nil)
        #expect(container.DDD == nil)
        #expect(container.EEE == "")
        #expect(container.json.FFF == "")
        #expect(container.json.GGG == "null")
        #expect(container.array == ["one", "", nil, "null", "~"])
    }
}

// MARK: - NodeDecoderTests

@Suite struct YamsNodeDecoderTests {
    // Yams: NodeDecoderTests.testMultiLevelPartialDecode
    @Test func multiLevelPartialDecode() throws {
        let yaml = """
            ---
            topLevel:
              secondLevel:
                desired:
                  name: My Name
                  age: 123
            """

        struct Desired: Decodable {
            var name: String
            var age: Int
        }

        let node = try #require(try YAMLDocument.parse(yaml)?.root)
        let desiredNode = try #require(node["topLevel"]?["secondLevel"]?["desired"])
        let desired = try YAMLDecoder().decode(Desired.self, from: desiredNode)

        #expect(desired.name == "My Name")
        #expect(desired.age == 123)
    }

    // Yams: NodeDecoderTests.testDecodeBools
    @Test func decodeBools() throws {
        let yaml = """
            ---
            topLevel:
              unquotedBool: true
              explicitBool: !!bool true
              explicitStringNotBool: !!str true
              singleQuotedStringNotBool: 'true'
              doubleQuotedStringNotBool: "true"
            """

        struct TopLevel: Decodable {
            var unquotedBool: BoolOrString
            var explicitBool: BoolOrString
            var explicitStringNotBool: BoolOrString
            var singleQuotedStringNotBool: BoolOrString
            var doubleQuotedStringNotBool: BoolOrString
        }

        let node = try #require(try YAMLDocument.parse(yaml)?.root)
        let desiredNode = try #require(node["topLevel"])
        let desired = try YAMLDecoder().decode(TopLevel.self, from: desiredNode)

        #expect(desired.unquotedBool == .bool(true))
        #expect(desired.explicitBool == .bool(true))
        withKnownIssue("swift-yaml bug: !!str / quoted 'true' decodes as Bool") {
            #expect(desired.explicitStringNotBool == .string("true"))
            #expect(desired.singleQuotedStringNotBool == .string("true"))
            #expect(desired.doubleQuotedStringNotBool == .string("true"))
        }
    }
}

private enum BoolOrString: Equatable, Decodable {
    case bool(Bool)
    case string(String)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else {
            self = .string(try container.decode(String.self))
        }
    }
}

// MARK: - DecodableWithConfigurationTests

// Yams: DecodableWithConfigurationTests — `DecodableWithConfiguration` is a Foundation protocol and our decoder has
// no `decode(from:configuration:)`. The equivalent with the standard library is passing the configuration through
// `userInfo`, which is what these ports check.
@Suite struct YamsDecodableWithConfigurationTests {
    fileprivate struct Container: Decodable, Equatable {
        static let configurationKey = CodingUserInfoKey(rawValue: "configuration")!

        struct DecodingConfiguration: Sendable {
            let nonDecodableObject: NonDecodableObject
        }

        struct DecodableObject: Decodable, Equatable {
            var name: String
        }

        struct NonDecodableObject: Equatable, Sendable {
            var property: String
        }

        var decodableObject: DecodableObject?
        var nonDecodableObject: NonDecodableObject

        enum CodingKeys: String, CodingKey {
            case decodableObject
        }

        init(from decoder: any Decoder) throws {
            guard let configuration = decoder.userInfo[Self.configurationKey] as? DecodingConfiguration else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "missing configuration"))
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            decodableObject = try container.decodeIfPresent(DecodableObject.self, forKey: .decodableObject)
            nonDecodableObject = configuration.nonDecodableObject
        }
    }

    // Yams: DecodableWithConfigurationTests.testDecodeWithConfiguration
    @Test func decodeWithConfiguration() throws {
        let yaml = """
            decodableObject:
              name: item1
            """
        let configuration = Container.DecodingConfiguration(nonDecodableObject: .init(property: "value"))
        let decoder = YAMLDecoder(userInfo: [Container.configurationKey: configuration])
        let container = try decoder.decode(Container.self, from: Array(yaml.utf8))

        #expect(container.nonDecodableObject == configuration.nonDecodableObject)
        #expect(container.decodableObject == .init(name: "item1"), "correctly decodes the decodable object")
    }

    // Yams: DecodableWithConfigurationTests.testDecodeWithConfigurationProvider — skipped: needs Foundation's
    // `DecodingConfigurationProviding`; the userInfo route is covered above.
}

// MARK: - ClassReferenceDecodingTests

// Yams' tests encode with redundancy-aliasing strategies (`HashableAliasingStrategy`,
// `StrictEncodableAliasingStrategy`, `YamlAnchorProviding`) and decode with `BasicAliasDereferencingStrategy` to
// check class identity. We have none of those (aliases are expanded, decoded objects never share identity), so each
// port checks what remains meaningful: the value round-trips through our encoder, and Yams' aliased output decodes
// to an equal value. The identity (`===`) assertions are skipped.
@Suite struct YamsClassReferenceDecodingTests {
    // Yams: ClassReferenceDecodingTests.testEncoderAutoAlias_Hashable_duplicateAnchor
    @Test func encoderAutoAliasHashableDuplicateAnchor() throws {
        let simpleStruct = SimpleWithAnchor(nested: .init(stringValue: "it's a value"), intValue: 52)
        let value = [simpleStruct, simpleStruct]
        roundTrip(of: value)
        let decoded = try YAMLDecoder().decode(
            [SimpleWithAnchor].self,
            from: """
                - &simple
                  nested:
                    stringValue: it's a value
                  intValue: 52
                - *simple

                """)
        #expect(decoded == value)
    }

    // Yams: ClassReferenceDecodingTests.testEncoderAutoAlias_Hashable_duplicateAnchor_objectCoalescing
    @Test func encoderAutoAliasHashableDuplicateAnchorObjectCoalescing() throws {
        let value = SimplePair(
            first: SimpleWithAnchor(nested: .init(stringValue: "it's a value"), intValue: 52),
            second: SimpleWithAnchor(nested: .init(stringValue: "it's a value"), intValue: 52))
        roundTrip(of: value)
        let decoded = try YAMLDecoder().decode(
            SimplePair<SimpleWithAnchor, SimpleWithAnchor>.self,
            from: """
                first: &simple
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second: *simple

                """)
        #expect(decoded == value)
    }

    // Yams: ClassReferenceDecodingTests.testEncoderAutoAlias_Hashable_noAnchors
    @Test func encoderAutoAliasHashableNoAnchors() throws {
        let simpleStruct = SimpleWithoutAnchor(nested: .init(stringValue: "it's a value"), intValue: 52)
        let value = [simpleStruct, simpleStruct]
        roundTrip(of: value)
        let decoded = try YAMLDecoder().decode(
            [SimpleWithoutAnchor].self,
            from: """
                - &2
                  nested:
                    stringValue: it's a value
                  intValue: 52
                - *2

                """)
        #expect(decoded == value)
    }

    // Yams: ClassReferenceDecodingTests.testEncoderAutoAlias_Hashable_uniqueAnchor
    @Test func encoderAutoAliasHashableUniqueAnchor() throws {
        let value = SimplePair(
            first: SimpleWithAnchor(nested: .init(stringValue: "it's a value"), intValue: 52),
            second: SimpleWithoutAnchor(nested: .init(stringValue: "it's a value"), intValue: 52))
        roundTrip(of: value)
        let decoded = try YAMLDecoder().decode(
            SimplePair<SimpleWithAnchor, SimpleWithoutAnchor>.self,
            from: """
                first: &simple
                  nested: &2
                    stringValue: it's a value
                  intValue: &4 52
                second:
                  nested: *2
                  intValue: *4

                """)
        #expect(decoded == value)
    }

    // Yams: ClassReferenceDecodingTests.testEncoderAutoAlias_Hashable_noAnchor
    @Test func encoderAutoAliasHashableNoAnchor() throws {
        let value = SimplePair(
            first: SimpleWithoutAnchor2(nested: .init(stringValue: "it's a value"), intValue: 52),
            second: SimpleWithoutAnchor(nested: .init(stringValue: "it's a value"), intValue: 52))
        roundTrip(of: value)
        let decoded = try YAMLDecoder().decode(
            SimplePair<SimpleWithoutAnchor2, SimpleWithoutAnchor>.self,
            from: """
                first:
                  nested: &3
                    stringValue: it's a value
                  intValue: &5 52
                second:
                  nested: *3
                  intValue: *5

                """)
        #expect(decoded == value)
    }

    // Yams: ClassReferenceDecodingTests.testEncoderAutoAlias_StrictEncodable_NoAnchors
    @Test func encoderAutoAliasStrictEncodableNoAnchors() throws {
        let value = SimplePair(
            first: SimpleWithoutAnchor2(nested: .init(stringValue: "it's a value"), intValue: 52),
            second: SimpleWithoutAnchor(nested: .init(stringValue: "it's a value"), intValue: 52))
        roundTrip(of: value)
        let decoded = try YAMLDecoder().decode(
            SimplePair<SimpleWithoutAnchor2, SimpleWithoutAnchor>.self,
            from: """
                first: &2
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second: *2

                """)
        #expect(decoded == value)
        // As in Yams, values decoded from one alias into different types never share identity.
        #expect(decoded.first.nested !== decoded.second.nested)
    }
}

private struct SimplePair<First: SimpleProtocol, Second: SimpleProtocol>: Hashable, Codable {
    let first: First
    let second: Second
}

private final class NestedStruct: Codable, Hashable {
    let stringValue: String

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    static func == (lhs: NestedStruct, rhs: NestedStruct) -> Bool {
        lhs.stringValue == rhs.stringValue
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(stringValue)
    }
}

private protocol SimpleProtocol: Codable, Hashable {
    var nested: NestedStruct { get }
    var intValue: Int { get }
}

/// Yams' version also conforms to `YamlAnchorProviding` (a `yamlAnchor` of "simple"), which we have no counterpart for.
private final class SimpleWithAnchor: SimpleProtocol {
    let nested: NestedStruct
    let intValue: Int

    init(nested: NestedStruct, intValue: Int) {
        self.nested = nested
        self.intValue = intValue
    }

    static func == (lhs: SimpleWithAnchor, rhs: SimpleWithAnchor) -> Bool {
        lhs.nested == rhs.nested && lhs.intValue == rhs.intValue
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(nested)
        hasher.combine(intValue)
    }
}

private final class SimpleWithoutAnchor: SimpleProtocol {
    let nested: NestedStruct
    let intValue: Int

    init(nested: NestedStruct, intValue: Int) {
        self.nested = nested
        self.intValue = intValue
    }

    static func == (lhs: SimpleWithoutAnchor, rhs: SimpleWithoutAnchor) -> Bool {
        lhs.nested == rhs.nested && lhs.intValue == rhs.intValue
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(nested)
        hasher.combine(intValue)
    }
}

private final class SimpleWithoutAnchor2: SimpleProtocol {
    let nested: NestedStruct
    let intValue: Int
    let unrelatedValue: String?

    init(nested: NestedStruct, intValue: Int, unrelatedValue: String? = nil) {
        self.nested = nested
        self.intValue = intValue
        self.unrelatedValue = unrelatedValue
    }

    static func == (lhs: SimpleWithoutAnchor2, rhs: SimpleWithoutAnchor2) -> Bool {
        lhs.nested == rhs.nested && lhs.intValue == rhs.intValue && lhs.unrelatedValue == rhs.unrelatedValue
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(nested)
        hasher.combine(intValue)
        hasher.combine(unrelatedValue)
    }
}

// MARK: - Helpers (from Yams' EncoderTests / TestHelper)

/// Encodes `value`, optionally compares the text with `expectedYAML`, decodes it back and compares with `value`.
@discardableResult
private func roundTrip<T: Codable & Equatable>(
    of value: T,
    options: YAMLEmitter.Options = .default,
    decoder: YAMLDecoder = YAMLDecoder(),
    expectedYAML: String? = nil,
    sourceLocation: Testing.SourceLocation = #_sourceLocation
) -> T? {
    do {
        let produced = try YAMLEncoder(options: options).encode(value)
        if let expectedYAML {
            #expect("\n" + produced == "\n" + expectedYAML, sourceLocation: sourceLocation)
        }
        let decoded = try decoder.decode(T.self, from: produced)
        #expect(decoded == value, "\(T.self) did not round-trip to an equal value", sourceLocation: sourceLocation)
        return decoded
    } catch {
        Issue.record("Round trip of \(T.self) failed with error: \(error)", sourceLocation: sourceLocation)
        return nil
    }
}

private func expectDecode<T: Decodable & Equatable>(
    _ type: T.Type, from yaml: String, _ expected: T, sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
    do {
        let decoded = try YAMLDecoder().decode(T.self, from: yaml)
        #expect(decoded == expected, "\(T.self) did not decode properly", sourceLocation: sourceLocation)
    } catch {
        Issue.record("Decoding \(T.self) failed with error: \(error)", sourceLocation: sourceLocation)
    }
}

private func expectDecodeFails<T: Decodable>(
    _ type: T.Type, from yaml: String, sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
    do {
        _ = try YAMLDecoder().decode(T.self, from: yaml)
        Issue.record("Decoding \(T.self) from \(yaml) did not fail as expected", sourceLocation: sourceLocation)
    } catch is DecodingError {
    } catch {
        Issue.record("Decoding \(T.self) failed in an unexpected way: \(error)", sourceLocation: sourceLocation)
    }
}

/// Compares coding paths by `intValue` and `stringValue`, except for sequence indices: Yams (like JSONEncoder) names
/// them "Index 0", we name them "0", so only their `intValue` is compared.
private func expectEqualPaths(
    _ lhs: [any CodingKey], _ rhs: [any CodingKey], _ prefix: String,
    sourceLocation: Testing.SourceLocation = #_sourceLocation
) {
    guard lhs.count == rhs.count else {
        Issue.record("\(prefix) [CodingKey].count mismatch: \(lhs.count) != \(rhs.count)", sourceLocation: sourceLocation)
        return
    }
    for (key1, key2) in zip(lhs, rhs) {
        #expect(key1.intValue == key2.intValue, "\(prefix) CodingKey.intValue mismatch", sourceLocation: sourceLocation)
        if !(key2 is IndexKey) {
            #expect(
                key1.stringValue == key2.stringValue, "\(prefix) CodingKey.stringValue mismatch",
                sourceLocation: sourceLocation)
        }
    }
}

// MARK: - Empty Types

private struct EmptyStruct: Codable, Equatable {}

private final class EmptyClass: Codable, Equatable {
    static func == (_ lhs: EmptyClass, _ rhs: EmptyClass) -> Bool { true }
}

// MARK: - Single-Value Types

/// A simple on-off switch type that encodes as a single Bool value.
private enum Switch: Codable {
    case off
    case on

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = try container.decode(Bool.self) ? .on : .off
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self == .on)
    }
}

/// A simple timestamp type that encodes as a single Double value.
private struct Timestamp: Codable, Equatable {
    let value: Double

    init(_ value: Double) {
        self.value = value
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try container.decode(Double.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self.value)
    }
}

/// A simple referential counter type that encodes as a single Int value.
private final class Counter: Codable, Equatable {
    var count: Int = 0

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        count = try container.decode(Int.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self.count)
    }

    static func == (lhs: Counter, rhs: Counter) -> Bool {
        lhs === rhs || lhs.count == rhs.count
    }
}

// MARK: - Structured Types

/// A simple address type that encodes as a dictionary of values.
private struct Address: Codable, Equatable {
    let street: String
    let city: String
    let state: String
    let zipCode: Int
    let country: String

    static var testValue: Address {
        Address(street: "1 Infinite Loop", city: "Cupertino", state: "CA", zipCode: 95014, country: "United States")
    }
}

/// A simple person class that encodes as a dictionary of values.
private class Person: Codable, Equatable {
    let name: String
    let email: String
    let website: String?

    init(name: String, email: String, website: String? = nil) {
        self.name = name
        self.email = email
        self.website = website
    }

    func isEqual(_ other: Person) -> Bool {
        name == other.name && email == other.email && website == other.website
    }

    static func == (_ lhs: Person, _ rhs: Person) -> Bool {
        lhs.isEqual(rhs)
    }

    class var testValue: Person {
        Person(name: "Johnny Appleseed", email: "appleseed@apple.com")
    }
}

/// A class which shares its encoder and decoder with its superclass.
private final class Employee: Person {
    let id: Int

    init(name: String, email: String, website: String? = nil, id: Int) {
        self.id = id
        super.init(name: name, email: email, website: website)
    }

    enum CodingKeys: String, CodingKey {
        case id
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        try super.init(from: decoder)
    }

    override func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try super.encode(to: encoder)
    }

    override func isEqual(_ other: Person) -> Bool {
        if let employee = other as? Employee {
            guard self.id == employee.id else { return false }
        }
        return super.isEqual(other)
    }

    override class var testValue: Employee {
        Employee(name: "Johnny Appleseed", email: "appleseed@apple.com", id: 42)
    }
}

/// A simple company struct which encodes as a dictionary of nested values.
private struct Company: Codable, Equatable {
    let address: Address
    var employees: [Employee]

    static var testValue: Company {
        Company(address: Address.testValue, employees: [Employee.testValue])
    }
}

/// An enum type which decodes from Bool?.
private enum EnhancedBool: Codable {
    case `true`
    case `false`
    case fileNotFound

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .fileNotFound
        } else {
            self = try container.decode(Bool.self) ? .true : .false
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .true: try container.encode(true)
        case .false: try container.encode(false)
        case .fileNotFound: try container.encodeNil()
        }
    }
}

/// A type which encodes as an array directly through a single value container.
private struct Numbers: Codable, Equatable {
    var values = [4, 8, 15, 16, 23, 42]

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let decodedValues = try container.decode([Int].self)
        guard decodedValues == values else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "The Numbers are wrong!"))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    static var testValue: Numbers { Numbers() }
}

/// A type which encodes as a dictionary directly through a single value container.
private final class Mapping: Codable, Equatable {
    let values: [String: String]

    init(values: [String: String]) {
        self.values = values
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        values = try container.decode([String: String].self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    static func == (_ lhs: Mapping, _ rhs: Mapping) -> Bool {
        lhs === rhs || lhs.values == rhs.values
    }

    static var testValue: Mapping {
        Mapping(values: ["Apple": "http://apple.com", "localhost": "http://127.0.0.1"])
    }
}

private struct NestedContainersTestType: Codable, Equatable {
    let testSuperCoder: Bool

    init(testSuperCoder: Bool = false) {
        self.testSuperCoder = testSuperCoder
    }

    private enum TopLevelCodingKeys: Int, CodingKey {
        case testSuperCoder
        case a
        case b
        case c
    }

    private enum IntermediateCodingKeys: Int, CodingKey {
        case one
        case two
    }

    func encode(to encoder: any Encoder) throws {
        var topLevelContainer = encoder.container(keyedBy: TopLevelCodingKeys.self)
        try topLevelContainer.encode(testSuperCoder, forKey: .testSuperCoder)

        if self.testSuperCoder {
            expectEqualPaths(encoder.codingPath, [], "Top-level Encoder's codingPath changed.")
            expectEqualPaths(topLevelContainer.codingPath, [], "New first-level keyed container has non-empty codingPath.")

            let superEncoder = topLevelContainer.superEncoder(forKey: .a)
            expectEqualPaths(encoder.codingPath, [], "Top-level Encoder's codingPath changed.")
            expectEqualPaths(topLevelContainer.codingPath, [], "First-level keyed container's codingPath changed.")
            expectEqualPaths(superEncoder.codingPath, [TopLevelCodingKeys.a], "New superEncoder had unexpected codingPath.")
            testNestedContainers(in: superEncoder, baseCodingPath: [TopLevelCodingKeys.a])
        } else {
            testNestedContainers(in: encoder, baseCodingPath: [])
        }
    }

    func testNestedContainers(in encoder: any Encoder, baseCodingPath: [any CodingKey]) {
        expectEqualPaths(encoder.codingPath, baseCodingPath, "New encoder has non-empty codingPath.")

        // codingPath should not change upon fetching a non-nested container.
        var firstLevelContainer = encoder.container(keyedBy: TopLevelCodingKeys.self)
        expectEqualPaths(encoder.codingPath, baseCodingPath, "Top-level Encoder's codingPath changed.")
        expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "New first-level keyed container has non-empty codingPath.")

        // Nested Keyed Container
        do {
            // Nested container for key should have a new key pushed on.
            var secondLevelContainer = firstLevelContainer.nestedContainer(keyedBy: IntermediateCodingKeys.self, forKey: .a)
            expectEqualPaths(encoder.codingPath, baseCodingPath, "Top-level Encoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.a], "New second-level keyed container had unexpected codingPath.")

            // Inserting a keyed container should not change existing coding paths.
            let thirdLevelContainerKeyed = secondLevelContainer.nestedContainer(keyedBy: IntermediateCodingKeys.self, forKey: .one)
            expectEqualPaths(encoder.codingPath, baseCodingPath, "Top-level Encoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.a], "Second-level keyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerKeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.a, IntermediateCodingKeys.one], "New third-level keyed container had unexpected codingPath.")

            // Inserting an unkeyed container should not change existing coding paths.
            let thirdLevelContainerUnkeyed = secondLevelContainer.nestedUnkeyedContainer(forKey: .two)
            expectEqualPaths(encoder.codingPath, baseCodingPath + [], "Top-level Encoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath + [], "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.a], "Second-level keyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerUnkeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.a, IntermediateCodingKeys.two], "New third-level unkeyed container had unexpected codingPath.")
        }

        // Nested Unkeyed Container
        do {
            // Nested container for key should have a new key pushed on.
            var secondLevelContainer = firstLevelContainer.nestedUnkeyedContainer(forKey: .b)
            expectEqualPaths(encoder.codingPath, baseCodingPath, "Top-level Encoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.b], "New second-level keyed container had unexpected codingPath.")

            // Appending a keyed container should not change existing coding paths.
            let thirdLevelContainerKeyed = secondLevelContainer.nestedContainer(keyedBy: IntermediateCodingKeys.self)
            expectEqualPaths(encoder.codingPath, baseCodingPath, "Top-level Encoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.b], "Second-level unkeyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerKeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.b, IndexKey(0)], "New third-level keyed container had unexpected codingPath.")

            // Appending an unkeyed container should not change existing coding paths.
            let thirdLevelContainerUnkeyed = secondLevelContainer.nestedUnkeyedContainer()
            expectEqualPaths(encoder.codingPath, baseCodingPath, "Top-level Encoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.b], "Second-level unkeyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerUnkeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.b, IndexKey(1)], "New third-level unkeyed container had unexpected codingPath.")
        }
    }

    init(from decoder: any Decoder) throws {
        let topLevelContainer = try decoder.container(keyedBy: TopLevelCodingKeys.self)
        testSuperCoder = try topLevelContainer.decode(Bool.self, forKey: .testSuperCoder)
        if self.testSuperCoder {
            expectEqualPaths(decoder.codingPath, [], "Top-level Decoder's codingPath changed.")
            expectEqualPaths(topLevelContainer.codingPath, [], "New first-level keyed container has non-empty codingPath.")

            let superDecoder = try topLevelContainer.superDecoder(forKey: .a)
            expectEqualPaths(decoder.codingPath, [], "Top-level Decoder's codingPath changed.")
            expectEqualPaths(topLevelContainer.codingPath, [], "First-level keyed container's codingPath changed.")
            expectEqualPaths(superDecoder.codingPath, [TopLevelCodingKeys.a], "New superDecoder had unexpected codingPath.")
            try testNestedContainers(in: superDecoder, baseCodingPath: [TopLevelCodingKeys.a])
        } else {
            try testNestedContainers(in: decoder, baseCodingPath: [])
        }
    }

    func testNestedContainers(in decoder: any Decoder, baseCodingPath: [any CodingKey]) throws {
        expectEqualPaths(decoder.codingPath, baseCodingPath, "New decoder has non-empty codingPath.")

        // codingPath should not change upon fetching a non-nested container.
        let firstLevelContainer = try decoder.container(keyedBy: TopLevelCodingKeys.self)
        expectEqualPaths(decoder.codingPath, baseCodingPath, "Top-level Decoder's codingPath changed.")
        expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "New first-level keyed container has non-empty codingPath.")

        // Nested Keyed Container
        do {
            // Nested container for key should have a new key pushed on.
            let secondLevelContainer = try firstLevelContainer.nestedContainer(keyedBy: IntermediateCodingKeys.self, forKey: .a)
            expectEqualPaths(decoder.codingPath, baseCodingPath, "Top-level Decoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.a], "New second-level keyed container had unexpected codingPath.")

            // Inserting a keyed container should not change existing coding paths.
            let thirdLevelContainerKeyed = try secondLevelContainer.nestedContainer(keyedBy: IntermediateCodingKeys.self, forKey: .one)
            expectEqualPaths(decoder.codingPath, baseCodingPath, "Top-level Decoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.a], "Second-level keyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerKeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.a, IntermediateCodingKeys.one], "New third-level keyed container had unexpected codingPath.")

            // Inserting an unkeyed container should not change existing coding paths.
            let thirdLevelContainerUnkeyed = try secondLevelContainer.nestedUnkeyedContainer(forKey: .two)
            expectEqualPaths(decoder.codingPath, baseCodingPath + [], "Top-level Decoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath + [], "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.a], "Second-level keyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerUnkeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.a, IntermediateCodingKeys.two], "New third-level unkeyed container had unexpected codingPath.")
        }

        // Nested Unkeyed Container
        do {
            // Nested container for key should have a new key pushed on.
            var secondLevelContainer = try firstLevelContainer.nestedUnkeyedContainer(forKey: .b)
            expectEqualPaths(decoder.codingPath, baseCodingPath, "Top-level Decoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.b], "New second-level keyed container had unexpected codingPath.")

            // Appending a keyed container should not change existing coding paths.
            let thirdLevelContainerKeyed = try secondLevelContainer.nestedContainer(keyedBy: IntermediateCodingKeys.self)
            expectEqualPaths(decoder.codingPath, baseCodingPath, "Top-level Decoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.b], "Second-level unkeyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerKeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.b, IndexKey(0)], "New third-level keyed container had unexpected codingPath.")

            // Appending an unkeyed container should not change existing coding paths.
            let thirdLevelContainerUnkeyed = try secondLevelContainer.nestedUnkeyedContainer()
            expectEqualPaths(decoder.codingPath, baseCodingPath, "Top-level Decoder's codingPath changed.")
            expectEqualPaths(firstLevelContainer.codingPath, baseCodingPath, "First-level keyed container's codingPath changed.")
            expectEqualPaths(secondLevelContainer.codingPath, baseCodingPath + [TopLevelCodingKeys.b], "Second-level unkeyed container's codingPath changed.")
            expectEqualPaths(thirdLevelContainerUnkeyed.codingPath, baseCodingPath + [TopLevelCodingKeys.b, IndexKey(1)], "New third-level unkeyed container had unexpected codingPath.")
        }
    }
}

// MARK: - Helper Types

/// Encodes a `YAMLTimestamp` as a `!!timestamp` node and decodes it from the node's text.
private struct TimestampBox: Codable, Equatable {
    let timestamp: YAMLTimestamp

    init(_ timestamp: YAMLTimestamp) {
        self.timestamp = timestamp
    }

    init(from decoder: any Decoder) throws {
        let node = try decoder.singleValueContainer().decode(YAMLNode.self)
        guard let text = node.scalar, let timestamp = YAMLTimestamp(text) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "expected a timestamp"))
        }
        self.timestamp = timestamp
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(YAMLNode(timestamp.description, tag: .timestamp))
    }
}

/// The expected key of a sequence element (Yams' `_TestKey(index:)`).
private struct IndexKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) { return nil }

    init?(intValue: Int) { self.init(intValue) }

    init(_ index: Int) {
        self.stringValue = "Index \(index)"
        self.intValue = index
    }
}

/// Wraps a type T so that it can be encoded at the top level of a payload.
private struct TopLevelWrapper<T: Codable & Equatable>: Codable, Equatable {
    let value: T

    init(_ value: T) {
        self.value = value
    }
}

/// Wraps a type T (as T?) so that it can be encoded at the top level of a payload.
private struct OptionalTopLevelWrapper<T: Codable & Equatable>: Codable, Equatable {
    let value: T?

    init(_ value: T) {
        self.value = value
    }

    // Encodes with `encode(_:forKey:)` instead of `encodeIfPresent(_:forKey:)`.
    private enum CodingKeys: String, CodingKey {
        case value
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try container.decode(T?.self, forKey: .value)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(value, forKey: .value)
    }
}

/// Coder supported types in KeyedContainer (`url` is a `String` here).
private struct KeyedSynthesized: Codable, Equatable {
    var bool: Bool = true
    let int: Int
    let int8: Int8
    let int16: Int16
    let int32: Int32
    let int64: Int64
    let uint: UInt
    let uint8: UInt8
    let uint16: UInt16
    let uint32: UInt32
    let uint64: UInt64
    let float: Float
    let double: Double
    let string: String
    let optionalString: String?
    let url: String
}

/// Coder supported types in UnkeyedContainer (`url` is a `String` here).
private struct Unkeyed: Codable, Equatable {
    let bool: Bool
    let int: Int
    let int8: Int8
    let int16: Int16
    let int32: Int32
    let int64: Int64
    let uint: UInt
    let uint8: UInt8
    let uint16: UInt16
    let uint32: UInt32
    let uint64: UInt64
    let float: Float
    let double: Double
    let string: String
    let optionalString: String?
    let url: String

    init(
        bool: Bool, int: Int, int8: Int8, int16: Int16, int32: Int32, int64: Int64,
        uint: UInt, uint8: UInt8, uint16: UInt16, uint32: UInt32, uint64: UInt64,
        float: Float, double: Double, string: String, optionalString: String?, url: String
    ) {
        self.bool = bool
        self.int = int
        self.int8 = int8
        self.int16 = int16
        self.int32 = int32
        self.int64 = int64
        self.uint = uint
        self.uint8 = uint8
        self.uint16 = uint16
        self.uint32 = uint32
        self.uint64 = uint64
        self.float = float
        self.double = double
        self.string = string
        self.optionalString = optionalString
        self.url = url
    }

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        bool = try container.decode(Bool.self)
        int = try container.decode(Int.self)
        int8 = try container.decode(Int8.self)
        int16 = try container.decode(Int16.self)
        int32 = try container.decode(Int32.self)
        int64 = try container.decode(Int64.self)
        uint = try container.decode(UInt.self)
        uint8 = try container.decode(UInt8.self)
        uint16 = try container.decode(UInt16.self)
        uint32 = try container.decode(UInt32.self)
        uint64 = try container.decode(UInt64.self)
        float = try container.decode(Float.self)
        double = try container.decode(Double.self)
        string = try container.decode(String.self)
        optionalString = try container.decode(String?.self)
        url = try container.decode(String.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(bool)
        try container.encode(int)
        try container.encode(int8)
        try container.encode(int16)
        try container.encode(int32)
        try container.encode(int64)
        try container.encode(uint)
        try container.encode(uint8)
        try container.encode(uint16)
        try container.encode(uint32)
        try container.encode(uint64)
        try container.encode(float)
        try container.encode(double)
        try container.encode(string)
        try container.encode(optionalString)
        try container.encode(url)
    }
}
