import Testing
import YAML

/// The official YAML test suite, constructed: every valid input that has a JSON equivalent must load to the same
/// values with the core schema.
@Suite("yaml-test-suite: values")
struct YAMLTestSuiteValues {
    static let cases = TestSuiteCase.all.filter { !$0.isError && $0.json != nil }

    @Test(arguments: cases)
    func values(_ test: TestSuiteCase) throws {
        let expected = try JSONTestParser.parseAll(test.json ?? "").map(JSONComparable.init)
        let actual = try YAMLValue.parseAll(bytes: test.input).map(JSONComparable.init)
        #expect(actual == expected)
    }

    @Test func coversMostOfTheSuite() {
        #expect(Self.cases.count >= 250)
    }
}

/// A YAML value reduced to what JSON can say: tags dropped, numbers compared as `Double`, scalar keys as text.
enum JSONComparable: Hashable, CustomStringConvertible {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONComparable])
    case object([String: JSONComparable])

    init(_ value: YAMLValue) {
        switch value.untagged {
        case .null: self = .null
        case .bool(let v): self = .bool(v)
        case .int(let v): self = .number(Double(v))
        case .double(let v): self = .number(v)
        case .string(let v): self = .string(v)
        case .sequence(let v): self = .array(v.map(JSONComparable.init))
        case .mapping(let v):
            var object: [String: JSONComparable] = [:]
            for (key, value) in v { object[JSONComparable(key).keyText] = JSONComparable(value) }
            self = .object(object)
        case .tagged: fatalError("unreachable")
        }
    }

    var keyText: String {
        switch self {
        case .null: "null"
        case .bool(let v): String(v)
        case .number(let v): v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v)
        case .string(let v): v
        default: description
        }
    }

    var description: String {
        switch self {
        case .null: "null"
        case .bool(let v): String(v)
        case .number(let v): String(v)
        case .string(let v): "\"\(v)\""
        case .array(let v): "[" + v.map(\.description).joined(separator: ", ") + "]"
        case .object(let v):
            "{" + v.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \($0.value)" }.joined(separator: ", ") + "}"
        }
    }
}

/// A minimal parser for a stream of whitespace-separated JSON texts (the suite's `in.json` holds one per document).
struct JSONTestParser {
    struct Failure: Error {}

    var bytes: [UInt8]
    var index = 0

    static func parseAll(_ text: String) throws -> [YAMLValue] {
        var parser = JSONTestParser(bytes: Array(text.utf8))
        var values: [YAMLValue] = []
        parser.skipWhitespace()
        while parser.index < parser.bytes.count {
            values.append(try parser.value())
            parser.skipWhitespace()
        }
        return values
    }

    mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    mutating func literal(_ word: String) throws {
        guard bytes[index...].starts(with: word.utf8) else { throw Failure() }
        index += word.utf8.count
    }

    mutating func value() throws -> YAMLValue {
        skipWhitespace()
        guard index < bytes.count else { throw Failure() }
        switch bytes[index] {
        case UInt8(ascii: "n"):
            try literal("null")
            return .null
        case UInt8(ascii: "t"):
            try literal("true")
            return .bool(true)
        case UInt8(ascii: "f"):
            try literal("false")
            return .bool(false)
        case UInt8(ascii: "\""):
            return .string(try string())
        case UInt8(ascii: "["):
            index += 1
            var elements: [YAMLValue] = []
            skipWhitespace()
            if bytes[index] == UInt8(ascii: "]") {
                index += 1
                return .sequence(elements)
            }
            while true {
                elements.append(try value())
                skipWhitespace()
                let byte = bytes[index]
                index += 1
                if byte == UInt8(ascii: "]") { return .sequence(elements) }
                guard byte == UInt8(ascii: ",") else { throw Failure() }
            }
        case UInt8(ascii: "{"):
            index += 1
            var members = OrderedDictionary<YAMLValue, YAMLValue>()
            skipWhitespace()
            if bytes[index] == UInt8(ascii: "}") {
                index += 1
                return .mapping(members)
            }
            while true {
                skipWhitespace()
                let key = try string()
                skipWhitespace()
                try literal(":")
                members[.string(key)] = try value()
                skipWhitespace()
                let byte = bytes[index]
                index += 1
                if byte == UInt8(ascii: "}") { return .mapping(members) }
                guard byte == UInt8(ascii: ",") else { throw Failure() }
            }
        default:
            let start = index
            while index < bytes.count, "+-.eE0123456789".utf8.contains(bytes[index]) { index += 1 }
            guard let number = Double(String(decoding: bytes[start..<index], as: UTF8.self)) else { throw Failure() }
            return .double(number)
        }
    }

    mutating func string() throws -> String {
        try literal("\"")
        var scalars = String.UnicodeScalarView()
        var raw: [UInt8] = []
        func flush() {
            scalars.append(contentsOf: String(decoding: raw, as: UTF8.self).unicodeScalars)
            raw.removeAll()
        }
        while true {
            guard index < bytes.count else { throw Failure() }
            let byte = bytes[index]
            index += 1
            if byte == UInt8(ascii: "\"") { break }
            guard byte == UInt8(ascii: "\\") else {
                raw.append(byte)
                continue
            }
            flush()
            let escape = bytes[index]
            index += 1
            switch escape {
            case UInt8(ascii: "n"): scalars.append("\n")
            case UInt8(ascii: "t"): scalars.append("\t")
            case UInt8(ascii: "r"): scalars.append("\r")
            case UInt8(ascii: "b"): scalars.append("\u{8}")
            case UInt8(ascii: "f"): scalars.append("\u{C}")
            case UInt8(ascii: "u"):
                var code = try hex4()
                if (0xD800..<0xDC00).contains(code) {
                    try literal("\\u")
                    let low = try hex4()
                    code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
                }
                guard let scalar = Unicode.Scalar(code) else { throw Failure() }
                scalars.append(scalar)
            default: scalars.append(Unicode.Scalar(escape))
            }
        }
        flush()
        return String(scalars)
    }

    mutating func hex4() throws -> UInt32 {
        guard let code = UInt32(String(decoding: bytes[index..<index + 4], as: UTF8.self), radix: 16) else {
            throw Failure()
        }
        index += 4
        return code
    }
}
