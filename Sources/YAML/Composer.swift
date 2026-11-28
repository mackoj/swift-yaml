/// Assembles events into ``YAMLDocument``s: resolves aliases (within the alias-expansion budget, rejecting recursive
/// ones) and gives every node a tag, either its explicit one or the one the document's schema resolves it to.
struct Composer: ~Copyable {
    private var parser: YAMLParser
    let options: YAMLOptions
    /// Anchor name → the node and its expanded size; `nil` while the anchored collection is still being composed.
    private var anchors: [String: (node: YAMLNode, size: Int)?] = [:]
    private var expansion = 0
    private var schema = YAMLSchema.core
    private var started = false

    init(_ parser: consuming YAMLParser, options: YAMLOptions) {
        self.parser = parser
        self.options = options
    }

    func annotate(_ error: YAMLError) -> YAMLError { parser.annotate(error) }

    /// The next document, or `nil` at the end of the stream.
    mutating func nextDocument() throws(YAMLError) -> YAMLDocument? {
        var event = try nextEvent()
        if case .streamStart = event.kind { event = try nextEvent() }
        switch event.kind {
        case .streamEnd:
            return nil
        case .documentStart(_, let version, let tags):
            schema = options.schema ?? ((version.map { $0 < .v1_2 } ?? false) ? .yaml11 : .core)
            anchors.removeAll(keepingCapacity: true)
            expansion = 0
            let root = try compose(nextEvent()).node
            guard case .documentEnd = try nextEvent().kind else {
                throw YAMLError(.composer, "expected the end of the document")
            }
            return YAMLDocument(root: root, version: version, tagDirectives: tags, schema: schema)
        default:
            throw YAMLError(.composer, "expected a document", at: event.range.start)
        }
    }

    /// The only document of the stream, `nil` if there is none; an error if there is a second one.
    mutating func singleDocument() throws(YAMLError) -> YAMLDocument? {
        guard let document = try nextDocument() else { return nil }
        let event = try nextEvent()
        guard case .streamEnd = event.kind else {
            throw annotate(
                YAMLError(
                    .composer, "expected a single document in the stream but found another document",
                    at: event.range.start))
        }
        return document
    }

    private mutating func nextEvent() throws(YAMLError) -> YAMLEvent {
        guard let event = try parser.next() else { throw YAMLError(.composer, "unexpected end of the event stream") }
        return event
    }

    /// The node starting with `event` and the number of nodes it expands to.
    ///
    /// Collections still being composed are kept on an explicit stack rather than the call stack, so the nesting
    /// depth is bounded by ``YAMLLimits/maxDepth`` alone, never by the size of the thread's stack.
    private mutating func compose(_ first: YAMLEvent) throws(YAMLError) -> (node: YAMLNode, size: Int) {
        var open: [OpenCollection] = []
        var event = first
        while true {
            var composed: (node: YAMLNode, size: Int)
            switch event.kind {
            case .alias(let name):
                composed = try alias(name, at: event)
            case .scalar(let value, let style, let anchor, let explicitTag):
                composed = try scalar(value, style: style, anchor: anchor, explicitTag: explicitTag, at: event)
            case .sequenceStart(_, let anchor, _), .mappingStart(_, let anchor, _):
                if let anchor { anchors[anchor] = .some(nil) }
                open.append(OpenCollection(event))
                event = try nextEvent()
                continue
            case .sequenceEnd where open.last?.isSequence == true,
                .mappingEnd where open.last?.isAwaitingKey == true:
                composed = close(open.removeLast(), at: event)
            default:
                throw annotate(YAMLError(.composer, "expected a node", at: event.range.start))
            }
            guard !open.isEmpty else { return composed }
            open[open.count - 1].add(composed)
            event = try nextEvent()
        }
    }

    private mutating func alias(_ name: String, at event: YAMLEvent) throws(YAMLError) -> (node: YAMLNode, size: Int) {
        guard let entry = anchors[name] else {
            throw annotate(YAMLError(.composer, "found undefined alias '\(name)'", at: event.range.start))
        }
        guard let resolved = entry else {
            throw annotate(YAMLError(.composer, "found recursive alias '\(name)'", at: event.range.start))
        }
        expansion = Self.add(expansion, resolved.size)
        if expansion > options.limits.maxAliasExpansion {
            throw annotate(
                YAMLError(
                    .limitExceeded,
                    "aliases expand to more than \(options.limits.maxAliasExpansion) nodes",
                    at: event.range.start))
        }
        return resolved
    }

    private mutating func scalar(
        _ value: String, style: ScalarStyle, anchor: String?, explicitTag: YAMLTag?, at event: YAMLEvent
    ) throws(YAMLError) -> (node: YAMLNode, size: Int) {
        let tag: YAMLTag
        if let explicitTag, explicitTag != .nonSpecific {
            tag = explicitTag
        } else if explicitTag == nil, style == .plain {
            guard let resolved = schema.resolve(plain: value) else {
                throw annotate(
                    YAMLError(
                        .composer, "'\(value)' is not a JSON value (the JSON schema is in use)",
                        at: event.range.start))
            }
            tag = resolved
        } else {
            tag = .str
        }
        let node = YAMLNode(.scalar(value), tag: tag, anchor: anchor, scalarStyle: style, range: event.range)
        if let anchor { anchors[anchor] = (node, 1) }
        return (node, 1)
    }

    /// The node for a collection whose end event is `end`.
    private mutating func close(_ collection: OpenCollection, at end: YAMLEvent) -> (node: YAMLNode, size: Int) {
        let range = SourceRange(start: collection.start.range.start, end: end.range.end)
        let node: YAMLNode
        let anchor: String?
        switch (collection.start.kind, collection.content) {
        case (.sequenceStart(let style, let name, let explicitTag), .sequence(let elements)):
            let tag = explicitTag.flatMap { $0 == .nonSpecific ? nil : $0 } ?? .seq
            node = YAMLNode(.sequence(elements), tag: tag, anchor: name, collectionStyle: style, range: range)
            anchor = name
        case (.mappingStart(let style, let name, let explicitTag), .mapping(let pairs, _)):
            let tag = explicitTag.flatMap { $0 == .nonSpecific ? nil : $0 } ?? .map
            node = YAMLNode(.mapping(pairs), tag: tag, anchor: name, collectionStyle: style, range: range)
            anchor = name
        default:
            preconditionFailure("an open collection starts with a collection start event")
        }
        if let anchor { anchors[anchor] = (node, collection.size) }
        return (node, collection.size)
    }

    fileprivate static func add(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }
}

/// A sequence or mapping whose start event the composer has read but whose end event it has not.
private struct OpenCollection {
    enum Content {
        case sequence([YAMLNode])
        /// The pairs so far, and the key of the pair whose value comes next.
        case mapping([YAMLNode.Pair], key: YAMLNode?)
    }

    let start: YAMLEvent
    var content: Content
    /// The number of nodes the collection expands to so far, itself included.
    var size = 1

    init(_ start: YAMLEvent) {
        self.start = start
        if case .sequenceStart = start.kind { content = .sequence([]) } else { content = .mapping([], key: nil) }
    }

    var isSequence: Bool {
        if case .sequence = content { return true }
        return false
    }

    var isAwaitingKey: Bool {
        if case .mapping(_, key: nil) = content { return true }
        return false
    }

    /// Adds the next element, key or value.
    mutating func add(_ child: (node: YAMLNode, size: Int)) {
        size = Composer.add(size, child.size)
        // The placeholder assignments release `content`'s array first, so the append does not copy it.
        switch content {
        case .sequence(var elements):
            content = .sequence([])
            elements.append(child.node)
            content = .sequence(elements)
        case .mapping(let pairs, nil):
            content = .mapping(pairs, key: child.node)
        case .mapping(var pairs, let key?):
            content = .mapping([], key: nil)
            pairs.append(YAMLNode.Pair(key, child.node))
            content = .mapping(pairs, key: nil)
        }
    }
}

// MARK: - Entry points

extension YAMLDocument {
    /// Parses the only document of `yaml`; `nil` for a stream without documents (empty, or only comments).
    ///
    /// - Throws: ``YAMLError`` if `yaml` is malformed or has more than one document.
    public static func parse(_ yaml: String, options: YAMLOptions = .default) throws(YAMLError) -> YAMLDocument? {
        var composer = Composer(YAMLParser(yaml, limits: options.limits), options: options)
        return try composer.singleDocument()
    }

    /// Parses the only document of `bytes` (UTF-8, UTF-16 or UTF-32); `nil` for a stream without documents.
    public static func parse(bytes: [UInt8], options: YAMLOptions = .default) throws(YAMLError) -> YAMLDocument? {
        var composer = Composer(YAMLParser(bytes: bytes, limits: options.limits), options: options)
        return try composer.singleDocument()
    }

    /// Parses every document of `yaml`.
    public static func parseAll(_ yaml: String, options: YAMLOptions = .default) throws(YAMLError) -> [YAMLDocument] {
        var composer = Composer(YAMLParser(yaml, limits: options.limits), options: options)
        var documents: [YAMLDocument] = []
        while let document = try composer.nextDocument() { documents.append(document) }
        return documents
    }

    /// Parses every document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public static func parseAll(bytes: [UInt8], options: YAMLOptions = .default) throws(YAMLError) -> [YAMLDocument] {
        var composer = Composer(YAMLParser(bytes: bytes, limits: options.limits), options: options)
        var documents: [YAMLDocument] = []
        while let document = try composer.nextDocument() { documents.append(document) }
        return documents
    }
}
