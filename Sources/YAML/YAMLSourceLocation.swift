/// A position in YAML source text.
///
/// `line` and `column` are 1-based and count Unicode scalars (so a tab, an `é` or an emoji each advance the column by
/// one); `offset` is the 0-based byte offset into the UTF-8 form of the input (after any UTF-16/UTF-32 transcoding and
/// without a leading byte order mark).
public struct YAMLSourceLocation: Hashable, Sendable, Comparable, CustomStringConvertible {
    public var offset: Int
    public var line: Int
    public var column: Int

    init(offset: Int, line: Int, column: Int) {
        self.offset = offset
        self.line = line
        self.column = column
    }

    /// `line:column`, the conventional compiler-style position.
    public var description: String { "\(line):\(column)" }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
}

/// A half-open range of source text, from the first character of a construct to just past its last one.
public struct YAMLSourceRange: Hashable, Sendable, CustomStringConvertible {
    public var start: YAMLSourceLocation
    public var end: YAMLSourceLocation

    init(start: YAMLSourceLocation, end: YAMLSourceLocation) {
        self.start = start
        self.end = end
    }

    public var description: String { "\(start)-\(end)" }
}
