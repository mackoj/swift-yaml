// Port of libyaml's tests/run-emitter.c and tests/run-dumper.c
// (https://github.com/yaml/libyaml/tree/master/tests): parse, emit, parse again and compare, with the emitter's
// options switched on. libyaml's `-c` (canonical) has no direct counterpart; its flow-only collections are
// `collectionStyle: .flow`. libyaml's `-u` (unicode) toggles `allowUnicode`, whose default here is `true`, so the
// option exercised is `false`. The default options are covered by `YAMLTestSuiteRoundTrip`.

import Testing
import YAML

@Suite("libyaml: emitter round trip")
struct LibYAMLEmitterTests {
    static let cases = TestSuiteCase.all.filter { !$0.isError }

    static let options: [(String, YAMLEmitter.Options)] = [
        ("flow collections", YAMLEmitter.Options(collectionStyle: .flow)),
        ("ASCII only", YAMLEmitter.Options(allowUnicode: false)),
        ("explicit documents", YAMLEmitter.Options(explicitStart: true, explicitEnd: true)),
    ]

    @Test(arguments: options)
    func nodes(_ title: String, _ options: YAMLEmitter.Options) throws {
        for test in Self.cases {
            let documents = try YAMLDocument.parseAll(bytes: test.input.span)
            let yaml = try YAMLEmitter(options: options).emit(documents)
            let reparsed: [YAMLDocument]
            do {
                reparsed = try YAMLDocument.parseAll(yaml)
            } catch {
                Issue.record("\(test): emitted invalid YAML (\(error)):\n\(yaml)")
                continue
            }
            #expect(reparsed.map(\.root) == documents.map(\.root), "\(test):\n\(yaml)")
            // Anchor names have no escapes (`ns-anchor-char`, YAML 1.2 §6.9.2), so a non-ASCII anchor stays as it is.
            if !options.allowUnicode && documents.allSatisfy({ hasASCIIAnchors($0.root) }) {
                let isASCII = yaml.unicodeScalars.allSatisfy(\.isASCII)
                #expect(isASCII, "\(test): non-ASCII output:\n\(yaml)")
            }
        }
    }
}

/// Whether every anchor in `node` and its descendants is ASCII.
private func hasASCIIAnchors(_ node: YAMLNode) -> Bool {
    guard node.anchor?.unicodeScalars.allSatisfy(\.isASCII) ?? true else { return false }
    switch node.content {
    case .scalar: return true
    case .sequence(let elements): return elements.allSatisfy(hasASCIIAnchors)
    case .mapping(let pairs): return pairs.allSatisfy { hasASCIIAnchors($0.key) && hasASCIIAnchors($0.value) }
    }
}
