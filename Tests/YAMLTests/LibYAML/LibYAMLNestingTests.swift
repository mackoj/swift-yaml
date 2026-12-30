// Port of libyaml's tests/test-nesting.c (https://github.com/yaml/libyaml/blob/master/tests/test-nesting.c).
//
// libyaml bounds nesting in its scanner at 1000 levels; swift-yaml bounds it in `YAML.Parser` at
// `YAML.Limits.maxDepth` (512 by default). libyaml's depths (2000 rejected, 500 accepted) sit on the same side of
// both limits, so they are kept as they are.

import Testing
import YAML

@Suite("libyaml: nesting")
struct LibYAMLNestingTests {
    // libyaml: Test 1, nesting beyond the default limit must fail.
    @Test func flowNestingBeyondTheLimitIsRejected() {
        let yaml = String(repeating: "[", count: 2000)
        let error = #expect(throws: YAML.Error.self) { try events(in: yaml) }
        #expect(error?.kind == .limitExceeded)
    }

    // libyaml: Test 2, block nesting beyond the limit must fail.
    @Test func blockNestingBeyondTheLimitIsRejected() {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        let yaml = (0..<2000).map { String(repeating: " ", count: $0) + "\(letters[$0 % 26]):\n" }.joined()
        let error = #expect(throws: YAML.Error.self) { try events(in: yaml) }
        #expect(error?.kind == .limitExceeded)
    }

    // libyaml: Test 3, flow nesting within the limit must succeed.
    @Test func flowNestingWithinTheLimitIsAccepted() throws {
        let yaml = String(repeating: "[", count: 500) + String(repeating: "]", count: 500)
        let events = try events(in: yaml)
        // Stream, document and 500 sequences, each with a start and an end.
        #expect(events.count == 2 * (2 + 500))
    }

    // Beyond libyaml: the limit is configurable.
    @Test func limitIsConfigurable() throws {
        let yaml = String(repeating: "[", count: 600) + String(repeating: "]", count: 600)
        _ = try events(in: yaml, limits: YAML.Limits(maxDepth: 600))
        let error = #expect(throws: YAML.Error.self) {
            try events(in: yaml, limits: YAML.Limits(maxDepth: 599))
        }
        #expect(error?.kind == .limitExceeded)
    }

    private func events(in yaml: String, limits: YAML.Limits = .default) throws(YAML.Error) -> [YAML.Event] {
        var parser = YAML.Parser(yaml, options: YAML.Options(limits: limits))
        var events: [YAML.Event] = []
        while let event = try parser.next() { events.append(event) }
        return events
    }
}
