extension YAML {
    /// Decodes `Decodable` types from YAML.
    ///
    /// ```swift
    /// struct Package: Decodable { var name: String; var version: String; var platforms: [String] }
    /// let package = try YAML/Decoder().decode(Package.self, from: """
    ///     name: swift-yaml
    ///     version: 1.0
    ///     platforms: [macOS, Linux]
    ///     """)
    /// ```
    ///
    /// Decoding is driven by the requested type and reads the scalar's text: a `String` property accepts any scalar
    /// (`version: 1.0` decodes as `"1.0"`), an `Int` accepts any integer form of the document's schema, and only a plain
    /// `null`/`~`/empty scalar decodes as `nil`. `<<` merge keys are applied. Errors are `DecodingError`s whose debug
    /// description says where in the source the problem is, and whose context's `underlyingError` is a ``YAML/Error`` of
    /// kind ``YAML/Error/Kind/constructor`` with the ``YAML/Error/location`` of the node at fault; malformed YAML throws
    /// ``YAML/Error``.
    ///
    /// ``YAML/Value``, ``YAML/Node`` and ``YAML/Timestamp`` properties decode directly; `[UInt8]` also decodes from
    /// `!!binary`.
    public struct Decoder: Sendable {
        public var options: YAML.Options
        public var userInfo: [CodingUserInfoKey: any Sendable]

        public init(options: YAML.Options = .default, userInfo: [CodingUserInfoKey: any Sendable] = [:]) {
            self.options = options
            self.userInfo = userInfo
        }

        /// Decodes the only document of `yaml`; an empty stream decodes as a `null` scalar.
        public func decode<T: Decodable>(_ type: T.Type = T.self, from yaml: String) throws -> T {
            if let tape = tape(for: type, YAML.Parser(yaml, options: options)) {
                return try decode(type, from: tape)
            }
            let document = try YAML.Document.parse(yaml, options: options)
            return try decode(type, from: document)
        }

        /// Decodes the only document of `bytes` (UTF-8, UTF-16 or UTF-32).
        func decode<T: Decodable>(_ type: T.Type = T.self, from bytes: [UInt8]) throws -> T {
            if let tape = tape(for: type, YAML.Parser(bytes: bytes, options: options)) {
                return try decode(type, from: tape)
            }
            let document = try YAML.Document.parse(bytes: bytes, options: options)
            return try decode(type, from: document)
        }

        /// Decodes the only document of `bytes` in UTF-8, UTF-16 or UTF-32 (`array.span`, `data.span`).
        public func decode<T: Decodable>(_ type: T.Type = T.self, from bytes: Span<UInt8>) throws -> T {
            try decode(type, from: Input.copy(bytes))
        }

        /// Decodes a node, reading its untagged plain scalars with ``YAML/Options/schema`` (or the core schema).
        public func decode<T: Decodable>(_ type: T.Type = T.self, from node: YAML.Node) throws -> T {
            try decode(type, from: YAML.Document(root: node, schema: options.schema ?? .core))
        }

        /// The tape of the document `parser` reads, unless `type` needs the composed node anyway, the options check keys
        /// while composing, or the document has to be composed (see ``DecodingTape``).
        private func tape<T>(for type: T.Type, _ parser: consuming YAML.Parser) -> DecodingTape? {
            guard T.self != YAML.Node.self, T.self != YAML.Value.self, !options.checkDuplicateKeysWhileComposing else {
                return nil
            }
            return DecodingTape(parser, options: options)
        }

        private func decode<T: Decodable>(_ type: T.Type, from tape: DecodingTape) throws -> T {
            let context = DecodingContext(options: options, schema: tape.schema, userInfo: userInfo)
            return try TapeDecoder(
                tape: tape, index: 0, path: LazyCodingPath(parent: [], last: .none), context: context
            )
            .decodeValue(type)
        }

        private func decode<T: Decodable>(_ type: T.Type, from document: YAML.Document?) throws -> T {
            let root = document?.root ?? YAML.Node("", tag: .null)
            let context = DecodingContext(
                options: options, schema: document?.schema ?? options.schema ?? .core, userInfo: userInfo)
            return try NodeDecoder(node: root, path: LazyCodingPath(parent: [], last: .none), context: context)
                .decodeValue(type)
        }
    }
}

/// What every decoder of one decoding shares.
final class DecodingContext {
    let options: YAML.Options
    let schema: YAML.Schema
    let userInfo: [CodingUserInfoKey: Any]

    init(options: YAML.Options, schema: YAML.Schema, userInfo: [CodingUserInfoKey: any Sendable]) {
        self.options = options
        self.schema = schema
        self.userInfo = userInfo
    }
}

/// The coding path of one decoder or encoder: its container's path, which the container builds once and its children
/// share, and its own key or index. The whole path is built only when something reads it, usually an error, so a
/// field decoded or encoded without error allocates nothing for its path.
struct LazyCodingPath {
    enum Last {
        case none
        case key(any CodingKey)
        case index(Int)
    }

    let parent: [any CodingKey]
    let last: Last

    var resolved: [any CodingKey] {
        switch last {
        case .none: parent
        case .key(let key): parent + [key]
        case .index(let index): parent + [AnyCodingKey(index)]
        }
    }
}

struct NodeDecoder: Decoder {
    let node: YAML.Node
    let path: LazyCodingPath
    let context: DecodingContext
    var codingPath: [any CodingKey] { path.resolved }
    var userInfo: [CodingUserInfoKey: Any] { context.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .mapping(let pairs) = node.content else {
            throw mismatch([String: Any].self, "expected a mapping")
        }
        return KeyedDecodingContainer(
            try KeyedNodeContainer<Key>(pairs: pairs, decoder: self, codingPath: codingPath))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .sequence(let elements) = node.content else {
            throw mismatch([Any].self, "expected a sequence")
        }
        return UnkeyedNodeContainer(elements: elements, decoder: self, codingPath: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { self }

    func mismatch(_ type: Any.Type, _ message: String) -> DecodingError {
        .typeMismatch(type, context(message))
    }

    func corrupted(_ message: String, underlyingError: YAML.Error? = nil) -> DecodingError {
        .dataCorrupted(context(message, underlyingError: underlyingError))
    }

    /// The context of an error about this decoder's node: its path, a message that names what was found and where,
    /// and the same as a ``YAML/Error`` with the node's location, unless `underlyingError` is a more precise one.
    func context(_ message: String, underlyingError: YAML.Error? = nil) -> DecodingError.Context {
        var text = message
        switch node.content {
        case .scalar(let scalar): text += ", found '\(scalar)'"
        case .sequence: text += ", found a sequence"
        case .mapping: text += ", found a mapping"
        }
        let error = underlyingError ?? YAML.Error(.constructor, text, at: node.range?.start)
        if let range = node.range { text += " at \(range.start)" }
        return DecodingError.Context(codingPath: codingPath, debugDescription: text, underlyingError: error)
    }

    /// The decoder of an entry or element of this decoder's container, whose path is `containerPath`.
    func child(_ node: YAML.Node, in containerPath: [any CodingKey], at last: LazyCodingPath.Last) -> NodeDecoder {
        NodeDecoder(node: node, path: LazyCodingPath(parent: containerPath, last: last), context: context)
    }

    func decodeValue<T: Decodable>(_ type: T.Type) throws -> T {
        switch type {
        case is YAML.Node.Type: return node as! T
        case is YAML.Value.Type:
            do {
                return try YAML.Value(node, options: context.options) as! T
            } catch {
                throw corrupted(error.message, underlyingError: error)
            }
        case is YAML.Timestamp.Type:
            guard let text = node.scalar, let timestamp = YAML.Timestamp(text) else {
                throw mismatch(type, "expected a timestamp")
            }
            return timestamp as! T
        case is [UInt8].Type where node.tag == .binary:
            guard let text = node.scalar, let bytes = Base64.decode(text) else { throw corrupted("invalid !!binary") }
            return bytes as! T
        default:
            // `type`, not `T`: a subclass passed as its superclass's metatype decodes as the subclass.
            return try type.init(from: self)
        }
    }

    var scalarText: String? { node.scalar }
}

// MARK: - Single value

extension NodeDecoder: SingleValueDecodingContainer {
    func decodeNil() -> Bool {
        guard case .scalar(let text) = node.content else { return false }
        return node.tag == .null && (node.scalarStyle == .plain || text.isEmpty)
    }

    private func text(_ type: Any.Type) throws -> String {
        guard let text = node.scalar else { throw mismatch(type, "expected a scalar") }
        return text
    }

    /// The text of a scalar to read as a boolean or a number: a scalar that is a string on purpose (quoted, or
    /// tagged `!!str` while it would resolve to something else) is not one.
    private func typedText(_ type: Any.Type, _ expected: String) throws -> [UInt8] {
        let text = try text(type)
        if node.tag == .str && (node.scalarStyle != .plain || context.schema.resolve(plain: text) != .str) {
            throw mismatch(type, "expected \(expected), not a string")
        }
        return Array(text.utf8)
    }

    func decode(_ type: Bool.Type) throws -> Bool {
        let bytes = try typedText(type, "a boolean")
        let value =
            node.tag == .bool || context.schema == .yaml11
            ? ScalarSyntax.yaml11Bool(bytes) : ScalarSyntax.coreBool(bytes)
        guard let value else { throw mismatch(type, "expected a boolean") }
        return value
    }

    func decode(_ type: String.Type) throws -> String {
        try text(type)
    }

    func decode(_ type: Double.Type) throws -> Double {
        let bytes = try typedText(type, "a number")
        if let value = ScalarSyntax.integer(bytes, yaml11: context.schema == .yaml11) { return Double(value) }
        guard let value = ScalarSyntax.double(bytes) else { throw mismatch(type, "expected a number") }
        return value
    }

    func decode(_ type: Float.Type) throws -> Float { Float(try decode(Double.self)) }

    func decode(_ type: Int.Type) throws -> Int { try integer(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try integer(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try integer(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try integer(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try integer(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try integer(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try integer(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try integer(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try integer(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try integer(type) }

    private func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let bytes = try typedText(type, "an integer")
        let text = String(decoding: bytes, as: Unicode.UTF8.self)
        if let value = ScalarSyntax.integer(bytes, yaml11: context.schema == .yaml11) {
            guard let exact = T(exactly: value) else { throw corrupted("\(value) does not fit in \(T.self)") }
            return exact
        }
        // Unsigned values above Int.max.
        if let value = T(text.filter { $0 != "_" && $0 != "+" }) { return value }
        // `1.0` and `1e3` are floats (`!!float`), not integers, even when integral: refusing them lets a type that
        // tries `Int` before `Double` keep the fraction, as Yams does. `lenientIntegers` reads them as `JSONDecoder` does.
        if context.options.lenientIntegers, let double = ScalarSyntax.double(bytes), let exact = T(exactly: double) {
            return exact
        }
        throw mismatch(type, "expected an integer")
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decodeValue(type) }
}

// MARK: - Keyed

struct KeyedNodeContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let decoder: NodeDecoder
    let codingPath: [any CodingKey]
    /// The entries by key text, merge keys applied, in document order.
    let entries: OrderedDictionary<String, YAML.Node>

    var allKeys: [Key] { entries.keys.compactMap { Key(stringValue: $0) } }

    init(pairs: [YAML.Node.Pair], decoder: NodeDecoder, codingPath: [any CodingKey]) throws {
        self.decoder = decoder
        self.codingPath = codingPath
        entries = try Self.flatten(pairs, decoder: decoder, codingPath: codingPath)
    }

    private static func flatten(
        _ pairs: [YAML.Node.Pair], decoder: NodeDecoder, codingPath: [any CodingKey]
    ) throws
        -> OrderedDictionary<String, YAML.Node>
    {
        var own = OrderedDictionary<String, YAML.Node>()
        var merged = OrderedDictionary<String, YAML.Node>()
        for pair in pairs {
            if decoder.context.options.mergeKeys, pair.key.tag == .merge, pair.key.scalar != nil {
                let sources: [YAML.Node]
                switch pair.value.content {
                case .mapping: sources = [pair.value]
                case .sequence(let elements): sources = elements
                case .scalar:
                    throw decoder.child(pair.value, in: codingPath, at: .key(AnyCodingKey("<<")))
                        .corrupted("expected a mapping or a sequence of mappings to merge")
                }
                for source in sources {
                    guard case .mapping(let sourcePairs) = source.content else {
                        throw decoder.child(source, in: codingPath, at: .key(AnyCodingKey("<<")))
                            .corrupted("expected a mapping to merge")
                    }
                    for (key, value) in try flatten(sourcePairs, decoder: decoder, codingPath: codingPath)
                    where merged[key] == nil {
                        merged[key] = value
                    }
                }
                continue
            }
            guard let key = pair.key.scalar else { continue }
            if own[key] != nil {
                switch decoder.context.options.duplicateKeys {
                case .error:
                    throw decoder.child(pair.key, in: codingPath, at: .key(AnyCodingKey(key)))
                        .corrupted("duplicate key '\(key)'")
                case .keepFirst: continue
                case .keepLast: break
                }
            }
            own[key] = pair.value
        }
        guard !merged.isEmpty else { return own }
        for (key, value) in own { merged[key] = value }
        return merged
    }

    func contains(_ key: Key) -> Bool { entries[key.stringValue] != nil }

    private func node(_ key: Key) throws -> YAML.Node {
        guard let node = entries[key.stringValue] else {
            let message = "no value for key '\(key.stringValue)'"
            let location = decoder.node.range?.start
            throw DecodingError.keyNotFound(
                key,
                DecodingError.Context(
                    codingPath: codingPath,
                    debugDescription: message + (location.map { " in the mapping at \($0)" } ?? ""),
                    underlyingError: YAML.Error(.constructor, message + " in the mapping", at: location)))
        }
        return node
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        child(try node(key), key).decodeNil()
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try child(try node(key), key).decodeValue(type)
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try child(try node(key), key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try child(try node(key), key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        child(entries["super"] ?? YAML.Node("", tag: .null), AnyCodingKey.superKey)
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        child(entries[key.stringValue] ?? YAML.Node("", tag: .null), key)
    }

    private func child(_ node: YAML.Node, _ key: any CodingKey) -> NodeDecoder {
        decoder.child(node, in: codingPath, at: .key(key))
    }
}

// MARK: - Unkeyed

struct UnkeyedNodeContainer: UnkeyedDecodingContainer {
    let elements: [YAML.Node]
    let decoder: NodeDecoder
    let codingPath: [any CodingKey]
    private(set) var currentIndex = 0

    init(elements: [YAML.Node], decoder: NodeDecoder, codingPath: [any CodingKey]) {
        self.elements = elements
        self.decoder = decoder
        self.codingPath = codingPath
    }

    var count: Int? { elements.count }
    var isAtEnd: Bool { currentIndex >= elements.count }

    private mutating func next(_ type: Any.Type) throws -> NodeDecoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                type,
                DecodingError.Context(
                    codingPath: codingPath + [AnyCodingKey(currentIndex)],
                    debugDescription: "the sequence has only \(elements.count) elements",
                    underlyingError: YAML.Error(
                        .constructor, "the sequence has only \(elements.count) elements",
                        at: decoder.node.range?.start)))
        }
        defer { currentIndex += 1 }
        return decoder.child(elements[currentIndex], in: codingPath, at: .index(currentIndex))
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd else { return false }
        if decoder.child(elements[currentIndex], in: codingPath, at: .index(currentIndex)).decodeNil() {
            currentIndex += 1
            return true
        }
        return false
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try next(type).decodeValue(type)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type
    ) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try next(type).container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try next([Any].self).unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder {
        try next(Any.self)
    }
}

// MARK: - Shared with the YAMLSerialization module

/// The `YAMLSerialization` module's scalar rules, matching those of ``YAML/Decoder``.
package enum ScalarReading {
    /// Whether `node` reads as `nil`: a plain `null`, `~` or empty scalar, or an empty one tagged `!!null`.
    package static func isNull(_ node: YAML.Node) -> Bool {
        guard case .scalar(let text) = node.content else { return false }
        return node.tag == .null && (node.scalarStyle == .plain || text.isEmpty)
    }

    /// The UTF-8 of `text`, the text of the scalar `node`, to read as a boolean or a number; `nil` for a scalar that
    /// is a string on purpose (quoted, or tagged `!!str` while it would resolve to something else).
    package static func typedBytes(_ node: YAML.Node, text: String, schema: YAML.Schema) -> [UInt8]? {
        if node.tag == .str && (node.scalarStyle != .plain || schema.resolve(plain: text) != .str) { return nil }
        return Array(text.utf8)
    }

    /// The boolean `bytes` spell: the core schema's forms, plus YAML 1.1's `yes`/`no`/`on`/`off` under the YAML 1.1
    /// schema or an explicit `!!bool` tag.
    package static func bool(_ bytes: [UInt8], tag: YAML.Tag, schema: YAML.Schema) -> Bool? {
        tag == .bool || schema == .yaml11 ? ScalarSyntax.yaml11Bool(bytes) : ScalarSyntax.coreBool(bytes)
    }

    /// The number `bytes` spell, integer forms of the schema included.
    package static func double(_ bytes: [UInt8], schema: YAML.Schema) -> Double? {
        if let value = ScalarSyntax.integer(bytes, yaml11: schema == .yaml11) { return Double(value) }
        return ScalarSyntax.double(bytes)
    }

    /// An integer that does not fit in the requested type.
    package struct Overflow: Error {
        package let value: Int
    }

    /// The integer `bytes` spell as a `T`, optionally accepting integral floats.
    package static func integer<T: FixedWidthInteger>(
        _ bytes: [UInt8], as type: T.Type, schema: YAML.Schema, lenient: Bool = false
    ) -> Result<T, Overflow>? {
        if let value = ScalarSyntax.integer(bytes, yaml11: schema == .yaml11) {
            guard let exact = T(exactly: value) else { return .failure(Overflow(value: value)) }
            return .success(exact)
        }
        let text = String(decoding: bytes, as: Unicode.UTF8.self)
        if let value = T(text.filter { $0 != "_" && $0 != "+" }) { return .success(value) }
        if lenient, let double = ScalarSyntax.double(bytes), let exact = T(exactly: double) { return .success(exact) }
        return nil
    }
}

extension YAML.Node {
    /// A node that cannot be flattened into its mapping: the node, the key it is under and what is wrong with it.
    package struct FlatteningFailure: Error {
        package let node: YAML.Node
        package let key: String
        package let message: String
    }

    /// The flattened pairs in their resulting order.
    package static func flattened(
        _ pairs: [Pair], options: YAML.Options
    ) throws(FlatteningFailure) -> [Pair] {
        try flattened(pairs, options: options) { $0 }.values
    }

    /// The entries of a mapping by key text, in document order: `<<` merge keys applied when
    /// ``YAML/Options/mergeKeys`` is on, repeated keys handled as ``YAML/Options/duplicateKeys`` says, pairs with a
    /// non-scalar key left out. `entry` makes an entry of a pair.
    private static func flattened<Entry>(
        _ pairs: [Pair], options: YAML.Options, entry: (Pair) -> Entry
    ) throws(FlatteningFailure) -> OrderedDictionary<String, Entry> {
        var own = OrderedDictionary<String, Entry>()
        var merged = OrderedDictionary<String, Entry>()
        for pair in pairs {
            if options.mergeKeys, pair.key.tag == .merge, pair.key.scalar != nil {
                let sources: [YAML.Node]
                switch pair.value.content {
                case .mapping: sources = [pair.value]
                case .sequence(let elements): sources = elements
                case .scalar:
                    throw FlatteningFailure(
                        node: pair.value, key: "<<", message: "expected a mapping or a sequence of mappings to merge")
                }
                for source in sources {
                    guard case .mapping(let sourcePairs) = source.content else {
                        throw FlatteningFailure(node: source, key: "<<", message: "expected a mapping to merge")
                    }
                    for (key, value) in try flattened(sourcePairs, options: options, entry: entry)
                    where merged[key] == nil {
                        merged[key] = value
                    }
                }
                continue
            }
            guard let key = pair.key.scalar else { continue }
            if own[key] != nil {
                switch options.duplicateKeys {
                case .error: throw FlatteningFailure(node: pair.key, key: key, message: "duplicate key '\(key)'")
                case .keepFirst: continue
                case .keepLast: break
                }
            }
            own[key] = entry(pair)
        }
        guard !merged.isEmpty else { return own }
        for (key, value) in own { merged[key] = value }
        return merged
    }
}

// MARK: - Encoding

extension YAML {
    /// Encodes `Encodable` types as YAML.
    ///
    /// ```swift
    /// let yaml = try YAML/Encoder().encode(package)
    /// ```
    ///
    /// Properties are written in the order `encode(to:)` encodes them (declaration order for synthesized
    /// conformances). Strings that would read back as another type are quoted. ``YAML/Value``, ``YAML/Node`` and
    /// ``YAML/Timestamp`` properties encode as themselves. A `nil` optional property is left out unless
    /// ``nilEncoding`` is ``NilEncoding/null``.
    public struct Encoder: Sendable {
        /// What an optional property that is `nil` becomes.
        public enum NilEncoding: Hashable, Sendable {
            /// The key is left out, as synthesized conformances do through `encodeIfPresent`.
            case omit
            /// The key is written with a `null` value.
            case null
        }

        public var options: YAML.Emitter.Options
        public var userInfo: [CodingUserInfoKey: any Sendable]
        /// What an optional property that is `nil` becomes: left out (the default) or written as `null`.
        public var nilEncoding: NilEncoding

        public init(
            options: YAML.Emitter.Options = .default, nilEncoding: NilEncoding = .omit,
            userInfo: [CodingUserInfoKey: any Sendable] = [:]
        ) {
            self.options = options
            self.nilEncoding = nilEncoding
            self.userInfo = userInfo
        }

        /// The YAML text of `value`.
        public func encode<T: Encodable>(_ value: T) throws -> String {
            try YAML.Emitter(options: options).emit(encodeNode(value))
        }

        /// The node `value` encodes to.
        public func encodeNode<T: Encodable>(_ value: T) throws -> YAML.Node {
            let arena = EncodingArena(userInfo: userInfo, options: options)
            arena.writesNil = nilEncoding == .null
            let encoder = NodeEncoder(
                arena: arena, slot: EncodingArena.root, path: LazyCodingPath(parent: [], last: .none))
            try encoder.encodeValue(value)
            guard let node = arena.node(at: EncodingArena.root) else {
                throw EncodingError.invalidValue(
                    value, EncodingError.Context(codingPath: [], debugDescription: "\(T.self) did not encode any value")
                )
            }
            return node
        }
    }
}

/// The tree one ``YAML/Encoder/encodeNode(_:)`` call builds, shared by all its encoders and containers. Codable's
/// containers outlive the calls that create them and write into their parent afterwards, so each refers to its node's
/// slot by index: one object for the whole tree instead of one per value. An entry or element that encodes as a single
/// node is stored in place; only a nested container takes a slot.
final class EncodingArena {
    enum Member {
        case node(YAML.Node)
        case slot(Int)
    }

    enum Slot {
        case empty
        case node(YAML.Node)
        case sequence([Member])
        case mapping(OrderedDictionary<String, Member>)
    }

    static let root = 0
    static let initialCapacity = 8
    let userInfo: [CodingUserInfoKey: Any]
    let options: YAML.Emitter.Options
    /// Whether `encodeIfPresent` writes a `nil` as a null rather than leaving the key out.
    var writesNil = false
    private var slots: [Slot] = [.empty]

    init(userInfo: [CodingUserInfoKey: Any], options: YAML.Emitter.Options) {
        self.userInfo = userInfo
        self.options = options
    }

    func makeSlot() -> Int {
        slots.append(.empty)
        return slots.count - 1
    }

    func set(_ node: YAML.Node, at slot: Int) { slots[slot] = .node(node) }

    /// Makes `slot` a mapping unless it is one: a type may ask for its keyed container more than once.
    func makeMapping(at slot: Int) {
        if case .mapping = slots[slot] { return }
        // Most mappings have a few entries: room for them up front spares growing the storage one entry at a time.
        var entries = OrderedDictionary<String, Member>()
        entries.reserveCapacity(Self.initialCapacity)
        slots[slot] = .mapping(entries)
    }

    /// Makes `slot` a sequence unless it is one.
    func makeSequence(at slot: Int) {
        if case .sequence = slots[slot] { return }
        var elements: [Member] = []
        elements.reserveCapacity(Self.initialCapacity)
        slots[slot] = .sequence(elements)
    }

    /// Sets the entry `key` of the mapping in `slot`; a key encoded again keeps its first place.
    func setEntry(_ member: Member, forKey key: String, in slot: Int) {
        guard case .mapping(var entries) = slots[slot] else { return }
        slots[slot] = .empty  // Leaves `entries` uniquely referenced, so it grows in place.
        entries[key] = member
        slots[slot] = .mapping(entries)
    }

    /// The slot of the entry `key` of the mapping in `slot`, for an encoder or a container to write into: the entry's
    /// own when it has one, so that a key encoded again writes into the same node, else a new one, holding the entry's
    /// node if it has one. A slot that is not a mapping gets a slot no one reads, as writes to it are lost.
    func slot(forKey key: String, in slot: Int) -> (slot: Int, isNew: Bool) {
        guard case .mapping(let entries) = slots[slot] else { return (makeSlot(), true) }
        let existing = entries[key]
        if case .slot(let reused)? = existing { return (reused, false) }
        let new = makeSlot()
        if case .node(let node)? = existing { slots[new] = .node(node) }
        setEntry(.slot(new), forKey: key, in: slot)
        return (new, true)
    }

    /// Appends `member` to the sequence in `slot`.
    func append(_ member: Member, to slot: Int) {
        guard case .sequence(var elements) = slots[slot] else { return }
        slots[slot] = .empty
        elements.append(member)
        slots[slot] = .sequence(elements)
    }

    /// A new slot appended to the sequence in `slot`, or one no one reads when `slot` is not a sequence.
    func appendSlot(to slot: Int) -> Int {
        let new = makeSlot()
        append(.slot(new), to: slot)
        return new
    }

    func count(of slot: Int) -> Int {
        if case .sequence(let elements) = slots[slot] { return elements.count }
        return 0
    }

    /// Stores the node of a finished child slot in its parent's entry `key` in place of the slot.
    func collapse(_ child: Int, forKey key: String, in slot: Int) {
        if case .node(let node) = slots[child] { setEntry(.node(node), forKey: key, in: slot) }
    }

    /// Stores the node of a finished child slot in its parent's element `index` in place of the slot.
    func collapse(_ child: Int, at index: Int, in slot: Int) {
        guard case .node(let node) = slots[child], case .sequence(var elements) = slots[slot],
            elements.indices.contains(index)
        else { return }
        slots[slot] = .empty
        elements[index] = .node(node)
        slots[slot] = .sequence(elements)
    }

    /// The node `slot` holds; `nil` when nothing was encoded into it.
    func node(at slot: Int) -> YAML.Node? {
        switch slots[slot] {
        case .empty: nil
        case .node(let node): node
        case .sequence(let elements): YAML.Node(sequence: elements.map(node))
        case .mapping(let entries):
            YAML.Node(mapping: entries.map { YAML.Node.Pair(YAML.Node($0.key), node($0.value)) })
        }
    }

    private func node(_ member: Member) -> YAML.Node {
        switch member {
        case .node(let node): node
        case .slot(let slot): node(at: slot) ?? YAML.Node("null", tag: .null)
        }
    }
}

struct NodeEncoder: Encoder, SingleValueEncodingContainer {
    let arena: EncodingArena
    let slot: Int
    let path: LazyCodingPath

    var codingPath: [any CodingKey] { path.resolved }
    var userInfo: [CodingUserInfoKey: Any] { arena.userInfo }
    var options: YAML.Emitter.Options { arena.options }

    /// The encoder of `slot`, an entry or element of this encoder's container, whose path is `containerPath`.
    func child(slot: Int, in containerPath: [any CodingKey], at last: LazyCodingPath.Last) -> NodeEncoder {
        NodeEncoder(arena: arena, slot: slot, path: LazyCodingPath(parent: containerPath, last: last))
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        arena.makeMapping(at: slot)
        return KeyedEncodingContainer(KeyedNodeEncoder<Key>(encoder: self, codingPath: codingPath))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        arena.makeSequence(at: slot)
        return UnkeyedNodeEncoder(encoder: self, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { self }

    func encodeValue<T: Encodable>(_ value: T) throws {
        // Comparing metatypes is cheaper than casting each value, and these types are structs: no subclass to miss.
        if T.self == YAML.Node.self {
            arena.set(value as! YAML.Node, at: slot)
        } else if T.self == YAML.Value.self {
            arena.set(YAML.Emitter(options: options).represent(value as! YAML.Value), at: slot)
        } else if T.self == YAML.Timestamp.self {
            arena.set(YAML.Node((value as! YAML.Timestamp).description, tag: .timestamp), at: slot)
        } else {
            try value.encode(to: self)
        }
    }

    // The node of each scalar, shared with the containers, which store scalars in place.
    static func node(_ value: Bool) -> YAML.Node { YAML.Node(value ? "true" : "false", tag: .bool) }
    static func node(_ value: String) -> YAML.Node { YAML.Node(value, tag: .str) }
    static func node(_ value: Double) -> YAML.Node { YAML.Node(YAML.Emitter.text(of: value), tag: .float) }
    static func node(_ value: Float) -> YAML.Node {
        // Through the shortest `Float` text, so that 0.1 stays 0.1 rather than 0.10000000149011612.
        YAML.Node(
            value.isFinite
                ? YAML.Emitter.text(of: Double(String(value)) ?? Double(value)) : YAML.Emitter.text(of: Double(value)),
            tag: .float)
    }
    static func node(_ value: some FixedWidthInteger) -> YAML.Node { YAML.Node(String(value), tag: .int) }
    static let null = YAML.Node("null", tag: .null)

    func encodeNil() throws { arena.set(Self.null, at: slot) }
    func encode(_ value: Bool) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: String) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Double) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Float) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Int) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Int8) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Int16) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Int32) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: Int64) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: UInt) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: UInt8) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: UInt16) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: UInt32) throws { arena.set(Self.node(value), at: slot) }
    func encode(_ value: UInt64) throws { arena.set(Self.node(value), at: slot) }
    func encode<T: Encodable>(_ value: T) throws { try encodeValue(value) }
}

struct KeyedNodeEncoder<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let encoder: NodeEncoder
    let codingPath: [any CodingKey]
    var arena: EncodingArena { encoder.arena }

    /// The encoder of the entry `key`, for a container or an encoder the caller keeps.
    private func child(_ key: any CodingKey) -> NodeEncoder {
        encoder.child(slot: arena.slot(forKey: key.stringValue, in: encoder.slot).slot, in: codingPath, at: .key(key))
    }

    private func set(_ node: YAML.Node, _ key: Key) {
        arena.setEntry(.node(node), forKey: key.stringValue, in: encoder.slot)
    }

    func encodeNil(forKey key: Key) throws { set(NodeEncoder.null, key) }
    func encode(_ value: Bool, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: String, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Double, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Float, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Int, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Int8, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Int16, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Int32, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: Int64, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: UInt, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: UInt8, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: UInt16, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: UInt32, forKey key: Key) throws { set(NodeEncoder.node(value), key) }
    func encode(_ value: UInt64, forKey key: Key) throws { set(NodeEncoder.node(value), key) }

    func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        let (slot, isNew) = arena.slot(forKey: key.stringValue, in: encoder.slot)
        try encoder.child(slot: slot, in: codingPath, at: .key(key)).encodeValue(value)
        if isNew { arena.collapse(slot, forKey: key.stringValue, in: encoder.slot) }
    }

    // `encodeIfPresent`, which synthesized conformances call for optional properties: a concrete overload for each type
    // with one in the protocol, so a present value takes the same path as with the default implementation.
    private func absent(_ key: Key) {
        if arena.writesNil { set(NodeEncoder.null, key) }
    }

    func encodeIfPresent(_ value: Bool?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: String?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Double?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Float?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Int?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Int8?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Int16?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Int32?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: Int64?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: UInt?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: UInt8?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: UInt16?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: UInt32?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent(_ value: UInt64?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    func encodeIfPresent<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy keyType: NestedKey.Type, forKey key: Key
    )
        -> KeyedEncodingContainer<NestedKey>
    {
        child(key).container(keyedBy: keyType)
    }

    func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        child(key).unkeyedContainer()
    }

    func superEncoder() -> any Encoder { child(AnyCodingKey.superKey) }
    func superEncoder(forKey key: Key) -> any Encoder { child(key) }
}

struct UnkeyedNodeEncoder: UnkeyedEncodingContainer {
    let encoder: NodeEncoder
    let codingPath: [any CodingKey]
    var arena: EncodingArena { encoder.arena }

    var count: Int { arena.count(of: encoder.slot) }

    /// The encoder of a new element, for a container or an encoder the caller keeps.
    private func next() -> NodeEncoder {
        let index = count
        return encoder.child(slot: arena.appendSlot(to: encoder.slot), in: codingPath, at: .index(index))
    }

    private func append(_ node: YAML.Node) { arena.append(.node(node), to: encoder.slot) }

    func encodeNil() throws { append(NodeEncoder.null) }
    func encode(_ value: Bool) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: String) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Double) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Float) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Int) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Int8) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Int16) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Int32) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: Int64) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: UInt) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: UInt8) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: UInt16) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: UInt32) throws { append(NodeEncoder.node(value)) }
    func encode(_ value: UInt64) throws { append(NodeEncoder.node(value)) }

    func encode<T: Encodable>(_ value: T) throws {
        let index = count
        let child = next()
        try child.encodeValue(value)
        arena.collapse(child.slot, at: index, in: encoder.slot)
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        next().container(keyedBy: keyType)
    }

    func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { next().unkeyedContainer() }
    func superEncoder() -> any Encoder { next() }
}

// MARK: - YAML.Value: Codable

extension YAML.Value: Codable {
    public init(from decoder: any Decoder) throws {
        if let decoder = decoder as? NodeDecoder {
            self = try decoder.decodeValue(YAML.Value.self)
            return
        }
        if let container = try? decoder.container(keyedBy: AnyCodingKey.self) {
            var mapping = YAML.Value.Mapping()
            for key in container.allKeys {
                mapping[.string(key.stringValue)] = try container.decode(YAML.Value.self, forKey: key)
            }
            self = .mapping(mapping)
            return
        }
        if var container = try? decoder.unkeyedContainer() {
            var sequence: [YAML.Value] = []
            while !container.isAtEnd { sequence.append(try container.decode(YAML.Value.self)) }
            self = .sequence(sequence)
            return
        }
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .int(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .double(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .string(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .sequence(let values):
            var container = encoder.unkeyedContainer()
            for value in values { try container.encode(value) }
        case .mapping(let mapping):
            var container = encoder.container(keyedBy: AnyCodingKey.self)
            for (key, value) in mapping {
                let text: String
                switch key.untagged {
                case .string(let string): text = string
                case .int(let int): text = String(int)
                case .bool(let bool): text = String(bool)
                case .double(let double): text = YAML.Emitter.text(of: double)
                case .null: text = "null"
                default: text = key.description
                }
                try container.encode(value, forKey: AnyCodingKey(text))
            }
        case .tagged(_, let value):
            try value.encode(to: encoder)
        }
    }
}

// MARK: - YAML.Node: Codable

/// ``YAML/Decoder`` and ``YAML/Encoder`` pass nodes through untouched; other coders see the node's ``YAML/Value``.
extension YAML.Node: Codable {
    public init(from decoder: any Decoder) throws {
        if let decoder = decoder as? NodeDecoder {
            self = decoder.node
            return
        }
        self = YAML.Emitter().represent(try YAML.Value(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try YAML.Value(self).encode(to: encoder)
    }
}

// MARK: - YAML.Timestamp: Codable

/// ``YAML/Decoder`` and ``YAML/Encoder`` read and write `!!timestamp` scalars; other coders see the timestamp's text.
extension YAML.Timestamp: Codable {
    public init(from decoder: any Decoder) throws {
        if let decoder = decoder as? NodeDecoder {
            self = try decoder.decodeValue(YAML.Timestamp.self)
            return
        }
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let timestamp = YAML.Timestamp(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "'\(text)' is not a timestamp")
        }
        self = timestamp
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
