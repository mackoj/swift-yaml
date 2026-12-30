import Testing
import YAML

private struct Address: Codable, Equatable {
    var street: String
    var zip: Int?
}

private struct Person: Codable, Equatable {
    enum Role: String, Codable { case admin, user }
    var name: String
    var age: Int
    var height: Double
    var active: Bool
    var role: Role
    var tags: [String]
    var address: Address
    var nickname: String?
    var scores: [String: Int]
}

@Suite struct YAMLCodingTests {
    let yaml = """
        name: Ada
        age: 36
        height: 1.65
        active: true
        role: admin
        tags: [math, "engines"]
        address:
          street: 1 Analytical Way
        scores: {chess: 3}
        """

    @Test func decodesStructs() throws {
        let person = try YAML.Decoder().decode(Person.self, from: yaml)
        #expect(person.name == "Ada")
        #expect(person.age == 36)
        #expect(person.height == 1.65)
        #expect(person.active)
        #expect(person.role == .admin)
        #expect(person.tags == ["math", "engines"])
        #expect(person.address == Address(street: "1 Analytical Way", zip: nil))
        #expect(person.nickname == nil)
        #expect(person.scores == ["chess": 3])
    }

    @Test func roundTripsThroughEncoder() throws {
        let person = try YAML.Decoder().decode(Person.self, from: yaml)
        let text = try YAML.Encoder().encode(person)
        #expect(try YAML.Decoder().decode(Person.self, from: text) == person)
    }

    @Test func encodesReadableYAML() throws {
        let text = try YAML.Encoder().encode(Address(street: "Main", zip: 75001))
        #expect(text == "street: Main\nzip: 75001\n")
    }

    @Test func sortKeysAppliesToEncodedValues() throws {
        var options = YAML.Emitter.Options()
        options.sortKeys = true
        let text = try YAML.Encoder(options: options).encode(["b": 1, "a": 2])
        #expect(text == "a: 2\nb: 1\n")
    }

    @Test func stringsThatLookLikeOtherTypesAreQuoted() throws {
        let values = ["true", "null", "1.0", "yes", "~", ""]
        let text = try YAML.Encoder().encode(values)
        #expect(try YAML.Decoder().decode([String].self, from: text) == values)
        #expect(try YAML.Value(parsing: text) == .sequence(values.map { .string($0) }))
    }

    @Test func decodesStringFromAnyScalar() throws {
        #expect(try YAML.Decoder().decode([String].self, from: "[1, true, ~x]") == ["1", "true", "~x"])
    }

    @Test func mergeKeysApplyToKeyedContainers() throws {
        let text = """
            base: &base {street: Old, zip: 1}
            home:
              <<: *base
              street: New
            """
        let decoded = try YAML.Decoder().decode([String: Address].self, from: text)
        #expect(decoded["home"] == Address(street: "New", zip: 1))
    }

    @Test func typeMismatchesAreReported() {
        #expect(throws: DecodingError.self) {
            try YAML.Decoder().decode(Address.self, from: "street: x\nzip: nope")
        }
        #expect(throws: DecodingError.self) {
            try YAML.Decoder().decode(Address.self, from: "zip: 1")
        }
        #expect(throws: (any Error).self) {
            try YAML.Decoder().decode(Address.self, from: "street: [")
        }
    }

    @Test func decodersReportTheirCodingPath() throws {
        // Given a type that records the path of each level, nested under a key and an index
        struct PathRecorder: Decodable {
            let paths: [String]
            init(from decoder: any Decoder) throws {
                var paths = [describe(decoder.codingPath)]
                var sequence = try decoder.unkeyedContainer()
                paths.append(describe(sequence.codingPath))
                let mapping = try sequence.nestedContainer(keyedBy: Key.self)
                paths.append(describe(mapping.codingPath))
                paths.append(describe(try mapping.superDecoder(forKey: Key(stringValue: "leaf")).codingPath))
                self.paths = paths
            }
        }
        struct Outer: Decodable { let items: [PathRecorder] }

        // When it is decoded
        let outer = try YAML.Decoder().decode(Outer.self, from: "items:\n  - [{leaf: 1}]\n  - [{leaf: 2}]")

        // Then each level sees the path down to it
        #expect(outer.items[1].paths == ["items/1", "items/1", "items/1/0", "items/1/0/leaf"])
    }

    @Test func errorsReportTheCodingPath() throws {
        // Given a fault deep inside sequences and mappings
        struct Review: Decodable { let stars: Int }
        struct Book: Decodable { let reviews: [Review] }

        // When it is decoded
        let error = try #require(throws: DecodingError.self) {
            try YAML.Decoder().decode([Book].self, from: "- reviews: [{stars: 5}, {stars: many}]")
        }

        // Then the error carries the path to the fault
        guard case .typeMismatch(_, let context) = error else {
            Issue.record("\(error)")
            return
        }
        #expect(describe(context.codingPath) == "0/reviews/1/stars")
    }

    @Test func nilPropertiesAreLeftOutUnlessAskedFor() throws {
        // Given a model with absent optionals, one of them a nested type
        let address = Address(street: "1 Analytical Way", zip: nil)
        struct Wrapper: Encodable {
            var address: Address?
            var count: Int?
        }

        // Then the default leaves them out, and `.null` writes them as nulls
        #expect(try YAML.Encoder().encode(address) == "street: 1 Analytical Way\n")
        var encoder = YAML.Encoder()
        encoder.nilEncoding = .null
        #expect(try encoder.encode(address) == "street: 1 Analytical Way\nzip: null\n")
        #expect(try encoder.encode(Wrapper()) == "address: null\ncount: null\n")
        #expect(try encoder.encode(Wrapper(address: address, count: 2)).contains("count: 2"))
    }

    @Test func errorsCarryTheirSourceLocation() throws {
        // Given a scalar of the wrong type, a missing key and a short sequence
        let mismatch = try #require(throws: DecodingError.self) {
            try YAML.Decoder().decode(Address.self, from: "street: x\nzip: nope")
        }
        let missing = try #require(throws: DecodingError.self) {
            try YAML.Decoder().decode([Address].self, from: "- street: x\n- zip: 1")
        }

        // Then each carries a YAML.Error with the location of the node at fault
        guard case .typeMismatch(_, let mismatchContext) = mismatch, case .keyNotFound(_, let missingContext) = missing
        else {
            Issue.record("\(mismatch), \(missing)")
            return
        }
        let wrongType = try #require(mismatchContext.underlyingError as? YAML.Error)
        #expect(wrongType.kind == .constructor)
        #expect(wrongType.location?.line == 2)
        #expect(wrongType.location?.column == 6)
        #expect(wrongType.message.contains("'nope'"))
        let noKey = try #require(missingContext.underlyingError as? YAML.Error)
        #expect(noKey.location?.line == 2)
        #expect(noKey.location?.column == 3)
    }

    @Test func decodesYAMLValueAndNode() throws {
        let value = try YAML.Decoder().decode(YAML.Value.self, from: "a: [1, 2.5, null]")
        #expect(value == ["a": [1, 2.5, nil]])
        let node = try YAML.Decoder().decode(YAML.Node.self, from: "a: 1")
        #expect(node["a"]?.scalar == "1")
    }

    @Test func binaryRoundTrips() throws {
        let bytes: [UInt8] = [0, 1, 2, 250, 255]
        let decoded = try YAML.Decoder().decode([UInt8].self, from: "!!binary AAEC+v8=")
        #expect(decoded == bytes)
    }

    @Test func yamlValueIsCodable() throws {
        let value: YAML.Value = ["x": [1, "two", true, nil]]
        let text = try YAML.Encoder().encode(value)
        #expect(try YAML.Decoder().decode(YAML.Value.self, from: text) == value)
    }
}

@Suite struct FragmentTests {
    @Test func aliasFragmentsSearchTheStream() throws {
        let documents = try YAML.Document.parseAll(
            """
            %YAML 1.2
            ---
            one: &foo scalar
            two: &bar
              - some
            ...
            %YAML 1.2
            ---
            &document_2
            one: &foo [a, sequence]
            """)
        #expect(try YAML.Document.node(atFragment: "#*foo", in: documents).scalar == "scalar")
        let second = try YAML.Document.node(atFragment: "*document_2", in: documents)
        #expect(second["one"]?[1]?.scalar == "sequence")
        #expect(throws: YAML.Error.self) { try YAML.Document.node(atFragment: "#*missing", in: documents) }
        #expect(throws: YAML.Error.self) { try YAML.Document.node(atFragment: "#/one", in: documents) }
    }

    @Test func jsonPointersTraverseAliasesAndMerges() throws {
        let document = try #require(
            try YAML.Document.parse(
                """
                %YAML 1.1
                ---
                the-viceroys: &v
                  title: The Viceroys
                  author: {given_name: Federico}
                book:
                  <<: *v
                  title: The Illusion
                "a/b~c": [x, y]
                0: number key
                """))
        #expect(try document.node(atFragment: "#/book/author/given_name").scalar == "Federico")
        #expect(try document.node(atFragment: "#/book/title").scalar == "The Illusion")
        #expect(throws: YAML.Error.self) { try document.node(atFragment: "#/book/<<") }
        #expect(try document.node(atFragment: "#/a~1b~0c/1").scalar == "y")
        #expect(try document.node(atFragment: "#/a~1b~0c/0").scalar == "x")
        #expect(try document.node(atFragment: "").mapping?.count == 4)
        #expect(throws: YAML.Error.self) { try document.node(atFragment: "#/0") }
        #expect(throws: YAML.Error.self) { try document.node(atFragment: "#/a~1b~0c/01") }
        #expect(throws: YAML.Error.self) { try document.node(atFragment: "#/book/title/x") }
        #expect(throws: YAML.Error.self) { try document.node(atFragment: "#nope") }
    }

    @Test func fragmentsArePercentDecoded() throws {
        let document = try #require(try YAML.Document.parse("caf\u{E9}: ok"))
        #expect(try document.node(atFragment: "#/caf%C3%A9").scalar == "ok")
        #expect(throws: YAML.Error.self) { try document.node(atFragment: "#/%ZZ") }
    }

    @Test func anIntegralFloatIsNotAnInteger() throws {
        // Given floats whose value is a whole number
        // Then they don't decode as integers, so a type that tries Int before Double keeps them floats
        #expect(throws: DecodingError.self) { try YAML.Decoder().decode(Int.self, from: "10.0") }
        #expect(throws: DecodingError.self) { try YAML.Decoder().decode(Int.self, from: "1e3") }
        #expect(try YAML.Decoder().decode(Double.self, from: "10.0") == 10)
        #expect(try YAML.Decoder().decode(UInt64.self, from: "18446744073709551615") == .max)
        #expect(try YAML.Decoder().decode([Number].self, from: "[10.0, 10]") == [.double(10), .int(10)])
    }

    @Test func anIntegralFloatIsAnIntegerWhenLenient() throws {
        // Given the lenient option
        let decoder = YAML.Decoder(options: YAML.Options(lenientIntegers: true))

        // Then a whole-number float decodes as an integer, and a fractional one still doesn't
        #expect(try decoder.decode(Int.self, from: "10.0") == 10)
        #expect(try decoder.decode(Int.self, from: "1e3") == 1000)
        #expect(throws: DecodingError.self) { try decoder.decode(Int.self, from: "10.5") }
        #expect(throws: DecodingError.self) { try decoder.decode(UInt8.self, from: "300.0") }
    }
}

/// A value that, like many JSON-like types, tries `Int` before `Double`.
private enum Number: Decodable, Equatable {
    case int(Int)
    case double(Double)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            self = .int(int)
        } else {
            self = .double(try container.decode(Double.self))
        }
    }
}

/// A coding path as text, `0/reviews/1/stars`.
private func describe(_ path: [any CodingKey]) -> String {
    path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: "/")
}

private struct Key: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
