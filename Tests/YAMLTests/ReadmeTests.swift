#if Serialization
import Serialization
import YAMLSerialization
#endif
import Testing
import YAML

/// The README's examples, so a changed snippet changes a test. Keep them in step with `README.md`.
@Suite struct ReadmeTests {
    @Test func values() throws {
        let config = try YAML.Value(
            parsing: """
                name: web
                replicas: 3
                ports: [80, 443]
                debug: no          # a string in YAML 1.2; YAML 1.1 read it as false
                """)
        #expect(config["name"]?.stringValue == "web")
        #expect(config["ports"]?[1]?.intValue == 443)
        #expect(config["debug"] == "no")
        #expect(config == ["name": "web", "replicas": 3, "ports": [80, 443], "debug": "no"])
    }

    @Test func codable() throws {
        struct Service: Codable, Equatable {
            var name: String
            var replicas: Int
            var ports: [Int]
        }

        let service = try YAML.Decoder().decode(Service.self, from: "name: web\nreplicas: 3\nports: [80, 443]")
        let text = try YAML.Encoder().encode(service)
        #expect(text == "name: web\nreplicas: 3\nports:\n- 80\n- 443\n")
        #expect(try YAML.Decoder().decode(Service.self, from: text) == service)
    }

    #if Serialization
    @Test func serialization() throws {
        let deployment = try CommonYAMLDecoder().decode(
            ReadmeDeployment.self, from: "name: web\nreplicas: 3\nports: [80, 443]")
        let text = try CommonYAMLEncoder().encode(deployment)
        #expect(text == "name: web\nreplicas: 3\nports:\n- 80\n- 443\n")
        #expect(deployment == ReadmeDeployment(name: "web", replicas: 3, ports: [80, 443]))
    }
    #endif

    @Test func nodes() throws {
        let document = try #require(
            try YAML.Document.parse(
                """
                defaults: &defaults {adapter: postgres, host: localhost}
                development:
                  <<: *defaults
                  database: dev
                """))
        let development = try #require(document.root["development"])
        #expect(development.range?.start.line == 3)
        #expect(document.root["defaults"]?.anchor == "defaults")
        let value = try YAML.Value(document.root)
        #expect(value["development"] == ["adapter": "postgres", "host": "localhost", "database": "dev"])
    }

    @Test func fragments() throws {
        let document = try #require(try YAML.Document.parse("servers:\n  - &main {url: https://example.com}"))
        #expect(try document.node(atFragment: "#/servers/0/url").scalar == "https://example.com")
        #expect(try document.node(atFragment: "#*main")["url"]?.scalar == "https://example.com")
    }

    @Test func emitting() {
        var options = YAML.Emitter.Options()
        options.sortKeys = true
        options.explicitStart = true
        let text = YAML.Emitter(options: options).emit(["b": [1, 2], "a": "yes", "c": "multi\nline"])
        #expect(
            text == """
                ---
                a: 'yes'
                b:
                - 1
                - 2
                c: |-
                  multi
                  line

                """)
    }

    @Test func events() throws {
        var parser = YAML.Parser("key: [1, 2]")
        var scalars: [String] = []
        while let event = try parser.next() {
            if case .scalar(let text, _, _, _) = event.kind { scalars.append(text) }
        }
        #expect(scalars == ["key", "1", "2"])
    }

    @Test func schemas() throws {
        let yaml11 = YAML.Options(schema: .yaml11)
        #expect(try YAML.Value(parsing: "[yes, 0777, 1:30]", options: yaml11) == [true, 511, 90])
        #expect(try YAML.Value(parsing: "%YAML 1.1\n---\n[yes, off]") == [true, false])
        #expect(try YAML.Value(parsing: "[yes, 0o777, 0777]") == ["yes", 511, 777])
    }

    @Test func errors() {
        #expect {
            try YAML.Value(parsing: "a: [1, 2\nb: 3")
        } throws: { error in
            let error = error as? YAML.Error
            return error?.kind == .scanner && error?.location?.line == 2
        }
    }

    @Test func limits() {
        let laughs = """
            a: &a [x, x, x, x, x, x, x, x, x, x]
            b: &b [*a, *a, *a, *a, *a, *a, *a, *a, *a, *a]
            c: &c [*b, *b, *b, *b, *b, *b, *b, *b, *b, *b]
            d: &d [*c, *c, *c, *c, *c, *c, *c, *c, *c, *c]
            e: &e [*d, *d, *d, *d, *d, *d, *d, *d, *d, *d]
            f: &f [*e, *e, *e, *e, *e, *e, *e, *e, *e, *e]
            """
        #expect {
            try YAML.Value(parsing: laughs)
        } throws: { error in
            (error as? YAML.Error)?.kind == .limitExceeded
        }
    }

    @Test func concurrency() async throws {
        let texts = ["a: 1", "b: 2", "c: 3"]
        let values = try await withThrowingTaskGroup(of: YAML.Value.self) { group in
            for text in texts { group.addTask { try YAML.Value(parsing: text) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(values.count == 3)
    }
}

#if Serialization
/// `Deployment` from the README: macros cannot expand on a local type.
@CommonSerializable @CommonDeserializable
struct ReadmeDeployment: Equatable {
    let name: String
    let replicas: Int
    let ports: [Int]
}
#endif
