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
        // The innermost open collection is kept apart from its ancestors so that adding to it, the common case,
        // mutates a local rather than an array element.
        var current: OpenCollection?
        var ancestors: [OpenCollection] = []
        var event = first
        while true {
            var composed: (node: YAMLNode, size: Int)
            switch event.kind {
            case .alias(let name):
                composed = try alias(name, at: event)
            case .scalar(let value, let style, let anchor, let explicitTag):
                composed = try scalar(value, style: style, anchor: anchor, explicitTag: explicitTag, at: event)
            case .sequenceStart(let style, let anchor, let tag), .mappingStart(let style, let anchor, let tag):
                if let anchor { anchors[anchor] = .some(nil) }
                if let parent = current.take() { ancestors.append(parent) }
                var isSequence = false
                if case .sequenceStart = event.kind { isSequence = true }
                current = OpenCollection(
                    isSequence: isSequence, style: style, anchor: anchor, explicitTag: tag, start: event.range.start)
                event = try nextEvent()
                continue
            case .sequenceEnd where current?.isSequence == true,
                .mappingEnd where current?.isAwaitingKey == true:
                composed = close(current.take()!, at: event)
                current = ancestors.popLast()
            default:
                throw annotate(YAMLError(.composer, "expected a node", at: event.range.start))
            }
            guard current != nil else { return composed }
            current!.add(composed.node, size: composed.size)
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
    private mutating func close(
        _ collection: consuming OpenCollection, at end: YAMLEvent
    ) -> (node: YAMLNode, size: Int) {
        let range = SourceRange(start: collection.start, end: end.range.end)
        let size = collection.size
        let anchor = collection.anchor
        let content: YAMLNode.Content
        if collection.isSequence {
            content = .sequence(collection.elements)
        } else {
            content = .mapping(collection.pairs)
        }
        let node = YAMLNode(
            content, tag: collection.tag, anchor: anchor, collectionStyle: collection.style, range: range)
        if let anchor { anchors[anchor] = (node, size) }
        return (node, size)
    }

    fileprivate static func add(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }
}

/// A sequence or mapping whose start event the composer has read but whose end event it has not.
///
/// A struct updated in place on the composer's stack, so appending a child never copies its arrays.
private struct OpenCollection {
    let isSequence: Bool
    let style: CollectionStyle
    let anchor: String?
    /// The explicit tag, or the kind's default.
    let tag: YAMLTag
    let start: SourceLocation
    var elements: [YAMLNode] = []
    var pairs: [YAMLNode.Pair] = []
    /// The key of the pair whose value comes next.
    var key: YAMLNode?
    /// The number of nodes the collection expands to so far, itself included.
    var size = 1

    init(isSequence: Bool, style: CollectionStyle, anchor: String?, explicitTag: YAMLTag?, start: SourceLocation) {
        self.isSequence = isSequence
        self.style = style
        self.anchor = anchor
        tag = explicitTag.flatMap { $0 == .nonSpecific ? nil : $0 } ?? (isSequence ? .seq : .map)
        self.start = start
    }

    var isAwaitingKey: Bool { !isSequence && key == nil }

    /// Adds the next element, key or value.
    mutating func add(_ node: consuming YAMLNode, size childSize: Int) {
        size = Composer.add(size, childSize)
        if isSequence {
            elements.append(node)
        } else if let key = key.take() {
            pairs.append(YAMLNode.Pair(key, node))
        } else {
            key = node
        }
    }
}

// MARK: - Entry points

extension YAMLDocument {
    /// Parses the only document of `yaml`; `nil` for a stream without documents (empty, or only comments).
    ///
    /// - Throws: ``YAMLError`` if `yaml` is malformed or has more than one document.
    public static func parse(_ yaml: String, options: YAMLOptions = .default) throws(YAMLError) -> YAMLDocument? {
        var composer = Composer(
            YAMLParser(yaml, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        return try composer.singleDocument()
    }

    /// Parses the only document of `bytes` (UTF-8, UTF-16 or UTF-32; an array, a slice or `Data`); `nil` for a stream
    /// without documents.
    public static func parse(
        bytes: some Collection<UInt8>, options: YAMLOptions = .default
    ) throws(YAMLError) -> YAMLDocument? {
        var composer = Composer(
            YAMLParser(bytes: bytes, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        return try composer.singleDocument()
    }

    /// Parses the only document of borrowed bytes (`array.span`, `data.span`); `nil` for a stream without documents.
    public static func parse(bytes: Span<UInt8>, options: YAMLOptions = .default) throws(YAMLError) -> YAMLDocument? {
        var composer = Composer(
            YAMLParser(bytes: bytes, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        return try composer.singleDocument()
    }

    /// Parses every document of `yaml`.
    public static func parseAll(_ yaml: String, options: YAMLOptions = .default) throws(YAMLError) -> [YAMLDocument] {
        var composer = Composer(
            YAMLParser(yaml, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        var documents: [YAMLDocument] = []
        while let document = try composer.nextDocument() { documents.append(document) }
        return documents
    }

    /// Parses every document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public static func parseAll(
        bytes: some Collection<UInt8>, options: YAMLOptions = .default
    ) throws(YAMLError) -> [YAMLDocument] {
        var composer = Composer(
            YAMLParser(bytes: bytes, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        var documents: [YAMLDocument] = []
        while let document = try composer.nextDocument() { documents.append(document) }
        return documents
    }

    /// Parses every document of borrowed bytes (`array.span`, `data.span`).
    public static func parseAll(bytes: Span<UInt8>, options: YAMLOptions = .default) throws(YAMLError) -> [YAMLDocument]
    {
        try parseAll(bytes: Input.copy(bytes), options: options)
    }
}
