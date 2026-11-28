/// A node of the YAML representation graph (YAML 1.2 §3.2.1): a scalar, sequence or mapping with its resolved tag,
/// plus the presentation details (style, anchor, source range) that let the emitter write it back faithfully.
///
/// Aliases are resolved while composing: an alias becomes a copy of the node its anchor names (the copy shares
/// storage, so this costs nothing until it is mutated) and keeps that anchor, which is how the emitter knows to write
/// an alias again. A node can therefore never contain itself; recursive aliases are rejected while composing.
///
/// Equality and hashing consider only the ``content`` and the ``tag``: the same data written in a different style,
/// with other anchors or at another place is the same node.
public struct YAMLNode: Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case scalar(String)
        case sequence([YAMLNode])
        case mapping([Pair])
    }

    /// A key/value entry of a mapping node. Mapping nodes keep their entries in document order, duplicates included;
    /// converting to ``YAMLValue`` is where duplicate keys are rejected.
    public struct Pair: Hashable, Sendable {
        public var key: YAMLNode
        public var value: YAMLNode

        public init(_ key: YAMLNode, _ value: YAMLNode) {
            self.key = key
            self.value = value
        }
    }

    public var content: Content
    /// The resolved tag: what the node was explicitly tagged with, or what the schema resolved it to.
    public var tag: YAMLTag
    /// The anchor the node was defined (or aliased) with, without the `&`.
    public var anchor: String?
    /// The presentation style of a scalar node.
    public var scalarStyle: ScalarStyle
    /// The presentation style of a sequence or mapping node.
    public var collectionStyle: CollectionStyle
    /// Where the node was read from; `nil` for nodes built in code.
    public var range: SourceRange?

    public init(
        _ content: Content, tag: YAMLTag, anchor: String? = nil, scalarStyle: ScalarStyle = .plain,
        collectionStyle: CollectionStyle = .block, range: SourceRange? = nil
    ) {
        self.content = content
        self.tag = tag
        self.anchor = anchor
        self.scalarStyle = scalarStyle
        self.collectionStyle = collectionStyle
        self.range = range
    }

    /// A scalar node, tagged `!!str` unless told otherwise.
    public init(_ scalar: String, tag: YAMLTag = .str, style: ScalarStyle = .plain) {
        self.init(.scalar(scalar), tag: tag, scalarStyle: style)
    }

    /// A sequence node, tagged `!!seq` unless told otherwise.
    public init(sequence: [YAMLNode], tag: YAMLTag = .seq, style: CollectionStyle = .block) {
        self.init(.sequence(sequence), tag: tag, collectionStyle: style)
    }

    /// A mapping node, tagged `!!map` unless told otherwise.
    public init(mapping: [Pair], tag: YAMLTag = .map, style: CollectionStyle = .block) {
        self.init(.mapping(mapping), tag: tag, collectionStyle: style)
    }

    // Both walk the nodes with a worklist rather than recursion, so no nesting depth can overflow the stack.

    public static func == (lhs: YAMLNode, rhs: YAMLNode) -> Bool {
        guard lhs.tag == rhs.tag else { return false }
        if case .scalar(let l) = lhs.content, case .scalar(let r) = rhs.content { return l == r }
        var pending = [(lhs, rhs)]
        while let (lhs, rhs) = pending.popLast() {
            guard lhs.tag == rhs.tag else { return false }
            switch (lhs.content, rhs.content) {
            case (.scalar(let l), .scalar(let r)):
                guard l == r else { return false }
            case (.sequence(let l), .sequence(let r)):
                guard l.count == r.count else { return false }
                pending.append(contentsOf: zip(l, r))
            case (.mapping(let l), .mapping(let r)):
                guard l.count == r.count else { return false }
                for (l, r) in zip(l, r) {
                    pending.append((l.value, r.value))
                    pending.append((l.key, r.key))
                }
            default:
                return false
            }
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        var pending = [self]
        while let node = pending.popLast() {
            hasher.combine(node.tag)
            switch node.content {
            case .scalar(let scalar):
                hasher.combine(0)
                hasher.combine(scalar)
            case .sequence(let elements):
                hasher.combine(1)
                hasher.combine(elements.count)
                pending.append(contentsOf: elements)
            case .mapping(let pairs):
                hasher.combine(2)
                hasher.combine(pairs.count)
                for pair in pairs {
                    pending.append(pair.value)
                    pending.append(pair.key)
                }
            }
        }
    }
}

// MARK: - Accessors

extension YAMLNode {
    /// The text of a scalar node.
    public var scalar: String? { if case .scalar(let value) = content { value } else { nil } }
    /// The elements of a sequence node.
    public var sequence: [YAMLNode]? { if case .sequence(let value) = content { value } else { nil } }
    /// The entries of a mapping node.
    public var mapping: [Pair]? { if case .mapping(let value) = content { value } else { nil } }

    /// The value of the first entry of a mapping node whose key is the scalar `key`.
    public subscript(key: String) -> YAMLNode? {
        mapping?.first { $0.key.scalar == key }?.value
    }

    /// The element at `index` of a sequence node, or `nil` when out of range.
    public subscript(index: Int) -> YAMLNode? {
        guard let sequence, sequence.indices.contains(index) else { return nil }
        return sequence[index]
    }
}

/// One document of a YAML stream: its root node and the directives it was read with.
public struct YAMLDocument: Hashable, Sendable {
    public var root: YAMLNode
    /// The version of the `%YAML` directive, if there was one.
    public var version: YAMLVersion?
    /// The `%TAG` directives.
    public var tagDirectives: [TagDirective]
    /// The schema the document's plain scalars were resolved with.
    public var schema: YAMLSchema

    public init(
        root: YAMLNode, version: YAMLVersion? = nil, tagDirectives: [TagDirective] = [], schema: YAMLSchema = .core
    ) {
        self.root = root
        self.version = version
        self.tagDirectives = tagDirectives
        self.schema = schema
    }
}

/// How YAML text is turned into ``YAMLNode``s and ``YAMLValue``s.
public struct YAMLOptions: Hashable, Sendable {
    /// What to do when a mapping has two equal keys (YAML 1.2 §3.2.1.1 says they must be unique).
    public enum DuplicateKeys: Hashable, Sendable {
        /// Throw a ``YAMLError/Kind/constructor`` error (the default, as RFC 9512 §3.2 recommends).
        case error
        /// Keep the first value.
        case keepFirst
        /// Keep the last value, where the first key was.
        case keepLast
    }

    /// The schema for untagged plain scalars, or `nil` to pick it per document: ``YAMLSchema/yaml11`` for documents
    /// declaring `%YAML 1.1`, ``YAMLSchema/core`` otherwise.
    public var schema: YAMLSchema?
    public var limits: YAMLLimits
    /// Whether `<<` keys merge mappings into the enclosing mapping (the YAML 1.1 merge key type, which most YAML 1.2
    /// tools also honour).
    public var mergeKeys: Bool
    public var duplicateKeys: DuplicateKeys

    public init(
        schema: YAMLSchema? = nil, limits: YAMLLimits = .default, mergeKeys: Bool = true,
        duplicateKeys: DuplicateKeys = .error
    ) {
        self.schema = schema
        self.limits = limits
        self.mergeKeys = mergeKeys
        self.duplicateKeys = duplicateKeys
    }

    public static let `default` = YAMLOptions()
}
