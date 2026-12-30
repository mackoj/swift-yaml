#if Serialization
public import Serialization
public import YAML

/// Decodes swift-serialization's `CommonDeserializable` types from YAML.
///
/// Documents use the same schema, merge-key, duplicate-key and integer options as `YAML.Decoder`. Errors include the
/// structure path and source location where known. Enum cases accept either a bare name or a one-entry mapping.
/// Available with the `Serialization` trait.
public struct CommonYAMLDecoder: Hashable, Sendable {
    /// Options for parsing and decoding the document.
    public var options: YAML.Options

    /// Creates a decoder with the given parsing and decoding options.
    public init(options: YAML.Options = .default) {
        self.options = options
    }

    /// Decodes the only document of `yaml`; an empty stream decodes as a null scalar.
    public func decode<T: CommonDeserializable & ~Copyable>(
        _ type: T.Type = T.self, from yaml: String
    ) throws(DeserializationError) -> T {
        let document: YAML.Document?
        do {
            document = try YAML.Document.parse(yaml, options: options)
        } catch {
            throw Self.corrupted(error)
        }
        return try decode(type, from: document)
    }

    /// Decodes the only document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public func decode<T: CommonDeserializable & ~Copyable>(
        _ type: T.Type = T.self, from bytes: [UInt8]
    ) throws(DeserializationError) -> T {
        let document: YAML.Document?
        do {
            document = try YAML.Document.parse(bytes: bytes.span, options: options)
        } catch {
            throw Self.corrupted(error)
        }
        return try decode(type, from: document)
    }

    /// Decodes a node using the configured schema, or the core schema by default.
    public func decode<T: CommonDeserializable & ~Copyable>(
        _ type: T.Type = T.self, from node: YAML.Node
    ) throws(DeserializationError) -> T {
        try decode(type, from: YAML.Document(root: node, schema: options.schema ?? .core))
    }

    private func decode<T: CommonDeserializable & ~Copyable>(
        _ type: T.Type, from document: YAML.Document?
    ) throws(DeserializationError) -> T {
        try T.deserialize(
            from: NodeReader(
                node: document?.root ?? YAML.Node("", tag: .null),
                context: ReadingContext(options: options, schema: document?.schema ?? options.schema ?? .core),
                structurePath: StructurePath([])))
    }

    private static func corrupted(_ error: YAML.Error) -> DeserializationError {
        .dataCorrupted(
            sourceLocation: error.location.map {
                .init(byteOffset: $0.offset, line: $0.line, column: $0.column)
            }, message: error.description)
    }
}

/// Encodes swift-serialization's `CommonSerializable` types as YAML.
///
/// Enum cases use a one-entry mapping and bytes use `!!binary`. Available with the `Serialization` trait.
public struct CommonYAMLEncoder: Hashable, Sendable {
    /// Options used to emit YAML text.
    public var options: YAML.Emitter.Options

    /// Creates an encoder with the given emitter options.
    public init(options: YAML.Emitter.Options = .default) {
        self.options = options
    }

    /// The YAML text of `value`.
    public func encode(_ value: borrowing some CommonSerializable & ~Copyable) throws(SerializationError) -> String {
        let node = try encodeNode(value)
        do {
            return try YAML.Emitter(options: options).emit(node)
        } catch {
            throw .invalidValue("YAML node", message: error.description)
        }
    }

    /// The node `value` encodes to.
    public func encodeNode(
        _ value: borrowing some CommonSerializable & ~Copyable
    ) throws(SerializationError) -> YAML.Node {
        let storage = NodeStorage()
        try value.serialize(to: NodeWriter(storage: storage, structurePath: StructurePath([]), options: options))
        return storage.node
    }
}
#endif
