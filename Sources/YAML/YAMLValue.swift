/// Any YAML value: what a document means once its tags are applied, without the presentation details.
///
/// ```swift
/// let config = try YAMLValue(parsing: """
///     name: swift-yaml
///     tags: [parser, emitter]
///     """)
/// config["name"]?.stringValue   // "swift-yaml"
/// config["tags"]?[1]            // .string("emitter")
/// ```
///
/// The standard types map to dedicated cases. Every other tag (a local `!thing`, `!!binary`, `!!timestamp`, `!!set`,
/// `!!omap`, ...) is kept as ``tagged(_:_:)`` around the value of its node's kind, so nothing in the document is lost.
///
/// Mappings keep their keys in document order; equality ignores that order. Unlike `Double`, `.double(.nan)` equals
/// itself, so that every value can be a mapping key and documents compare equal to themselves.
public enum YAMLValue: Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case sequence([YAMLValue])
    case mapping(OrderedDictionary<YAMLValue, YAMLValue>)
    indirect case tagged(YAMLTag, YAMLValue)
}

// MARK: - Equality

extension YAMLValue: Hashable {
    // Both walk the values with an explicit stack rather than recursion, so no nesting depth can overflow the
    // stack; scalars, the common case for mapping keys, take a fast path that allocates nothing.

    public static func == (lhs: YAMLValue, rhs: YAMLValue) -> Bool {
        if let equal = scalarsEqual(lhs, rhs) { return equal }
        var pending = [(lhs, rhs)]
        while let (lhs, rhs) = pending.popLast() {
            if let equal = scalarsEqual(lhs, rhs) {
                guard equal else { return false }
                continue
            }
            switch (lhs, rhs) {
            case (.sequence(let l), .sequence(let r)):
                guard l.count == r.count else { return false }
                pending.append(contentsOf: zip(l, r))
            case (.mapping(let l), .mapping(let r)):
                guard l.count == r.count, matchEntries(l, r, into: &pending) else { return false }
            case (.tagged(let lt, let l), .tagged(let rt, let r)):
                guard lt == rt else { return false }
                pending.append((l, r))
            default:
                return false
            }
        }
        return true
    }

    /// Pairs up the entries of two mappings of the same size, order-insensitively as `OrderedDictionary`'s equality,
    /// and adds their keys and values to `pending` for comparison; `false` if some entry has no counterpart.
    ///
    /// A scalar key is looked up, which compares scalars only. Looking up a collection key would compare it with
    /// `==` from inside this one, nesting a call per level of keys within keys, so it is matched by its ``digest``
    /// instead and compared through `pending`. Only colliding digests fall back to `==`.
    private static func matchEntries(
        _ l: OrderedDictionary<YAMLValue, YAMLValue>, _ r: OrderedDictionary<YAMLValue, YAMLValue>,
        into pending: inout [(YAMLValue, YAMLValue)]
    ) -> Bool {
        var collectionKeys: [Int: [(key: YAMLValue, value: YAMLValue)]]?
        for (key, value) in l {
            if key.isScalar {
                guard let other = r[key] else { return false }
                pending.append((value, other))
                continue
            }
            if collectionKeys == nil {
                var keys: [Int: [(key: YAMLValue, value: YAMLValue)]] = [:]
                for (key, value) in r where !key.isScalar { keys[key.digest, default: []].append((key, value)) }
                collectionKeys = keys
            }
            guard let candidates = collectionKeys?[key.digest] else { return false }
            if candidates.count == 1 {
                pending.append((key, candidates[0].key))
                pending.append((value, candidates[0].value))
            } else {
                guard let other = candidates.first(where: { $0.key == key }) else { return false }
                pending.append((value, other.value))
            }
        }
        return true
    }

    /// Whether the value is neither a collection nor tagged.
    var isScalar: Bool {
        switch self {
        case .sequence, .mapping, .tagged: false
        default: true
        }
    }

    /// Whether two values are equal if neither is a collection or tagged; `nil` otherwise.
    private static func scalarsEqual(_ lhs: YAMLValue, _ rhs: YAMLValue) -> Bool? {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let l), .bool(let r)): l == r
        case (.int(let l), .int(let r)): l == r
        case (.double(let l), .double(let r)): l == r || (l.isNaN && r.isNaN)
        case (.string(let l), .string(let r)): l == r
        case (.sequence, _), (.mapping, _), (.tagged, _), (_, .sequence), (_, .mapping), (_, .tagged): nil
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
        if hashScalar(into: &hasher) { return }
        hasher.combine(digest)
    }

    /// Feeds a value that is not a collection or tagged to `hasher`; `false`, feeding nothing, for one that is.
    private func hashScalar(into hasher: inout Hasher) -> Bool {
        switch self {
        case .null: hasher.combine(0)
        case .bool(let value):
            hasher.combine(1)
            hasher.combine(value)
        case .int(let value):
            hasher.combine(2)
            hasher.combine(value)
        case .double(let value):
            hasher.combine(3)
            if value.isNaN { hasher.combine(Double.nan.bitPattern) } else { hasher.combine(value) }
        case .string(let value):
            hasher.combine(4)
            hasher.combine(value)
        case .sequence, .mapping, .tagged:
            return false
        }
        return true
    }

    /// The hash of the value, computed children first. A mapping combines its entries' hashes with XOR, which
    /// ignores their order, as `OrderedDictionary`'s hashing does.
    private var digest: Int {
        enum Work {
            case visit(YAMLValue)
            /// Combines the digests of the value's children, the last ones on `digests`.
            case combine(YAMLValue)
        }
        var work = [Work.visit(self)]
        var digests: [Int] = []
        while let next = work.popLast() {
            switch next {
            case .visit(let value):
                var hasher = Hasher()
                if value.hashScalar(into: &hasher) {
                    digests.append(hasher.finalize())
                    continue
                }
                work.append(.combine(value))
                switch value {
                case .sequence(let elements): work.append(contentsOf: elements.lazy.map(Work.visit))
                case .mapping(let entries):
                    for (key, value) in entries {
                        work.append(.visit(key))
                        work.append(.visit(value))
                    }
                case .tagged(_, let inner): work.append(.visit(inner))
                default: preconditionFailure("scalars are hashed above")
                }
            case .combine(let value):
                var hasher = Hasher()
                switch value {
                case .sequence(let elements):
                    hasher.combine(5)
                    hasher.combine(elements.count)
                    for digest in digests.suffix(elements.count) { hasher.combine(digest) }
                    digests.removeLast(elements.count)
                case .mapping(let entries):
                    var members = 0
                    for index in stride(from: digests.count - 2 * entries.count, to: digests.count, by: 2) {
                        var member = Hasher()
                        member.combine(digests[index])
                        member.combine(digests[index + 1])
                        members ^= member.finalize()
                    }
                    digests.removeLast(2 * entries.count)
                    hasher.combine(6)
                    hasher.combine(entries.count)
                    hasher.combine(members)
                case .tagged(let tag, _):
                    hasher.combine(7)
                    hasher.combine(tag)
                    hasher.combine(digests.removeLast())
                default:
                    preconditionFailure("scalars are hashed above")
                }
                digests.append(hasher.finalize())
            }
        }
        return digests[0]
    }
}

// MARK: - Accessors

extension YAMLValue {
    /// The value without its ``tagged(_:_:)`` wrappers.
    public var untagged: YAMLValue {
        var value = self
        while case .tagged(_, let inner) = value { value = inner }
        return value
    }

    /// The tag of the value: the ``tagged(_:_:)`` tag, or the standard tag of its case.
    public var tag: YAMLTag {
        switch self {
        case .null: .null
        case .bool: .bool
        case .int: .int
        case .double: .float
        case .string: .str
        case .sequence: .seq
        case .mapping: .map
        case .tagged(let tag, _): tag
        }
    }

    public var isNull: Bool { if case .null = untagged { true } else { false } }

    public var boolValue: Bool? { if case .bool(let v) = untagged { v } else { nil } }

    public var stringValue: String? { if case .string(let v) = untagged { v } else { nil } }

    /// The value of `.int`, or of a `.double` with an integral value that fits.
    public var intValue: Int? {
        switch untagged {
        case .int(let v): v
        case .double(let v): Int(exactly: v)
        default: nil
        }
    }

    /// The numeric value of `.int` or `.double`.
    public var doubleValue: Double? {
        switch untagged {
        case .int(let v): Double(v)
        case .double(let v): v
        default: nil
        }
    }

    public var sequenceValue: [YAMLValue]? { if case .sequence(let v) = untagged { v } else { nil } }

    public var mappingValue: OrderedDictionary<YAMLValue, YAMLValue>? {
        if case .mapping(let v) = untagged { v } else { nil }
    }

    /// The bytes of a `!!binary` value.
    public var binaryValue: [UInt8]? {
        guard case .tagged(.binary, .string(let text)) = self else { return nil }
        return Base64.decode(text)
    }

    /// The fields of a `!!timestamp` value.
    public var timestampValue: YAMLTimestamp? {
        guard case .tagged(.timestamp, .string(let text)) = self else { return nil }
        return YAMLTimestamp(text)
    }

    /// A `!!binary` value holding `bytes` in base64.
    public static func binary(_ bytes: some Collection<UInt8>) -> YAMLValue {
        .tagged(.binary, .string(Base64.encode(bytes)))
    }

    /// A `!!timestamp` value.
    public static func timestamp(_ timestamp: YAMLTimestamp) -> YAMLValue {
        .tagged(.timestamp, .string(timestamp.description))
    }

    /// Mapping lookup by string key. `nil` for non-mappings and missing keys.
    public subscript(key: String) -> YAMLValue? {
        mappingValue?[.string(key)]
    }

    /// Mapping lookup by any key.
    public subscript(key key: YAMLValue) -> YAMLValue? {
        mappingValue?[key]
    }

    /// Sequence element lookup. `nil` for non-sequences or out-of-range indices.
    public subscript(index: Int) -> YAMLValue? {
        guard let sequence = sequenceValue, sequence.indices.contains(index) else { return nil }
        return sequence[index]
    }

    /// `true` for sequences and mappings.
    public var isCollection: Bool {
        switch untagged {
        case .sequence, .mapping: true
        default: false
        }
    }
}

// MARK: - Literals

extension YAMLValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: YAMLValue...) { self = .sequence(elements) }
    public init(dictionaryLiteral elements: (YAMLValue, YAMLValue)...) {
        self = .mapping(OrderedDictionary(elements))
    }
}

// MARK: - Parsing

extension YAMLValue {
    /// Parses the only document of `yaml`. A stream without documents (empty, or only comments) is `.null`.
    ///
    /// - Throws: ``YAMLError`` if `yaml` is malformed, has more than one document, has duplicate keys or exceeds the
    ///   ``YAMLLimits``.
    public init(parsing yaml: String, options: YAMLOptions = .default) throws(YAMLError) {
        var composer = Composer(
            YAMLParser(yaml, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        self = try Self.single(&composer)
    }

    /// Parses the only document of `bytes` (UTF-8, UTF-16 or UTF-32; an array, a slice or `Data`). A stream without
    /// documents is `.null`.
    public init(parsing bytes: some Collection<UInt8>, options: YAMLOptions = .default) throws(YAMLError) {
        var composer = Composer(
            YAMLParser(bytes: bytes, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        self = try Self.single(&composer)
    }

    /// Parses the only document of borrowed bytes (`array.span`, `data.span`). A stream without documents is `.null`.
    public init(parsing bytes: Span<UInt8>, options: YAMLOptions = .default) throws(YAMLError) {
        var composer = Composer(
            YAMLParser(bytes: bytes, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        self = try Self.single(&composer)
    }

    /// Parses every document of `yaml`.
    public static func parseAll(_ yaml: String, options: YAMLOptions = .default) throws(YAMLError) -> [YAMLValue] {
        var composer = Composer(
            YAMLParser(yaml, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        return try all(&composer)
    }

    /// Parses every document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public static func parseAll(
        bytes: some Collection<UInt8>, options: YAMLOptions = .default
    ) throws(YAMLError) -> [YAMLValue] {
        var composer = Composer(
            YAMLParser(bytes: bytes, limits: options.limits, lenientFlowIndentation: options.lenientFlowIndentation),
            options: options)
        return try all(&composer)
    }

    /// Parses every document of borrowed bytes (`array.span`, `data.span`).
    public static func parseAll(bytes: Span<UInt8>, options: YAMLOptions = .default) throws(YAMLError) -> [YAMLValue] {
        try parseAll(bytes: Input.copy(bytes), options: options)
    }

    /// The value a node represents.
    ///
    /// - Throws: ``YAMLError`` for a scalar that does not match its tag (`!!int abc`), a duplicate key or an invalid
    ///   merge.
    public init(_ node: YAMLNode, options: YAMLOptions = .default) throws(YAMLError) {
        self = try Constructor(options: options, schema: options.schema ?? .core).value(node)
    }

    private static func single(_ composer: inout Composer) throws(YAMLError) -> YAMLValue {
        guard let document = try composer.singleDocument() else { return .null }
        do throws(YAMLError) {
            return try Constructor(options: composer.options, schema: document.schema).value(document.root)
        } catch {
            throw composer.annotate(error)
        }
    }

    private static func all(_ composer: inout Composer) throws(YAMLError) -> [YAMLValue] {
        var values: [YAMLValue] = []
        while let document = try composer.nextDocument() {
            do throws(YAMLError) {
                values.append(try Constructor(options: composer.options, schema: document.schema).value(document.root))
            } catch {
                throw composer.annotate(error)
            }
        }
        return values
    }
}

// MARK: - Construction

/// Turns nodes into values according to their tags.
struct Constructor {
    let options: YAMLOptions
    /// The schema of the document, which decides how `!!int` scalars are read.
    var schema: YAMLSchema = .core

    /// The value of `root`.
    ///
    /// Collections still being constructed are kept on an explicit stack rather than the call stack, in the order a
    /// recursive descent would visit them, so the nesting depth is never bounded by the size of the thread's stack.
    /// Frames are updated in place and popped once complete, so their arrays are never copied.
    func value(_ root: YAMLNode) throws(YAMLError) -> YAMLValue {
        // The innermost frame is kept apart from its ancestors so that advancing it, the common case, mutates a
        // local rather than an array element.
        var current: Frame?
        var ancestors: [Frame] = []
        var step = Step.visit(root)
        while true {
            let built: Built
            switch step {
            case .visit(let node):
                switch node.content {
                case .scalar(let text):
                    built = .value(try scalar(text, node))
                case .sequence(let elements):
                    if let parent = current.take() { ancestors.append(parent) }
                    current = Frame(node: node, elements: elements)
                    step = try advance(&current!, nil)
                    continue
                case .mapping(let pairs):
                    if let parent = current.take() { ancestors.append(parent) }
                    current = Frame(node: node, pairs: pairs)
                    step = try advance(&current!, nil)
                    continue
                }
            case .merge(let pairs):
                if let parent = current.take() { ancestors.append(parent) }
                current = Frame(node: nil, pairs: pairs)
                step = try advance(&current!, nil)
                continue
            case .complete:
                built = try finish(current.take()!)
                current = ancestors.popLast()
            }
            guard current != nil else {
                guard case .value(let value) = built else { preconditionFailure("the root is a node") }
                return value
            }
            step = try advance(&current!, built)
        }
    }

    /// Hands `child`, the result `frame` asked for (`nil` on its first turn), to `frame` and returns what it needs
    /// next. Scalar children, the common case, are constructed here without going back to the walk.
    ///
    /// A mapping's entries have its `<<` merge keys applied: merged keys come first, the mapping's own keys override
    /// them, and among merged mappings the first one listed wins.
    private func advance(_ frame: inout Frame, _ child: consuming Built?) throws(YAMLError) -> Step {
        if frame.isSequence {
            if case .value(let value)? = consume child { frame.values.append(value) }
            while frame.values.count < frame.elements.count {
                let element = frame.elements[frame.values.count]
                guard case .scalar(let text) = element.content else { return .visit(element) }
                frame.values.append(try scalar(text, element))
            }
            return .complete
        }
        switch consume child {
        case .entries(let entries)?:
            var result = frame.merged.take() ?? [:]
            for (key, value) in entries where result[key] == nil { result[key] = value }
            frame.merged = result
            frame.sourceIndex += 1
        case .value(let value)?:
            try deliver(value, to: &frame)
        case nil:
            break
        }
        while true {
            if let sources = frame.sources {
                if frame.sourceIndex < sources.count {
                    let source = sources[frame.sourceIndex]
                    guard case .mapping(let sourcePairs) = source.content else {
                        throw error("expected a mapping or a sequence of mappings to merge", source)
                    }
                    return .merge(sourcePairs)
                }
                frame.sources = nil
                frame.index += 1
                continue
            }
            let next: YAMLNode
            if frame.key != nil {
                next = frame.pairs[frame.index].value
            } else {
                guard frame.index < frame.pairs.count else { return .complete }
                let pair = frame.pairs[frame.index]
                if options.mergeKeys, pair.key.tag == .merge, pair.key.scalar != nil {
                    switch pair.value.content {
                    case .mapping: frame.sources = [pair.value]
                    case .sequence(let elements): frame.sources = elements
                    case .scalar: throw error("expected a mapping or a sequence of mappings to merge", pair.value)
                    }
                    frame.sourceIndex = 0
                    continue
                }
                next = pair.key
            }
            guard case .scalar(let text) = next.content else { return .visit(next) }
            try deliver(try scalar(text, next), to: &frame)
        }
    }

    /// Takes the constructed key or value of the mapping pair at `frame.index`.
    private func deliver(_ value: YAMLValue, to frame: inout Frame) throws(YAMLError) {
        if let key = frame.key.take() {
            frame.own[key] = value
            frame.index += 1
        } else if frame.own[value] != nil {
            let pair = frame.pairs[frame.index]
            switch options.duplicateKeys {
            case .error: throw error("found duplicate key '\(pair.key.scalar ?? "\(value)")'", pair.key)
            case .keepFirst: frame.index += 1
            case .keepLast: frame.key = value
            }
        } else {
            frame.key = value
        }
    }

    /// The value of a complete frame, or its entries for a merge source.
    private func finish(_ frame: consuming Frame) throws(YAMLError) -> Built {
        guard let node = frame.node else { return .entries(frame.entries) }
        if frame.isSequence { return .value(try sequence(frame.values, node)) }
        return .value(try mapping(frame.entries, node))
    }

    /// What the walk does next: construct a node, collect the entries of a merge source, or finish the top frame.
    private enum Step {
        case visit(YAMLNode)
        case merge([YAMLNode.Pair])
        case complete
    }

    /// A constructed node's value, or a merge source's entries.
    private enum Built {
        case value(YAMLValue)
        case entries(OrderedDictionary<YAMLValue, YAMLValue>)
    }

    /// A sequence or mapping whose children are still being constructed, with the state a recursive descent would
    /// keep in its locals.
    private struct Frame {
        /// `nil` for a merge source, whose entries are wanted rather than its value.
        let node: YAMLNode?
        let isSequence: Bool
        let elements: [YAMLNode]
        var values: [YAMLValue] = []
        let pairs: [YAMLNode.Pair]
        /// The pair being constructed.
        var index = 0
        var own = OrderedDictionary<YAMLValue, YAMLValue>()
        var merged: OrderedDictionary<YAMLValue, YAMLValue>?
        /// The key of the pair at `index` once constructed, while its value is.
        var key: YAMLValue?
        /// The mappings merged by the `<<` pair at `index`, while they are.
        var sources: [YAMLNode]?
        var sourceIndex = 0

        init(node: YAMLNode, elements: [YAMLNode]) {
            self.node = node
            isSequence = true
            self.elements = elements
            pairs = []
            values.reserveCapacity(elements.count)
        }

        init(node: YAMLNode?, pairs: [YAMLNode.Pair]) {
            self.node = node
            isSequence = false
            elements = []
            self.pairs = pairs
        }

        /// A complete mapping's entries, merged keys first.
        var entries: OrderedDictionary<YAMLValue, YAMLValue> {
            guard var result = merged else { return own }
            for (key, value) in own { result[key] = value }
            return result
        }
    }

    private func error(_ message: String, _ node: YAMLNode) -> YAMLError {
        YAMLError(.constructor, message, at: node.range?.start)
    }

    private func scalar(_ text: String, _ node: YAMLNode) throws(YAMLError) -> YAMLValue {
        let bytes = Array(text.utf8)
        switch node.tag {
        case .str, .merge, .value:
            return .string(text)
        case .null:
            guard ScalarSyntax.isNull(bytes) else { throw error("'\(text)' is not a valid !!null", node) }
            return .null
        case .bool:
            guard let value = ScalarSyntax.yaml11Bool(bytes) else {
                throw error("'\(text)' is not a valid !!bool", node)
            }
            return .bool(value)
        case .int:
            if let value = ScalarSyntax.integer(bytes, yaml11: schema == .yaml11) { return .int(value) }
            // Decimal integers too large for `Int` keep their magnitude as a `Double`, as JSON parsers do.
            if ScalarSyntax.isYAML11IntegerSyntax(bytes) || ScalarSyntax.isCoreIntegerSyntax(bytes),
                !text.contains(where: { $0 == "x" || $0 == "o" || $0 == "b" || $0 == ":" }),
                let value = ScalarSyntax.double(bytes)
            {
                return .double(value)
            }
            throw error("'\(text)' is not a valid !!int", node)
        case .float:
            guard let value = ScalarSyntax.double(bytes) else { throw error("'\(text)' is not a valid !!float", node) }
            return .double(value)
        case .timestamp:
            guard YAMLTimestamp(bytes) != nil else { throw error("'\(text)' is not a valid !!timestamp", node) }
            return .tagged(.timestamp, .string(text))
        case .binary:
            guard Base64.decode(text) != nil else { throw error("'\(text)' is not valid !!binary base64", node) }
            return .tagged(.binary, .string(text))
        case .seq, .map, .set, .omap, .pairs:
            throw error("a scalar cannot be tagged \(node.tag.shorthand)", node)
        default:
            return .tagged(node.tag, .string(text))
        }
    }

    /// The value of the sequence `node`, whose elements are `values`.
    private func sequence(_ values: [YAMLValue], _ node: YAMLNode) throws(YAMLError) -> YAMLValue {
        switch node.tag {
        case .seq: return .sequence(values)
        case .omap, .pairs:
            guard values.allSatisfy({ $0.mappingValue?.count == 1 }) else {
                throw error("\(node.tag.shorthand) must be a sequence of single-pair mappings", node)
            }
            return .tagged(node.tag, .sequence(values))
        case .str, .null, .bool, .int, .float, .timestamp, .binary, .map, .set, .merge, .value:
            throw error("a sequence cannot be tagged \(node.tag.shorthand)", node)
        default: return .tagged(node.tag, .sequence(values))
        }
    }

    /// The value of the mapping `node`, whose entries, merge keys applied, are `entries`.
    private func mapping(
        _ entries: OrderedDictionary<YAMLValue, YAMLValue>, _ node: YAMLNode
    ) throws(YAMLError) -> YAMLValue {
        switch node.tag {
        case .map: return .mapping(entries)
        case .set:
            guard entries.values.allSatisfy(\.isNull) else { throw error("!!set values must all be null", node) }
            return .tagged(.set, .mapping(entries))
        case .str, .null, .bool, .int, .float, .timestamp, .binary, .seq, .omap, .pairs, .merge, .value:
            throw error("a mapping cannot be tagged \(node.tag.shorthand)", node)
        default: return .tagged(node.tag, .mapping(entries))
        }
    }
}
