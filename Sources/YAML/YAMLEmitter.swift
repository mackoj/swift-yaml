extension YAML {
    /// Writes ``YAML/Value``s, ``YAML/Node``s and ``YAML/Document``s as YAML text.
    ///
    /// ```swift
    /// let yaml = YAML/Emitter().emit(["name": "swift-yaml", "tags": ["parser", "emitter"]])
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
    public struct Emitter: Hashable, Sendable {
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
            public var version: YAML.Version?
            /// Whether to write mapping keys in ascending order (strings by code point, numbers numerically) instead of
            /// the order of the mapping.
            public var sortKeys: Bool
            /// Whether block sequences that are mapping values are indented (`key:\n  - a`) or not (`key:\n- a`).
            public var indentSequencesInMappings: Bool
            /// Overrides the style of every sequence and mapping; `nil` keeps each node's own.
            public var collectionStyle: YAML.CollectionStyle?
            /// The style of multi-line strings: ``YAML/ScalarStyle/literal`` (the default), ``YAML/ScalarStyle/folded`` or
            /// ``YAML/ScalarStyle/doubleQuoted``.
            public var multilineScalarStyle: YAML.ScalarStyle

            public init(
                indent: Int = 2, width: Int? = 80, allowUnicode: Bool = true, lineBreak: LineBreak = .lf,
                explicitStart: Bool = false, explicitEnd: Bool = false, version: YAML.Version? = nil,
                sortKeys: Bool = false, indentSequencesInMappings: Bool = false,
                collectionStyle: YAML.CollectionStyle? = nil,
                multilineScalarStyle: YAML.ScalarStyle = .literal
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
        public func emit(_ value: YAML.Value) -> String {
            var writer = Writer(options: options)
            // Nodes made from values have valid anchors (none) and tags (escaped as needed), so this cannot fail.
            try? writer.document(YAML.Document(root: represent(value)), first: true)
            return writer.text
        }

        /// The YAML text of `values`, one document each.
        public func emit(documents values: [YAML.Value]) -> String {
            var writer = Writer(options: options)
            for (index, value) in values.enumerated() {
                try? writer.document(YAML.Document(root: represent(value)), first: index == 0)
            }
            return writer.text
        }

        /// The YAML text of `node`, as a single document.
        ///
        /// - Throws: ``YAML/Error`` with kind ``YAML/Error/Kind/emitter`` if an anchor is not a valid anchor name.
        public func emit(_ node: YAML.Node) throws(YAML.Error) -> String {
            var writer = Writer(options: options)
            try writer.document(YAML.Document(root: node), first: true)
            return writer.text
        }

        /// The YAML text of a stream of documents, with their directives.
        public func emit(_ documents: [YAML.Document]) throws(YAML.Error) -> String {
            var writer = Writer(options: options)
            for (index, document) in documents.enumerated() { try writer.document(document, first: index == 0) }
            return writer.text
        }

        /// The node that represents `value`, its collections in ``Options/collectionStyle``.
        func represent(_ value: YAML.Value) -> YAML.Node {
            // Collections still being represented are kept on an explicit stack rather than the call stack, so no
            // nesting depth can overflow the thread's stack. Scalar children, the common case, are added in place.
            let style = options.collectionStyle ?? .block
            var next = value
            var stack: [Representing] = []
            while true {
                // Represents `next`: a scalar is finished at once, a collection goes on the stack.
                var finished: YAML.Node?
                var tag: YAML.Tag?
                while case .tagged(let wrapper, let inner) = next {
                    // The outermost tag is the node's.
                    if tag == nil { tag = wrapper }
                    next = inner
                }
                if var scalar = Self.scalarNode(next) {
                    if let tag { scalar.tag = tag }
                    finished = scalar
                } else {
                    stack.append(Representing(next, tag: tag))
                }
                // Hands finished nodes to their parents until one has a child that is not a plain scalar.
                while true {
                    if let node = finished.take() {
                        guard !stack.isEmpty else { return node }
                        stack[stack.count - 1].add(node)
                    }
                    guard let child = stack[stack.count - 1].addScalars() else {
                        finished = stack.removeLast().node(style: style)
                        continue
                    }
                    next = child
                    break
                }
            }
        }

        /// A sequence or mapping being represented: its children so far and the next one to represent.
        private struct Representing {
            let isSequence: Bool
            let tag: YAML.Tag?
            let elements: [YAML.Value]
            let keys: [YAML.Value]
            let values: [YAML.Value]
            var nodes: [YAML.Node] = []
            var pairs: [YAML.Node.Pair] = []
            var key: YAML.Node?
            /// The position of the next child to add: elements in order, or keys and values alternating.
            var position = 0

            init(_ value: YAML.Value, tag: YAML.Tag?) {
                self.tag = tag
                switch value {
                case .sequence(let elements):
                    isSequence = true
                    self.elements = elements
                    keys = []
                    values = []
                    nodes.reserveCapacity(elements.count)
                case .mapping(let entries):
                    isSequence = false
                    elements = []
                    keys = entries.keys
                    values = entries.values
                    pairs.reserveCapacity(entries.count)
                default:
                    preconditionFailure("only collections are represented in steps")
                }
            }

            /// Adds the children that are plain scalars, in place, up to the next one that is not, which it returns;
            /// `.none` once every child is added.
            ///
            /// `.none`, not `nil`: `YAML.Value` is `ExpressibleByNilLiteral`, so `nil` would be `.some(.null)`.
            mutating func addScalars() -> YAML.Value? {
                if isSequence {
                    while position < elements.count {
                        position += 1
                        guard let node = YAML.Emitter.scalarNode(elements[position - 1]) else {
                            return elements[position - 1]
                        }
                        nodes.append(node)
                    }
                    return .none
                }
                while position < 2 * keys.count {
                    let isKey = position.isMultiple(of: 2)
                    let index = position / 2
                    position += 1
                    guard let node = YAML.Emitter.scalarNode(isKey ? keys[index] : values[index]) else {
                        return isKey ? keys[index] : values[index]
                    }
                    add(node)
                }
                return .none
            }

            mutating func add(_ node: consuming YAML.Node) {
                if isSequence {
                    nodes.append(node)
                } else if let key = key.take() {
                    pairs.append(YAML.Node.Pair(key, node))
                } else {
                    key = node
                }
            }

            consuming func node(style: YAML.CollectionStyle) -> YAML.Node {
                var node =
                    isSequence ? YAML.Node(sequence: nodes, style: style) : YAML.Node(mapping: pairs, style: style)
                if let tag { node.tag = tag }
                return node
            }
        }

        /// The node of a value that is neither a collection nor tagged; `nil` for one that is.
        fileprivate static func scalarNode(_ value: YAML.Value) -> YAML.Node? {
            switch value {
            case .null: YAML.Node("null", tag: .null)
            case .bool(let value): YAML.Node(value ? "true" : "false", tag: .bool)
            case .int(let value): YAML.Node(String(value), tag: .int)
            case .double(let value): YAML.Node(Self.text(of: value), tag: .float)
            case .string(let value): YAML.Node(value, tag: .str)
            case .sequence, .mapping, .tagged: nil
            }
        }

        /// The canonical YAML text of a float: `.inf`, `-.inf`, `.nan`, or the shortest decimal that reads back exactly,
        /// always with a `.` or an exponent so that it stays a float.
        package static func text(of value: Float) -> String {
            value.isFinite ? text(of: Double(String(value)) ?? Double(value)) : text(of: Double(value))
        }

        package static func text(of value: Double) -> String {
            if value.isNaN { return ".nan" }
            if value.isInfinite { return value < 0 ? "-.inf" : ".inf" }
            let text = String(value)
            return text.contains(where: { $0 == "." || $0 == "e" }) ? text : text + ".0"
        }

        /// The order of ``Options/sortKeys``: numbers numerically, then strings by code point, then anything else by its
        /// text.
        static func precedes(_ lhs: YAML.Node, _ rhs: YAML.Node) -> Bool {
            func rank(_ node: YAML.Node) -> Int {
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
            if left == 2, let l = lhs.scalar.flatMap(Double.init), let r = rhs.scalar.flatMap(Double.init) {
                return l < r
            }
            if let l = lhs.scalar, let r = rhs.scalar {
                return l.unicodeScalars.lexicographicallyPrecedes(r.unicodeScalars)
            }
            return false
        }
    }
}

extension YAML.Value: CustomStringConvertible {
    /// The value as a YAML document, written with the default ``YAML/Emitter/Options``.
    public var description: String { YAML.Emitter().emit(self) }
}

extension YAML.Node {
    /// The node that represents `value`: strings, numbers, booleans and null become scalars with their standard tag
    /// and canonical text, collections are block style, and a ``YAML/Value/tagged(_:_:)`` tag becomes the node's tag.
    public init(_ value: YAML.Value) {
        self = YAML.Emitter().represent(value)
    }
}

// MARK: - Writer

/// The text being written and the libyaml-style state that decides where whitespace and line breaks go.
private struct Writer {
    let options: YAML.Emitter.Options
    let indentStep: Int
    /// The UTF-8 text written so far.
    var output: [UInt8] = []
    /// The column, in Unicode scalars, after the last character written.
    var column = 0
    /// The last character written is whitespace, so the next token needs no separating space.
    var whitespace = true
    /// Only indentation and indicators (`- `, `? `) are on the line, so a block collection may start on it.
    var indention = true
    /// The last scalar may continue past a `---`-less next document (a plain or `|+` scalar).
    var openEnded = false
    var schema = YAML.Schema.core
    var tagDirectives: [YAML.TagDirective] = []
    /// Anchors written in the current document and the node they name.
    var anchors: [String: YAML.Node] = [:]
    /// ``tagText(_:)`` of the tags met in the current document, which depends only on its `%TAG` directives.
    var tagTexts: [YAML.Tag: String] = [:]
    var flowLevel = 0

    init(options: YAML.Emitter.Options) {
        self.options = options
        indentStep = min(max(options.indent, 2), 9)
        output.reserveCapacity(1024)
    }

    var text: String { String(decoding: output, as: UTF8.self) }

    // MARK: Low level

    /// The number of Unicode scalars in `text`: the bytes that do not continue one.
    static func scalarCount(_ text: some Sequence<UInt8>) -> Int {
        var count = 0
        for byte in text where byte & 0xC0 != 0x80 { count += 1 }
        return count
    }

    mutating func put(_ text: String) {
        output.append(contentsOf: text.utf8)
        column += Self.scalarCount(text.utf8)
    }

    mutating func put(_ scalar: Unicode.Scalar) {
        if scalar.isASCII {
            output.append(UInt8(truncatingIfNeeded: scalar.value))
        } else {
            UTF8.encode(scalar) { output.append($0) }
        }
        column += 1
    }

    /// Writes one byte of UTF-8 text, counting a column at the start of each scalar.
    mutating func put(byte: UInt8) {
        output.append(byte)
        if byte & 0xC0 != 0x80 { column += 1 }
    }

    mutating func putSpaces(_ count: Int) {
        guard count > 0 else { return }
        output.append(contentsOf: repeatElement(UInt8(ascii: " "), count: count))
        column += count
    }

    mutating func newline() {
        output.append(contentsOf: options.lineBreak.rawValue.utf8)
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
        if column < indent { putSpaces(indent - column) }
        whitespace = true
        indention = true
    }

    var exceedsWidth: Bool { options.width.map { column > $0 } ?? false }

    // MARK: Documents

    mutating func document(_ document: YAML.Document, first: Bool) throws(YAML.Error) {
        schema = document.schema
        tagDirectives = document.tagDirectives.filter { !($0.handle == "!" && $0.prefix == "!") }
        anchors = [:]
        tagTexts = [:]
        let version = options.version ?? document.version
        let hasDirectives = version != nil || !tagDirectives.isEmpty
        if !first && (hasDirectives || openEnded) && !options.explicitEnd {
            if column != 0 { newline() }
            put("...")
            newline()
        }
        if let version {
            guard version.major == 1 else {
                throw YAML.Error(.emitter, "incompatible %YAML directive \(version)")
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
    private func needsExplicitStart(_ root: YAML.Node) -> Bool {
        if case .scalar(let text) = root.content, text.isEmpty, root.tag != .str { return true }
        return false
    }

    // MARK: Nodes

    /// Writes `node`. Block content nested in it starts at column `indent`.
    ///
    /// Collections still being written are kept on an explicit stack rather than the call stack, so the nesting depth
    /// is never bounded by the size of the thread's stack. Each frame writes what comes between its children as it
    /// reaches them, so what a child writes still depends on what came before it (the anchors written, the column),
    /// as in a recursive descent. The innermost frame is kept apart from its ancestors so that advancing it, the
    /// common case, mutates a local rather than an array element.
    mutating func node(_ node: YAML.Node, indent: Int, root: Bool = false, simpleKey: Bool) throws(YAML.Error) {
        guard var current = try visit(node, indent: indent, root: root, simpleKey: simpleKey) else { return }
        var ancestors: [OpenCollection] = []
        while true {
            if let (child, indent, simpleKey) = step(&current) {
                if let opened = try visit(child, indent: indent, root: false, simpleKey: simpleKey) {
                    ancestors.append(current)
                    current = opened
                }
                continue
            }
            if current.isFlow {
                flowLevel -= 1
                indicator(current.isSequence ? "]" : "}", needWhitespace: false)
            }
            if let anchored = current.anchored, let anchor = anchored.anchor { anchors[anchor] = anchored }
            guard let parent = ancestors.popLast() else { return }
            current = parent
        }
    }

    /// A sequence or mapping whose start has been written but not all of its children.
    private struct OpenCollection {
        let isSequence: Bool
        let isFlow: Bool
        let elements: [YAML.Node]
        /// In the order to write them.
        let pairs: [YAML.Node.Pair]
        /// Where block content nested in the collection starts.
        let indent: Int
        /// The collection itself if it has an anchor, to record once written so that later copies become aliases.
        let anchored: YAML.Node?
        /// The element or pair to write next.
        var index = 0
        /// For a mapping, `nil` until the key of the pair at `index` is written, then whether as an implicit key.
        var keyWritten: Bool?
    }

    /// Writes what comes before `collection`'s next child and returns that child, with the indentation its block
    /// content starts at and whether it is an implicit key; `nil` once every child is written.
    private mutating func step(_ collection: inout OpenCollection) -> (YAML.Node, indent: Int, simpleKey: Bool)? {
        let indent = collection.indent
        let nested = indent + indentStep
        if collection.isSequence {
            guard collection.index < collection.elements.count else { return nil }
            let element = collection.elements[collection.index]
            if collection.isFlow {
                if collection.index > 0 { indicator(",", needWhitespace: false) }
                if exceedsWidth { writeIndent(indent) }
            } else {
                writeIndent(indent)
                indicator("-", needWhitespace: true, isIndention: true)
            }
            collection.index += 1
            return (element, nested, false)
        }
        if let simple = collection.keyWritten {
            let value = collection.pairs[collection.index].value
            collection.keyWritten = nil
            collection.index += 1
            if collection.isFlow {
                indicator(":", needWhitespace: !simple)
                return (value, nested, false)
            }
            if simple {
                indicator(":", needWhitespace: false)
            } else {
                writeIndent(indent)
                indicator(":", needWhitespace: true, isIndention: true)
            }
            if case .sequence(let elements) = value.content, !elements.isEmpty, effectiveStyle(value) == .block {
                return (value, options.indentSequencesInMappings ? nested : indent, false)
            }
            return (value, nested, false)
        }
        guard collection.index < collection.pairs.count else { return nil }
        let key = collection.pairs[collection.index].key
        if collection.isFlow {
            if collection.index > 0 { indicator(",", needWhitespace: false) }
            if exceedsWidth { writeIndent(indent) }
        } else {
            writeIndent(indent)
        }
        let simple = isSimpleKey(key)
        if !simple { indicator("?", needWhitespace: true, isIndention: !collection.isFlow) }
        collection.keyWritten = simple
        return (key, nested, simple)
    }

    /// Writes `node`'s alias or scalar, or the start of its collection, which it returns to be written on.
    private mutating func visit(
        _ node: YAML.Node, indent: Int, root: Bool, simpleKey: Bool
    ) throws(YAML.Error) -> OpenCollection? {
        if let anchor = node.anchor {
            guard Self.isValidAnchor(anchor) else {
                throw YAML.Error(.emitter, "'\(anchor)' is not a valid anchor name")
            }
            if anchors[anchor] == node {
                indicator("*" + anchor, needWhitespace: true)
                // `*a:` would read as an alias named `a:`.
                if simpleKey { put(" ") }
                return nil
            }
        }
        switch node.content {
        case .scalar(let text):
            try scalar(text, node: node, indent: root ? indentStep : indent, simpleKey: simpleKey)
            if let anchor = node.anchor { anchors[anchor] = node }
            return nil
        case .sequence(let elements):
            writeProperties(node, implicitTag: .seq)
            let isFlow = flowLevel > 0 || simpleKey || elements.isEmpty || effectiveStyle(node) == .flow
            if isFlow {
                indicator("[", needWhitespace: true, isWhitespace: true)
                flowLevel += 1
            }
            return OpenCollection(
                isSequence: true, isFlow: isFlow, elements: elements, pairs: [], indent: indent,
                anchored: node.anchor == nil ? nil : node)
        case .mapping(let pairs):
            writeProperties(node, implicitTag: .map)
            let isFlow = flowLevel > 0 || simpleKey || pairs.isEmpty || effectiveStyle(node) == .flow
            if isFlow {
                indicator("{", needWhitespace: true, isWhitespace: true)
                flowLevel += 1
            }
            return OpenCollection(
                isSequence: false, isFlow: isFlow, elements: [], pairs: ordered(pairs), indent: indent,
                anchored: node.anchor == nil ? nil : node)
        }
    }

    private func effectiveStyle(_ node: YAML.Node) -> YAML.CollectionStyle {
        options.collectionStyle ?? node.collectionStyle
    }

    private mutating func writeProperties(_ node: YAML.Node, implicitTag: YAML.Tag?) {
        if let anchor = node.anchor { indicator("&" + anchor, needWhitespace: true) }
        if node.tag != implicitTag { indicator(writtenTag(node.tag), needWhitespace: true) }
    }

    private func ordered(_ pairs: [YAML.Node.Pair]) -> [YAML.Node.Pair] {
        options.sortKeys ? pairs.sorted { YAML.Emitter.precedes($0.key, $1.key) } : pairs
    }

    /// Whether `key` can be written as an implicit key (`key: value`): an alias, an empty collection, or a short
    /// single-line scalar.
    private mutating func isSimpleKey(_ key: YAML.Node) -> Bool {
        if let anchor = key.anchor, anchors[anchor] == key { return true }
        switch key.content {
        case .scalar(let text):
            // A scalar is multi-line when it holds a line feed (`ScalarAnalysis.multiline`).
            guard !text.utf8.contains(UInt8(ascii: "\n")) else { return false }
            let length = Self.scalarCount(text.utf8) + (key.anchor?.count ?? 0) + writtenTag(key.tag).count
            return length <= 128
        case .sequence(let elements): return elements.isEmpty
        case .mapping(let pairs): return pairs.isEmpty
        }
    }

    // MARK: Tags and anchors

    /// ``tagText(_:)``, worked out once per tag and document.
    private mutating func writtenTag(_ tag: YAML.Tag) -> String {
        if let text = tagTexts[tag] { return text }
        let text = tagText(tag)
        tagTexts[tag] = text
        return text
    }

    static func isValidAnchor(_ anchor: String) -> Bool {
        !anchor.isEmpty
            && anchor.unicodeScalars.allSatisfy { scalar in
                !" \t\r\n,[]{}".unicodeScalars.contains(scalar) && ScalarAnalysis.isPrintable(scalar)
                    && scalar != "\u{FEFF}"
            }
    }

    /// How `tag` is written: with a `%TAG` handle or `!!` when a prefix matches, as a local `!tag`, or verbatim.
    func tagText(_ tag: YAML.Tag) -> String {
        let raw = tag.rawValue
        if raw == "!" { return "!" }
        for directive in tagDirectives + [YAML.TagDirective(handle: "!!", prefix: YAML.Tag.standardPrefix)]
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

    private mutating func scalar(_ text: String, node: YAML.Node, indent: Int, simpleKey: Bool) throws(YAML.Error) {
        let analysis = ScalarAnalysis(text, allowUnicode: options.allowUnicode)
        let style = chooseStyle(text, node: node, analysis: analysis, simpleKey: simpleKey)
        if let anchor = node.anchor { indicator("&" + anchor, needWhitespace: true) }
        // A plain `!!str` got that style because it resolves to `!!str` (`plainKeepsTag`): no need to resolve it again.
        let implicitTag: YAML.Tag? = style == .plain && node.tag != .str ? schema.resolve(plain: text) : .str
        if node.tag != implicitTag { indicator(writtenTag(node.tag), needWhitespace: true) }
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
        _ text: String, node: YAML.Node, analysis: ScalarAnalysis, simpleKey: Bool
    )
        -> YAML.ScalarStyle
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
    private func plainKeepsTag(_ text: String, node: YAML.Node) -> Bool {
        if node.tag == .str {
            return !text.isEmpty && schema.resolve(plain: text) == .str
                && (schema == .core || YAML.Schema.core.resolve(plain: text) == .str)
                && (schema == .yaml11 || YAML.Schema.yaml11.resolve(plain: text) == .str)
        }
        // A non-string tag is written explicitly unless the text resolves to it, and `!!null` may be empty.
        return !text.isEmpty || node.tag == .null
    }

    private mutating func writePlain(_ text: String, indent: Int, allowBreaks: Bool) {
        if !whitespace && !text.isEmpty { put(" ") }
        writeFolding(text.utf8, allowBreaks: allowBreaks, doubling: nil) { $0.writeIndent(indent) }
        whitespace = false
        indention = false
    }

    /// Writes `text`, replacing with `lineBreak` each single space (one between two non-spaces, the only kind a line
    /// break can fold back into) past the width, and writing `doubling` twice. Spaces, quotes and line breaks are
    /// ASCII, so this works on the UTF-8 bytes.
    private mutating func writeFolding<Text: BidirectionalCollection<UInt8>>(
        _ text: Text, allowBreaks: Bool, doubling quote: UInt8?, lineBreak: (inout Writer) -> Void
    ) {
        let space = UInt8(ascii: " ")
        // A text that ends within the width, as most do, has no space past it to break at. Doubled quotes widen it.
        let doubled = quote.map { quote in text.count(where: { $0 == quote }) } ?? 0
        guard allowBreaks, let width = options.width, column + text.count + doubled > width else {
            if let quote, text.contains(quote) {
                for byte in text {
                    if byte == quote { put(byte: byte) }
                    put(byte: byte)
                }
            } else {
                output.append(contentsOf: text)
                column += Self.scalarCount(text)
            }
            return
        }
        var previous: UInt8?
        var index = text.startIndex
        while index != text.endIndex {
            let byte = text[index]
            let next = text.index(after: index)
            if byte == space, let previous, previous != space, next != text.endIndex, text[next] != space,
                exceedsWidth
            {
                lineBreak(&self)
            } else {
                if byte == quote { put(byte: byte) }
                put(byte: byte)
            }
            previous = byte
            index = next
        }
    }

    private mutating func writeSingleQuoted(_ text: String, indent: Int, allowBreaks: Bool) {
        indicator("'", needWhitespace: true)
        writeFolding(text.utf8, allowBreaks: allowBreaks, doubling: UInt8(ascii: "'")) { $0.writeIndent(indent) }
        put("'")
        whitespace = false
        indention = false
    }

    private mutating func writeDoubleQuoted(_ text: String, indent: Int, allowBreaks: Bool) {
        indicator("\"", needWhitespace: true)
        var iterator = text.unicodeScalars.makeIterator()
        var previous: Unicode.Scalar?
        var current = iterator.next()
        while let scalar = current {
            let next = iterator.next()
            if let escape = Self.escape(scalar, allowUnicode: options.allowUnicode) {
                put(escape)
            } else if scalar == " ", allowBreaks, let previous, previous != " ", let next, next != " ", exceedsWidth {
                // A line break folds back into the space.
                writeIndent(indent)
            } else {
                put(scalar)
            }
            previous = scalar
            current = next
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
                putSpaces(contentIndent)
                if folded && foldable {
                    writeFolding(line.utf8, allowBreaks: true, doubling: nil) {
                        $0.newline()
                        $0.putSpaces(contentIndent)
                    }
                } else {
                    output.append(contentsOf: line.utf8)
                    column += Self.scalarCount(line.utf8)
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
        let scalars = text.unicodeScalars
        if text.utf8.starts(with: "---".utf8) || text.utf8.starts(with: "...".utf8) {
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

        // An iterator with one scalar of lookahead: cheaper than indexing the scalars, which validates each index.
        var iterator = scalars.makeIterator()
        var current = iterator.next()
        var isFirst = true
        while let scalar = current {
            let next = iterator.next()
            let isLast = next == nil
            defer {
                current = next
                isFirst = false
            }
            let followedByWhitespace = next == nil || next == " " || next == "\t" || next == "\n" || next == "\r"
            if isFirst {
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
                if isFirst { leadingSpace = true }
                if isLast { trailingSpace = true }
                if previousBreak { breakSpace = true }
                previousSpace = true
                previousBreak = false
            } else if scalar == "\n" {
                if isFirst { leadingBreak = true }
                if isLast { trailingBreak = true }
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
