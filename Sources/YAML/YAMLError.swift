extension YAML {
    /// Every failure the library owns: malformed input, syntax errors, schema and composition errors, exceeded limits and
    /// unrepresentable values.
    ///
    /// Errors carry the position of the problem and, when it is known, the source line it is on, so
    /// ``description`` reads like a compiler diagnostic:
    ///
    /// ```text
    /// 1:21: error: scanner: mapping values are not allowed in this context:
    /// key1: value1 key2: value2
    ///                     ^
    /// ```
    public struct Error: Swift.Error, Hashable, Sendable, CustomStringConvertible {
        /// The stage that failed. A struct rather than an enum so that new kinds are not a source-breaking change.
        public struct Kind: Hashable, Sendable, CustomStringConvertible {
            let name: String
            private init(_ name: String) { self.name = name }

            /// The bytes are not valid UTF-8/16/32 or contain characters YAML forbids (C0 controls other than tab and line
            /// breaks, DEL, C1 controls other than NEL, surrogates, U+FFFE, U+FFFF).
            public static let invalidInput = Kind("reader")
            /// The character stream cannot be split into tokens.
            public static let scanner = Kind("scanner")
            /// The tokens do not form a valid event stream.
            public static let parser = Kind("parser")
            /// Events cannot be assembled into a node graph (undefined alias, duplicate key, ...).
            public static let composer = Kind("composer")
            /// A node cannot be converted to the requested value (an invalid `!!int`, a cyclic alias, ...).
            public static let constructor = Kind("constructor")
            /// A ``YAML/Limits`` budget was exhausted.
            public static let limitExceeded = Kind("limit")
            /// A value cannot be written as YAML.
            public static let emitter = Kind("emitter")
            /// An RFC 9512 fragment identifier is malformed or does not resolve.
            public static let fragment = Kind("fragment")

            public var description: String { name }
        }

        public var kind: Kind
        /// What went wrong, in lowercase, without trailing punctuation.
        public var message: String
        /// Where it went wrong, if the error is tied to the source.
        public var location: YAML.SourceLocation?
        /// What was being read when the error happened (for example `while scanning a quoted scalar`).
        public var context: String?
        /// Where ``context`` started.
        public var contextLocation: YAML.SourceLocation?
        /// The source line containing ``location``.
        public var sourceLine: String?

        public init(
            _ kind: Kind,
            _ message: String,
            at location: YAML.SourceLocation? = nil,
            context: String? = nil,
            contextLocation: YAML.SourceLocation? = nil,
            sourceLine: String? = nil
        ) {
            self.kind = kind
            self.message = message
            self.location = location
            self.context = context
            self.contextLocation = contextLocation
            self.sourceLine = sourceLine
        }

        public var description: String {
            var text = ""
            if let location { text += "\(location): " }
            text += "error: \(kind): "
            if let context {
                text += context
                if let contextLocation, contextLocation != location { text += " (from \(contextLocation))" }
                text += ", "
            }
            text += message
            if let sourceLine, let location {
                text += ":\n\(sourceLine)\n"
                text += String(repeating: " ", count: max(location.column - 1, 0)) + "^"
            }
            return text
        }
    }
}

extension YAML.Error {
    /// Fills in ``sourceLine`` from the UTF-8 input the location refers to.
    func withSourceLine(from input: borrowing [UInt8], endIndex: Int) -> YAML.Error {
        guard sourceLine == nil, let location, location.offset <= endIndex else { return self }
        var start = min(location.offset, endIndex)
        while start > 0, input[start - 1] != 0x0A, input[start - 1] != 0x0D { start -= 1 }
        var end = start
        while end < endIndex, input[end] != 0x0A, input[end] != 0x0D { end += 1 }
        var copy = self
        copy.sourceLine = String(decoding: input[start..<end], as: Unicode.UTF8.self)
        return copy
    }
}
