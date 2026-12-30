extension YAML {
    /// How untagged plain scalars are given a type (YAML 1.2 §10).
    ///
    /// | Schema | `null` | `true`/`yes` | `0x1F` | `1_000` | `2001-12-14` | `<<` |
    /// |---|---|---|---|---|---|---|
    /// | ``failsafe`` | string | string | string | string | string | string |
    /// | ``json`` | null | bool / error | error | error | error | error |
    /// | ``core`` (default) | null | bool / string | int | string | string | merge |
    /// | ``yaml11`` | null | bool / bool | int | int | timestamp | merge |
    ///
    /// ``core`` is the YAML 1.2 recommended schema and the one RFC 9512 assumes. ``yaml11`` reproduces the YAML 1.1 type
    /// repository (`yes`/`no`/`on`/`off` booleans, `0b`/`0`-prefixed and sexagesimal integers, timestamps); documents
    /// declaring `%YAML 1.1` use it automatically unless a schema is forced in ``YAML/Options``.
    public struct Schema: Hashable, Sendable, CustomStringConvertible {
        enum Rules: Hashable, Sendable {
            case failsafe, json, core, yaml11
        }

        let rules: Rules

        /// Every scalar is a string, every collection a generic sequence or mapping.
        public static let failsafe = YAML.Schema(rules: .failsafe)
        /// Only JSON literals: `null`, `true`, `false` and JSON numbers. Any other plain scalar is an error.
        public static let json = YAML.Schema(rules: .json)
        /// The YAML 1.2 core schema, a superset of JSON that also accepts `~`, `True`, `0o17`, `0x1F`, `.inf`, ...
        public static let core = YAML.Schema(rules: .core)
        /// The YAML 1.1 types, with merge keys and timestamps, as most YAML 1.1 implementations resolve them.
        public static let yaml11 = YAML.Schema(rules: .yaml11)

        public var description: String {
            switch rules {
            case .failsafe: "failsafe"
            case .json: "json"
            case .core: "core"
            case .yaml11: "yaml11"
            }
        }

        /// The tag an untagged plain scalar resolves to, or `nil` when the schema rejects it (only ``json`` does).
        public func resolve(plain scalar: String) -> YAML.Tag? {
            switch rules {
            case .failsafe:
                return .str
            case .json:
                let bytes = Array(scalar.utf8)
                if bytes == Array("null".utf8) { return .null }
                if bytes == Array("true".utf8) || bytes == Array("false".utf8) { return .bool }
                if ScalarSyntax.isJSONInteger(bytes) { return .int }
                if ScalarSyntax.isJSONFloat(bytes) { return .float }
                return nil
            case .core:
                guard let first = scalar.utf8.first else { return .null }
                // Every non-string core form starts with one of these, so most strings are settled by one comparison,
                // without copying their bytes.
                let bytes: [UInt8]
                switch first {
                case UInt8(ascii: "~"), UInt8(ascii: "n"), UInt8(ascii: "N"), UInt8(ascii: "t"), UInt8(ascii: "T"),
                    UInt8(ascii: "f"), UInt8(ascii: "F"), UInt8(ascii: "<"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                    UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."):
                    bytes = Array(scalar.utf8)
                default: return .str
                }
                switch first {
                case UInt8(ascii: "~"), UInt8(ascii: "n"), UInt8(ascii: "N"):
                    if ScalarSyntax.isNull(bytes) { return .null }
                case UInt8(ascii: "t"), UInt8(ascii: "T"), UInt8(ascii: "f"), UInt8(ascii: "F"):
                    if ScalarSyntax.coreBool(bytes) != nil { return .bool }
                case UInt8(ascii: "<"):
                    if bytes == [0x3C, 0x3C] { return .merge }
                case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."):
                    if ScalarSyntax.isCoreIntegerSyntax(bytes) { return .int }
                    if ScalarSyntax.isCoreFloat(bytes) { return .float }
                default: break
                }
                return .str
            case .yaml11:
                guard let first = scalar.utf8.first else { return .null }
                // As for the core schema; a YAML 1.1 boolean also starts with y, Y, o or O.
                let bytes: [UInt8]
                switch first {
                case UInt8(ascii: "~"), UInt8(ascii: "n"), UInt8(ascii: "N"), UInt8(ascii: "<"), UInt8(ascii: "="),
                    UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."),
                    UInt8(ascii: "t"), UInt8(ascii: "T"), UInt8(ascii: "f"), UInt8(ascii: "F"), UInt8(ascii: "y"),
                    UInt8(ascii: "Y"), UInt8(ascii: "o"), UInt8(ascii: "O"):
                    bytes = Array(scalar.utf8)
                default: return .str
                }
                switch first {
                case UInt8(ascii: "~"):
                    if ScalarSyntax.isNull(bytes) { return .null }
                case UInt8(ascii: "n"), UInt8(ascii: "N"):
                    if ScalarSyntax.isNull(bytes) { return .null }
                    if ScalarSyntax.yaml11Bool(bytes) != nil { return .bool }
                case UInt8(ascii: "<"):
                    if bytes == [0x3C, 0x3C] { return .merge }
                case UInt8(ascii: "="):
                    if bytes.count == 1 { return .value }
                case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."):
                    if ScalarSyntax.isYAML11IntegerSyntax(bytes) { return .int }
                    if ScalarSyntax.isYAML11Float(bytes) { return .float }
                    if ScalarSyntax.isTimestamp(bytes) { return .timestamp }
                default:
                    if ScalarSyntax.yaml11Bool(bytes) != nil { return .bool }
                }
                return .str
            }
        }
    }
}

/// Recognizers and converters for the scalar forms of the schemas. Hand-written matchers over UTF-8 rather than
/// regular expressions: no Foundation, no allocation beyond the byte array, one pass each.
enum ScalarSyntax {
    typealias Bytes = [UInt8]

    static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }

    static func hexValue(_ byte: UInt8) -> Int? {
        switch byte {
        case 0x30...0x39: Int(byte - 0x30)
        case 0x41...0x46: Int(byte - 0x41 + 10)
        case 0x61...0x66: Int(byte - 0x61 + 10)
        default: nil
        }
    }

    static func matches(_ bytes: Bytes, anyOf words: [String]) -> Bool {
        words.contains { $0.utf8.count == bytes.count && $0.utf8.elementsEqual(bytes) }
    }

    /// The words the schemas recognize, built once rather than at each comparison.
    enum Words {
        static let null = ["~", "null", "Null", "NULL"]
        static let `true` = ["true", "True", "TRUE"]
        static let `false` = ["false", "False", "FALSE"]
        static let yaml11True = ["yes", "Yes", "YES", "on", "On", "ON"]
        static let yaml11False = ["no", "No", "NO", "off", "Off", "OFF"]
        static let nan = [".nan", ".NaN", ".NAN"]
        static let infinity = [".inf", ".Inf", ".INF"]
    }

    // MARK: null / bool

    static func isNull(_ bytes: Bytes) -> Bool {
        bytes.isEmpty || matches(bytes, anyOf: Words.null)
    }

    static func coreBool(_ bytes: Bytes) -> Bool? {
        if matches(bytes, anyOf: Words.true) { return true }
        if matches(bytes, anyOf: Words.false) { return false }
        return nil
    }

    static func yaml11Bool(_ bytes: Bytes) -> Bool? {
        if let value = coreBool(bytes) { return value }
        if matches(bytes, anyOf: Words.yaml11True) { return true }
        if matches(bytes, anyOf: Words.yaml11False) { return false }
        return nil
    }

    // MARK: JSON

    /// `-?(0|[1-9][0-9]*)`
    static func isJSONInteger(_ bytes: Bytes) -> Bool {
        var index = 0
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
        return jsonDigits(bytes, &index) && index == bytes.count
    }

    private static func jsonDigits(_ bytes: Bytes, _ index: inout Int) -> Bool {
        guard index < bytes.count, isDigit(bytes[index]) else { return false }
        if bytes[index] == UInt8(ascii: "0") {
            index += 1
            return true
        }
        while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        return true
    }

    /// `-?(0|[1-9][0-9]*)(\.[0-9]*)?([eE][-+]?[0-9]+)?`
    static func isJSONFloat(_ bytes: Bytes) -> Bool {
        var index = 0
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
        guard jsonDigits(bytes, &index) else { return false }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        return exponent(bytes, &index, signRequired: false) && index == bytes.count
    }

    /// An optional `[eE][-+]?[0-9]+`; `false` if it is started but malformed.
    private static func exponent(_ bytes: Bytes, _ index: inout Int, signRequired: Bool) -> Bool {
        guard index < bytes.count, bytes[index] | 0x20 == UInt8(ascii: "e") else { return true }
        index += 1
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") {
            index += 1
        } else if signRequired {
            return false
        }
        let start = index
        while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        return index > start
    }

    // MARK: core

    /// `[-+]?[0-9]+ | 0o[0-7]+ | 0x[0-9a-fA-F]+`, whether or not the value fits in `Int`.
    static func isCoreIntegerSyntax(_ bytes: Bytes) -> Bool {
        guard !bytes.isEmpty else { return false }
        if bytes.count > 2, bytes[0] == UInt8(ascii: "0"), bytes[1] == UInt8(ascii: "o") {
            return bytes[2...].allSatisfy { $0 >= 0x30 && $0 <= 0x37 }
        }
        if bytes.count > 2, bytes[0] == UInt8(ascii: "0"), bytes[1] == UInt8(ascii: "x") {
            return bytes[2...].allSatisfy { hexValue($0) != nil }
        }
        var index = 0
        if bytes[0] == UInt8(ascii: "-") || bytes[0] == UInt8(ascii: "+") { index = 1 }
        return index < bytes.count && bytes[index...].allSatisfy(isDigit)
    }

    /// The value of a core-schema integer, or `nil` if it is not one or does not fit in `Int`.
    static func coreInteger(_ bytes: Bytes) -> Int? {
        guard isCoreIntegerSyntax(bytes) else { return nil }
        if bytes.count > 2, bytes[0] == UInt8(ascii: "0"), bytes[1] == UInt8(ascii: "o") {
            return accumulate(bytes[2...], radix: 8, negative: false)
        }
        if bytes.count > 2, bytes[0] == UInt8(ascii: "0"), bytes[1] == UInt8(ascii: "x") {
            return accumulate(bytes[2...], radix: 16, negative: false)
        }
        let negative = bytes[0] == UInt8(ascii: "-")
        let start = negative || bytes[0] == UInt8(ascii: "+") ? 1 : 0
        return accumulate(bytes[start...], radix: 10, negative: negative)
    }

    /// Digits in `radix`, skipping `_`, accumulated negatively so that `Int.min` parses. `nil` on overflow.
    static func accumulate(_ digits: ArraySlice<UInt8>, radix: Int, negative: Bool) -> Int? {
        var value = 0
        var sawDigit = false
        for byte in digits {
            if byte == UInt8(ascii: "_") { continue }
            guard let digit = hexValue(byte), digit < radix else { return nil }
            sawDigit = true
            let (shifted, overflow1) = value.multipliedReportingOverflow(by: radix)
            let (next, overflow2) = shifted.subtractingReportingOverflow(digit)
            if overflow1 || overflow2 { return nil }
            value = next
        }
        guard sawDigit else { return nil }
        if negative { return value }
        return value == .min ? nil : -value
    }

    /// `[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)? | [-+]?\.(inf|Inf|INF) | \.(nan|NaN|NAN)`
    static func isCoreFloat(_ bytes: Bytes) -> Bool {
        if matches(bytes, anyOf: Words.nan) { return true }
        var index = 0
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") { index += 1 }
        let rest = Array(bytes[index...])
        if matches(rest, anyOf: Words.infinity) { return true }
        let integerStart = index
        while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        var digits = index - integerStart
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            let fractionStart = index
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
            digits += index - fractionStart
        }
        guard digits > 0 else { return false }
        return exponent(bytes, &index, signRequired: false) && index == bytes.count
    }

    /// The value of a float in any supported schema's syntax (`_` separators, sexagesimal, `.inf`, `.nan`).
    static func double(_ bytes: Bytes) -> Double? {
        var body = bytes.filter { $0 != UInt8(ascii: "_") }
        var sign = 1.0
        if let first = body.first, first == UInt8(ascii: "-") || first == UInt8(ascii: "+") {
            if first == UInt8(ascii: "-") { sign = -1 }
            body.removeFirst()
        }
        if matches(body, anyOf: Words.infinity) { return sign * .infinity }
        if matches(body, anyOf: Words.nan) { return .nan }
        if body.contains(UInt8(ascii: ":")) {
            var total = 0.0
            for part in body.split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false) {
                guard let value = decimalDouble(Array(part)) else { return nil }
                total = total * 60 + value
            }
            return sign * total
        }
        return decimalDouble(body).map { sign * $0 }
    }

    /// An unsigned decimal float; validates first because `Double(_:)` also accepts hex, `inf`, `nan`.
    private static func decimalDouble(_ bytes: Bytes) -> Double? {
        guard !bytes.isEmpty,
            bytes.allSatisfy({ isDigit($0) || $0 == 0x2E || $0 | 0x20 == 0x65 || $0 == 0x2B || $0 == 0x2D }),
            bytes.contains(where: isDigit)
        else { return nil }
        return Double(String(decoding: bytes, as: Unicode.UTF8.self))
    }

    // MARK: YAML 1.1

    /// Yams' / PyYAML's YAML 1.1 integer forms: binary, octal (`0` or `0o`), decimal, hex and sexagesimal, with `_`.
    static func isYAML11IntegerSyntax(_ bytes: Bytes) -> Bool {
        var index = 0
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") { index += 1 }
        let body = bytes[index...]
        guard let first = body.first else { return false }
        if body.count > 2, first == UInt8(ascii: "0"), body[index + 1] == UInt8(ascii: "b") {
            return body.dropFirst(2).allSatisfy { $0 == 0x30 || $0 == 0x31 || $0 == 0x5F }
        }
        if body.count > 2, first == UInt8(ascii: "0"), body[index + 1] == UInt8(ascii: "x") {
            return body.dropFirst(2).allSatisfy { hexValue($0) != nil || $0 == 0x5F }
        }
        if body.count > 2, first == UInt8(ascii: "0"), body[index + 1] == UInt8(ascii: "o") {
            return body.dropFirst(2).allSatisfy { ($0 >= 0x30 && $0 <= 0x37) || $0 == 0x5F }
        }
        if first == UInt8(ascii: "0") {
            return body.dropFirst().allSatisfy { ($0 >= 0x30 && $0 <= 0x37) || $0 == 0x5F }
        }
        guard isDigit(first) else { return false }
        if body.contains(UInt8(ascii: ":")) {
            let parts = body.split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false)
            guard parts[0].allSatisfy({ isDigit($0) || $0 == 0x5F }) else { return false }
            return parts.dropFirst().allSatisfy(isSexagesimalPart)
        }
        return body.allSatisfy { isDigit($0) || $0 == 0x5F }
    }

    /// `[0-5]?[0-9]`
    private static func isSexagesimalPart(_ part: ArraySlice<UInt8>) -> Bool {
        switch part.count {
        case 1: isDigit(part[part.startIndex])
        case 2: (0x30...0x35).contains(part[part.startIndex]) && isDigit(part[part.startIndex + 1])
        default: false
        }
    }

    /// The value of an integer in any supported schema's syntax, or `nil` if malformed or out of range. `yaml11`
    /// decides what a leading `0` means: octal in YAML 1.1, nothing in YAML 1.2.
    static func integer(_ bytes: Bytes, yaml11: Bool) -> Int? {
        if !yaml11, let value = coreInteger(bytes) { return value }
        guard isYAML11IntegerSyntax(bytes) else { return nil }
        var index = 0
        let negative = bytes.first == UInt8(ascii: "-")
        if negative || bytes.first == UInt8(ascii: "+") { index = 1 }
        let body = bytes[index...]
        if body.count > 2, body[index] == UInt8(ascii: "0") {
            switch body[index + 1] {
            case UInt8(ascii: "b"): return accumulate(body.dropFirst(2), radix: 2, negative: negative)
            case UInt8(ascii: "x"): return accumulate(body.dropFirst(2), radix: 16, negative: negative)
            case UInt8(ascii: "o"): return accumulate(body.dropFirst(2), radix: 8, negative: negative)
            default: break
            }
        }
        if body.contains(UInt8(ascii: ":")) {
            var total = 0
            for part in body.split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false) {
                guard let value = accumulate(part, radix: 10, negative: false) else { return nil }
                let (shifted, overflow1) = total.multipliedReportingOverflow(by: 60)
                let (next, overflow2) = shifted.addingReportingOverflow(value)
                if overflow1 || overflow2 { return nil }
                total = next
            }
            return negative ? -total : total
        }
        if body.first == UInt8(ascii: "0"), body.count > 1 {
            return accumulate(body.dropFirst(), radix: 8, negative: negative)
        }
        return accumulate(body, radix: 10, negative: negative)
    }

    /// Yams' YAML 1.1 float forms (which, like PyYAML's, also accept integers with an exponent such as `1e3`).
    static func isYAML11Float(_ bytes: Bytes) -> Bool {
        if matches(bytes, anyOf: Words.nan) { return true }
        var index = 0
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") { index += 1 }
        let signed = index > 0
        if matches(Array(bytes[index...]), anyOf: Words.infinity) { return true }
        guard index < bytes.count else { return false }
        if bytes[index] == UInt8(ascii: ".") {
            // `\.[0-9_]+([eE][-+][0-9]+)?`, unsigned only.
            guard !signed else { return false }
            index += 1
            let start = index
            while index < bytes.count, isDigit(bytes[index]) || bytes[index] == 0x5F { index += 1 }
            return index > start && exponent(bytes, &index, signRequired: true) && index == bytes.count
        }
        guard isDigit(bytes[index]) else { return false }
        while index < bytes.count, isDigit(bytes[index]) || bytes[index] == 0x5F { index += 1 }
        if index < bytes.count, bytes[index] == UInt8(ascii: ":") {
            // Sexagesimal: `[0-9][0-9_]*(:[0-5]?[0-9])+\.[0-9_]*`
            while index < bytes.count, bytes[index] == UInt8(ascii: ":") {
                index += 1
                let start = index
                while index < bytes.count, isDigit(bytes[index]) { index += 1 }
                guard isSexagesimalPart(bytes[start..<index]) else { return false }
            }
            guard index < bytes.count, bytes[index] == UInt8(ascii: ".") else { return false }
            index += 1
            while index < bytes.count, isDigit(bytes[index]) || bytes[index] == 0x5F { index += 1 }
            return index == bytes.count
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            while index < bytes.count, isDigit(bytes[index]) || bytes[index] == 0x5F { index += 1 }
        }
        return exponent(bytes, &index, signRequired: false) && index == bytes.count
    }

    /// `YYYY-MM-DD` or `YYYY-M-D(T| +)h:mm:ss(.f)?( *(Z|±h(:mm)?))?`
    static func isTimestamp(_ bytes: Bytes) -> Bool { YAML.Timestamp(bytes) != nil }
}
