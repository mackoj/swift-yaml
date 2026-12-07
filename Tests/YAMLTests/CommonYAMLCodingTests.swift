#if Serialization
import NewCodable
import Testing
import YAML
import YAMLSerialization

@CommonCodable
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

@CommonCodable
private struct Limits: Codable, Equatable {
    let cpu: Double
    let memory: String
}

@CommonCodable
private enum Shape: Codable, Equatable {
    case circle(radius: Double)
    case point
}

@CommonCodable
private struct Drawing: Equatable {
    let shapes: [Shape]
}

@CommonCodable
private struct Big: Equatable {
    let signed: Int128
    let unsigned: UInt128
}

@CommonCodable
private struct Counter: Equatable {
    let count: Int
}

@CommonCodable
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

@CommonCodable
private struct Release: Equatable {
    let version: Version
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
        let codable = try YAMLDecoder().decode(Service.self, from: serviceYAML)
        #expect(common == codable)
    }

    @Test func encodesWhatYAMLEncoderEncodes() throws {
        let value = Service(
            name: "web", replicas: 3, ports: [80, 443], ratio: 0.5, enabled: true, owner: "ops",
            labels: ["tier": "frontend"], limits: Limits(cpu: 1.5, memory: "512Mi"))
        #expect(try CommonYAMLEncoder().encode(value) == (try YAMLEncoder().encode(value)))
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
        let document = try #require(try YAMLDocument.parse(yaml))
        let development = try #require(document.root["development"])
        #expect(
            try CommonYAMLDecoder().decode(Connection.self, from: development)
                == Connection(adapter: "postgres", host: "localhost", database: "dev"))
    }

    @Test func rejectsDuplicateKeysByDefault() {
        #expect(throws: CodingError.Decoding.self) {
            try CommonYAMLDecoder().decode(Counter.self, from: "count: 1\ncount: 2")
        }
    }

    @Test func doesNotReadAQuotedNumberAsANumber() {
        #expect(throws: CodingError.Decoding.self) {
            try CommonYAMLDecoder().decode(Counter.self, from: "count: '1'")
        }
    }

    @Test func readsIntegerFormsOfTheSchema() throws {
        #expect(try CommonYAMLDecoder().decode(Counter.self, from: "count: 0x1F") == Counter(count: 31))
        #expect(try CommonYAMLDecoder().decode(Counter.self, from: "count: 1e3") == Counter(count: 1000))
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
            try YAMLEncoder().encode([Shape.circle(radius: 2), .point]) == "- circle:\n    radius: 2.0\n- point: {}\n")
        #expect(try CommonYAMLDecoder().decode(Drawing.self, from: text) == drawing)
    }

    @Test func readsABareScalarAsACaseWithoutAssociatedValues() throws {
        #expect(try CommonYAMLDecoder().decode(Drawing.self, from: "shapes: [point]") == Drawing(shapes: [.point]))
    }

    @Test func bridgesCodableOnlyTypes() throws {
        let release = Release(version: Version(major: 1, minor: 2))
        let text = try CommonYAMLEncoder().encode(release)
        #expect(text == "version:\n  major: 1\n  minor: 2\n")
        #expect(try CommonYAMLDecoder().decode(Release.self, from: text) == release)
    }

    @Test func errorsCarryTheCodingPathAndTheSourceLocation() throws {
        let mismatch = try #require(
            throws: CodingError.Decoding.self,
            performing: {
                try CommonYAMLDecoder().decode(Limits.self, from: "cpu: lots\nmemory: 1Gi")
            })
        #expect(mismatch.codingPath?.description == "cpu")
        #expect(mismatch.sourceLocation == .init(line: 1, column: 6, byteOffset: 5))
    }

    @Test func reportsMalformedYAMLWithItsLocation() throws {
        let error = try #require(
            throws: CodingError.Decoding.self,
            performing: { try CommonYAMLDecoder().decode(Counter.self, from: "count: [1, 2") })
        // The unclosed flow sequence is found at the end of the input.
        #expect(error.sourceLocation == .init(line: 2, column: 1, byteOffset: 12))
        #expect(error.userDebugDescription?.contains("while parsing a flow sequence") == true)
    }
}
#endif
