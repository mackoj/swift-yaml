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
    private mutating func compose(_ event: YAMLEvent) throws(YAMLError) -> (node: YAMLNode, size: Int) {
        switch event.kind {
        case .alias(let name):
            guard let entry = anchors[name] else {
                throw annotate(YAMLError(.composer, "found undefined alias '\(name)'", at: event.range.start))
            }
            guard let resolved = entry else {
                throw annotate(
                    YAMLError(.composer, "found recursive alias '\(name)'", at: event.range.start))
            }
            let (node, size) = resolved
            expansion = Self.add(expansion, size)
            if expansion > options.limits.maxAliasExpansion {
                throw annotate(
                    YAMLError(
                        .limitExceeded,
                        "aliases expand to more than \(options.limits.maxAliasExpansion) nodes",
                        at: event.range.start))
            }
            return (node, size)

        case .scalar(let value, let style, let anchor, let explicitTag):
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

        case .sequenceStart(let style, let anchor, let explicitTag):
            if let anchor { anchors[anchor] = .some(nil) }
            var elements: [YAMLNode] = []
            var size = 1
            var end = event.range.end
            while true {
                let next = try nextEvent()
                if case .sequenceEnd = next.kind {
                    end = next.range.end
                    break
                }
                let (element, elementSize) = try compose(next)
                elements.append(element)
                size = Self.add(size, elementSize)
            }
            let tag = explicitTag.flatMap { $0 == .nonSpecific ? nil : $0 } ?? .seq
            let node = YAMLNode(
                .sequence(elements), tag: tag, anchor: anchor, collectionStyle: style,
                range: SourceRange(start: event.range.start, end: end))
            if let anchor { anchors[anchor] = (node, size) }
            return (node, size)

        case .mappingStart(let style, let anchor, let explicitTag):
            if let anchor { anchors[anchor] = .some(nil) }
            var pairs: [YAMLNode.Pair] = []
            var size = 1
            var end = event.range.end
            while true {
                let next = try nextEvent()
                if case .mappingEnd = next.kind {
                    end = next.range.end
                    break
                }
                let (key, keySize) = try compose(next)
                let (value, valueSize) = try compose(nextEvent())
                pairs.append(YAMLNode.Pair(key, value))
                size = Self.add(Self.add(size, keySize), valueSize)
            }
            let tag = explicitTag.flatMap { $0 == .nonSpecific ? nil : $0 } ?? .map
            let node = YAMLNode(
                .mapping(pairs), tag: tag, anchor: anchor, collectionStyle: style,
                range: SourceRange(start: event.range.start, end: end))
            if let anchor { anchors[anchor] = (node, size) }
            return (node, size)

        default:
            throw annotate(YAMLError(.composer, "expected a node", at: event.range.start))
        }
    }

    private static func add(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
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
