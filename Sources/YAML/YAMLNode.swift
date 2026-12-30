extension YAML {
    /// A node of the YAML representation graph (YAML 1.2 §3.2.1): a scalar, sequence or mapping with its resolved tag,
    /// plus the presentation details (style, anchor, source range) that let the emitter write it back faithfully.
    ///
    /// Aliases are resolved while composing: an alias becomes a copy of the node its anchor names (the copy shares
    /// storage, so this costs nothing until it is mutated) and keeps that anchor, which is how the emitter knows to write
    /// an alias again. A node can therefore never contain itself; recursive aliases are rejected while composing.
    ///
    /// Equality and hashing consider only the ``content`` and the ``tag``: the same data written in a different style,
    /// with other anchors or at another place is the same node.
    public struct Node: Hashable, Sendable {
        public enum Content: Hashable, Sendable {
            case scalar(String)
            case sequence([YAML.Node])
            case mapping([Pair])
        }

        /// A key/value entry of a mapping node. Mapping nodes keep their entries in document order, duplicates included;
        /// converting to ``YAML/Value`` is where duplicate keys are rejected.
        public struct Pair: Hashable, Sendable {
            public var key: YAML.Node
            public var value: YAML.Node

            public init(_ key: YAML.Node, _ value: YAML.Node) {
                self.key = key
                self.value = value
            }
        }

        public var content: Content
        /// The resolved tag: what the node was explicitly tagged with, or what the schema resolved it to.
        public var tag: YAML.Tag
        /// The anchor the node was defined (or aliased) with, without the `&`.
        public var anchor: String?
        /// The presentation style of a scalar node.
        public var scalarStyle: YAML.ScalarStyle
        /// The presentation style of a sequence or mapping node.
        public var collectionStyle: YAML.CollectionStyle
        /// Where the node was read from; `nil` for nodes built in code. A node composed from an alias has the range of
        /// the node its anchor names; ``aliasRange`` says where the alias itself is.
        public var range: YAML.SourceRange?
        /// Where the `*name` this node was composed from is written, so an editor or a linter can point at the alias as
        /// well as at what it names; `nil` for every node that is not an alias.
        public var aliasRange: YAML.SourceRange? {
            get { aliasBox?.range }
            set { aliasBox = newValue.map(AliasBox.init) }
        }
        // Few nodes are aliases, so the range is boxed: every other node pays 8 bytes rather than a second range.
        private var aliasBox: AliasBox?

        public init(
            _ content: Content, tag: YAML.Tag, anchor: String? = nil, scalarStyle: YAML.ScalarStyle = .plain,
            collectionStyle: YAML.CollectionStyle = .block, range: YAML.SourceRange? = nil
        ) {
            self.content = content
            self.tag = tag
            self.anchor = anchor
            self.scalarStyle = scalarStyle
            self.collectionStyle = collectionStyle
            self.range = range
        }

        /// A scalar node, tagged `!!str` unless told otherwise.
        ///
        /// `YAML.Node("12")` is the string `"12"`: ``YAML/Decoder`` refuses to read it as a number. To build a plain scalar
        /// typed the way the composer would type it, use ``init(plain:schema:)``.
        public init(_ scalar: String, tag: YAML.Tag = .str, style: YAML.ScalarStyle = .plain) {
            self.init(.scalar(scalar), tag: tag, scalarStyle: style)
        }

        /// A plain scalar tagged as `schema` resolves its text (YAML 1.2 §10.3.2 for the core schema), as the composer tags
        /// an untagged plain scalar it reads: `12` is `!!int`, `true` `!!bool`, `~` `!!null`, `web` `!!str`. Text the
        /// schema rejects (only ``YAML/Schema/json`` rejects any) is `!!str`.
        public init(plain scalar: String, schema: YAML.Schema = .core) {
            self.init(.scalar(scalar), tag: schema.resolve(plain: scalar) ?? .str, scalarStyle: .plain)
        }

        /// A sequence node, tagged `!!seq` unless told otherwise.
        public init(sequence: [YAML.Node], tag: YAML.Tag = .seq, style: YAML.CollectionStyle = .block) {
            self.init(.sequence(sequence), tag: tag, collectionStyle: style)
        }

        /// A mapping node, tagged `!!map` unless told otherwise.
        public init(mapping: [Pair], tag: YAML.Tag = .map, style: YAML.CollectionStyle = .block) {
            self.init(.mapping(mapping), tag: tag, collectionStyle: style)
        }

        // Both walk the nodes with a worklist rather than recursion, so no nesting depth can overflow the stack.

        public static func == (lhs: YAML.Node, rhs: YAML.Node) -> Bool {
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
}

// MARK: - Accessors

extension YAML.Node {
    /// The text of a scalar node.
    public var scalar: String? { if case .scalar(let value) = content { value } else { nil } }
    /// The elements of a sequence node.
    public var sequence: [YAML.Node]? { if case .sequence(let value) = content { value } else { nil } }
    /// The entries of a mapping node.
    public var mapping: [Pair]? { if case .mapping(let value) = content { value } else { nil } }

    /// The value of the first entry of a mapping node whose key is the scalar `key`.
    public subscript(key: String) -> YAML.Node? {
        mapping?.first { $0.key.scalar == key }?.value
    }

    /// The element at `index` of a sequence node, or `nil` when out of range.
    public subscript(index: Int) -> YAML.Node? {
        guard let sequence, sequence.indices.contains(index) else { return nil }
        return sequence[index]
    }
}

extension YAML {
    /// One document of a YAML stream: its root node and the directives it was read with.
    public struct Document: Hashable, Sendable {
        public var root: YAML.Node
        /// The version of the `%YAML` directive, if there was one.
        public var version: YAML.Version?
        /// The `%TAG` directives.
        public var tagDirectives: [YAML.TagDirective]
        /// The schema the document's plain scalars were resolved with.
        public var schema: YAML.Schema

        public init(
            root: YAML.Node, version: YAML.Version? = nil, tagDirectives: [YAML.TagDirective] = [],
            schema: YAML.Schema = .core
        ) {
            self.root = root
            self.version = version
            self.tagDirectives = tagDirectives
            self.schema = schema
        }
    }
}

extension YAML {
    /// How YAML text is turned into ``YAML/Node``s and ``YAML/Value``s.
    public struct Options: Hashable, Sendable {
        /// What to do when a mapping has two equal keys (YAML 1.2 §3.2.1.1 says they must be unique).
        public enum DuplicateKeys: Hashable, Sendable {
            /// Throw a ``YAML/Error/Kind/constructor`` error (the default, as RFC 9512 §3.2 recommends).
            case error
            /// Keep the first value.
            case keepFirst
            /// Keep the last value, where the first key was.
            case keepLast
        }

        /// The schema for untagged plain scalars, or `nil` to pick it per document: ``YAML/Schema/yaml11`` for documents
        /// declaring `%YAML 1.1`, ``YAML/Schema/core`` otherwise.
        public var schema: YAML.Schema?
        public var limits: YAML.Limits
        /// Whether `<<` keys merge mappings into the enclosing mapping (the YAML 1.1 merge key type, which most YAML 1.2
        /// tools also honour).
        public var mergeKeys: Bool
        /// What ``YAML/Value`` and ``YAML/Decoder`` do with a mapping key equal to an earlier one.
        public var duplicateKeys: DuplicateKeys
        /// Whether composing the node tree already rejects a mapping key equal to an earlier one, as Yams' `compose`
        /// did: ``YAML/Document/parse(_:options:)`` then throws a ``YAML/Error/Kind/composer`` error at the second key,
        /// whatever ``duplicateKeys`` says.
        ///
        /// Off by default, so a ``YAML/Node`` tree shows a document as written, duplicates included (YAML 1.2 §3.2.1.1
        /// makes them an error, but leaves finding them to the application). Keys are compared as nodes, by tag and
        /// content: `1` and `"1"` differ, and `1` and `0x1`, equal only once resolved, are left to ``YAML/Value``.
        /// ``YAML/Value`` and ``YAML/Decoder`` compose with the same check when it is on.
        public var checkDuplicateKeysWhileComposing: Bool
        /// Whether a line inside a flow collection may be indented no more than the block collection around it, as
        /// libyaml (so Yams and PyYAML) accepts:
        ///
        /// ```yaml
        /// matrix: [
        ///   [1, 2],
        /// ]
        /// ```
        ///
        /// YAML 1.2 requires flow lines to be indented past their parent (§7.1, `s-flow-line-prefix`; yaml-test-suite
        /// 9C9N), so the closing `]` above is an error by default. Turn this on to read files written for libyaml. The
        /// brackets still decide where the collection ends, so nothing is read differently.
        public var lenientFlowIndentation: Bool

        /// Whether ``YAML/Decoder`` also reads an integer type from a float whose value is a whole number (`10.0`, `1e3`),
        /// as `JSONDecoder` does. Off by default: a float stays a float, so a type that tries `Int` before `Double`
        /// keeps `10.0` a `Double`, as with Yams. Turn it on for `Int` fields that files write as `3.0`.
        public var lenientIntegers: Bool

        public init(
            schema: YAML.Schema? = nil, limits: YAML.Limits = .default, mergeKeys: Bool = true,
            duplicateKeys: DuplicateKeys = .error, checkDuplicateKeysWhileComposing: Bool = false,
            lenientFlowIndentation: Bool = false, lenientIntegers: Bool = false
        ) {
            self.schema = schema
            self.limits = limits
            self.mergeKeys = mergeKeys
            self.duplicateKeys = duplicateKeys
            self.checkDuplicateKeysWhileComposing = checkDuplicateKeysWhileComposing
            self.lenientFlowIndentation = lenientFlowIndentation
            self.lenientIntegers = lenientIntegers
        }

        public static let `default` = YAML.Options()
    }
}

/// The storage of ``YAML/Node/aliasRange``: immutable, so nodes that share it stay values.
private final class AliasBox: Sendable {
    let range: YAML.SourceRange

    init(_ range: YAML.SourceRange) { self.range = range }
}
