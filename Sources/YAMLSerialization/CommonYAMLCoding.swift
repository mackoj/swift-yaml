#if Serialization
public import NewCodable
public import YAML

/// Decodes swift-serialization's `CommonDecodable` types from YAML.
///
/// ```swift
/// @CommonDecodable
/// struct Package { let name: String; let version: String; let platforms: [String] }
/// let package = try CommonYAMLDecoder().decode(Package.self, from: """
///     name: swift-yaml
///     version: 1.0
///     platforms: [macOS, Linux]
///     """)
/// ```
///
/// Reads a document the way ``YAML/YAMLDecoder`` does: a `String` accepts any scalar, numbers and booleans follow the
/// document's schema, only a plain `null`/`~`/empty scalar is `nil`, and `<<` merge keys and
/// ``YAML/YAMLOptions/duplicateKeys`` apply. An enum case is a one-pair mapping from its name to its associated values
/// (`red: {}`), as with Codable; a bare scalar (`red`) is read as a case without associated values too. A `Decodable`
/// type that is not `CommonDecodable` decodes through ``YAML/YAMLDecoder``.
///
/// Errors are `CodingError.Decoding`, with the coding path and the source location of the node at fault; malformed
/// YAML is a `dataCorrupted` error that carries ``YAML/YAMLError``'s message and location.
///
/// Available with the `Serialization` trait.
public struct CommonYAMLDecoder: Hashable, Sendable {
    public var options: YAMLOptions

    public init(options: YAMLOptions = .default) {
        self.options = options
    }

    /// Decodes the only document of `yaml`; an empty stream decodes as a `null` scalar.
    public func decode<T: CommonDecodable & ~Copyable>(
        _ type: T.Type = T.self, from yaml: String
    ) throws(CodingError.Decoding) -> T {
        let document: YAMLDocument?
        do {
            document = try YAMLDocument.parse(yaml, options: options)
        } catch {
            throw Self.corrupted(error)
        }
        return try decode(type, from: document)
    }

    /// Decodes the only document of `bytes` (UTF-8, UTF-16 or UTF-32).
    public func decode<T: CommonDecodable & ~Copyable>(
        _ type: T.Type = T.self, from bytes: [UInt8]
    ) throws(CodingError.Decoding) -> T {
        let document: YAMLDocument?
        do {
            document = try YAMLDocument.parse(bytes: bytes, options: options)
        } catch {
            throw Self.corrupted(error)
        }
        return try decode(type, from: document)
    }

    /// Decodes a node, reading its untagged plain scalars with ``YAML/YAMLOptions/schema`` (or the core schema).
    public func decode<T: CommonDecodable & ~Copyable>(
        _ type: T.Type = T.self, from node: YAMLNode
    ) throws(CodingError.Decoding) -> T {
        try decode(type, from: YAMLDocument(root: node, schema: options.schema ?? .core))
    }

    private func decode<T: CommonDecodable & ~Copyable>(
        _ type: T.Type, from document: YAMLDocument?
    ) throws(CodingError.Decoding) -> T {
        var reader = NodeReader(
            node: document?.root ?? YAMLNode("", tag: .null),
            context: ReadingContext(options: options, schema: document?.schema ?? options.schema ?? .core),
            codingPath: CodingPath([]))
        return try T.decode(from: &reader)
    }

    private static func corrupted(_ error: YAMLError) -> CodingError.Decoding {
        CodingError.dataCorrupted(
            debugDescription: error.description,
            sourceLocation: error.location.map {
                CodingError.Decoding.SourceLocation(line: $0.line, column: $0.column, byteOffset: $0.offset)
            })
    }
}

/// Encodes swift-serialization's `CommonEncodable` types as YAML.
///
/// ```swift
/// let yaml = try CommonYAMLEncoder().encode(package)
/// ```
///
/// Writes what ``YAML/YAMLEncoder`` writes for the same value: fields in the order the conformance encodes them,
/// strings that would read back as another type quoted, an enum case as a one-pair mapping from its name to its
/// associated values, bytes as `!!binary`. An `Encodable` type that is not `CommonEncodable` encodes through
/// ``YAML/YAMLEncoder``.
///
/// Available with the `Serialization` trait.
public struct CommonYAMLEncoder: Hashable, Sendable {
    public var options: YAMLEmitter.Options

    public init(options: YAMLEmitter.Options = .default) {
        self.options = options
    }

    /// The YAML text of `value`.
    public func encode(_ value: borrowing some CommonEncodable & ~Copyable) throws(CodingError.Encoding) -> String {
        let node = try encodeNode(value)
        do {
            return try YAMLEmitter(options: options).emit(node)
        } catch {
            throw CodingError.invalidEncodedValue(valueDescription: "\(node)", debugDescription: error.description)
        }
    }

    /// The node `value` encodes to.
    public func encodeNode(
        _ value: borrowing some CommonEncodable & ~Copyable
    ) throws(CodingError.Encoding) -> YAMLNode {
        var writer = NodeWriter(codingPath: CodingPath([]), options: options)
        try value.encode(to: &writer)
        return writer.node
    }
}
#endif
