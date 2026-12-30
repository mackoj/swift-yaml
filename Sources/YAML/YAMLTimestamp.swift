extension YAML {
    /// A YAML 1.1 `!!timestamp` (`2001-12-14t21:59:43.10-05:00`), kept as its calendar fields so that no date library is
    /// needed and nothing is lost: convert it with your own calendar when you need a `Date`.
    public struct Timestamp: Hashable, Sendable, CustomStringConvertible {
        public var year: Int
        public var month: Int
        public var day: Int
        public var hour: Int
        public var minute: Int
        public var second: Int
        public var nanosecond: Int
        /// The offset from UTC in seconds; `nil` for a date without a time, which YAML reads as UTC midnight.
        public var utcOffset: Int?

        public init(
            year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0, nanosecond: Int = 0,
            utcOffset: Int? = nil
        ) {
            self.year = year
            self.month = month
            self.day = day
            self.hour = hour
            self.minute = minute
            self.second = second
            self.nanosecond = nanosecond
            self.utcOffset = utcOffset
        }

        /// Parses the YAML 1.1 timestamp syntax; `nil` if `string` is not a timestamp.
        public init?(_ string: String) { self.init(Array(string.utf8)) }

        init?(_ bytes: [UInt8]) {
            var index = 0
            func number(minDigits: Int, maxDigits: Int) -> Int? {
                var value = 0
                var count = 0
                while index < bytes.count, count < maxDigits, ScalarSyntax.isDigit(bytes[index]) {
                    value = value * 10 + Int(bytes[index] - 0x30)
                    index += 1
                    count += 1
                }
                return count >= minDigits ? value : nil
            }
            func expect(_ character: Character) -> Bool {
                guard index < bytes.count, bytes[index] == character.asciiValue else { return false }
                index += 1
                return true
            }
            guard let year = number(minDigits: 4, maxDigits: 4), expect("-"),
                let month = number(minDigits: 1, maxDigits: 2), expect("-"),
                let day = number(minDigits: 1, maxDigits: 2)
            else { return nil }
            if index == bytes.count {
                // A date alone must be written `YYYY-MM-DD`.
                guard bytes.count == 10, (1...12).contains(month), (1...31).contains(day) else { return nil }
                self.init(year: year, month: month, day: day)
                return
            }
            if bytes[index] == UInt8(ascii: "T") || bytes[index] == UInt8(ascii: "t") {
                index += 1
            } else {
                let start = index
                while index < bytes.count, bytes[index] == 0x20 || bytes[index] == 0x09 { index += 1 }
                guard index > start else { return nil }
            }
            guard let hour = number(minDigits: 1, maxDigits: 2), expect(":"),
                let minute = number(minDigits: 2, maxDigits: 2), expect(":"),
                let second = number(minDigits: 2, maxDigits: 2)
            else { return nil }
            var nanosecond = 0
            if expect(".") {
                var scale = 100_000_000
                while index < bytes.count, ScalarSyntax.isDigit(bytes[index]) {
                    nanosecond += Int(bytes[index] - 0x30) * scale
                    scale /= 10
                    index += 1
                }
            }
            while index < bytes.count, bytes[index] == 0x20 || bytes[index] == 0x09 { index += 1 }
            var offset = 0
            if expect("Z") {
                offset = 0
            } else if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                let sign = bytes[index] == UInt8(ascii: "-") ? -1 : 1
                index += 1
                guard let hours = number(minDigits: 1, maxDigits: 2) else { return nil }
                var minutes = 0
                if expect(":") {
                    guard let value = number(minDigits: 2, maxDigits: 2) else { return nil }
                    minutes = value
                }
                offset = sign * (hours * 3600 + minutes * 60)
            } else if index < bytes.count, bytes[index - 1] == 0x20 || bytes[index - 1] == 0x09 {
                return nil
            }
            guard index == bytes.count, (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60,
                second < 61
            else { return nil }
            self.init(
                year: year, month: month, day: day, hour: hour, minute: minute, second: second, nanosecond: nanosecond,
                utcOffset: offset)
        }

        /// Seconds since 1970-01-01T00:00:00Z (proleptic Gregorian calendar), fractional seconds included.
        public var timeIntervalSince1970: Double {
            // Days from civil, Howard Hinnant's algorithm.
            let y = month <= 2 ? year - 1 : year
            let era = (y >= 0 ? y : y - 399) / 400
            let yearOfEra = y - era * 400
            let monthIndex = month > 2 ? month - 3 : month + 9
            let dayOfYear = (153 * monthIndex + 2) / 5 + day - 1
            let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
            let days = era * 146_097 + dayOfEra - 719_468
            let seconds = days * 86_400 + hour * 3600 + minute * 60 + second - (utcOffset ?? 0)
            return Double(seconds) + Double(nanosecond) / 1e9
        }

        /// The canonical form: `2001-12-14` for a date, otherwise `2001-12-14T21:59:43.1-05:00` (`Z` for UTC).
        public var description: String {
            func pad(_ value: Int, _ width: Int) -> String {
                let digits = String(value)
                return String(repeating: "0", count: max(0, width - digits.count)) + digits
            }
            var text = "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
            guard let utcOffset else { return text }
            text += "T\(pad(hour, 2)):\(pad(minute, 2)):\(pad(second, 2))"
            if nanosecond > 0 {
                var fraction = pad(nanosecond, 9)
                while fraction.hasSuffix("0") { fraction.removeLast() }
                text += "." + fraction
            }
            if utcOffset == 0 {
                text += "Z"
            } else {
                let magnitude = abs(utcOffset)
                text += (utcOffset < 0 ? "-" : "+") + pad(magnitude / 3600, 2) + ":" + pad(magnitude % 3600 / 60, 2)
            }
            return text
        }
    }
}

/// RFC 4648 base64, as `!!binary` uses it.
package enum Base64 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)

    /// Decodes base64, ignoring whitespace and line breaks (block scalars wrap it). `nil` if malformed.
    package static func decode(_ string: String) -> [UInt8]? {
        var output: [UInt8] = []
        output.reserveCapacity(string.utf8.count * 3 / 4)
        var accumulator: UInt32 = 0
        var bits = 0
        var padding = 0
        for byte in string.utf8 {
            let value: UInt8
            switch byte {
            case 0x41...0x5A: value = byte - 0x41
            case 0x61...0x7A: value = byte - 0x61 + 26
            case 0x30...0x39: value = byte - 0x30 + 52
            case UInt8(ascii: "+"): value = 62
            case UInt8(ascii: "/"): value = 63
            case UInt8(ascii: "="):
                padding += 1
                continue
            case 0x20, 0x09, 0x0A, 0x0D: continue
            default: return nil
            }
            guard padding == 0 else { return nil }
            accumulator = accumulator << 6 | UInt32(value)
            bits += 6
            if bits >= 8 {
                bits -= 8
                output.append(UInt8(truncatingIfNeeded: accumulator >> UInt32(bits)))
            }
        }
        guard padding <= 2, bits < 6 else { return nil }
        return output
    }

    /// Encodes `bytes` as base64 with padding and no line breaks.
    package static func encode(_ bytes: some Collection<UInt8>) -> String {
        var output: [UInt8] = []
        output.reserveCapacity((bytes.count + 2) / 3 * 4)
        var iterator = bytes.makeIterator()
        while let first = iterator.next() {
            let second = iterator.next()
            let third = iterator.next()
            let group = UInt32(first) << 16 | UInt32(second ?? 0) << 8 | UInt32(third ?? 0)
            output.append(alphabet[Int(group >> 18 & 63)])
            output.append(alphabet[Int(group >> 12 & 63)])
            output.append(second == nil ? UInt8(ascii: "=") : alphabet[Int(group >> 6 & 63)])
            output.append(third == nil ? UInt8(ascii: "=") : alphabet[Int(group & 63)])
        }
        return String(decoding: output, as: Unicode.UTF8.self)
    }
}
