/// Writes ``YAMLValue``s, ``YAMLNode``s and ``YAMLDocument``s as YAML text.
///
/// ```swift
/// let yaml = YAMLEmitter().emit(["name": "swift-yaml", "tags": ["parser", "emitter"]])
/// // name: swift-yaml
/// // tags:
/// // - parser
/// // - emitter
/// ```
///
/// Each scalar is written in the style its node asks for when that style can represent it, otherwise in the most
/// readable style that can: plain, then single-quoted, then double-quoted with escapes. Strings that would read back
/// as another type (`"true"`, `"1.0"`, `"~"`, also YAML 1.1's `"yes"` and `"2001-12-14"`) are quoted, so the output
/// means the same to YAML 1.2 and YAML 1.1 readers. Multi-line strings use literal block scalars (`|`) where they can.
public struct YAMLEmitter: Hashable, Sendable {
    public struct Options: Hashable, Sendable {
        public enum LineBreak: String, Hashable, Sendable {
            case lf = "\n"
            case crlf = "\r\n"
            case cr = "\r"
        }

        /// Spaces per indentation level, 2 to 9.
        public var indent: Int
        /// The column after which long scalars and flow collections are wrapped at a space; `nil` never wraps.
        public var width: Int?
        /// Whether non-ASCII characters are written as is (`true`) or escaped in double-quoted scalars.
        public var allowUnicode: Bool
        public var lineBreak: LineBreak
        /// Whether to start every document with `---` (later documents always start with it).
        public var explicitStart: Bool
        /// Whether to end every document with `...`.
        public var explicitEnd: Bool
        /// Writes a `%YAML` directive before every document.
        public var version: YAMLVersion?
        /// Whether to write mapping keys in ascending order (strings by code point, numbers numerically) instead of
        /// the order of the mapping.
        public var sortKeys: Bool
        /// Whether block sequences that are mapping values are indented (`key:\n  - a`) or not (`key:\n- a`).
        public var indentSequencesInMappings: Bool
        /// Overrides the style of every sequence and mapping; `nil` keeps each node's own.
        public var collectionStyle: CollectionStyle?
        /// The style of multi-line strings: ``ScalarStyle/literal`` (the default), ``ScalarStyle/folded`` or
        /// ``ScalarStyle/doubleQuoted``.
        public var multilineScalarStyle: ScalarStyle

        public init(
            indent: Int = 2, width: Int? = 80, allowUnicode: Bool = true, lineBreak: LineBreak = .lf,
            explicitStart: Bool = false, explicitEnd: Bool = false, version: YAMLVersion? = nil,
            sortKeys: Bool = false, indentSequencesInMappings: Bool = false, collectionStyle: CollectionStyle? = nil,
            multilineScalarStyle: ScalarStyle = .literal
        ) {
            self.indent = indent
            self.width = width
            self.allowUnicode = allowUnicode
            self.lineBreak = lineBreak
            self.explicitStart = explicitStart
            self.explicitEnd = explicitEnd
            self.version = version
            self.sortKeys = sortKeys
            self.indentSequencesInMappings = indentSequencesInMappings
            self.collectionStyle = collectionStyle
            self.multilineScalarStyle = multilineScalarStyle
        }

        public static let `default` = Options()
    }

    public var options: Options

    public init(options: Options = .default) {
        self.options = options
    }

    /// The YAML text of `value`, as a single document.
    public func emit(_ value: YAMLValue) -> String {
        var writer = Writer(options: options)
        // Nodes made from values have valid anchors (none) and tags (escaped as needed), so this cannot fail.
        try? writer.document(YAMLDocument(root: represent(value)), first: true)
        return writer.output
    }

    /// The YAML text of `values`, one document each.
    public func emit(documents values: [YAMLValue]) -> String {
        var writer = Writer(options: options)
        for (index, value) in values.enumerated() {
            try? writer.document(YAMLDocument(root: represent(value)), first: index == 0)
        }
        return writer.output
    }

    /// The YAML text of `node`, as a single document.
    ///
    /// - Throws: ``YAMLError`` with kind ``YAMLError/Kind/emitter`` if an anchor is not a valid anchor name.
    public func emit(_ node: YAMLNode) throws(YAMLError) -> String {
        var writer = Writer(options: options)
        try writer.document(YAMLDocument(root: node), first: true)
        return writer.output
    }

    /// The YAML text of a stream of documents, with their directives.
    public func emit(_ documents: [YAMLDocument]) throws(YAMLError) -> String {
        var writer = Writer(options: options)
        for (index, document) in documents.enumerated() { try writer.document(document, first: index == 0) }
        return writer.output
    }

    /// The node that represents `value`: strings, numbers, booleans and null become scalars with their standard tag
    /// and canonical text.
    public func represent(_ value: YAMLValue) -> YAMLNode {
        switch value {
        case .null: return YAMLNode("null", tag: .null)
        case .bool(let value): return YAMLNode(value ? "true" : "false", tag: .bool)
        case .int(let value): return YAMLNode(String(value), tag: .int)
        case .double(let value): return YAMLNode(Self.text(of: value), tag: .float)
        case .string(let value): return YAMLNode(value, tag: .str)
        case .sequence(let elements):
            return YAMLNode(sequence: elements.map(represent), style: options.collectionStyle ?? .block)
        case .mapping(let entries):
            let pairs = entries.map { YAMLNode.Pair(represent($0.key), represent($0.value)) }
            return YAMLNode(mapping: pairs, style: options.collectionStyle ?? .block)
        case .tagged(let tag, let inner):
            var node = represent(inner)
            node.tag = tag
            return node
        }
    }

    /// The canonical YAML text of a float: `.inf`, `-.inf`, `.nan`, or the shortest decimal that reads back exactly,
    /// always with a `.` or an exponent so that it stays a float.
    package static func text(of value: Double) -> String {
        if value.isNaN { return ".nan" }
        if value.isInfinite { return value < 0 ? "-.inf" : ".inf" }
        let text = String(value)
        return text.contains(where: { $0 == "." || $0 == "e" }) ? text : text + ".0"
    }

    /// The canonical YAML text of a `Float`, through its shortest text so that 0.1 stays 0.1 rather than
    /// 0.10000000149011612.
    package static func text(of value: Float) -> String {
        value.isFinite ? text(of: Double(String(value)) ?? Double(value)) : text(of: Double(value))
    }

    /// The order of ``Options/sortKeys``: numbers numerically, then strings by code point, then anything else by its
    /// text.
    static func precedes(_ lhs: YAMLNode, _ rhs: YAMLNode) -> Bool {
        func rank(_ node: YAMLNode) -> Int {
            switch node.tag {
            case .null: 0
            case .bool: 1
            case .int, .float: 2
            case .str: 3
            default: 4
            }
        }
        let (left, right) = (rank(lhs), rank(rhs))
        if left != right { return left < right }
        if left == 2, let l = lhs.scalar.flatMap(Double.init), let r = rhs.scalar.flatMap(Double.init) { return l < r }
        if let l = lhs.scalar, let r = rhs.scalar {
            return l.unicodeScalars.lexicographicallyPrecedes(r.unicodeScalars)
        }
        return false
    }
}

extension YAMLValue: CustomStringConvertible {
    /// The value as a YAML document, written with the default ``YAMLEmitter/Options``.
    public var description: String { YAMLEmitter().emit(self) }

    /// The value as a YAML document.
    public func yamlString(options: YAMLEmitter.Options = .default) -> String {
        YAMLEmitter(options: options).emit(self)
    }
}

extension YAMLNode {
    /// The node as a YAML document.
    public func yamlString(options: YAMLEmitter.Options = .default) throws(YAMLError) -> String {
        try YAMLEmitter(options: options).emit(self)
    }
}

extension YAMLDocument {
    /// The document as YAML text, with its directives.
    public func yamlString(options: YAMLEmitter.Options = .default) throws(YAMLError) -> String {
        try YAMLEmitter(options: options).emit([self])
    }
}

// MARK: - Writer

/// The text being written and the libyaml-style state that decides where whitespace and line breaks go.
private struct Writer {
    let options: YAMLEmitter.Options
    let indentStep: Int
    var output = ""
    var column = 0
    /// The last character written is whitespace, so the next token needs no separating space.
    var whitespace = true
    /// Only indentation and indicators (`- `, `? `) are on the line, so a block collection may start on it.
    var indention = true
    /// The last scalar may continue past a `---`-less next document (a plain or `|+` scalar).
    var openEnded = false
    var schema = YAMLSchema.core
    var tagDirectives: [TagDirective] = []
    /// Anchors written in the current document and the node they name.
    var anchors: [String: YAMLNode] = [:]
    var flowLevel = 0

    init(options: YAMLEmitter.Options) {
        self.options = options
        indentStep = min(max(options.indent, 2), 9)
    }

    // MARK: Low level

    mutating func put(_ text: String) {
        output += text
        column += text.unicodeScalars.count
    }

    mutating func put(_ scalar: Unicode.Scalar) {
        output.unicodeScalars.append(scalar)
        column += 1
    }

    mutating func newline() {
        output += options.lineBreak.rawValue
        column = 0
    }

    mutating func indicator(
        _ text: String, needWhitespace: Bool, isWhitespace: Bool = false, isIndention: Bool = false
    ) {
        if needWhitespace && !whitespace { put(" ") }
        put(text)
        whitespace = isWhitespace
        indention = indention && isIndention
        openEnded = false
    }

    mutating func writeIndent(_ indent: Int) {
        if !indention || column > indent || (column == indent && !whitespace) { newline() }
        if column < indent { put(String(repeating: " ", count: indent - column)) }
        whitespace = true
        indention = true
    }

    var exceedsWidth: Bool { options.width.map { column > $0 } ?? false }

    // MARK: Documents

    mutating func document(_ document: YAMLDocument, first: Bool) throws(YAMLError) {
        schema = document.schema
        tagDirectives = document.tagDirectives.filter { !($0.handle == "!" && $0.prefix == "!") }
        anchors = [:]
        let version = options.version ?? document.version
        let hasDirectives = version != nil || !tagDirectives.isEmpty
        if !first && (hasDirectives || openEnded) && !options.explicitEnd {
            if column != 0 { newline() }
            put("...")
            newline()
        }
        if let version {
            guard version.major == 1 else {
                throw YAMLError(.emitter, "incompatible %YAML directive \(version)")
            }
            put("%YAML \(version)")
            newline()
        }
        for directive in tagDirectives {
            put("%TAG \(directive.handle) \(directive.prefix)")
            newline()
        }
        whitespace = true
        indention = true
        if !first || hasDirectives || options.explicitStart || needsExplicitStart(document.root) {
            if column != 0 { newline() }
            put("---")
            whitespace = false
            indention = false
        }
        try node(document.root, indent: 0, root: true, simpleKey: false)
        if column != 0 { newline() }
        whitespace = true
        indention = true
        if options.explicitEnd {
            put("...")
            newline()
            openEnded = false
        }
    }

    /// A root scalar must follow `---` when nothing else marks where it starts (an empty plain scalar).
    private func needsExplicitStart(_ root: YAMLNode) -> Bool {
        if case .scalar(let text) = root.content, text.isEmpty, root.tag != .str { return true }
        return false
    }

    // MARK: Nodes

    /// Writes `node`. Block content nested in it starts at column `indent`.
    mutating func node(_ node: YAMLNode, indent: Int, root: Bool = false, simpleKey: Bool) throws(YAMLError) {
        if let anchor = node.anchor {
            guard Self.isValidAnchor(anchor) else {
                throw YAMLError(.emitter, "'\(anchor)' is not a valid anchor name")
            }
            if anchors[anchor] == node {
                indicator("*" + anchor, needWhitespace: true)
                // `*a:` would read as an alias named `a:`.
                if simpleKey { put(" ") }
                return
            }
        }
        switch node.content {
        case .scalar(let text):
            try scalar(text, node: node, indent: root ? indentStep : indent, simpleKey: simpleKey)
        case .sequence(let elements):
            writeProperties(node, implicitTag: .seq)
            if flowLevel > 0 || simpleKey || elements.isEmpty || effectiveStyle(node) == .flow {
                try flowSequence(elements, indent: indent)
            } else {
                try blockSequence(elements, indent: indent)
            }
        case .mapping(let pairs):
            writeProperties(node, implicitTag: .map)
            if flowLevel > 0 || simpleKey || pairs.isEmpty || effectiveStyle(node) == .flow {
                try flowMapping(pairs, indent: indent)
            } else {
                try blockMapping(pairs, indent: indent)
            }
        }
        if let anchor = node.anchor { anchors[anchor] = node }
    }

    private func effectiveStyle(_ node: YAMLNode) -> CollectionStyle {
        options.collectionStyle ?? node.collectionStyle
    }

    private mutating func writeProperties(_ node: YAMLNode, implicitTag: YAMLTag?) {
        if let anchor = node.anchor { indicator("&" + anchor, needWhitespace: true) }
        if node.tag != implicitTag { indicator(tagText(node.tag), needWhitespace: true) }
    }

    private mutating func blockSequence(_ elements: [YAMLNode], indent: Int) throws(YAMLError) {
        for element in elements {
            writeIndent(indent)
            indicator("-", needWhitespace: true, isIndention: true)
            try node(element, indent: indent + indentStep, simpleKey: false)
        }
    }

    private func ordered(_ pairs: [YAMLNode.Pair]) -> [YAMLNode.Pair] {
        options.sortKeys ? pairs.sorted { YAMLEmitter.precedes($0.key, $1.key) } : pairs
    }

    private mutating func blockMapping(_ pairs: [YAMLNode.Pair], indent: Int) throws(YAMLError) {
        for pair in ordered(pairs) {
            writeIndent(indent)
            if isSimpleKey(pair.key) {
                try node(pair.key, indent: indent + indentStep, simpleKey: true)
                indicator(":", needWhitespace: false)
            } else {
                indicator("?", needWhitespace: true, isIndention: true)
                try node(pair.key, indent: indent + indentStep, simpleKey: false)
                writeIndent(indent)
                indicator(":", needWhitespace: true, isIndention: true)
            }
            let value = pair.value
            if case .sequence(let elements) = value.content, !elements.isEmpty, effectiveStyle(value) == .block {
                try node(
                    value, indent: options.indentSequencesInMappings ? indent + indentStep : indent, simpleKey: false)
            } else {
                try node(value, indent: indent + indentStep, simpleKey: false)
            }
        }
    }

    private mutating func flowSequence(_ elements: [YAMLNode], indent: Int) throws(YAMLError) {
        indicator("[", needWhitespace: true, isWhitespace: true)
        flowLevel += 1
        for (index, element) in elements.enumerated() {
            if index > 0 { indicator(",", needWhitespace: false) }
            if exceedsWidth { writeIndent(indent) }
            try node(element, indent: indent + indentStep, simpleKey: false)
        }
        flowLevel -= 1
        indicator("]", needWhitespace: false)
    }

    private mutating func flowMapping(_ pairs: [YAMLNode.Pair], indent: Int) throws(YAMLError) {
        indicator("{", needWhitespace: true, isWhitespace: true)
        flowLevel += 1
        for (index, pair) in ordered(pairs).enumerated() {
            if index > 0 { indicator(",", needWhitespace: false) }
            if exceedsWidth { writeIndent(indent) }
            if isSimpleKey(pair.key) {
                try node(pair.key, indent: indent + indentStep, simpleKey: true)
                indicator(":", needWhitespace: false)
            } else {
                indicator("?", needWhitespace: true)
                try node(pair.key, indent: indent + indentStep, simpleKey: false)
                indicator(":", needWhitespace: true)
            }
            try node(pair.value, indent: indent + indentStep, simpleKey: false)
        }
        flowLevel -= 1
        indicator("}", needWhitespace: false)
    }

    /// Whether `key` can be written as an implicit key (`key: value`): an alias, an empty collection, or a short
    /// single-line scalar.
    private func isSimpleKey(_ key: YAMLNode) -> Bool {
        if let anchor = key.anchor, anchors[anchor] == key { return true }
        switch key.content {
        case .scalar(let text):
            let analysis = ScalarAnalysis(text, allowUnicode: options.allowUnicode)
            let length = text.unicodeScalars.count + (key.anchor?.count ?? 0) + tagText(key.tag).count
            return !analysis.multiline && length <= 128
        case .sequence(let elements): return elements.isEmpty
        case .mapping(let pairs): return pairs.isEmpty
        }
    }

    // MARK: Tags and anchors

    static func isValidAnchor(_ anchor: String) -> Bool {
        !anchor.isEmpty
            && anchor.unicodeScalars.allSatisfy { scalar in
                !" \t\r\n,[]{}".unicodeScalars.contains(scalar) && ScalarAnalysis.isPrintable(scalar)
                    && scalar != "\u{FEFF}"
            }
    }

    /// How `tag` is written: with a `%TAG` handle or `!!` when a prefix matches, as a local `!tag`, or verbatim.
    func tagText(_ tag: YAMLTag) -> String {
        let raw = tag.rawValue
        if raw == "!" { return "!" }
        for directive in tagDirectives + [TagDirective(handle: "!!", prefix: YAMLTag.standardPrefix)]
        where raw.hasPrefix(directive.prefix) && raw.count > directive.prefix.count {
            return directive.handle + Self.escapeTag(String(raw.dropFirst(directive.prefix.count)), shorthand: true)
        }
        if raw.hasPrefix("!"), raw.count > 1 { return "!" + Self.escapeTag(String(raw.dropFirst()), shorthand: true) }
        return "!<" + Self.escapeTag(raw, shorthand: false) + ">"
    }

    /// Percent-encodes what may not appear in a tag: anything but URI characters, and in a shorthand also `!` and
    /// the flow indicators.
    static func escapeTag(_ text: String, shorthand: Bool) -> String {
        var result = ""
        for byte in text.utf8 {
            let character = Character(Unicode.Scalar(byte))
            let allowed =
                (byte >= 0x30 && byte <= 0x39) || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A)
                || "-#;/?:@&=+$_.~*'()".contains(character) || (!shorthand && ",[]!".contains(character))
                || (byte == UInt8(ascii: "%"))
            if allowed {
                result.append(character)
            } else {
                result += "%" + (byte < 0x10 ? "0" : "") + String(byte, radix: 16, uppercase: true)
            }
        }
        return result
    }

    // MARK: Scalars

    private mutating func scalar(_ text: String, node: YAMLNode, indent: Int, simpleKey: Bool) throws(YAMLError) {
        let analysis = ScalarAnalysis(text, allowUnicode: options.allowUnicode)
        let style = chooseStyle(text, node: node, analysis: analysis, simpleKey: simpleKey)
        if let anchor = node.anchor { indicator("&" + anchor, needWhitespace: true) }
        let implicitTag: YAMLTag? = style == .plain ? schema.resolve(plain: text) : .str
        if node.tag != implicitTag { indicator(tagText(node.tag), needWhitespace: true) }
        let allowBreaks = !simpleKey
        switch style {
        case .plain: writePlain(text, indent: indent, allowBreaks: allowBreaks)
        case .singleQuoted: writeSingleQuoted(text, indent: indent, allowBreaks: allowBreaks)
        case .doubleQuoted: writeDoubleQuoted(text, indent: indent, allowBreaks: allowBreaks)
        case .literal: writeBlockScalar(text, indent: indent, folded: false)
        case .folded: writeBlockScalar(text, indent: indent, folded: true)
        }
    }

    private func chooseStyle(
        _ text: String, node: YAMLNode, analysis: ScalarAnalysis, simpleKey: Bool
    )
        -> ScalarStyle
    {
        let flow = flowLevel > 0
        var style = node.scalarStyle
        if analysis.multiline, style == .plain || style == .singleQuoted {
            style = options.multilineScalarStyle
        }
        if style == .plain {
            let plainAllowed = flow ? analysis.flowPlainAllowed : analysis.blockPlainAllowed
            if !plainAllowed || (text.isEmpty && (flow || simpleKey)) || !plainKeepsTag(text, node: node) {
                style = .singleQuoted
            }
        }
        if style == .literal || style == .folded {
            if !analysis.blockAllowed || flow || simpleKey { style = .doubleQuoted }
        }
        if style == .singleQuoted, !analysis.singleQuotedAllowed || analysis.multiline {
            style = .doubleQuoted
        }
        return style
    }

    /// Whether writing `text` plain reads back with the node's tag, or with a tag we write anyway. A `!!str` that
    /// either YAML 1.2 or YAML 1.1 would resolve to something else must be quoted instead.
    private func plainKeepsTag(_ text: String, node: YAMLNode) -> Bool {
        if node.tag == .str {
            return !text.isEmpty && schema.resolve(plain: text) == .str
                && YAMLSchema.core.resolve(plain: text) == .str && YAMLSchema.yaml11.resolve(plain: text) == .str
        }
        // A non-string tag is written explicitly unless the text resolves to it, and `!!null` may be empty.
        return !text.isEmpty || node.tag == .null
    }

    private mutating func writePlain(_ text: String, indent: Int, allowBreaks: Bool) {
        if !whitespace && !text.isEmpty { put(" ") }
        let scalars = Array(text.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            if scalar == " ", allowBreaks, isSingleSpace(scalars, index), exceedsWidth {
                writeIndent(indent)
            } else {
                put(scalar)
            }
        }
        whitespace = false
        indention = false
    }

    /// A space between two non-spaces: the only kind a line break can replace and fold back into.
    private func isSingleSpace(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        index > 0 && index + 1 < scalars.count && scalars[index - 1] != " " && scalars[index + 1] != " "
    }

    private mutating func writeSingleQuoted(_ text: String, indent: Int, allowBreaks: Bool) {
        indicator("'", needWhitespace: true)
        let scalars = Array(text.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            if scalar == " ", allowBreaks, isSingleSpace(scalars, index), exceedsWidth {
                writeIndent(indent)
            } else {
                if scalar == "'" { put(scalar) }
                put(scalar)
            }
        }
        put("'")
        whitespace = false
        indention = false
    }

    private mutating func writeDoubleQuoted(_ text: String, indent: Int, allowBreaks: Bool) {
        indicator("\"", needWhitespace: true)
        let scalars = Array(text.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            if let escape = Self.escape(scalar, allowUnicode: options.allowUnicode) {
                put(escape)
            } else if scalar == " ", allowBreaks, isSingleSpace(scalars, index), exceedsWidth {
                // A line break folds back into the space.
                writeIndent(indent)
            } else {
                put(scalar)
            }
        }
        put("\"")
        whitespace = false
        indention = false
    }

    static func escape(_ scalar: Unicode.Scalar, allowUnicode: Bool) -> String? {
        switch scalar {
        case "\0": return "\\0"
        case "\u{7}": return "\\a"
        case "\u{8}": return "\\b"
        case "\t": return "\\t"
        case "\n": return "\\n"
        case "\u{B}": return "\\v"
        case "\u{C}": return "\\f"
        case "\r": return "\\r"
        case "\u{1B}": return "\\e"
        case "\"": return "\\\""
        case "\\": return "\\\\"
        case "\u{85}": return "\\N"
        case "\u{A0}" where !allowUnicode: return "\\_"
        case "\u{2028}": return "\\L"
        case "\u{2029}": return "\\P"
        default:
            guard !ScalarAnalysis.isPrintable(scalar) || scalar == "\u{FEFF}" || (!allowUnicode && scalar.value > 0x7E)
            else { return nil }
            let hex = String(scalar.value, radix: 16, uppercase: true)
            switch scalar.value {
            case ...0xFF: return "\\x" + String(repeating: "0", count: 2 - hex.count) + hex
            case ...0xFFFF: return "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: return "\\U" + String(repeating: "0", count: 8 - hex.count) + hex
            }
        }
    }

    private mutating func writeBlockScalar(_ text: String, indent: Int, folded: Bool) {
        var header = folded ? ">" : "|"
        if let first = text.unicodeScalars.first, first == " " || first == "\n" { header += String(indentStep) }
        var body = Substring(text)
        var trailingBreaks = 0
        while body.last == "\n" {
            body.removeLast()
            trailingBreaks += 1
        }
        let keep = trailingBreaks > 1 || (trailingBreaks == 1 && body.isEmpty)
        if trailingBreaks == 0 { header += "-" } else if keep { header += "+" }
        indicator(header, needWhitespace: true)
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        let contentIndent = max(indent, indentStep)
        var previousFoldable = false
        var pendingBreaks = 0
        newline()
        for (index, line) in lines.enumerated() {
            if line.isEmpty, index < lines.count - 1 {
                pendingBreaks += 1
                continue
            }
            let foldable = folded && !line.isEmpty && line.first != " " && line.first != "\t"
            if index > 0 {
                // In a folded scalar a single break between two plain lines reads back as a space, so content
                // breaks there need one extra empty line.
                let extra = folded && previousFoldable && foldable ? 1 : 0
                for _ in 0..<(pendingBreaks + extra) { newline() }
            }
            pendingBreaks = 0
            if !line.isEmpty {
                put(String(repeating: " ", count: contentIndent))
                if folded && foldable {
                    writeFoldedLine(line, indent: contentIndent)
                } else {
                    put(String(line))
                }
            }
            newline()
            previousFoldable = foldable
        }
        for _ in 0..<max(0, trailingBreaks - 1) { newline() }
        whitespace = true
        indention = true
        openEnded = keep
    }

    private mutating func writeFoldedLine(_ line: Substring, indent: Int) {
        let scalars = Array(line.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            if scalar == " ", isSingleSpace(scalars, index), exceedsWidth {
                newline()
                put(String(repeating: " ", count: indent))
            } else {
                put(scalar)
            }
        }
    }
}

// MARK: - Scalar analysis

/// What styles can represent a string (libyaml's `yaml_emitter_analyze_scalar`).
struct ScalarAnalysis {
    var multiline = false
    var flowPlainAllowed = true
    var blockPlainAllowed = true
    var singleQuotedAllowed = true
    var blockAllowed = true

    static func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A, 0x20...0x7E, 0x85, 0xA0...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: true
        default: false
        }
    }

    init(_ text: String, allowUnicode: Bool) {
        guard !text.isEmpty else {
            flowPlainAllowed = false
            blockPlainAllowed = true
            blockAllowed = false
            return
        }
        let scalars = Array(text.unicodeScalars)
        if text.hasPrefix("---") || text.hasPrefix("...") {
            flowPlainAllowed = false
            blockPlainAllowed = false
        }
        var flowIndicators = false
        var blockIndicators = false
        var lineBreaks = false
        var specialCharacters = false
        var leadingSpace = false
        var leadingBreak = false
        var trailingSpace = false
        var trailingBreak = false
        var breakSpace = false
        var spaceBreak = false
        var previousSpace = false
        var previousBreak = false
        var precededByWhitespace = true

        for (index, scalar) in scalars.enumerated() {
            let next = index + 1 < scalars.count ? scalars[index + 1] : nil
            let followedByWhitespace = next == nil || next == " " || next == "\t" || next == "\n" || next == "\r"
            if index == 0 {
                switch scalar {
                case "#", ",", "[", "]", "{", "}", "&", "*", "!", "|", ">", "'", "\"", "%", "@", "`":
                    flowIndicators = true
                    blockIndicators = true
                case "?", ":":
                    flowIndicators = true
                    if followedByWhitespace { blockIndicators = true }
                case "-":
                    if followedByWhitespace {
                        flowIndicators = true
                        blockIndicators = true
                    }
                default: break
                }
            } else {
                switch scalar {
                case ",", "?", "[", "]", "{", "}":
                    flowIndicators = true
                case ":":
                    flowIndicators = true
                    if followedByWhitespace { blockIndicators = true }
                case "#":
                    if precededByWhitespace {
                        flowIndicators = true
                        blockIndicators = true
                    }
                default: break
                }
            }
            if !Self.isPrintable(scalar) || scalar == "\u{FEFF}" || (!allowUnicode && scalar.value > 0x7E)
                || scalar == "\u{85}" || scalar == "\u{2028}" || scalar == "\u{2029}"
            {
                specialCharacters = true
            }
            if scalar == "\n" { lineBreaks = true }

            if scalar == " " {
                if index == 0 { leadingSpace = true }
                if index == scalars.count - 1 { trailingSpace = true }
                if previousBreak { breakSpace = true }
                previousSpace = true
                previousBreak = false
            } else if scalar == "\n" {
                if index == 0 { leadingBreak = true }
                if index == scalars.count - 1 { trailingBreak = true }
                if previousSpace { spaceBreak = true }
                previousSpace = false
                previousBreak = true
            } else {
                previousSpace = false
                previousBreak = false
            }
            precededByWhitespace = scalar == " " || scalar == "\t" || scalar == "\n"
        }

        multiline = lineBreaks
        if leadingSpace || leadingBreak || trailingSpace || trailingBreak {
            flowPlainAllowed = false
            blockPlainAllowed = false
        }
        if trailingSpace { blockAllowed = false }
        if breakSpace {
            flowPlainAllowed = false
            blockPlainAllowed = false
            singleQuotedAllowed = false
        }
        if spaceBreak || specialCharacters {
            flowPlainAllowed = false
            blockPlainAllowed = false
            singleQuotedAllowed = false
            blockAllowed = false
        }
        if lineBreaks {
            flowPlainAllowed = false
            blockPlainAllowed = false
        }
        if flowIndicators { flowPlainAllowed = false }
        if blockIndicators { blockPlainAllowed = false }
    }
}
