/// Turns raw bytes into validated UTF-8, as YAML 1.2 §5.2 and RFC 9512 §3.3 describe.
///
/// A YAML stream may be UTF-8, UTF-16 or UTF-32, with or without a byte order mark; without one, the encoding is
/// deduced from the pattern of null bytes in the first four bytes (the first character of a YAML stream is always
/// ASCII). Everything downstream works on UTF-8 only.
enum Input {
    enum Encoding { case utf8, utf16BE, utf16LE, utf32BE, utf32LE }

    /// The encoding and the length of the byte order mark, if any.
    static func detect(_ bytes: [UInt8]) -> (Encoding, bomLength: Int) {
        let count = bytes.count
        func at(_ index: Int) -> UInt8? { index < count ? bytes[index] : nil }
        switch (at(0), at(1), at(2), at(3)) {
        case (0x00, 0x00, 0xFE, 0xFF): return (.utf32BE, 4)
        case (0xFF, 0xFE, 0x00, 0x00): return (.utf32LE, 4)
        case (0xFE, 0xFF, _, _): return (.utf16BE, 2)
        case (0xFF, 0xFE, _, _): return (.utf16LE, 2)
        case (0xEF, 0xBB, 0xBF, _): return (.utf8, 3)
        case (0x00, 0x00, 0x00, .some): return (.utf32BE, 0)
        case (.some, 0x00, 0x00, 0x00): return (.utf32LE, 0)
        case (0x00, .some, _, _): return (.utf16BE, 0)
        case (.some, 0x00, _, _): return (.utf16LE, 0)
        default: return (.utf8, 0)
        }
    }

    /// The bytes of `span` in an array.
    static func copy(_ span: Span<UInt8>) -> [UInt8] {
        // Not `Array(capacity:initializingWith:)`: Linux's standard library doesn't have it.
        var output: [UInt8] = []
        output.reserveCapacity(span.count)
        for index in span.indices { output.append(span[index]) }
        return output
    }

    /// Validated UTF-8 for `bytes`, without a leading byte order mark. A UTF-8 byte order mark is dropped in place:
    /// when the caller's array is not shared (bytes copied in from `Data`, a slice or a span), no second array is made.
    static func utf8(from bytes: consuming [UInt8]) throws(YAML.Error) -> [UInt8] {
        let (encoding, bomLength) = detect(bytes)
        var utf8: [UInt8]
        switch encoding {
        case .utf8:
            utf8 = bytes
            utf8.removeFirst(bomLength)
        case .utf16BE, .utf16LE:
            utf8 = try transcodeUTF16(bytes, from: bomLength, bigEndian: encoding == .utf16BE)
        case .utf32BE, .utf32LE:
            utf8 = try transcodeUTF32(bytes, from: bomLength, bigEndian: encoding == .utf32BE)
        }
        try validate(utf8)
        return utf8
    }

    /// Checks that `bytes` is well-formed UTF-8 made of YAML printable characters (`c-printable`, YAML 1.2 §5.1).
    static func validate(_ bytes: [UInt8]) throws(YAML.Error) {
        var index = 0
        let count = bytes.count
        while index < count {
            let lead = bytes[index]
            if lead < 0x80 {
                // c-printable: tab, LF, CR and 0x20...0x7E.
                if lead >= 0x20 && lead != 0x7F || lead == 0x09 || lead == 0x0A || lead == 0x0D {
                    index += 1
                    continue
                }
                throw invalid("control character U+\(hex(UInt32(lead))) is not allowed", bytes, index)
            }
            let length: Int
            var scalar: UInt32
            switch lead {
            case 0xC2...0xDF: length = 2; scalar = UInt32(lead & 0x1F)
            case 0xE0...0xEF: length = 3; scalar = UInt32(lead & 0x0F)
            case 0xF0...0xF4: length = 4; scalar = UInt32(lead & 0x07)
            default: throw invalid("invalid UTF-8 byte 0x\(hex(UInt32(lead)))", bytes, index)
            }
            guard index + length <= count else { throw invalid("truncated UTF-8 sequence", bytes, index) }
            for offset in 1..<length {
                let byte = bytes[index + offset]
                guard byte & 0xC0 == 0x80 else { throw invalid("invalid UTF-8 sequence", bytes, index) }
                scalar = scalar << 6 | UInt32(byte & 0x3F)
            }
            let minimum: UInt32 = length == 2 ? 0x80 : length == 3 ? 0x800 : 0x10000
            guard scalar >= minimum, scalar <= 0x10FFFF, !(0xD800...0xDFFF).contains(scalar) else {
                throw invalid("invalid UTF-8 sequence", bytes, index)
            }
            // c-printable: NEL, 0xA0...0xD7FF, 0xE000...0xFFFD and the supplementary planes.
            if (0x80...0x9F).contains(scalar) && scalar != 0x85 || scalar == 0xFFFE || scalar == 0xFFFF {
                throw invalid("control character U+\(hex(scalar)) is not allowed", bytes, index)
            }
            index += length
        }
    }

    private static func transcodeUTF16(
        _ bytes: [UInt8], from start: Int, bigEndian: Bool
    ) throws(YAML.Error)
        -> [UInt8]
    {
        var units: [UInt16] = []
        units.reserveCapacity((bytes.count - start) / 2)
        var index = start
        while index + 1 < bytes.count {
            let high = UInt16(bytes[bigEndian ? index : index + 1])
            let low = UInt16(bytes[bigEndian ? index + 1 : index])
            units.append(high << 8 | low)
            index += 2
        }
        if index < bytes.count { throw YAML.Error(.invalidInput, "truncated UTF-16 code unit") }
        var output: [UInt8] = []
        output.reserveCapacity(units.count)
        var decoder = Unicode.UTF16()
        var iterator = units.makeIterator()
        loop: while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar): append(scalar, to: &output)
            case .emptyInput: break loop
            case .error: throw YAML.Error(.invalidInput, "invalid UTF-16 sequence")
            }
        }
        return output
    }

    private static func transcodeUTF32(
        _ bytes: [UInt8], from start: Int, bigEndian: Bool
    ) throws(YAML.Error)
        -> [UInt8]
    {
        var output: [UInt8] = []
        output.reserveCapacity((bytes.count - start) / 4)
        var index = start
        while index + 3 < bytes.count {
            var value: UInt32 = 0
            for offset in 0..<4 {
                let byte = UInt32(bytes[index + (bigEndian ? offset : 3 - offset)])
                value = value << 8 | byte
            }
            guard let scalar = Unicode.Scalar(value) else {
                throw YAML.Error(.invalidInput, "invalid UTF-32 code unit 0x\(hex(value))")
            }
            append(scalar, to: &output)
            index += 4
        }
        if index < bytes.count { throw YAML.Error(.invalidInput, "truncated UTF-32 code unit") }
        return output
    }

    static func append(_ scalar: Unicode.Scalar, to output: inout [UInt8]) {
        for unit in Unicode.UTF8.encode(scalar)! { output.append(unit) }
    }

    /// `bytes` as a string, or `nil` when they are not well-formed UTF-8.
    static func string(validating bytes: [UInt8]) -> String? {
        // Not `String(validating:as:)`, which needs macOS 15. Decoding repairs malformed bytes, so the text then differs.
        let text = String(decoding: bytes, as: Unicode.UTF8.self)
        return text.utf8.elementsEqual(bytes) ? text : nil
    }

    private static func invalid(_ message: String, _ bytes: [UInt8], _ offset: Int) -> YAML.Error {
        YAML.Error(.invalidInput, message, at: location(of: offset, in: bytes))
    }

    /// The line and column of a byte offset, counted from the start.
    static func location(of offset: Int, in bytes: [UInt8]) -> YAML.SourceLocation {
        var line = 1
        var column = 1
        var index = 0
        while index < offset && index < bytes.count {
            let byte = bytes[index]
            if byte == 0x0A || byte == 0x0D && (index + 1 >= bytes.count || bytes[index + 1] != 0x0A) {
                line += 1
                column = 1
            } else if byte & 0xC0 != 0x80 && byte != 0x0D {
                column += 1
            }
            index += 1
        }
        return YAML.SourceLocation(offset: offset, line: line, column: column)
    }

    static func hex(_ value: UInt32) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }
}
