import Foundation
import Testing
import YAML

/// One case of the official YAML test suite (https://github.com/yaml/yaml-test-suite, `data-2022-01-17`).
struct TestSuiteCase: CustomTestStringConvertible, Sendable {
    /// The directory name, with the sub-case for multi-case tests: `2G84/01`.
    let id: String
    let name: String
    let input: [UInt8]
    /// `test.event`, the expected event stream in the suite's notation.
    let events: String?
    /// `in.json`: the documents as JSON, for tests whose content is representable in JSON.
    let json: String?
    /// `out.yaml`: canonical-ish re-emission.
    let output: String?
    /// `emit.yaml`: the re-emission for tests whose `out.yaml` is not a round trip.
    let emit: String?
    /// Whether the input is invalid YAML.
    let isError: Bool

    var testDescription: String { "\(id) \(name)" }

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/yaml-test-suite")

    static let all: [TestSuiteCase] = {
        let manager = FileManager.default
        var cases: [TestSuiteCase] = []
        let directories = (try? manager.contentsOfDirectory(atPath: root.path)) ?? []
        for directory in directories.sorted() {
            let url = root.appendingPathComponent(directory)
            if manager.fileExists(atPath: url.appendingPathComponent("in.yaml").path) {
                cases.append(load(id: directory, at: url))
            } else {
                let subcases = (try? manager.contentsOfDirectory(atPath: url.path)) ?? []
                for subcase in subcases.sorted()
                where manager.fileExists(atPath: url.appendingPathComponent("\(subcase)/in.yaml").path) {
                    cases.append(load(id: "\(directory)/\(subcase)", at: url.appendingPathComponent(subcase)))
                }
            }
        }
        return cases
    }()

    private static func load(id: String, at url: URL) -> TestSuiteCase {
        func text(_ file: String) -> String? {
            (try? Data(contentsOf: url.appendingPathComponent(file))).map { String(decoding: $0, as: UTF8.self) }
        }
        let input = (try? Data(contentsOf: url.appendingPathComponent("in.yaml"))).map { [UInt8]($0) } ?? []
        return TestSuiteCase(
            id: id,
            name: text("===")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? id,
            input: input,
            events: text("test.event"),
            json: text("in.json"),
            output: text("out.yaml"),
            emit: text("emit.yaml"),
            isError: FileManager.default.fileExists(atPath: url.appendingPathComponent("error").path))
    }
}

/// Renders events in the yaml-test-suite `test.event` notation.
enum EventNotation {
    static func render(_ events: [YAML.Event]) -> String {
        events.map(render).joined(separator: "\n") + "\n"
    }

    static func render(_ event: YAML.Event) -> String {
        func properties(_ anchor: String?, _ tag: YAML.Tag?) -> String {
            var text = ""
            if let anchor { text += " &\(anchor)" }
            if let tag { text += " <\(tag.rawValue)>" }
            return text
        }
        switch event.kind {
        case .streamStart: return "+STR"
        case .streamEnd: return "-STR"
        case .documentStart(let explicit, _, _): return explicit ? "+DOC ---" : "+DOC"
        case .documentEnd(let explicit): return explicit ? "-DOC ..." : "-DOC"
        case .alias(let name): return "=ALI *\(name)"
        case .sequenceStart(let style, let anchor, let tag):
            return "+SEQ" + (style == .flow ? " []" : "") + properties(anchor, tag)
        case .sequenceEnd: return "-SEQ"
        case .mappingStart(let style, let anchor, let tag):
            return "+MAP" + (style == .flow ? " {}" : "") + properties(anchor, tag)
        case .mappingEnd: return "-MAP"
        case .scalar(let value, let style, let anchor, let tag):
            let indicator =
                switch style {
                case .plain: ":"
                case .singleQuoted: "'"
                case .doubleQuoted: "\""
                case .literal: "|"
                case .folded: ">"
                }
            return "=VAL" + properties(anchor, tag) + " " + indicator + escape(value)
        }
    }

    static func escape(_ value: String) -> String {
        var text = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": text += "\\\\"
            case "\n": text += "\\n"
            case "\t": text += "\\t"
            case "\r": text += "\\r"
            case "\u{08}": text += "\\b"
            default: text.unicodeScalars.append(scalar)
            }
        }
        return text
    }
}
