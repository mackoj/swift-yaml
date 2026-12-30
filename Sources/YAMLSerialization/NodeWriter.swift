#if Serialization
internal import Serialization
internal import YAML

final class NodeStorage {
    var node = YAML.Node("null", tag: .null)
}

struct NodeWriter: CommonSerializer {
    typealias ArraySerializer = SequenceWriter
    typealias DictionarySerializer = MappingWriter
    typealias StructSerializer = MappingWriter
    typealias BytesSerializer = BytesWriter

    let storage: NodeStorage
    let structurePath: StructurePath
    let options: YAML.Emitter.Options

    private func set(_ text: String, _ tag: YAML.Tag) { storage.node = YAML.Node(text, tag: tag) }
    consuming func serializeNil() throws(SerializationError) { set("null", .null) }
    consuming func serialize(_ value: Bool) throws(SerializationError) { set(value ? "true" : "false", .bool) }
    consuming func serialize(_ value: Int) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: Int8) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: Int16) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: Int32) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: Int64) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: Int128) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: UInt) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: UInt8) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: UInt16) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: UInt32) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: UInt64) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: UInt128) throws(SerializationError) { set(String(value), .int) }
    consuming func serialize(_ value: Float) throws(SerializationError) { set(YAML.Emitter.text(of: value), .float) }
    consuming func serialize(_ value: Double) throws(SerializationError) { set(YAML.Emitter.text(of: value), .float) }
    consuming func serialize(_ value: String) throws(SerializationError) { set(value, .str) }
    consuming func serializeString(_ value: UTF8Span) throws(SerializationError) { set(String(copying: value), .str) }

    consuming func beginBytes(byteCount: Int?) throws(SerializationError) -> BytesWriter {
        BytesWriter(storage: storage)
    }

    consuming func beginStruct(fieldCount: Int?) throws(SerializationError) -> MappingWriter {
        MappingWriter(parent: self)
    }

    consuming func beginDictionary(pairCount: Int?) throws(SerializationError) -> MappingWriter {
        MappingWriter(parent: self)
    }

    consuming func beginArray(elementCount: Int?) throws(SerializationError) -> SequenceWriter {
        SequenceWriter(parent: self)
    }

    consuming func serializeEnumCase(_ name: UTF8Span) throws(SerializationError) {
        storage.node = YAML.Node(mapping: [YAML.Node.Pair(YAML.Node(String(copying: name)), YAML.Node(mapping: []))])
    }

    consuming func beginEnumCase(
        _ field: some SerializationField, associatedValueCount: Int
    ) throws(SerializationError) -> MappingWriter {
        let parent = self
        return field.withUTF8Span { name in
            let key = String(copying: name)
            let nested = NodeWriter(
                storage: parent.storage, structurePath: parent.structurePath.appending(key), options: parent.options)
            return MappingWriter(parent: nested, caseName: key)
        }
    }

    consuming func beginEnumCase(
        _ name: UTF8Span, associatedValueCount: Int
    ) throws(SerializationError) -> MappingWriter {
        let key = String(copying: name)
        let nested = NodeWriter(storage: storage, structurePath: structurePath.appending(key), options: options)
        return MappingWriter(parent: nested, caseName: key)
    }

    @_disfavoredOverload
    consuming func serialize(_ value: some Encodable) throws(SerializationError) {
        do {
            storage.node = try YAML.Encoder(options: options).encodeNode(value)
        } catch {
            throw .invalidValue("Encodable", at: structurePath, message: "\(error)")
        }
    }
}

struct MappingWriter: CommonStructSerializer, CommonDictionarySerializer {
    typealias KeySerializer = NodeWriter
    typealias ValueSerializer = NodeWriter

    let parent: NodeWriter
    var caseName: String?
    private var pairs: [(NodeStorage, NodeStorage)] = []
    private var pendingKey: NodeStorage?
    var structurePath: StructurePath { parent.structurePath }

    init(parent: NodeWriter, caseName: String? = nil) {
        self.parent = parent
        self.caseName = caseName
    }

    mutating func valueSerializer(forKey key: UTF8Span) throws(SerializationError) -> NodeWriter {
        let keyText = String(copying: key)
        let keyStorage = NodeStorage()
        keyStorage.node = YAML.Node(keyText)
        let valueStorage = NodeStorage()
        pairs.append((keyStorage, valueStorage))
        return NodeWriter(
            storage: valueStorage, structurePath: structurePath.appending(keyText), options: parent.options)
    }

    mutating func keySerializer() throws(SerializationError) -> NodeWriter {
        let key = NodeStorage()
        pendingKey = key
        return NodeWriter(storage: key, structurePath: structurePath, options: parent.options)
    }

    mutating func valueSerializer() throws(SerializationError) -> NodeWriter {
        guard let key = pendingKey else { throw .custom("missing dictionary key", at: structurePath) }
        pendingKey = nil
        let value = NodeStorage()
        pairs.append((key, value))
        return NodeWriter(
            storage: value, structurePath: structurePath.appending(key.node.scalar ?? ""), options: parent.options)
    }

    consuming func finish() throws(SerializationError) {
        guard pendingKey == nil else { throw .custom("missing dictionary value", at: structurePath) }
        let node = YAML.Node(mapping: pairs.map { YAML.Node.Pair($0.0.node, $0.1.node) })
        if let caseName {
            parent.storage.node = YAML.Node(mapping: [YAML.Node.Pair(YAML.Node(caseName), node)])
        } else {
            parent.storage.node = node
        }
    }
}

struct SequenceWriter: CommonArraySerializer {
    typealias ElementSerializer = NodeWriter
    let parent: NodeWriter
    private var elements: [NodeStorage] = []
    var structurePath: StructurePath { parent.structurePath }

    init(parent: NodeWriter) { self.parent = parent }

    mutating func elementSerializer() throws(SerializationError) -> NodeWriter {
        let value = NodeStorage()
        let path = structurePath.appending(index: elements.count)
        elements.append(value)
        return NodeWriter(storage: value, structurePath: path, options: parent.options)
    }

    consuming func finish() throws(SerializationError) {
        parent.storage.node = YAML.Node(sequence: elements.map(\.node))
    }
}

struct BytesWriter: CommonBytesSerializer {
    let storage: NodeStorage
    var bytes: [UInt8] = []

    mutating func serialize(_ byte: UInt8) throws(SerializationError) { bytes.append(byte) }
    mutating func serialize(_ span: RawSpan) throws(SerializationError) {
        // The borrowed span contains initialized bytes and is copied before its borrow ends.
        bytes.append(contentsOf: span.withUnsafeBytes { unsafe Array($0) })
    }
    consuming func finish() throws(SerializationError) {
        storage.node = YAML.Node(Base64.encode(bytes), tag: .binary)
    }
}
#endif
