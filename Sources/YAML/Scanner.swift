extension YAML {
    /// How a scalar was written.
    public enum ScalarStyle: Hashable, Sendable, CaseIterable {
        case plain
        case singleQuoted
        case doubleQuoted
        /// `|`: line breaks are kept.
        case literal
        /// `>`: line breaks between non-indented lines become spaces.
        case folded
    }
}

extension YAML {
    /// How a sequence or mapping was written.
    public enum CollectionStyle: Hashable, Sendable, CaseIterable {
        /// Indentation-based (`- item`, `key: value`).
        case block
        /// JSON-like (`[a, b]`, `{a: b}`).
        case flow
    }
}

/// A scanner position: 0-based, as the indentation arithmetic expects.
struct Mark: Equatable {
    var index: Int
    var line: Int
    var column: Int

    var location: YAML.SourceLocation { YAML.SourceLocation(offset: index, line: line + 1, column: column + 1) }
}

struct Token {
    enum Kind {
        case streamStart
        case streamEnd
        case versionDirective(major: Int, minor: Int)
        case tagDirective(handle: String, prefix: String)
        case reservedDirective
        case documentStart
        case documentEnd
        case blockSequenceStart
        case blockMappingStart
        case blockEnd
        case flowSequenceStart
        case flowSequenceEnd
        case flowMappingStart
        case flowMappingEnd
        case blockEntry
        case flowEntry
        case key
        case value
        case alias(String)
        case anchor(String)
        /// `handle` is empty for a verbatim tag (`!<...>`), whose `suffix` is the whole tag.
        case tag(handle: String, suffix: String)
        case scalar(String, YAML.ScalarStyle)
    }

    var kind: Kind
    var start: Mark
    var end: Mark
}

/// Splits YAML 1.2 text into tokens.
///
/// The algorithm is libyaml's (a token queue with "simple key" bookkeeping so that a `KEY` token, and the
/// `BLOCK-MAPPING-START` that may precede it, can be inserted once the `:` that follows an implicit key is seen),
/// corrected where libyaml implements YAML 1.1: only `\n` and `\r` are line breaks, anchors may use any non-space
/// character except flow indicators, `:` may appear inside plain scalars in flow context, a `:` may follow a JSON-like
/// key without a space, tabs are separation (never indentation), and comments must be preceded by whitespace.
struct Scanner: ~Copyable {
    /// UTF-8, followed by `padding` zero bytes so that lookahead never needs a bounds test: a zero byte is the end
    /// of input, because ``Input/validate(_:)`` rejects NUL characters.
    let input: [UInt8]
    let endIndex: Int
    static let padding = 8

    private var mark = Mark(index: 0, line: 0, column: 0)

    private var tokens: [Token] = []
    private var tokensHead = 0
    /// How many tokens the parser has consumed.
    private var tokensParsed = 0
    private var tokenAvailable = false

    private var streamStartProduced = false
    private var streamEndProduced = false

    private var flowLevel = 0
    private var indent = -1
    private var indents: [Int] = []

    private var simpleKeyAllowed = false
    private var simpleKeys: [SimpleKey] = []
    /// Whether the last token is a JSON-like node (a quoted scalar or a flow collection) in flow context, after which
    /// a `:` is a value indicator even without a following space (`{"a":b}`).
    private var afterJSONLikeNode = false
    /// Whether the current line starts with a tab (before the next token).
    private var tabAtLineStart = false
    /// Whether the white space before the next token contains a tab: such a token may not open a block collection,
    /// as its column would then depend on the tab width.
    private var tabBeforeToken = false
    /// For each open flow collection, whether it is a mapping (where implicit keys may span lines).
    private var flowMappings: [Bool] = []

    private struct SimpleKey {
        var possible: Bool
        var required: Bool
        var tokenNumber: Int
        var mark: Mark
        /// Implicit keys in flow mappings may span lines; elsewhere they may not.
        var multiline: Bool
        /// Whether the key is preceded by white space containing a tab.
        var afterTab: Bool
    }

    /// ``YAML/Options/lenientFlowIndentation``: flow lines aren't checked against the block indentation.
    let lenientFlowIndentation: Bool

    init(utf8: [UInt8], lenientFlowIndentation: Bool = false) {
        self.lenientFlowIndentation = lenientFlowIndentation
        endIndex = utf8.count
        var padded = utf8
        padded.append(contentsOf: repeatElement(0, count: Self.padding))
        input = padded
    }

    var location: YAML.SourceLocation { mark.location }

    // MARK: - Public interface

    /// The next token, without consuming it.
    mutating func peekToken() throws(YAML.Error) -> Token {
        if !tokenAvailable { try fetchMoreTokens() }
        return tokens[tokensHead]
    }

    /// Consumes the token returned by ``peekToken()``.
    mutating func skipToken() {
        tokenAvailable = false
        tokensParsed += 1
        if case .streamEnd = tokens[tokensHead].kind { streamEndProduced = true }
        tokensHead += 1
        if tokensHead > 64 && tokensHead * 2 > tokens.count {
            tokens.removeSubrange(0..<tokensHead)
            tokensHead = 0
        }
    }

    // MARK: - Character classes

    @inline(__always) private func peek(_ offset: Int = 0) -> UInt8 { input[mark.index + offset] }

    @inline(__always) private static func isBlank(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 }
    @inline(__always) private static func isBreak(_ byte: UInt8) -> Bool { byte == 0x0A || byte == 0x0D }
    @inline(__always) private static func isBreakOrEnd(_ byte: UInt8) -> Bool { byte == 0 || isBreak(byte) }
    @inline(__always) private static func isBlankOrEnd(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0
    }
    @inline(__always) private static func isFlowIndicator(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: ",") || byte == UInt8(ascii: "[") || byte == UInt8(ascii: "]")
            || byte == UInt8(ascii: "{") || byte == UInt8(ascii: "}")
    }
    @inline(__always) private static func width(_ lead: UInt8) -> Int {
        lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4
    }
    private static func isHex(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
    }
    private static func hexValue(_ byte: UInt8) -> UInt32 {
        switch byte {
        case 0x30...0x39: UInt32(byte - 0x30)
        case 0x41...0x46: UInt32(byte - 0x41 + 10)
        default: UInt32(byte - 0x61 + 10)
        }
    }
    private static func isWordChar(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
            || byte == UInt8(ascii: "-")
    }

    private func isDocumentIndicator(_ char: UInt8) -> Bool {
        mark.column == 0 && peek() == char && peek(1) == char && peek(2) == char && Self.isBlankOrEnd(peek(3))
    }

    // MARK: - Moving

    /// Moves past one (possibly multi-byte) non-break character.
    @inline(__always) private mutating func advance() {
        mark.index += Self.width(peek())
        mark.column += 1
    }

    /// Moves to `end`, a character boundary further on the same line.
    @inline(__always) private mutating func advance(to end: Int) {
        // A character is one column, however many bytes it takes: continuation bytes don't count.
        for index in mark.index..<end where input[index] & 0xC0 != 0x80 { mark.column += 1 }
        mark.index = end
    }

    /// Moves past one non-break character, appending it to `buffer`.
    @inline(__always) private mutating func advance(into buffer: inout [UInt8]) {
        let width = Self.width(peek())
        buffer.append(contentsOf: input[mark.index..<mark.index + width])
        mark.index += width
        mark.column += 1
    }

    /// Moves past a line break (`\n`, `\r` or `\r\n`).
    @inline(__always) private mutating func advanceLine() {
        if peek() == 0x0D && peek(1) == 0x0A { mark.index += 2 } else { mark.index += 1 }
        mark.line += 1
        mark.column = 0
    }

    /// Moves past a line break, appending its normalised form (`\n`) to `buffer`.
    private mutating func readBreak(into buffer: inout [UInt8]) {
        advanceLine()
        buffer.append(0x0A)
    }

    // MARK: - Errors

    private func error(_ context: String?, _ contextMark: Mark?, _ problem: String) -> YAML.Error {
        YAML.Error(.scanner, problem, at: mark.location, context: context, contextLocation: contextMark?.location)
    }

    // MARK: - Token queue

    private mutating func fetchMoreTokens() throws(YAML.Error) {
        while true {
            var needMore = tokensHead == tokens.count
            if !needMore {
                try staleSimpleKeys()
                for key in simpleKeys where key.possible && key.tokenNumber == tokensParsed {
                    needMore = true
                    break
                }
            }
            if !needMore { break }
            try fetchNextToken()
        }
        tokenAvailable = true
    }

    private mutating func append(_ kind: Token.Kind, from start: Mark) {
        tokens.append(Token(kind: kind, start: start, end: mark))
    }

    private mutating func fetchNextToken() throws(YAML.Error) {
        if streamEndProduced { throw error(nil, nil, "no more tokens") }
        if !streamStartProduced { return fetchStreamStart() }

        try scanToNextToken()
        try staleSimpleKeys()
        unrollIndent(to: mark.column)

        let char = peek()
        if char == 0 && mark.index >= endIndex { return try fetchStreamEnd() }

        if tabAtLineStart && flowLevel == 0 && char != UInt8(ascii: "[") && char != UInt8(ascii: "{")
            && char != UInt8(ascii: "]") && char != UInt8(ascii: "}") && char != UInt8(ascii: ",")
        {
            throw error(nil, nil, "found a tab character where an indentation space is expected")
        }

        if mark.column == 0 && char == UInt8(ascii: "%") { return try fetchDirective() }
        if isDocumentIndicator(UInt8(ascii: "-")) { return try fetchDocumentIndicator(.documentStart) }
        if isDocumentIndicator(UInt8(ascii: ".")) { return try fetchDocumentIndicator(.documentEnd) }

        let next = peek(1)
        let afterJSONLike = afterJSONLikeNode
        afterJSONLikeNode = false
        switch char {
        case UInt8(ascii: "["): return try fetchFlowCollectionStart(.flowSequenceStart)
        case UInt8(ascii: "{"): return try fetchFlowCollectionStart(.flowMappingStart)
        case UInt8(ascii: "]"): return try fetchFlowCollectionEnd(.flowSequenceEnd)
        case UInt8(ascii: "}"): return try fetchFlowCollectionEnd(.flowMappingEnd)
        case UInt8(ascii: ","): return try fetchFlowEntry()
        case UInt8(ascii: "-") where Self.isBlankOrEnd(next): return try fetchBlockEntry()
        case UInt8(ascii: "?") where Self.isBlankOrEnd(next) || flowLevel > 0 && Self.isFlowIndicator(next):
            return try fetchKey()
        case UInt8(ascii: ":")
        where Self.isBlankOrEnd(next)
            || flowLevel > 0 && (Self.isFlowIndicator(next) || afterJSONLike):
            return try fetchValue()
        case UInt8(ascii: "*"): return try fetchAnchor(alias: true)
        case UInt8(ascii: "&"): return try fetchAnchor(alias: false)
        case UInt8(ascii: "!"): return try fetchTag()
        case UInt8(ascii: "|") where flowLevel == 0: return try fetchBlockScalar(folded: false)
        case UInt8(ascii: ">") where flowLevel == 0: return try fetchBlockScalar(folded: true)
        case UInt8(ascii: "'"): return try fetchFlowScalar(double: false)
        case UInt8(ascii: "\""): return try fetchFlowScalar(double: true)
        default: break
        }

        // A plain scalar starts with any non-space character except the indicators; `-`, `?` and `:` start one when
        // followed by a "safe" (non-space, and in flow context non-flow-indicator) character.
        let isIndicator: Bool
        switch char {
        case UInt8(ascii: "-"), UInt8(ascii: "?"), UInt8(ascii: ":"):
            isIndicator = Self.isBlankOrEnd(next) || flowLevel > 0 && Self.isFlowIndicator(next)
        case UInt8(ascii: ","), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"),
            UInt8(ascii: "#"), UInt8(ascii: "&"), UInt8(ascii: "*"), UInt8(ascii: "!"), UInt8(ascii: "|"),
            UInt8(ascii: ">"), UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "%"), UInt8(ascii: "@"),
            UInt8(ascii: "`"):
            isIndicator = true
        default:
            isIndicator = Self.isBlankOrEnd(char)
        }
        if !isIndicator { return try fetchPlainScalar() }

        let problem =
            switch char {
            case UInt8(ascii: "#"): "comments must be separated from other tokens by white space"
            case UInt8(ascii: "@"), UInt8(ascii: "`"): "found reserved indicator '\(Character(Unicode.Scalar(char)))'"
            case UInt8(ascii: "\t"): "found a tab character that cannot start any token"
            case UInt8(ascii: "-"), UInt8(ascii: "?"), UInt8(ascii: ":"):
                "found '\(Character(Unicode.Scalar(char)))' that cannot start any token in a flow collection"
            default: "found character that cannot start any token"
            }
        throw error("while scanning for the next token", mark, problem)
    }

    // MARK: - Simple keys

    private mutating func staleSimpleKeys() throws(YAML.Error) {
        for position in simpleKeys.indices {
            let key = simpleKeys[position]
            // A simple (implicit) key is limited to a single line and 1024 characters.
            if key.possible && (!key.multiline && key.mark.line < mark.line || key.mark.index + 1024 < mark.index) {
                if key.required {
                    throw YAML.Error(
                        .scanner, "could not find expected ':'", at: mark.location,
                        context: "while scanning a simple key", contextLocation: key.mark.location)
                }
                simpleKeys[position].possible = false
            }
        }
    }

    private mutating func saveSimpleKey() throws(YAML.Error) {
        let required = flowLevel == 0 && indent == mark.column
        guard simpleKeyAllowed else { return }
        let key = SimpleKey(
            possible: true, required: required, tokenNumber: tokensParsed + tokens.count - tokensHead, mark: mark,
            multiline: flowMappings.last == true, afterTab: tabBeforeToken)
        try removeSimpleKey()
        simpleKeys[simpleKeys.count - 1] = key
    }

    private mutating func removeSimpleKey() throws(YAML.Error) {
        let key = simpleKeys[simpleKeys.count - 1]
        if key.possible && key.required {
            throw YAML.Error(
                .scanner, "could not find expected ':'", at: mark.location,
                context: "while scanning a simple key", contextLocation: key.mark.location)
        }
        simpleKeys[simpleKeys.count - 1].possible = false
    }

    private mutating func increaseFlowLevel(mapping: Bool) {
        flowMappings.append(mapping)
        simpleKeys.append(
            SimpleKey(possible: false, required: false, tokenNumber: 0, mark: mark, multiline: false, afterTab: false))
        flowLevel += 1
    }

    private mutating func decreaseFlowLevel() {
        if flowLevel > 0 {
            flowLevel -= 1
            simpleKeys.removeLast()
            flowMappings.removeLast()
        }
    }

    // MARK: - Indentation

    /// Opens a block collection when `column` is deeper than the current indentation; `tokenNumber` is where to insert
    /// the start token (`nil` to append).
    private mutating func rollIndent(
        _ column: Int, tokenNumber: Int?, _ kind: Token.Kind, at start: Mark, afterTab: Bool
    ) throws(YAML.Error) {
        guard flowLevel == 0, indent < column else { return }
        if afterTab {
            throw YAML.Error(
                .scanner, "found a tab character where an indentation space is expected", at: start.location)
        }
        indents.append(indent)
        indent = column
        let token = Token(kind: kind, start: start, end: start)
        if let tokenNumber {
            tokens.insert(token, at: tokensHead + tokenNumber - tokensParsed)
        } else {
            tokens.append(token)
        }
    }

    /// Closes the block collections deeper than `column`.
    private mutating func unrollIndent(to column: Int) {
        guard flowLevel == 0 else { return }
        while indent > column {
            tokens.append(Token(kind: .blockEnd, start: mark, end: mark))
            indent = indents.removeLast()
        }
    }

    // MARK: - Fetchers

    private mutating func fetchStreamStart() {
        indent = -1
        simpleKeys.append(
            SimpleKey(possible: false, required: false, tokenNumber: 0, mark: mark, multiline: false, afterTab: false))
        simpleKeyAllowed = true
        streamStartProduced = true
        append(.streamStart, from: mark)
    }

    private mutating func fetchStreamEnd() throws(YAML.Error) {
        if mark.column != 0 {
            mark.column = 0
            mark.line += 1
        }
        unrollIndent(to: -1)
        try removeSimpleKey()
        // No `:` can follow in the collections left open either: a key still possible there would ask for more tokens
        // after the last one, without end.
        for level in simpleKeys.indices { simpleKeys[level].possible = false }
        simpleKeyAllowed = false
        append(.streamEnd, from: mark)
    }

    private mutating func fetchDirective() throws(YAML.Error) {
        unrollIndent(to: -1)
        try removeSimpleKey()
        simpleKeyAllowed = false
        let start = mark
        let kind = try scanDirective()
        append(kind, from: start)
    }

    private mutating func fetchDocumentIndicator(_ kind: Token.Kind) throws(YAML.Error) {
        unrollIndent(to: -1)
        try removeSimpleKey()
        simpleKeyAllowed = false
        let start = mark
        advance()
        advance()
        advance()
        append(kind, from: start)
        if case .documentEnd = kind {
            // Only a comment may follow `...` on its line.
            while Self.isBlank(peek()) { advance() }
            if peek() == UInt8(ascii: "#") {
                if !Self.isBlank(input[mark.index - 1]) {
                    throw error(nil, nil, "comments must be separated from other tokens by white space")
                }
            } else if !Self.isBreakOrEnd(peek()) {
                throw error("while scanning a document end marker", start, "found content after '...'")
            }
        }
    }

    private mutating func fetchFlowCollectionStart(_ kind: Token.Kind) throws(YAML.Error) {
        try saveSimpleKey()
        if case .flowMappingStart = kind { increaseFlowLevel(mapping: true) } else { increaseFlowLevel(mapping: false) }
        simpleKeyAllowed = true
        let start = mark
        advance()
        append(kind, from: start)
    }

    private mutating func fetchFlowCollectionEnd(_ kind: Token.Kind) throws(YAML.Error) {
        try removeSimpleKey()
        decreaseFlowLevel()
        simpleKeyAllowed = false
        let start = mark
        advance()
        append(kind, from: start)
        if flowLevel > 0 { afterJSONLikeNode = true }
    }

    private mutating func fetchFlowEntry() throws(YAML.Error) {
        try removeSimpleKey()
        simpleKeyAllowed = true
        let start = mark
        advance()
        append(.flowEntry, from: start)
    }

    private mutating func fetchBlockEntry() throws(YAML.Error) {
        if flowLevel == 0 {
            guard simpleKeyAllowed else {
                throw error(nil, nil, "block sequence entries are not allowed in this context")
            }
            try rollIndent(mark.column, tokenNumber: nil, .blockSequenceStart, at: mark, afterTab: tabBeforeToken)
        } else {
            throw error(nil, nil, "block sequence entries are not allowed in a flow collection")
        }
        try removeSimpleKey()
        simpleKeyAllowed = true
        let start = mark
        advance()
        append(.blockEntry, from: start)
    }

    private mutating func fetchKey() throws(YAML.Error) {
        if flowLevel == 0 {
            guard simpleKeyAllowed else { throw error(nil, nil, "mapping keys are not allowed in this context") }
            try rollIndent(mark.column, tokenNumber: nil, .blockMappingStart, at: mark, afterTab: tabBeforeToken)
        }
        try removeSimpleKey()
        simpleKeyAllowed = flowLevel == 0
        let start = mark
        advance()
        append(.key, from: start)
    }

    private mutating func fetchValue() throws(YAML.Error) {
        let key = simpleKeys[simpleKeys.count - 1]
        if key.possible {
            tokens.insert(
                Token(kind: .key, start: key.mark, end: key.mark), at: tokensHead + key.tokenNumber - tokensParsed)
            try rollIndent(
                key.mark.column, tokenNumber: key.tokenNumber, .blockMappingStart, at: key.mark, afterTab: key.afterTab)
            simpleKeys[simpleKeys.count - 1].possible = false
            simpleKeyAllowed = false
        } else {
            if flowLevel == 0 {
                guard simpleKeyAllowed else {
                    throw error(nil, nil, "mapping values are not allowed in this context")
                }
                try rollIndent(mark.column, tokenNumber: nil, .blockMappingStart, at: mark, afterTab: tabBeforeToken)
            }
            simpleKeyAllowed = flowLevel == 0
        }
        let start = mark
        advance()
        append(.value, from: start)
    }

    private mutating func fetchAnchor(alias: Bool) throws(YAML.Error) {
        try saveSimpleKey()
        simpleKeyAllowed = false
        let start = mark
        advance()
        var name: [UInt8] = []
        while !Self.isBlankOrEnd(peek()) && !Self.isFlowIndicator(peek()) { advance(into: &name) }
        if name.isEmpty {
            throw error(
                alias ? "while scanning an alias" : "while scanning an anchor", start,
                "did not find expected alphabetic or numeric character")
        }
        let string = String(decoding: name, as: Unicode.UTF8.self)
        append(alias ? .alias(string) : .anchor(string), from: start)
    }

    private mutating func fetchTag() throws(YAML.Error) {
        try saveSimpleKey()
        simpleKeyAllowed = false
        let start = mark
        let kind = try scanTag()
        append(kind, from: start)
    }

    private mutating func fetchBlockScalar(folded: Bool) throws(YAML.Error) {
        try removeSimpleKey()
        simpleKeyAllowed = true
        let start = mark
        let value = try scanBlockScalar(folded: folded)
        append(.scalar(value, folded ? .folded : .literal), from: start)
    }

    private mutating func fetchFlowScalar(double: Bool) throws(YAML.Error) {
        try saveSimpleKey()
        simpleKeyAllowed = false
        let start = mark
        let value = try scanFlowScalar(double: double)
        append(.scalar(value, double ? .doubleQuoted : .singleQuoted), from: start)
        if flowLevel > 0 { afterJSONLikeNode = true }
    }

    private mutating func fetchPlainScalar() throws(YAML.Error) {
        try saveSimpleKey()
        simpleKeyAllowed = false
        let start = mark
        var end = mark
        let value = try scanPlainScalar(end: &end)
        tokens.append(Token(kind: .scalar(value, .plain), start: start, end: end))
    }

    // MARK: - Scanners

    private mutating func scanToNextToken() throws(YAML.Error) {
        var atLineStart = mark.column == 0
        var firstTabColumn = Int.max
        tabAtLineStart = false
        tabBeforeToken = false
        while true {
            // A byte order mark may start any document.
            if mark.column == 0 && peek() == 0xEF && peek(1) == 0xBB && peek(2) == 0xBF { mark.index += 3 }
            while true {
                let char = peek()
                if char == 0x20 {
                    advance()
                } else if char == 0x09 {
                    if mark.column == 0 { tabAtLineStart = true }
                    firstTabColumn = min(firstTabColumn, mark.column)
                    tabBeforeToken = true
                    advance()
                } else {
                    break
                }
            }
            if peek() == UInt8(ascii: "#") {
                if mark.index > 0 && !Self.isBlankOrEnd(input[mark.index - 1]) { return }
                while !Self.isBreakOrEnd(peek()) { advance() }
            }
            guard Self.isBreak(peek()) else {
                if atLineStart && flowLevel > 0 && !lenientFlowIndentation && min(firstTabColumn, mark.column) <= indent
                    && peek() != 0
                {
                    throw error(nil, nil, "found a line of a flow collection with insufficient indentation")
                }
                return
            }
            advanceLine()
            atLineStart = true
            firstTabColumn = .max
            tabAtLineStart = false
            tabBeforeToken = false
            if flowLevel == 0 { simpleKeyAllowed = true }
        }
    }

    /// Skips blanks and a comment, then requires the end of the line.
    private mutating func scanLineTrailer(context: String, start: Mark) throws(YAML.Error) {
        while Self.isBlank(peek()) { advance() }
        if peek() == UInt8(ascii: "#") {
            if !Self.isBlank(input[mark.index - 1]) {
                throw error(context, start, "comments must be separated from other tokens by white space")
            }
            while !Self.isBreakOrEnd(peek()) { advance() }
        }
        guard Self.isBreakOrEnd(peek()) else {
            throw error(context, start, "did not find expected comment or line break")
        }
    }

    private mutating func scanDirective() throws(YAML.Error) -> Token.Kind {
        let start = mark
        advance()
        var nameBytes: [UInt8] = []
        while !Self.isBlankOrEnd(peek()) { advance(into: &nameBytes) }
        if nameBytes.isEmpty {
            throw error("while scanning a directive", start, "could not find expected directive name")
        }
        let name = String(decoding: nameBytes, as: Unicode.UTF8.self)
        let kind: Token.Kind
        switch name {
        case "YAML":
            guard Self.isBlank(peek()) else {
                throw error("while scanning a %YAML directive", start, "did not find expected whitespace")
            }
            while Self.isBlank(peek()) { advance() }
            let major = try scanVersionNumber(start: start)
            guard peek() == UInt8(ascii: ".") else {
                throw error("while scanning a %YAML directive", start, "did not find expected digit or '.' character")
            }
            advance()
            let minor = try scanVersionNumber(start: start)
            kind = .versionDirective(major: major, minor: minor)
        case "TAG":
            guard Self.isBlank(peek()) else {
                throw error("while scanning a %TAG directive", start, "did not find expected whitespace")
            }
            while Self.isBlank(peek()) { advance() }
            let handle = try scanTagHandle(directive: true, start: start)
            guard Self.isBlank(peek()) else {
                throw error("while scanning a %TAG directive", start, "did not find expected whitespace")
            }
            while Self.isBlank(peek()) { advance() }
            let prefix = try scanTagURI(verbatim: true, prefix: [], start: start)
            guard Self.isBlankOrEnd(peek()) else {
                throw error("while scanning a %TAG directive", start, "did not find expected whitespace or line break")
            }
            kind = .tagDirective(handle: handle, prefix: prefix)
        default:
            // Reserved directives are ignored (YAML 1.2 §6.8).
            while !Self.isBreakOrEnd(peek()) {
                if peek() == UInt8(ascii: "#") && Self.isBlank(input[mark.index - 1]) { break }
                advance()
            }
            kind = .reservedDirective
        }
        try scanLineTrailer(context: "while scanning a directive", start: start)
        return kind
    }

    private mutating func scanVersionNumber(start: Mark) throws(YAML.Error) -> Int {
        var value = 0
        var length = 0
        while (0x30...0x39).contains(peek()) {
            length += 1
            if length > 9 {
                throw error("while scanning a %YAML directive", start, "found extremely long version number")
            }
            value = value * 10 + Int(peek() - 0x30)
            advance()
        }
        if length == 0 {
            throw error("while scanning a %YAML directive", start, "did not find expected version number")
        }
        return value
    }

    private mutating func scanTag() throws(YAML.Error) -> Token.Kind {
        let start = mark
        var handle: String
        var suffix: String
        if peek(1) == UInt8(ascii: "<") {
            // Verbatim: `!<tag:yaml.org,2002:str>`.
            advance()
            advance()
            handle = ""
            suffix = try scanTagURI(verbatim: true, prefix: [], start: start)
            guard peek() == UInt8(ascii: ">") else {
                throw error("while scanning a tag", start, "did not find the expected '>'")
            }
            advance()
        } else {
            let first = try scanTagHandle(directive: false, start: start)
            if first.count > 1 && first.hasPrefix("!") && first.hasSuffix("!") {
                // `!!suffix` or `!named!suffix`.
                handle = first
                suffix = try scanTagURI(verbatim: false, prefix: [], start: start)
                if suffix.isEmpty {
                    throw error("while parsing a tag", start, "did not find expected tag URI")
                }
            } else {
                // `!suffix`, or the non-specific `!`.
                handle = "!"
                suffix = try scanTagURI(verbatim: false, prefix: Array(first.utf8.dropFirst()), start: start)
            }
        }
        let next = peek()
        guard Self.isBlankOrEnd(next) || flowLevel > 0 && Self.isFlowIndicator(next) else {
            throw error("while scanning a tag", start, "did not find expected whitespace or line break")
        }
        return .tag(handle: handle, suffix: suffix)
    }

    private mutating func scanTagHandle(directive: Bool, start: Mark) throws(YAML.Error) -> String {
        let context = directive ? "while scanning a %TAG directive" : "while scanning a tag"
        guard peek() == UInt8(ascii: "!") else { throw error(context, start, "did not find expected '!'") }
        var bytes: [UInt8] = [UInt8(ascii: "!")]
        advance()
        while Self.isWordChar(peek()) { advance(into: &bytes) }
        if peek() == UInt8(ascii: "!") {
            advance(into: &bytes)
        } else if directive && !(bytes.count == 1) {
            // A %TAG handle is `!`, `!!` or `!word!`.
            throw error(context, start, "did not find expected '!'")
        }
        return String(decoding: bytes, as: Unicode.UTF8.self)
    }

    /// Scans a tag URI (or shorthand suffix), decoding `%XX` escapes.
    private mutating func scanTagURI(verbatim: Bool, prefix: [UInt8], start: Mark) throws(YAML.Error) -> String {
        var bytes = prefix
        while true {
            let char = peek()
            let allowed: Bool
            switch char {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, UInt8(ascii: "-"), UInt8(ascii: ";"), UInt8(ascii: "/"),
                UInt8(ascii: "?"), UInt8(ascii: ":"), UInt8(ascii: "@"), UInt8(ascii: "&"), UInt8(ascii: "="),
                UInt8(ascii: "+"), UInt8(ascii: "$"), UInt8(ascii: "."), UInt8(ascii: "%"), UInt8(ascii: "_"),
                UInt8(ascii: "~"), UInt8(ascii: "*"), UInt8(ascii: "'"), UInt8(ascii: "("), UInt8(ascii: ")"),
                UInt8(ascii: "#"):
                allowed = true
            case UInt8(ascii: "!"), UInt8(ascii: ","), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "{"),
                UInt8(ascii: "}"):
                // Shorthand suffixes exclude `!` and the flow indicators (`ns-tag-char`).
                allowed = verbatim
            default:
                allowed = false
            }
            guard allowed else { break }
            if char == UInt8(ascii: "%") {
                guard Self.isHex(peek(1)), Self.isHex(peek(2)) else {
                    throw error("while parsing a tag", start, "did not find URI escaped octet")
                }
                bytes.append(UInt8(Self.hexValue(peek(1)) << 4 | Self.hexValue(peek(2))))
                advance()
                advance()
                advance()
            } else {
                advance(into: &bytes)
            }
        }
        guard let string = String(validating: bytes, as: Unicode.UTF8.self) else {
            throw error("while parsing a tag", start, "found an invalid UTF-8 escape in a tag")
        }
        return string
    }

    private mutating func scanBlockScalar(folded: Bool) throws(YAML.Error) -> String {
        let start = mark
        let context = "while scanning a block scalar"
        advance()

        // Header: chomping (`+`/`-`) and indentation (1-9) indicators, in either order.
        var chomping = 0
        var increment = 0
        for _ in 0..<2 {
            let char = peek()
            if (char == UInt8(ascii: "+") || char == UInt8(ascii: "-")) && chomping == 0 {
                chomping = char == UInt8(ascii: "+") ? 1 : -1
                advance()
            } else if (0x30...0x39).contains(char) && increment == 0 {
                guard char != 0x30 else {
                    throw error(context, start, "found an indentation indicator equal to 0")
                }
                increment = Int(char - 0x30)
                advance()
            }
        }
        try scanLineTrailer(context: context, start: start)
        if Self.isBreak(peek()) { advanceLine() }

        var blockIndent: Int?
        if increment != 0 { blockIndent = indent >= 0 ? indent + increment : increment }

        var content: [UInt8] = []
        var leadingBreak: [UInt8] = []
        var trailingBreaks: [UInt8] = []
        try scanBlockScalarBreaks(&blockIndent, &trailingBreaks, start: start)

        var leadingBlank = false
        while mark.column == blockIndent && peek() != 0 && !isDocumentIndicator(UInt8(ascii: "-"))
            && !isDocumentIndicator(UInt8(ascii: "."))
        {
            let trailingBlank = Self.isBlank(peek())
            if folded && leadingBreak == [0x0A] && !leadingBlank && !trailingBlank {
                if trailingBreaks.isEmpty { content.append(0x20) }
                leadingBreak.removeAll(keepingCapacity: true)
            } else {
                content.append(contentsOf: leadingBreak)
                leadingBreak.removeAll(keepingCapacity: true)
            }
            content.append(contentsOf: trailingBreaks)
            trailingBreaks.removeAll(keepingCapacity: true)
            leadingBlank = Self.isBlank(peek())
            let lineStart = content.count
            var lineEnd = mark.index
            while !Self.isBreakOrEnd(input[lineEnd]) { lineEnd += 1 }
            content.append(contentsOf: input[mark.index..<lineEnd])
            advance(to: lineEnd)
            if peek() == 0 {
                // The end of the input ends the last line without a line break to keep (b-chomped-last, YAML 1.2
                // §8.1.1.2), as libyaml reads it. The yaml-test-suite (L24T/01) still expects one after a last line
                // of spaces only.
                if content[lineStart...].allSatisfy(Self.isBlank) { leadingBreak.append(0x0A) }
                break
            }
            readBreak(into: &leadingBreak)
            try scanBlockScalarBreaks(&blockIndent, &trailingBreaks, start: start)
        }

        if chomping != -1 { content.append(contentsOf: leadingBreak) }
        if chomping == 1 { content.append(contentsOf: trailingBreaks) }
        return String(decoding: content, as: Unicode.UTF8.self)
    }

    /// Consumes empty lines (and indentation) before block scalar content, detecting the indentation from the first
    /// non-empty line when it is not known yet.
    private mutating func scanBlockScalarBreaks(
        _ blockIndent: inout Int?, _ breaks: inout [UInt8], start: Mark
    ) throws(YAML.Error) {
        let context = "while scanning a block scalar"
        let autoDetect = blockIndent == nil
        var maxIndent = 0
        var maxEmptyIndent = 0
        while true {
            while mark.column < blockIndent ?? .max && peek() == 0x20 { advance() }
            if mark.column > maxIndent { maxIndent = mark.column }
            if peek() == 0x09 && mark.column < blockIndent ?? .max {
                // Tabs are never indentation. Past the parent's indentation, a tab starts the content; before it, a tab
                // is only allowed on an otherwise empty line, once the indentation is known.
                if blockIndent == nil && mark.column > indent { break }
                guard Self.isBreakOrEnd(nextNonBlank()) else { break }
                if blockIndent == nil {
                    throw error(context, start, "found a tab character where an indentation space is expected")
                }
                while Self.isBlank(peek()) { advance() }
            }
            if peek() == 0 && mark.column > 0 && mark.line > start.line {
                // A last line of spaces, ended by the end of the input.
                if mark.column > maxEmptyIndent { maxEmptyIndent = mark.column }
                breaks.append(0x0A)
                break
            }
            guard Self.isBreak(peek()) else { break }
            if mark.column > maxEmptyIndent { maxEmptyIndent = mark.column }
            readBreak(into: &breaks)
        }
        if blockIndent == nil {
            if autoDetect && !Self.isBreakOrEnd(peek()) && mark.column > indent && mark.column < maxEmptyIndent {
                throw error(context, start, "found a leading empty line with more spaces than the first non-empty line")
            }
            blockIndent = max(maxIndent, indent + 1)
        }
    }

    private func nextNonBlank() -> UInt8 {
        var offset = 0
        while Self.isBlank(peek(offset)) { offset += 1 }
        return peek(offset)
    }

    private mutating func scanFlowScalar(double: Bool) throws(YAML.Error) -> String {
        let start = mark
        let context = "while scanning a quoted scalar"
        let quote = double ? UInt8(ascii: "\"") : UInt8(ascii: "'")
        advance()
        // Most quoted scalars end on their line without an escape: their text is a slice of the input.
        var close = mark.index
        while Self.isBlank(input[close]) || Self.isQuotedContent(input[close], double: double) { close += 1 }
        if input[close] == quote && (double || input[close + 1] != quote) {
            let text = String(decoding: input[mark.index..<close], as: Unicode.UTF8.self)
            advance(to: close)
            advance()
            return text
        }
        var content: [UInt8] = []
        var leadingBreak: [UInt8] = []
        var trailingBreaks: [UInt8] = []
        var whitespaces: [UInt8] = []
        while true {
            if isDocumentIndicator(UInt8(ascii: "-")) || isDocumentIndicator(UInt8(ascii: ".")) {
                throw error(context, start, "found unexpected document indicator")
            }
            if peek() == 0 { throw error(context, start, "found unexpected end of stream") }

            var leadingBlanks = false
            while !Self.isBlankOrEnd(peek()) {
                let char = peek()
                if !double && char == UInt8(ascii: "'") && peek(1) == UInt8(ascii: "'") {
                    content.append(UInt8(ascii: "'"))
                    advance()
                    advance()
                } else if char == quote {
                    break
                } else if double && char == UInt8(ascii: "\\") && Self.isBreak(peek(1)) {
                    advance()
                    advanceLine()
                    leadingBlanks = true
                    break
                } else if double && char == UInt8(ascii: "\\") {
                    try scanEscape(into: &content, start: start)
                } else {
                    var runEnd = mark.index
                    while Self.isQuotedContent(input[runEnd], double: double) { runEnd += 1 }
                    content.append(contentsOf: input[mark.index..<runEnd])
                    advance(to: runEnd)
                }
            }
            if peek() == quote { break }

            // Whitespace and line breaks fold.
            var lineIndent = Int.max
            while Self.isBlank(peek()) || Self.isBreak(peek()) {
                if Self.isBlank(peek()) {
                    if peek() == 0x09 && lineIndent == .max { lineIndent = mark.column }
                    if !leadingBlanks { advance(into: &whitespaces) } else { advance() }
                } else if !leadingBlanks {
                    whitespaces.removeAll(keepingCapacity: true)
                    readBreak(into: &leadingBreak)
                    leadingBlanks = true
                    lineIndent = .max
                } else {
                    readBreak(into: &trailingBreaks)
                    lineIndent = .max
                }
            }
            if leadingBlanks && peek() != 0 && min(lineIndent, mark.column) <= indent
                && !isDocumentIndicator(UInt8(ascii: "-")) && !isDocumentIndicator(UInt8(ascii: "."))
            {
                throw error(context, start, "found a continuation line with insufficient indentation")
            }

            if leadingBlanks {
                if leadingBreak.first == 0x0A && trailingBreaks.isEmpty {
                    content.append(0x20)
                } else {
                    content.append(contentsOf: trailingBreaks)
                }
                leadingBreak.removeAll(keepingCapacity: true)
                trailingBreaks.removeAll(keepingCapacity: true)
            } else {
                content.append(contentsOf: whitespaces)
                whitespaces.removeAll(keepingCapacity: true)
            }
        }
        advance()
        return String(decoding: content, as: Unicode.UTF8.self)
    }

    /// Whether `byte` stands for itself inside a quoted scalar: not a blank, a break, the end, a quote or an escape.
    @inline(__always) private static func isQuotedContent(_ byte: UInt8, double: Bool) -> Bool {
        !isBlankOrEnd(byte)
            && (double ? byte != UInt8(ascii: "\"") && byte != UInt8(ascii: "\\") : byte != UInt8(ascii: "'"))
    }

    private mutating func scanEscape(into content: inout [UInt8], start: Mark) throws(YAML.Error) {
        let context = "while parsing a quoted scalar"
        let code = peek(1)
        var length = 0
        switch code {
        case UInt8(ascii: "0"): content.append(0x00)
        case UInt8(ascii: "a"): content.append(0x07)
        case UInt8(ascii: "b"): content.append(0x08)
        case UInt8(ascii: "t"), 0x09: content.append(0x09)
        case UInt8(ascii: "n"): content.append(0x0A)
        case UInt8(ascii: "v"): content.append(0x0B)
        case UInt8(ascii: "f"): content.append(0x0C)
        case UInt8(ascii: "r"): content.append(0x0D)
        case UInt8(ascii: "e"): content.append(0x1B)
        case 0x20: content.append(0x20)
        case UInt8(ascii: "\""): content.append(UInt8(ascii: "\""))
        case UInt8(ascii: "/"): content.append(UInt8(ascii: "/"))
        case UInt8(ascii: "\\"): content.append(UInt8(ascii: "\\"))
        case UInt8(ascii: "N"): content.append(contentsOf: [0xC2, 0x85])
        case UInt8(ascii: "_"): content.append(contentsOf: [0xC2, 0xA0])
        case UInt8(ascii: "L"): content.append(contentsOf: [0xE2, 0x80, 0xA8])
        case UInt8(ascii: "P"): content.append(contentsOf: [0xE2, 0x80, 0xA9])
        case UInt8(ascii: "x"): length = 2
        case UInt8(ascii: "u"): length = 4
        case UInt8(ascii: "U"): length = 8
        default: throw error(context, start, "found unknown escape character")
        }
        advance()
        advance()
        guard length > 0 else { return }
        var value: UInt32 = 0
        for _ in 0..<length {
            guard Self.isHex(peek()) else {
                throw error(context, start, "did not find expected hexadecimal number")
            }
            value = value << 4 | Self.hexValue(peek())
            advance()
        }
        guard let scalar = Unicode.Scalar(value) else {
            throw error(context, start, "found invalid Unicode character escape code")
        }
        Input.append(scalar, to: &content)
    }

    private mutating func scanPlainScalar(end: inout Mark) throws(YAML.Error) -> String {
        // The text is a slice of the input, up to `end`, until a line break folds: `content` has the lines before.
        var content: [UInt8] = []
        var lineStart = mark.index
        var leadingBreak: [UInt8] = []
        var trailingBreaks: [UInt8] = []
        var leadingBlanks = false
        let scalarIndent = indent + 1
        let start = mark

        while true {
            if isDocumentIndicator(UInt8(ascii: "-")) || isDocumentIndicator(UInt8(ascii: ".")) { break }
            if peek() == UInt8(ascii: "#") { break }

            let runEnd = plainRunEnd()
            if runEnd > mark.index {
                if leadingBlanks {
                    content.append(contentsOf: input[lineStart..<end.index])
                    lineStart = mark.index
                    if leadingBreak.first == 0x0A && trailingBreaks.isEmpty {
                        content.append(0x20)
                    } else {
                        content.append(contentsOf: trailingBreaks)
                    }
                    leadingBreak.removeAll(keepingCapacity: true)
                    trailingBreaks.removeAll(keepingCapacity: true)
                    leadingBlanks = false
                }
                advance(to: runEnd)
                end = mark
            }

            guard Self.isBlank(peek()) || Self.isBreak(peek()) else { break }

            while Self.isBlank(peek()) || Self.isBreak(peek()) {
                if Self.isBlank(peek()) {
                    if leadingBlanks && mark.column < scalarIndent && peek() == 0x09 && flowLevel == 0 {
                        // A tab before the continuation line's indentation.
                        let next = nextNonBlank()
                        if !Self.isBreakOrEnd(next) && next != UInt8(ascii: "#") {
                            throw error(
                                "while scanning a plain scalar", start,
                                "found a tab character that violates indentation")
                        }
                    }
                    advance()
                } else if !leadingBlanks {
                    readBreak(into: &leadingBreak)
                    leadingBlanks = true
                } else {
                    readBreak(into: &trailingBreaks)
                }
            }
            if flowLevel == 0 && mark.column < scalarIndent { break }
            if flowLevel > 0 && !lenientFlowIndentation && leadingBlanks && mark.column <= indent && peek() != 0 {
                throw error(nil, nil, "found a line of a flow collection with insufficient indentation")
            }
        }
        if leadingBlanks { simpleKeyAllowed = true }
        let lastLine = input[lineStart..<end.index]
        if content.isEmpty { return String(decoding: lastLine, as: Unicode.UTF8.self) }
        content.append(contentsOf: lastLine)
        return String(decoding: content, as: Unicode.UTF8.self)
    }

    /// Where the plain scalar's text stops on this line: at a blank, a break, the end, a `:` that is a value indicator
    /// or, in flow context, a flow indicator.
    private func plainRunEnd() -> Int {
        var index = mark.index
        while !Self.isBlankOrEnd(input[index]) {
            if input[index] == UInt8(ascii: ":") {
                let next = input[index + 1]
                if Self.isBlankOrEnd(next) || flowLevel > 0 && Self.isFlowIndicator(next) { break }
            } else if flowLevel > 0 && Self.isFlowIndicator(input[index]) {
                break
            }
            index += 1
        }
        return index
    }
}
