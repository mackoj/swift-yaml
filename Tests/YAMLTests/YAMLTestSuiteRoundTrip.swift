import Testing
import YAML

/// The official YAML test suite, written back: every valid stream, emitted and parsed again, must give the same
/// nodes (content and tags), and the same values where it has any.
@Suite("yaml-test-suite: round trip")
struct YAMLTestSuiteRoundTrip {
    static let cases = TestSuiteCase.all.filter { !$0.isError }

    @Test(arguments: cases)
    func nodes(_ test: TestSuiteCase) throws {
        let documents = try YAML.Document.parseAll(bytes: test.input.span)
        let yaml = try YAML.Emitter().emit(documents)
        let reparsed: [YAML.Document]
        do {
            reparsed = try YAML.Document.parseAll(yaml)
        } catch {
            Issue.record("emitted invalid YAML (\(error)):\n\(yaml)")
            return
        }
        #expect(reparsed.map(\.root) == documents.map(\.root), "\(yaml)")
    }

    @Test(arguments: cases)
    func values(_ test: TestSuiteCase) throws {
        guard let values = try? YAML.Value.parseAll(bytes: test.input.span) else { return }
        let yaml = YAML.Emitter().emit(documents: values)
        #expect(try YAML.Value.parseAll(yaml) == values, "\(yaml)")
    }
}
