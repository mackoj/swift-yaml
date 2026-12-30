#if Serialization
import Serialization
import Testing
import YAML
import YAMLSerialization

@CommonSerializable @CommonDeserializable
private struct Service: Codable, Equatable {
    let name: String
    let replicas: Int
    let ports: [Int]
    let ratio: Double
    let enabled: Bool
    let owner: String?
    let labels: [String: String]
    let limits: Limits
}

@CommonSerializable @CommonDeserializable
private struct Limits: Codable, Equatable {
    let cpu: Double
    let memory: String
}

@CommonSerializable @CommonDeserializable
private enum Shape: Codable, Equatable {
    case circle(radius: Double)
    case point
}

@CommonSerializable @CommonDeserializable
private struct Drawing: Equatable {
    let shapes: [Shape]
}

@CommonSerializable @CommonDeserializable
private struct Big: Equatable {
    let signed: Int128
    let unsigned: UInt128
}

@CommonSerializable @CommonDeserializable
private struct Counter: Equatable {
    let count: Int
}

@CommonSerializable @CommonDeserializable
private struct Connection: Equatable {
    let adapter: String
    let host: String
    let database: String
}

/// Decodable only: it goes through `YAMLDecoder`.
private struct Version: Codable, Equatable {
    let major: Int
    let minor: Int
}

@CommonSerializable @CommonDeserializable
private struct Release: Equatable {
    let version: Version
}

private struct LegacyFlag: Codable, Equatable {
    let enabled: Bool
    let mode: Int
}

@CommonSerializable @CommonDeserializable
private struct FlagWrapper: Equatable {
    let flag: LegacyFlag
}

private struct Blob: CommonSerializable, CommonDeserializable, Equatable {
    let bytes: [UInt8]

    func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    )
        throws(SerializationError)
    {
        try serializer.serializeBytes(bytes)
    }

    static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    )
        throws(DeserializationError) -> Self
    {
        try Self(bytes: deserializer.deserializeBytes(Visitor()))
    }

    private struct Visitor: DeserializationBytesVisitor {
        typealias DeserializedValue = [UInt8]

        func visitBytes(_ span: RawSpan) throws(DeserializationError) -> [UInt8] {
            span.withUnsafeBytes { unsafe Array($0) }
        }
    }
}

private struct Dynamic: CommonDeserializable, Equatable {
    let kind: String

    static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        try deserializer.deserializeAny(Visitor())
    }

    private struct Visitor: CommonDeserializationVisitor {
        typealias DeserializedValue = Dynamic

        func visit(_ value: Bool) throws(DeserializationError) -> Dynamic { Dynamic(kind: "bool") }
        func visit(_ value: Int64) throws(DeserializationError) -> Dynamic { Dynamic(kind: "int") }
        func visit(_ value: Int128) throws(DeserializationError) -> Dynamic { Dynamic(kind: "int128") }
        func visit(_ value: UInt128) throws(DeserializationError) -> Dynamic { Dynamic(kind: "uint128") }
        func visitString(_ value: String) throws(DeserializationError) -> Dynamic { Dynamic(kind: "string") }
        func visitNone() throws(DeserializationError) -> Dynamic { Dynamic(kind: "null") }

        func visit(
            deserializer: inout some CommonDictionaryDeserializer & ~Copyable & ~Escapable
        ) throws(DeserializationError) -> Dynamic {
            while try deserializer.nextKey() != nil {
                try deserializer.nextValue().skip()
            }
            return Dynamic(kind: "mapping")
        }

        func visit(
            deserializer: inout some CommonArrayDeserializer & ~Copyable & ~Escapable
        ) throws(DeserializationError) -> Dynamic {
            while let element = try deserializer.nextElement() { try element.skip() }
            return Dynamic(kind: "sequence")
        }
    }
}

private let serviceYAML = """
    name: web
    replicas: 3
    ports: [80, 443]
    ratio: 0.5
    enabled: true
    owner: ~
    labels: {tier: frontend, team: platform}
    limits:
      cpu: 1.5
      memory: 512Mi
    """

private let service = Service(
    name: "web", replicas: 3, ports: [80, 443], ratio: 0.5, enabled: true, owner: nil,
    labels: ["tier": "frontend", "team": "platform"], limits: Limits(cpu: 1.5, memory: "512Mi"))

@Suite struct CommonYAMLCodingTests {
    @Test func decodesAStruct() throws {
        #expect(try CommonYAMLDecoder().decode(Service.self, from: serviceYAML) == service)
    }

    @Test func decodesWhatYAMLDecoderDecodes() throws {
        let common = try CommonYAMLDecoder().decode(Service.self, from: serviceYAML)
        let codable = try YAML.Decoder().decode(Service.self, from: serviceYAML)
        #expect(common == codable)
    }

    @Test func encodesWhatYAMLEncoderEncodes() throws {
        let value = Service(
            name: "web", replicas: 3, ports: [80, 443], ratio: 0.5, enabled: true, owner: "ops",
            labels: ["tier": "frontend"], limits: Limits(cpu: 1.5, memory: "512Mi"))
        #expect(try CommonYAMLEncoder().encode(value) == (try YAML.Encoder().encode(value)))
    }

    @Test func roundTrips() throws {
        let text = try CommonYAMLEncoder().encode(service)
        #expect(try CommonYAMLDecoder().decode(Service.self, from: text) == service)
    }

    @Test func quotesStringsThatWouldReadAsOtherTypes() throws {
        let text = try CommonYAMLEncoder().encode(Limits(cpu: 1, memory: "1.5"))
        #expect(text == "cpu: 1.0\nmemory: '1.5'\n")
    }

    /// yaml-test-suite 2JQS's `<<` semantics, as `YAMLDecoder` applies them.
    @Test func appliesMergeKeys() throws {
        let yaml = """
            defaults: &defaults {adapter: postgres, host: localhost}
            development:
              <<: *defaults
              database: dev
            """
        let document = try #require(try YAML.Document.parse(yaml))
        let development = try #require(document.root["development"])
        #expect(
            try CommonYAMLDecoder().decode(Connection.self, from: development)
                == Connection(adapter: "postgres", host: "localhost", database: "dev"))
    }

    @Test func rejectsDuplicateKeysByDefault() {
        #expect(throws: DeserializationError.self) {
            try CommonYAMLDecoder().decode(Counter.self, from: "count: 1\ncount: 2")
        }
    }

    @Test func duplicateKeyPoliciesApplyToAdapter() throws {
        let yaml = "count: 1\ncount: 2"
        #expect(
            try CommonYAMLDecoder(options: .init(duplicateKeys: .keepFirst)).decode(Counter.self, from: yaml)
                == Counter(count: 1))
        #expect(
            try CommonYAMLDecoder(options: .init(duplicateKeys: .keepLast)).decode(Counter.self, from: yaml)
                == Counter(count: 2))
    }

    @Test func binaryVisitorRoundTripsAndRejectsInvalidBase64() throws {
        let value = Blob(bytes: [0, 1, 254, 255])
        let text = try CommonYAMLEncoder().encode(value)
        #expect(text.contains("!!binary"))
        #expect(try CommonYAMLDecoder().decode(Blob.self, from: text) == value)
        #expect(throws: DeserializationError.self) {
            try CommonYAMLDecoder().decode(Blob.self, from: "!!binary 'not base64!'")
        }
    }

    @Test func byteInputAndNestedErrorPath() throws {
        let value = try CommonYAMLDecoder().decode(Counter.self, from: Array("count: 7".utf8))
        #expect(value == Counter(count: 7))
        let error = try #require(
            throws: DeserializationError.self,
            performing: { try CommonYAMLDecoder().decode(Drawing.self, from: "shapes: [{circle: {radius: bad}}]") })
        #expect(error.structurePath?.description == "shapes[0].circle.radius")
    }

    @Test(arguments: [
        ("true", "bool"), ("4", "int"), ("'4'", "string"), ("null", "null"),
        ("[1, 2]", "sequence"), ("{a: 1}", "mapping"),
        ("-9223372036854775809", "int128"), ("340282366920938463463374607431768211455", "uint128"),
    ])
    func dynamicVisitorSeesResolvedNodeKinds(yaml: String, expected: String) throws {
        #expect(try CommonYAMLDecoder().decode(Dynamic.self, from: yaml) == Dynamic(kind: expected))
    }

    @Test func doesNotReadAQuotedNumberAsANumber() {
        #expect(throws: DeserializationError.self) {
            try CommonYAMLDecoder().decode(Counter.self, from: "count: '1'")
        }
    }

    @Test func readsIntegerFormsOfTheSchema() throws {
        #expect(try CommonYAMLDecoder().decode(Counter.self, from: "count: 0x1F") == Counter(count: 31))
        #expect(throws: DeserializationError.self) {
            try CommonYAMLDecoder().decode(Counter.self, from: "count: 1e3")
        }
        #expect(
            try CommonYAMLDecoder(options: .init(lenientIntegers: true)).decode(Counter.self, from: "count: 1e3")
                == Counter(count: 1000))
    }

    @Test func decodesAndEncodes128BitIntegers() throws {
        let big = Big(signed: Int128.min, unsigned: UInt128.max)
        let text = try CommonYAMLEncoder().encode(big)
        #expect(try CommonYAMLDecoder().decode(Big.self, from: text) == big)
    }

    @Test func encodesEnumCasesAsCodableDoes() throws {
        let drawing = Drawing(shapes: [.circle(radius: 2), .point])
        let text = try CommonYAMLEncoder().encode(drawing)
        #expect(text == "shapes:\n- circle:\n    radius: 2.0\n- point: {}\n")
        #expect(
            try YAML.Encoder().encode([Shape.circle(radius: 2), .point]) == "- circle:\n    radius: 2.0\n- point: {}\n")
        #expect(try CommonYAMLDecoder().decode(Drawing.self, from: text) == drawing)
    }

    @Test func readsABareScalarAsACaseWithoutAssociatedValues() throws {
        #expect(try CommonYAMLDecoder().decode(Drawing.self, from: "shapes: [point]") == Drawing(shapes: [.point]))
        #expect(
            try CommonYAMLDecoder().decode(Drawing.self, from: "shapes: [{point: null}]") == Drawing(shapes: [.point]))
    }

    @Test func ignoresUnknownFieldsAndReadsNonStringDictionaryKeys() throws {
        #expect(try CommonYAMLDecoder().decode(Counter.self, from: "ignored: [1, 2]\ncount: 4") == Counter(count: 4))
        let value = [1: "one", 2: "two"]
        let text = try CommonYAMLEncoder().encode(value)
        #expect(try CommonYAMLDecoder().decode([Int: String].self, from: text) == value)
    }

    @Test func honorsDeclaredYAML11Schema() throws {
        #expect(try CommonYAMLDecoder().decode(Bool.self, from: "%YAML 1.1\n---\nyes"))
        #expect(throws: DeserializationError.self) {
            try CommonYAMLDecoder().decode(Bool.self, from: "yes")
        }
    }

    @Test func codableFallbackInheritsDocumentSchema() throws {
        let value = try CommonYAMLDecoder().decode(
            FlagWrapper.self, from: "%YAML 1.1\n---\nflag: {enabled: yes, mode: 0777}")
        #expect(value == FlagWrapper(flag: LegacyFlag(enabled: true, mode: 511)))
    }

    @Test func bridgesCodableOnlyTypes() throws {
        let release = Release(version: Version(major: 1, minor: 2))
        let text = try CommonYAMLEncoder().encode(release)
        #expect(text == "version:\n  major: 1\n  minor: 2\n")
        #expect(try CommonYAMLDecoder().decode(Release.self, from: text) == release)
    }

    @Test func errorsCarryTheCodingPathAndTheSourceLocation() throws {
        let mismatch = try #require(
            throws: DeserializationError.self,
            performing: {
                try CommonYAMLDecoder().decode(Limits.self, from: "cpu: lots\nmemory: 1Gi")
            })
        #expect(mismatch.structurePath?.description == "cpu")
        #expect(mismatch.sourceLocation == .init(byteOffset: 5, line: 1, column: 6))
    }

    @Test func reportsMalformedYAMLWithItsLocation() throws {
        let error = try #require(
            throws: DeserializationError.self,
            performing: { try CommonYAMLDecoder().decode(Counter.self, from: "count: [1, 2") })
        // The unclosed flow sequence is found at the end of the input.
        #expect(error.sourceLocation == .init(byteOffset: 12, line: 2, column: 1))
        #expect(error.message?.contains("while parsing a flow sequence") == true)
    }
}
#endif
