/// A node tag: a URI such as `tag:yaml.org,2002:str`, a local tag such as `!point`, or the non-specific tag `!`.
///
/// Shorthands (`!!int`, `!e!foo`) are expanded by the parser, so a tag is always in its full form.
public struct YAMLTag: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public var description: String { rawValue }

    /// The prefix of the tags the YAML specification defines (`!!`).
    static let standardPrefix = "tag:yaml.org,2002:"

    /// The non-specific tag `!`: a quoted-like scalar, a sequence or a mapping, never resolved by content.
    public static let nonSpecific = YAMLTag("!")

    public static let str = standard("str")
    public static let int = standard("int")
    public static let float = standard("float")
    public static let bool = standard("bool")
    public static let null = standard("null")
    public static let seq = standard("seq")
    public static let map = standard("map")
    public static let binary = standard("binary")
    public static let timestamp = standard("timestamp")
    public static let set = standard("set")
    public static let omap = standard("omap")
    public static let pairs = standard("pairs")
    public static let merge = standard("merge")
    public static let value = standard("value")

    /// `tag:yaml.org,2002:` followed by `name`, the expansion of `!!name`.
    static func standard(_ name: String) -> YAMLTag { YAMLTag(standardPrefix + name) }

    /// The compact form: `!!int` for standard tags, the tag itself for local ones, `!<uri>` otherwise.
    public var shorthand: String {
        if rawValue.hasPrefix(Self.standardPrefix) { return "!!" + rawValue.dropFirst(Self.standardPrefix.count) }
        if rawValue.hasPrefix("!") { return rawValue }
        return "!<\(rawValue)>"
    }
}

/// The version a `%YAML` directive declares.
public struct YAMLVersion: Hashable, Sendable, Comparable, CustomStringConvertible {
    public var major: Int
    public var minor: Int

    public init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    public static let v1_1 = YAMLVersion(major: 1, minor: 1)
    public static let v1_2 = YAMLVersion(major: 1, minor: 2)

    public var description: String { "\(major).\(minor)" }

    public static func < (lhs: Self, rhs: Self) -> Bool { (lhs.major, lhs.minor) < (rhs.major, rhs.minor) }
}

/// A `%TAG` directive: `handle` (`!`, `!!` or `!name!`) stands for `prefix`.
public struct YAMLTagDirective: Hashable, Sendable {
    public var handle: String
    public var prefix: String

    public init(handle: String, prefix: String) {
        self.handle = handle
        self.prefix = prefix
    }
}

/// One step of a YAML stream, as ``YAMLParser`` reports it and ``YAMLEmitter`` consumes it.
public struct YAMLEvent: Hashable, Sendable {
    @nonexhaustive
    public enum Kind: Hashable, Sendable {
        case streamStart
        case streamEnd
        /// `explicit` when the document starts with `---`.
        case documentStart(explicit: Bool, version: YAMLVersion?, tags: [YAMLTagDirective])
        /// `explicit` when the document ends with `...`.
        case documentEnd(explicit: Bool)
        /// `*name`.
        case alias(String)
        /// `tag` is `nil` when the scalar has no tag property (its type is then resolved from its content when
        /// plain, and is a string otherwise).
        case scalar(String, style: YAMLScalarStyle, anchor: String?, tag: YAMLTag?)
        case sequenceStart(style: YAMLCollectionStyle, anchor: String?, tag: YAMLTag?)
        case sequenceEnd
        case mappingStart(style: YAMLCollectionStyle, anchor: String?, tag: YAMLTag?)
        case mappingEnd
    }

    public var kind: Kind
    /// Where the event comes from; emitted events built in code carry an empty range at the origin.
    public var range: YAMLSourceRange

    init(_ kind: Kind, range: YAMLSourceRange = YAMLSourceRange(start: .origin, end: .origin)) {
        self.kind = kind
        self.range = range
    }
}

extension YAMLSourceLocation {
    /// The start of the input.
    static let origin = YAMLSourceLocation(offset: 0, line: 1, column: 1)
}
