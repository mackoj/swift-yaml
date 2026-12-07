/// Decodes `Decodable` types from YAML.
///
/// ```swift
/// struct Package: Decodable { var name: String; var version: String; var platforms: [String] }
/// let package = try YAMLDecoder().decode(Package.self, from: """
///     name: swift-yaml
///     version: 1.0
///     platforms: [macOS, Linux]
///     """)
/// ```
///
/// Decoding is driven by the requested type and reads the scalar's text: a `String` property accepts any scalar
/// (`version: 1.0` decodes as `"1.0"`), an `Int` accepts any integer form of the document's schema, and only a plain
/// `null`/`~`/empty scalar decodes as `nil`. `<<` merge keys are applied. Errors are `DecodingError`s whose debug
/// description says where in the source the problem is; malformed YAML throws ``YAMLError``.
///
/// ``YAMLValue``, ``YAMLNode`` and ``YAMLTimestamp`` properties decode directly; `[UInt8]` also decodes from
/// `!!binary`.
public struct YAMLDecoder: Sendable {
    public var options: YAMLOptions
    public var userInfo: [CodingUserInfoKey: any Sendable]

    public init(options: YAMLOptions = .default, userInfo: [CodingUserInfoKey: any Sendable] = [:]) {
        self.options = options
        self.userInfo = userInfo
    }

    /// Decodes the only document of `yaml`; an empty stream decodes as a `null` scalar.
    public func decode<T: Decodable>(_ type: T.Type = T.self, from yaml: String) throws -> T {
        let document = try YAMLDocument.parse(yaml, options: options)
        return try decode(type, from: document)
    }

    /// Decodes the only document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public func decode<T: Decodable>(_ type: T.Type = T.self, from bytes: [UInt8]) throws -> T {
        let document = try YAMLDocument.parse(bytes: bytes, options: options)
        return try decode(type, from: document)
    }

    /// Decodes a node, reading its untagged plain scalars with ``YAMLOptions/schema`` (or the core schema).
    public func decode<T: Decodable>(_ type: T.Type = T.self, from node: YAMLNode) throws -> T {
        try decode(type, from: YAMLDocument(root: node, schema: options.schema ?? .core))
    }

    private func decode<T: Decodable>(_ type: T.Type, from document: YAMLDocument?) throws -> T {
        let root = document?.root ?? YAMLNode("", tag: .null)
        let context = DecodingContext(
            options: options, schema: document?.schema ?? options.schema ?? .core, userInfo: userInfo)
        return try NodeDecoder(node: root, codingPath: [], context: context).decodeValue(type)
    }
}

/// What every decoder of one decoding shares.
final class DecodingContext {
    let options: YAMLOptions
    let schema: YAMLSchema
    let userInfo: [CodingUserInfoKey: Any]

    init(options: YAMLOptions, schema: YAMLSchema, userInfo: [CodingUserInfoKey: any Sendable]) {
        self.options = options
        self.schema = schema
        self.userInfo = userInfo
    }
}

struct NodeDecoder: Decoder {
    let node: YAMLNode
    let codingPath: [any CodingKey]
    let context: DecodingContext
    var userInfo: [CodingUserInfoKey: Any] { context.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .mapping(let pairs) = node.content else {
            throw mismatch([String: Any].self, "expected a mapping")
        }
        return KeyedDecodingContainer(
            try KeyedNodeContainer<Key>(pairs: pairs, decoder: self))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .sequence(let elements) = node.content else {
            throw mismatch([Any].self, "expected a sequence")
        }
        return UnkeyedNodeContainer(elements: elements, decoder: self)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { self }

    func mismatch(_ type: Any.Type, _ message: String) -> DecodingError {
        .typeMismatch(type, DecodingError.Context(codingPath: codingPath, debugDescription: describe(message)))
    }

    func corrupted(_ message: String) -> DecodingError {
        .dataCorrupted(DecodingError.Context(codingPath: codingPath, debugDescription: describe(message)))
    }

    func describe(_ message: String) -> String {
        var text = message
        switch node.content {
        case .scalar(let scalar): text += ", found '\(scalar)'"
        case .sequence: text += ", found a sequence"
        case .mapping: text += ", found a mapping"
        }
        if let range = node.range { text += " at \(range.start)" }
        return text
    }

    func child(_ node: YAMLNode, key: any CodingKey) -> NodeDecoder {
        NodeDecoder(node: node, codingPath: codingPath + [key], context: context)
    }

    func decodeValue<T: Decodable>(_ type: T.Type) throws -> T {
        switch type {
        case is YAMLNode.Type: return node as! T
        case is YAMLValue.Type:
            do {
                return try YAMLValue(node, options: context.options) as! T
            } catch {
                throw corrupted(error.message)
            }
        case is YAMLTimestamp.Type:
            guard let text = node.scalar, let timestamp = YAMLTimestamp(text) else {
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
    func decodeNil() -> Bool { ScalarReading.isNull(node) }

    private func text(_ type: Any.Type) throws -> String {
        guard let text = node.scalar else { throw mismatch(type, "expected a scalar") }
        return text
    }

    private func typedText(_ type: Any.Type, _ expected: String) throws -> [UInt8] {
        guard let bytes = ScalarReading.typedBytes(node, text: try text(type), schema: context.schema) else {
            throw mismatch(type, "expected \(expected), not a string")
        }
        return bytes
    }

    func decode(_ type: Bool.Type) throws -> Bool {
        let bytes = try typedText(type, "a boolean")
        guard let value = ScalarReading.bool(bytes, tag: node.tag, schema: context.schema) else {
            throw mismatch(type, "expected a boolean")
        }
        return value
    }

    func decode(_ type: String.Type) throws -> String {
        try text(type)
    }

    func decode(_ type: Double.Type) throws -> Double {
        let bytes = try typedText(type, "a number")
        guard let value = ScalarReading.double(bytes, schema: context.schema) else {
            throw mismatch(type, "expected a number")
        }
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
        switch ScalarReading.integer(bytes, as: type, schema: context.schema) {
        case .success(let value): return value
        case .failure(let overflow): throw corrupted("\(overflow.value) does not fit in \(T.self)")
        case nil: throw mismatch(type, "expected an integer")
        }
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decodeValue(type) }
}

// MARK: - Keyed

struct KeyedNodeContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let decoder: NodeDecoder
    /// The entries by key text, merge keys applied, in document order.
    let entries: OrderedDictionary<String, YAMLNode>

    var codingPath: [any CodingKey] { decoder.codingPath }
    var allKeys: [Key] { entries.keys.compactMap { Key(stringValue: $0) } }

    init(pairs: [YAMLNode.Pair], decoder: NodeDecoder) throws {
        self.decoder = decoder
        do {
            entries = try YAMLNode.flattened(pairs, options: decoder.context.options) { $0.value }
        } catch {
            throw decoder.child(error.node, key: AnyCodingKey(error.key)).corrupted(error.message)
        }
    }

    func contains(_ key: Key) -> Bool { entries[key.stringValue] != nil }

    private func node(_ key: Key) throws -> YAMLNode {
        guard let node = entries[key.stringValue] else {
            throw DecodingError.keyNotFound(
                key,
                DecodingError.Context(
                    codingPath: codingPath,
                    debugDescription: "no value for key '\(key.stringValue)'"
                        + (decoder.node.range.map { " in the mapping at \($0.start)" } ?? "")))
        }
        return node
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        decoder.child(try node(key), key: key).decodeNil()
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try decoder.child(try node(key), key: key).decodeValue(type)
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try decoder.child(try node(key), key: key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try decoder.child(try node(key), key: key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        decoder.child(entries["super"] ?? YAMLNode("", tag: .null), key: AnyCodingKey.superKey)
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        decoder.child(entries[key.stringValue] ?? YAMLNode("", tag: .null), key: key)
    }
}

// MARK: - Unkeyed

struct UnkeyedNodeContainer: UnkeyedDecodingContainer {
    let elements: [YAMLNode]
    let decoder: NodeDecoder
    private(set) var currentIndex = 0

    init(elements: [YAMLNode], decoder: NodeDecoder) {
        self.elements = elements
        self.decoder = decoder
    }

    var codingPath: [any CodingKey] { decoder.codingPath }
    var count: Int? { elements.count }
    var isAtEnd: Bool { currentIndex >= elements.count }

    private mutating func next(_ type: Any.Type) throws -> NodeDecoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                type,
                DecodingError.Context(
                    codingPath: codingPath + [AnyCodingKey(currentIndex)],
                    debugDescription: "the sequence has only \(elements.count) elements"))
        }
        defer { currentIndex += 1 }
        return decoder.child(elements[currentIndex], key: AnyCodingKey(currentIndex))
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd else { return false }
        if decoder.child(elements[currentIndex], key: AnyCodingKey(currentIndex)).decodeNil() {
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

/// How a scalar reads as `nil`, a boolean or a number. ``YAMLDecoder`` and the `YAMLSerialization` module's decoder
/// share it, so that both read the same document the same way.
package enum ScalarReading {
    /// Whether `node` reads as `nil`: a plain `null`, `~` or empty scalar, or an empty one tagged `!!null`.
    package static func isNull(_ node: YAMLNode) -> Bool {
        guard case .scalar(let text) = node.content else { return false }
        return node.tag == .null && (node.scalarStyle == .plain || text.isEmpty)
    }

    /// The UTF-8 of `text`, the text of the scalar `node`, to read as a boolean or a number; `nil` for a scalar that
    /// is a string on purpose (quoted, or tagged `!!str` while it would resolve to something else).
    package static func typedBytes(_ node: YAMLNode, text: String, schema: YAMLSchema) -> [UInt8]? {
        if node.tag == .str && (node.scalarStyle != .plain || schema.resolve(plain: text) != .str) { return nil }
        return Array(text.utf8)
    }

    /// The boolean `bytes` spell: the core schema's forms, plus YAML 1.1's `yes`/`no`/`on`/`off` under the YAML 1.1
    /// schema or an explicit `!!bool` tag.
    package static func bool(_ bytes: [UInt8], tag: YAMLTag, schema: YAMLSchema) -> Bool? {
        tag == .bool || schema == .yaml11 ? ScalarSyntax.yaml11Bool(bytes) : ScalarSyntax.coreBool(bytes)
    }

    /// The number `bytes` spell, integer forms of the schema included.
    package static func double(_ bytes: [UInt8], schema: YAMLSchema) -> Double? {
        if let value = ScalarSyntax.integer(bytes, yaml11: schema == .yaml11) { return Double(value) }
        return ScalarSyntax.double(bytes)
    }

    /// An integer that does not fit in the requested type.
    package struct Overflow: Error {
        package let value: Int
    }

    /// The integer `bytes` spell as a `T`, in any integer form of the schema, above `Int.max`, or as an integral
    /// float such as `1.0` or `1e3`: `nil` if they are not an integer, a failure if it does not fit in `T`.
    package static func integer<T: FixedWidthInteger>(
        _ bytes: [UInt8], as type: T.Type, schema: YAMLSchema
    ) -> Result<T, Overflow>? {
        if let value = ScalarSyntax.integer(bytes, yaml11: schema == .yaml11) {
            guard let exact = T(exactly: value) else { return .failure(Overflow(value: value)) }
            return .success(exact)
        }
        let text = String(decoding: bytes, as: Unicode.UTF8.self)
        if let value = T(text.filter { $0 != "_" && $0 != "+" }) { return .success(value) }
        if let double = ScalarSyntax.double(bytes), let exact = T(exactly: double) { return .success(exact) }
        return nil
    }
}

extension YAMLNode {
    /// A node that cannot be flattened into its mapping: the node, the key it is under and what is wrong with it.
    package struct FlatteningFailure: Error {
        package let node: YAMLNode
        package let key: String
        package let message: String
    }

    /// ``flattened(_:options:entry:)`` keeping whole pairs, and specialized here: a generic call from another module
    /// would not be, and would allocate for every entry.
    package static func flattened(
        _ pairs: [Pair], options: YAMLOptions
    ) throws(FlatteningFailure) -> OrderedDictionary<String, Pair> {
        try flattened(pairs, options: options) { $0 }
    }

    /// The entries of a mapping by key text, in document order: `<<` merge keys applied when
    /// ``YAMLOptions/mergeKeys`` is on, repeated keys handled as ``YAMLOptions/duplicateKeys`` says, pairs with a
    /// non-scalar key left out. `entry` makes an entry of a pair.
    package static func flattened<Entry>(
        _ pairs: [Pair], options: YAMLOptions, entry: (Pair) -> Entry
    ) throws(FlatteningFailure) -> OrderedDictionary<String, Entry> {
        var own = OrderedDictionary<String, Entry>()
        var merged = OrderedDictionary<String, Entry>()
        for pair in pairs {
            if options.mergeKeys, pair.key.tag == .merge, pair.key.scalar != nil {
                let sources: [YAMLNode]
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

/// Encodes `Encodable` types as YAML.
///
/// ```swift
/// let yaml = try YAMLEncoder().encode(package)
/// ```
///
/// Properties are written in the order `encode(to:)` encodes them (declaration order for synthesized
/// conformances). Strings that would read back as another type are quoted. ``YAMLValue``, ``YAMLNode`` and
/// ``YAMLTimestamp`` properties encode as themselves.
public struct YAMLEncoder: Sendable {
    public var options: YAMLEmitter.Options
    public var userInfo: [CodingUserInfoKey: any Sendable]

    public init(options: YAMLEmitter.Options = .default, userInfo: [CodingUserInfoKey: any Sendable] = [:]) {
        self.options = options
        self.userInfo = userInfo
    }

    /// The YAML text of `value`.
    public func encode<T: Encodable>(_ value: T) throws -> String {
        try YAMLEmitter(options: options).emit(encodeNode(value))
    }

    /// The node `value` encodes to.
    public func encodeNode<T: Encodable>(_ value: T) throws -> YAMLNode {
        let root = EncodingBox()
        let encoder = NodeEncoder(box: root, codingPath: [], userInfo: userInfo, options: options)
        try encoder.encodeValue(value)
        guard let node = root.node else {
            throw EncodingError.invalidValue(
                value, EncodingError.Context(codingPath: [], debugDescription: "\(T.self) did not encode any value"))
        }
        return node
    }
}

/// A node under construction: containers write into it after it has been handed to its parent.
final class EncodingBox {
    enum Content {
        case node(YAMLNode)
        case sequence([EncodingBox])
        case mapping(OrderedDictionary<String, EncodingBox>)
    }

    var content: Content?

    var node: YAMLNode? {
        switch content {
        case nil: nil
        case .node(let node): node
        case .sequence(let boxes):
            YAMLNode(sequence: boxes.map { $0.node ?? YAMLNode("null", tag: .null) })
        case .mapping(let boxes):
            YAMLNode(
                mapping: boxes.map { YAMLNode.Pair(YAMLNode($0.key), $0.value.node ?? YAMLNode("null", tag: .null)) })
        }
    }
}

struct NodeEncoder: Encoder, SingleValueEncodingContainer {
    let box: EncodingBox
    let codingPath: [any CodingKey]
    let userInfo: [CodingUserInfoKey: Any]
    let options: YAMLEmitter.Options

    init(
        box: EncodingBox, codingPath: [any CodingKey], userInfo: [CodingUserInfoKey: Any], options: YAMLEmitter.Options
    ) {
        self.box = box
        self.codingPath = codingPath
        self.userInfo = userInfo
        self.options = options
    }

    func child(_ box: EncodingBox, key: any CodingKey) -> NodeEncoder {
        NodeEncoder(box: box, codingPath: codingPath + [key], userInfo: userInfo, options: options)
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        if case .mapping = box.content {} else { box.content = .mapping([:]) }
        return KeyedEncodingContainer(KeyedNodeEncoder<Key>(encoder: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        if case .sequence = box.content {} else { box.content = .sequence([]) }
        return UnkeyedNodeEncoder(encoder: self)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { self }

    func encodeValue<T: Encodable>(_ value: T) throws {
        switch value {
        case let node as YAMLNode: box.content = .node(node)
        case let value as YAMLValue: box.content = .node(YAMLEmitter(options: options).represent(value))
        case let timestamp as YAMLTimestamp:
            box.content = .node(YAMLNode(timestamp.description, tag: .timestamp))
        default: try value.encode(to: self)
        }
    }

    private func set(_ text: String, _ tag: YAMLTag) { box.content = .node(YAMLNode(text, tag: tag)) }

    func encodeNil() throws { set("null", .null) }
    func encode(_ value: Bool) throws { set(value ? "true" : "false", .bool) }
    func encode(_ value: String) throws { set(value, .str) }
    func encode(_ value: Double) throws { set(YAMLEmitter.text(of: value), .float) }
    func encode(_ value: Float) throws { set(YAMLEmitter.text(of: value), .float) }
    func encode(_ value: Int) throws { set(String(value), .int) }
    func encode(_ value: Int8) throws { set(String(value), .int) }
    func encode(_ value: Int16) throws { set(String(value), .int) }
    func encode(_ value: Int32) throws { set(String(value), .int) }
    func encode(_ value: Int64) throws { set(String(value), .int) }
    func encode(_ value: UInt) throws { set(String(value), .int) }
    func encode(_ value: UInt8) throws { set(String(value), .int) }
    func encode(_ value: UInt16) throws { set(String(value), .int) }
    func encode(_ value: UInt32) throws { set(String(value), .int) }
    func encode(_ value: UInt64) throws { set(String(value), .int) }
    func encode<T: Encodable>(_ value: T) throws { try encodeValue(value) }
}

struct KeyedNodeEncoder<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let encoder: NodeEncoder
    var codingPath: [any CodingKey] { encoder.codingPath }

    private func box(for key: any CodingKey) -> EncodingBox {
        guard case .mapping(var boxes) = encoder.box.content else { return EncodingBox() }
        if let existing = boxes[key.stringValue] { return existing }
        let box = EncodingBox()
        boxes[key.stringValue] = box
        encoder.box.content = .mapping(boxes)
        return box
    }

    private func child(_ key: any CodingKey) -> NodeEncoder { encoder.child(box(for: key), key: key) }

    func encodeNil(forKey key: Key) throws { try child(key).encodeNil() }
    func encode<T: Encodable>(_ value: T, forKey key: Key) throws { try child(key).encodeValue(value) }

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
    var codingPath: [any CodingKey] { encoder.codingPath }

    var count: Int {
        if case .sequence(let boxes) = encoder.box.content { return boxes.count }
        return 0
    }

    private func next() -> NodeEncoder {
        let box = EncodingBox()
        let index = count
        if case .sequence(var boxes) = encoder.box.content {
            boxes.append(box)
            encoder.box.content = .sequence(boxes)
        }
        return encoder.child(box, key: AnyCodingKey(index))
    }

    func encodeNil() throws { try next().encodeNil() }
    func encode<T: Encodable>(_ value: T) throws { try next().encodeValue(value) }

    func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        next().container(keyedBy: keyType)
    }

    func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { next().unkeyedContainer() }
    func superEncoder() -> any Encoder { next() }
}

// MARK: - YAMLValue: Codable

extension YAMLValue: Codable {
    public init(from decoder: any Decoder) throws {
        if let decoder = decoder as? NodeDecoder {
            self = try decoder.decodeValue(YAMLValue.self)
            return
        }
        if let container = try? decoder.container(keyedBy: AnyCodingKey.self) {
            var mapping = OrderedDictionary<YAMLValue, YAMLValue>()
            for key in container.allKeys {
                mapping[.string(key.stringValue)] = try container.decode(YAMLValue.self, forKey: key)
            }
            self = .mapping(mapping)
            return
        }
        if var container = try? decoder.unkeyedContainer() {
            var sequence: [YAMLValue] = []
            while !container.isAtEnd { sequence.append(try container.decode(YAMLValue.self)) }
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
                case .double(let double): text = YAMLEmitter.text(of: double)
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

// MARK: - YAMLNode: Codable

/// ``YAMLDecoder`` and ``YAMLEncoder`` pass nodes through untouched; other coders see the node's ``YAMLValue``.
extension YAMLNode: Codable {
    public init(from decoder: any Decoder) throws {
        if let decoder = decoder as? NodeDecoder {
            self = decoder.node
            return
        }
        self = YAMLEmitter().represent(try YAMLValue(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try YAMLValue(self).encode(to: encoder)
    }
}

// MARK: - YAMLTimestamp: Codable

/// ``YAMLDecoder`` and ``YAMLEncoder`` read and write `!!timestamp` scalars; other coders see the timestamp's text.
extension YAMLTimestamp: Codable {
    public init(from decoder: any Decoder) throws {
        if let decoder = decoder as? NodeDecoder {
            self = try decoder.decodeValue(YAMLTimestamp.self)
            return
        }
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let timestamp = YAMLTimestamp(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "'\(text)' is not a timestamp")
        }
        self = timestamp
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
