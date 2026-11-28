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
    public static func == (lhs: YAMLValue, rhs: YAMLValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let l), .bool(let r)): l == r
        case (.int(let l), .int(let r)): l == r
        case (.double(let l), .double(let r)): l == r || (l.isNaN && r.isNaN)
        case (.string(let l), .string(let r)): l == r
        case (.sequence(let l), .sequence(let r)): l == r
        case (.mapping(let l), .mapping(let r)): l == r
        case (.tagged(let lt, let l), .tagged(let rt, let r)): lt == rt && l == r
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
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
        case .sequence(let value):
            hasher.combine(5)
            hasher.combine(value)
        case .mapping(let value):
            hasher.combine(6)
            hasher.combine(value)
        case .tagged(let tag, let value):
            hasher.combine(7)
            hasher.combine(tag)
            hasher.combine(value)
        }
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
        var composer = Composer(YAMLParser(yaml, limits: options.limits), options: options)
        self = try Self.single(&composer)
    }

    /// Parses the only document of `bytes` (UTF-8, UTF-16 or UTF-32). A stream without documents is `.null`.
    public init(parsing bytes: [UInt8], options: YAMLOptions = .default) throws(YAMLError) {
        var composer = Composer(YAMLParser(bytes: bytes, limits: options.limits), options: options)
        self = try Self.single(&composer)
    }

    /// Parses every document of `yaml`.
    public static func parseAll(_ yaml: String, options: YAMLOptions = .default) throws(YAMLError) -> [YAMLValue] {
        var composer = Composer(YAMLParser(yaml, limits: options.limits), options: options)
        return try all(&composer)
    }

    /// Parses every document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public static func parseAll(bytes: [UInt8], options: YAMLOptions = .default) throws(YAMLError) -> [YAMLValue] {
        var composer = Composer(YAMLParser(bytes: bytes, limits: options.limits), options: options)
        return try all(&composer)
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
    func value(_ root: YAMLNode) throws(YAMLError) -> YAMLValue {
        var stack: [Frame] = []
        var step = Step.visit(root)
        while true {
            switch step {
            case .visit(let node):
                if case .scalar(let text) = node.content {
                    step = .done(.value(try scalar(text, node)))
                } else {
                    stack.append(Frame(node))
                    step = try resume(&stack, nil)
                }
            case .merge(let pairs):
                stack.append(.mapping(MappingFrame(node: nil, pairs: pairs)))
                step = try resume(&stack, nil)
            case .done(let result):
                guard !stack.isEmpty else {
                    guard case .value(let value) = result else { preconditionFailure("the root is a node") }
                    return value
                }
                step = try resume(&stack, result)
            }
        }
    }

    /// Hands `child` (the result the top frame asked for, `nil` on its first turn) to the top frame and returns
    /// what it needs next; pops the frame once it is complete.
    private func resume(_ stack: inout [Frame], _ child: Built?) throws(YAMLError) -> Step {
        var frame = stack.removeLast()
        let step: Step
        switch frame {
        case .sequence(var sequence):
            frame = .sequence(SequenceFrame(node: sequence.node, elements: []))
            if case .value(let value)? = child { sequence.values.append(value) }
            if sequence.values.count < sequence.elements.count {
                step = .visit(sequence.elements[sequence.values.count])
                frame = .sequence(sequence)
            } else {
                return .done(.value(try self.sequence(sequence.values, sequence.node)))
            }
        case .mapping(var mapping):
            frame = .mapping(MappingFrame(node: nil, pairs: []))
            switch try advance(&mapping, child) {
            case .done(.entries(let entries)):
                guard let node = mapping.node else { return .done(.entries(entries)) }
                return .done(.value(try self.mapping(entries, node)))
            case let next:
                step = next
                frame = .mapping(mapping)
            }
        }
        stack.append(frame)
        return step
    }

    /// Moves a mapping on by one key, value or merge source; `.done(.entries)` once every pair is in.
    ///
    /// The entries have the mapping's `<<` merge keys applied: merged keys come first, the mapping's own keys
    /// override them, and among merged mappings the first one listed wins.
    private func advance(_ mapping: inout MappingFrame, _ child: Built?) throws(YAMLError) -> Step {
        switch child {
        case .entries(let entries)?:
            var result = mapping.merged ?? [:]
            for (key, value) in entries where result[key] == nil { result[key] = value }
            mapping.merged = result
            mapping.sourceIndex += 1
        case .value(let value)?:
            if let key = mapping.key {
                mapping.own[key] = value
                mapping.key = nil
                mapping.index += 1
            } else if mapping.own[value] != nil {
                let pair = mapping.pairs[mapping.index]
                switch options.duplicateKeys {
                case .error: throw error("found duplicate key '\(pair.key.scalar ?? "\(value)")'", pair.key)
                case .keepFirst: mapping.index += 1
                case .keepLast: mapping.key = value
                }
            } else {
                mapping.key = value
            }
        case nil:
            break
        }
        while true {
            if let sources = mapping.sources {
                if mapping.sourceIndex < sources.count {
                    let source = sources[mapping.sourceIndex]
                    guard case .mapping(let sourcePairs) = source.content else {
                        throw error("expected a mapping or a sequence of mappings to merge", source)
                    }
                    return .merge(sourcePairs)
                }
                mapping.sources = nil
                mapping.index += 1
                continue
            }
            if mapping.key != nil { return .visit(mapping.pairs[mapping.index].value) }
            guard mapping.index < mapping.pairs.count else {
                guard var result = mapping.merged else { return .done(.entries(mapping.own)) }
                for (key, value) in mapping.own { result[key] = value }
                return .done(.entries(result))
            }
            let pair = mapping.pairs[mapping.index]
            guard options.mergeKeys, pair.key.tag == .merge, pair.key.scalar != nil else { return .visit(pair.key) }
            switch pair.value.content {
            case .mapping: mapping.sources = [pair.value]
            case .sequence(let elements): mapping.sources = elements
            case .scalar: throw error("expected a mapping or a sequence of mappings to merge", pair.value)
            }
            mapping.sourceIndex = 0
        }
    }

    /// What the walk does next: construct a node, collect the entries of a merge source, or hand a result up.
    private enum Step {
        case visit(YAMLNode)
        case merge([YAMLNode.Pair])
        case done(Built)
    }

    /// A constructed node's value, or a merge source's entries.
    private enum Built {
        case value(YAMLValue)
        case entries(OrderedDictionary<YAMLValue, YAMLValue>)
    }

    /// A collection whose children are still being constructed.
    private enum Frame {
        case sequence(SequenceFrame)
        case mapping(MappingFrame)

        init(_ node: YAMLNode) {
            switch node.content {
            case .sequence(let elements): self = .sequence(SequenceFrame(node: node, elements: elements))
            case .mapping(let pairs): self = .mapping(MappingFrame(node: node, pairs: pairs))
            case .scalar: preconditionFailure("a scalar has no frame")
            }
        }
    }

    private struct SequenceFrame {
        let node: YAMLNode
        let elements: [YAMLNode]
        var values: [YAMLValue] = []

        init(node: YAMLNode, elements: [YAMLNode]) {
            self.node = node
            self.elements = elements
            values.reserveCapacity(elements.count)
        }
    }

    /// A mapping's construction state, as `entries(_:)` of a recursive descent would keep it in its locals.
    private struct MappingFrame {
        /// `nil` for a merge source, whose entries are wanted rather than its value.
        let node: YAMLNode?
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
